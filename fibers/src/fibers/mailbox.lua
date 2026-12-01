local W=require('worlds')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')
local Channel=require('fibers.channel')

local Mailbox={}
local Tx={}
Tx.__index=Tx
local Rx={}
Rx.__index=Rx
local Meta={}

local function tx(mailbox) return setmetatable({_mailbox=mailbox},Tx) end

local function rx(mailbox) return setmetatable({_mailbox=mailbox},Rx) end

local function pack(...) return {n=select('#',...),...} end

local function copy_active(active) local r={}
for p,v in pairs(active or {}) do if v then r[p]=true end end
return r end

local function active_count(active) local n=0
for _,v in pairs(active) do if v then n=n+1 end end
return n end

local function state_in(g,u,mailbox)
  local role,object=u:role('MAILBOX_STATE'),u:object(mailbox,'fibers.mailbox')
  local found,points
  for _,s in ipairs(g:egress()) do
    local ps=W.points(s)
    if #ps==3 and ps[1]==role and ps[2]==object then
      assert(found==nil,'mailbox has more than one metadata occurrence')
      found,points=s,ps
    end
  end
  return found,points
end

local function initial_value(u,mailbox)
  return {active={[u:object(mailbox._initial_tx,'fibers.mailbox.tx')]=true},reason=nil,dropped=0}
end

local function initial_state(ctx,mailbox)
  if ctx.state_index then
    local by=ctx.state_index[Meta]
    local live=by and by[mailbox]
    if not live then return {live=nil,value=initial_value(ctx.u,mailbox)} end
    local ps=W.points(live)
    local state=ctx.u:decode(ps[3])
    assert(type(state)=='table' and type(state.active)=='table' and type(state.dropped)=='number',
      'invalid indexed mailbox metadata')
    return {live=live,value=state}
  end
  local live,ps=state_in(ctx.world,ctx.u,mailbox)
  if not live then return {live=nil,value=initial_value(ctx.u,mailbox)} end
  local state=ctx.u:decode(ps[3])
  assert(type(state)=='table' and type(state.active)=='table' and type(state.dropped)=='number',
    'invalid live mailbox metadata')
  return {live=live,value=state}
end

local function describe(op)
  return {protocol=Meta,resource=op.mailbox,kind=op.meta_kind,want=op.want,
    endpoint=op.endpoint,new_endpoint=op.new_endpoint,reason=op.reason}
end

local function meta_op(mailbox,kind,t)
  t=t or {}
  t.mailbox=mailbox
  t.meta_kind=kind
  t.action=describe
  return Op._protocol(nil,t)
end

local function result_map(actions)
  local r={}
  for _,a in ipairs(actions) do r[a]=false end
  return r
end

function Meta.initial_state(ctx,mailbox) return initial_state(ctx,mailbox) end

function Meta.may_support(a,b) return (a.kind=='close' and b.kind=='closed') or (b.kind=='close' and
  a.kind=='closed') end

function Meta.state_source(state) return state.live end

function Meta.rebase_state(state,live) return {live=live,value=state.value} end

function Meta.state_points(u,mailbox,state,point_for)
  return {u:role('MAILBOX_STATE'),u:object(mailbox,'fibers.mailbox'),point_for(state,state.value)}
end

function Meta.complete_section(ctx,parent,actions,emit)
  local base=parent.value
  local active=copy_active(base.active)
  local closes={}
  local proposed_reason=nil
  local bumps=0
  local results=result_map(actions)
  local supports={}

  -- Reads and endpoint tests observe the common parent section.
  for _,a in ipairs(actions) do
    local endpoint=a.endpoint and ctx.u:object(a.endpoint,'fibers.mailbox.tx') or nil
    if a.kind=='expect_active' then
      local yes=base.active[endpoint] and true or false
      if yes~=a.want then return end
      results[a]=pack(true)
    elseif a.kind=='read_reason' then
      results[a]=pack(base.reason and ctx.u:decode(base.reason) or nil)
    elseif a.kind=='read_drop' then
      results[a]=pack(base.dropped)
    end
  end

  -- Clones observe parent activity. Concurrent close never retroactively disables
  -- a clone; a successful clone adds one new exact endpoint to the successor.
  for _,a in ipairs(actions) do
    if a.kind=='clone' or a.kind=='clone_any' then
      local endpoint=ctx.u:object(a.endpoint,'fibers.mailbox.tx')
      local new_endpoint=ctx.u:object(a.new_endpoint,'fibers.mailbox.tx')
      local yes=base.active[endpoint] and true or false
      if yes then
        if active[new_endpoint] then return end
        active[new_endpoint]=true
      end
      results[a]=pack(yes)
    end
  end

  -- Closing is replacement over the parent sender set. Two closes of one active
  -- endpoint conflict; concurrent distinct first reasons must agree by value.
  for _,a in ipairs(actions) do
    if a.kind=='close' then
      local endpoint=ctx.u:object(a.endpoint,'fibers.mailbox.tx')
      if not base.active[endpoint] or closes[endpoint] then return end
      closes[endpoint]=a
      active[endpoint]=nil
      if base.reason==nil and a.reason~=nil then
        if proposed_reason==nil then proposed_reason=a.reason
        elseif proposed_reason~=a.reason then return end
      end
      results[a]=pack(true)
    elseif a.kind=='bump_drop' then
      bumps=bumps+1
    end
  end

  -- Terminal observation may use sibling closes only where the enclosing Action
  -- explicitly grants positive support (together/coalition, not each).
  for _,a in ipairs(actions) do
    if a.kind=='closed' then
      if active_count(active)~=0 then return end
      if active_count(base.active)~=0 then
        for endpoint in pairs(base.active) do
          local close=closes[endpoint]
          if not close or not ctx.can_support(close,a) then return end
          supports[#supports+1]={from=close,to=a}
        end
      end
      results[a]=pack(true)
    end
  end

  local dropped=base.dropped+bumps
  for _,a in ipairs(actions) do if a.kind=='bump_drop' then results[a]=pack(dropped) end end
  local reason=base.reason
  if reason==nil and proposed_reason~=nil then reason=ctx.u:value(proposed_reason) end
  return emit({live=parent.live,value={active=active,reason=reason,dropped=dropped}},results,supports)
end

local function expect_active_op(sender,want) return meta_op(sender._mailbox,'expect_active',{
  endpoint=sender,want=want}) end

local function close_active_op(sender,reason) return meta_op(sender._mailbox,'close',{endpoint=sender,
  reason=reason}) end

local function closed_op(mailbox) return meta_op(mailbox,'closed') end

local function reason_op(mailbox) return meta_op(mailbox,'read_reason') end

local function bump_drop_op(mailbox) return meta_op(mailbox,'bump_drop') end

local function dropped_op(mailbox) return meta_op(mailbox,'read_drop') end

local function block(mailbox,value) return mailbox._messages:put_op(value) end

local function reject_newest(mailbox,value)
  return mailbox._messages:put_op(value):or_else(bump_drop_op(mailbox):map(function() return false,'full' end))
end

local function drop_oldest(mailbox,value)
  if mailbox._capacity==0 then return reject_newest(mailbox,value) end
  local put=mailbox._messages:put_op(value)
  local replace=Op.together({mailbox._messages:get_op(),put,bump_drop_op(mailbox)}):map(function() return true end)
  return put:or_else(replace)
end
local ACCEPT={block=block,reject_newest=reject_newest,drop_oldest=drop_oldest}

local function new_mailbox(capacity,full)
  local messages=Channel.new(capacity)
  local mailbox={_messages=messages,_capacity=messages._capacity,_full=full}
  mailbox._accept=assert(ACCEPT[full])
  local initial=tx(mailbox)
  mailbox._initial_tx=initial
  return initial,rx(mailbox)
end

function Mailbox.new(capacity,options)
  options=options or {}
  if type(options)~='table' then error('mailbox options must be a table',2) end
  local full=options.full or 'block'
  if not ACCEPT[full] then error('mailbox full policy must be block, reject_newest, or drop_oldest',2) end
  return new_mailbox(capacity,full)
end

function Mailbox.reject_newest(capacity) return new_mailbox(capacity,'reject_newest') end

function Mailbox.drop_oldest(capacity) return new_mailbox(capacity,'drop_oldest') end

function Tx:send_op(value)
  if value==nil then error('mailbox send_op does not accept nil payloads',2) end
  local mailbox=self._mailbox
  local send=expect_active_op(self,true):and_then(mailbox._accept(mailbox,value))
  local inactive=expect_active_op(self,false):and_then(reason_op(mailbox):map(function(reason) return nil,reason end))
  return send:or_else(inactive)
end

function Tx:clone_op()
  local mailbox=self._mailbox
  return Op.guard(function()
    local clone=tx(mailbox)
    return meta_op(mailbox,'clone_any',{endpoint=self,new_endpoint=clone}):map(function() return clone end)
  end)
end

function Tx:close_op(reason)
  return close_active_op(self,reason):map(function() return true end)
    :or_else(expect_active_op(self,false):map(function() return false end))
end

function Rx:recv_op()
  local mailbox=self._mailbox
  local terminal=closed_op(mailbox):and_then(reason_op(mailbox):map(function(reason) return nil,reason end))
  return mailbox._messages:get_op():or_else(terminal)
end

local function why_op(self) return reason_op(self._mailbox) end

local function dropped(self) return dropped_op(self._mailbox) end
Tx.why_op,Rx.why_op=why_op,why_op
Tx.dropped_op,Rx.dropped_op=dropped,dropped

local function endpoint_label(self,name)
  local mailbox=self._mailbox
  if name==nil then return mailbox.name end
  if type(name)~='string' or name=='' then error('mailbox label expects a non-empty string',2) end
  mailbox.name=name
  mailbox._messages:label(name..'.messages')
  return self
end
Tx.label,Rx.label=endpoint_label,endpoint_label

Direct.install(Tx,{'send','clone','close','why','dropped'})
Direct.install(Rx,{'recv','why','dropped'})
Mailbox.Tx=Tx
Mailbox.Rx=Rx
return Mailbox
