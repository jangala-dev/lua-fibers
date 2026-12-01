-- Participant-side Happy Eyeballs. Each attempted TCP connection is a Socket
-- in an explicit temporary Scope, not a Task. The coordinator itself is just
-- the calling participant executing a sequence of complete Fibers actions.
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Timer=require('fibers.timer')
local Runtime=require('fibers.runtime')
local Address=require('fibers.net.address')
local perform=require('fibers.perform')

local M={}

local function options(opts)
  opts=opts or {}
  assert(type(opts)=='table','dial options must be a table')
  local allowed={delay=true,resolution_delay=true,timeout=true,attempt_timeout=true,
    maximum_active=true,prefer_ipv6=true,cancel_op=true}
  for key in pairs(opts) do assert(allowed[key],'unknown dial option '..tostring(key)) end
  local out={delay=opts.delay or .25,resolution_delay=opts.resolution_delay or .05,
    timeout=opts.timeout or 10,attempt_timeout=opts.attempt_timeout or 3,
    maximum_active=opts.maximum_active or 2,prefer_ipv6=opts.prefer_ipv6~=false}
  for _,name in ipairs({'delay','resolution_delay','timeout','attempt_timeout'}) do
    assert(type(out[name])=='number' and out[name]>=0 and out[name]<math.huge,
      'dial '..name..' must be a finite non-negative number')
  end
  assert(out.timeout>0 and out.attempt_timeout>0,'dial deadlines must be positive')
  assert(type(out.maximum_active)=='number' and out.maximum_active%1==0 and
    out.maximum_active>=1 and out.maximum_active<=16,'dial maximum_active must be 1..16')
  if opts.cancel_op~=nil then
    assert(Op.is_op(opts.cancel_op),'dial cancel_op must be an Op')
    out.cancel_op=opts.cancel_op
  end
  return out
end

local function choice_for(active,queries,cancel_op)
  local completed={}
  for _,attempt in ipairs(active) do
    local current=attempt
    local completion=current.socket:connected_op()
    if current.retry_at then
      -- A stale writable observation must not spin ahead of deadlines.
      completion=Timer.at_op(current.retry_at):and_then(completion)
    end
    completed[#completed+1]=completion:wrap(function(ready,err)
      return {kind='connect',attempt=current,ready=ready,error=err}
    end)
  end
  local results={}
  for family,query in pairs(queries) do
    local current_family=family
    results[#results+1]=query:result_op():wrap(function(result,err)
      return {kind='dns',family=current_family,result=result,error=err}
    end)
  end
  local cancellation=cancel_op and cancel_op:wrap(function(reason)
    return {kind='cancel',reason=reason or 'cancelled'}
  end) or Op.never()
  return Op.choice(completed),Op.choice(results),cancellation
end

local function pick(queue,next_family)
  local other=next_family=='inet6' and 'inet4' or 'inet6'
  local family=#queue[next_family]>0 and next_family or (#queue[other]>0 and other or nil)
  if not family then return nil end
  return queue[family][1],family,family=='inet6' and 'inet4' or 'inet6'
end

local function race(socket_api,private,resolver,name,port,opts,host,owned,questions)
  local q4,q6=perform(resolver:addresses_op(name))
  if not q4 then return nil,q6 or 'resolver unavailable' end
  local queries={inet4=q4,inet6=q6}
  questions.inet4=q4
  questions.inet6=q6
  local queue={inet4={},inet6={}}
  local seen={}
  local next_family=opts.prefer_ipv6 and 'inet6' or 'inet4'
  local active={}
  local deadline=host:now()+opts.timeout
  local next_launch=host:now()
  local first_address_at=nil
  local last_error=nil
  local launched=false

  local function retire(attempt,why)
    local success,err=attempt.socket:close(private,why)
    if not success then
      -- Retained custody is settled by the caller's final cleanup.
      attempt.error=err
    else
      owned[attempt.socket]=nil
    end
    for i,item in ipairs(active) do
      if item==attempt then table.remove(active,i)
        break end
    end
  end

  local function any_candidates() return #queue.inet4>0 or #queue.inet6>0 end

  local function launch_at()
    if #active>=opts.maximum_active or not any_candidates() then return nil end
    local at=next_launch
    -- Wait briefly for the preferred family only before the first attempt.
    if not launched and first_address_at and #queue[next_family]==0 and queries[next_family] then
      at=math.max(at,first_address_at+opts.resolution_delay)
    end
    return at
  end

  while true do
    if not any_candidates() and #active==0 and not next(queries) then
      return nil,last_error or 'no usable addresses'
    end

    local connect_op,dns_op,cancel_op=choice_for(active,queries,opts.cancel_op)
    local expires={}
    for _,attempt in ipairs(active) do
      local current=attempt
      expires[#expires+1]=Timer.at_op(current.deadline):map(function()
        return {kind='attempt_timeout',attempt=current}
      end)
    end

    -- A launch is itself the *last-preference complete action*: the Timer
    -- and Socket custody admission are causally joined in one transaction.
    -- There is no intervening Op.always('launch') or separate perform.
    local launch=Op.never()
    local at=launch_at()
    if at then
      local endpoint,family,following=pick(queue,next_family)
      launch=Timer.at_op(at):and_then(socket_api.start_connect_op(private,endpoint))
        :wrap(function(socket,connected)
          return {kind='launch',socket=socket,connected=connected,
            endpoint=endpoint,family=family,following=following}
        end)
    end

    -- Timers are events, not checks preceding event selection. A represented
    -- completed connection therefore takes priority even at its deadline.
    local event=perform(Op.prefer(connect_op,cancel_op,
      Timer.at_op(deadline):map(function() return {kind='timeout'} end),
      Op.choice(expires),dns_op,launch))

    if event.kind=='timeout' then
      return nil,'dial timeout'
    elseif event.kind=='cancel' then
      return nil,tostring(event.reason)
    elseif event.kind=='attempt_timeout' then
      last_error='connection attempt timeout'
      retire(event.attempt,last_error)
      next_launch=host:now()
    elseif event.kind=='dns' then
      queries[event.family]=nil
      questions[event.family]=nil
      if event.result then
        for _,ip in ipairs(event.result.addresses or {}) do
          local valid,endpoint=pcall(Address.normalise,
            {family=event.family,address=ip,port=port})
          if valid then
            local key=endpoint.family..'/'..endpoint.address
            if not seen[key] then
              seen[key]=true
              queue[event.family][#queue[event.family]+1]=endpoint
              if not first_address_at then first_address_at=host:now() end
            end
          else
            last_error='DNS returned an invalid numeric address'
          end
        end
      elseif event.error then last_error=event.error end
    elseif event.kind=='connect' then
      if event.ready then return event.attempt.socket end
      if event.error=='again' then
        event.attempt.retry_at=host:now()+.01
      else
        last_error=event.error or 'connection failed'
        retire(event.attempt,'dial attempt failed')
        next_launch=host:now() -- Failed connections accelerate the race.
      end
    elseif event.kind=='launch' then
      -- Remove the candidate only after its admission branch has won.
      assert(table.remove(queue[event.family],1)==event.endpoint)
      next_family=event.following
      launched=true
      next_launch=host:now()+opts.delay
      if event.socket then
        owned[event.socket]=true
        if event.connected then return event.socket end
        active[#active+1]={socket=event.socket,
          deadline=math.min(deadline,host:now()+opts.attempt_timeout)}
      else
        last_error=event.connected or 'connection initiation failed'
        next_launch=host:now()
      end
    end
  end
end

-- Returns socket, error, recovery. On normal success error and recovery are
-- nil. A failed loser retirement is transferred into the caller's Scope and
-- reported in recovery rather than silently abandoning scarce custody.

function M.dial(socket_api,scope,resolver,name,port,opts)
  assert(Scope.is(scope),'Socket.dial requires a caller Scope')
  assert(type(resolver)=='table' and type(resolver.addresses_op)=='function',
    'Socket.dial requires a DNS Resolver')
  assert(type(name)=='string' and name~='','Socket.dial requires a DNS name')
  assert(type(port)=='number' and port%1==0 and port>=1 and port<=65535,
    'Socket.dial requires a TCP port from 1 to 65535')
  opts=options(opts)
  local rt=Runtime.current()
  assert(rt and rt.opts and rt.opts.host,'Socket.dial requires a running Fibers host')
  local host=rt.opts.host
  local private=perform(Scope.new_op())
  local owned={}
  local questions={}
  local success,winner,reason=pcall(race,socket_api,private,resolver,name,port,opts,host,owned,questions)
  if not success then reason=tostring(winner)
    winner=nil end
  for _,query in pairs(questions) do query:cancel() end

  local function transfer(socket)
    return perform(Op.together({
      private:offer_op(socket,scope),
      scope:accept_op(function(offer)
        return offer.from==private and offer.to==scope and offer.item==socket
      end),
    }))
  end
  if winner then
    transfer(winner)
    owned[winner]=nil
  end
  local recovery={}
  for socket in pairs(owned) do
    local closed,err=socket:close(private,'losing dial attempt')
    if not closed then
      transfer(socket)
      recovery[#recovery+1]={socket=socket,error=err}
    end
  end
  assert(perform(private:seal_op()))
  assert(perform(private:settle_op()))
  if #recovery>0 then
    return winner,'failed to retire losing dial attempts',recovery
  end
  return winner,reason
end

return M
