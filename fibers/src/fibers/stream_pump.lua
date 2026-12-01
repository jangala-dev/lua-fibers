-- Shared bounded-I/O coordinator. One Task owns a choice over all registered
-- directions; Stream custody belongs solely to each buffered wrapper.
local Scope=require('fibers.scope')
local Counter=require('fibers.counter')
local Channel=require('fibers.channel')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local perform=require('fibers.perform')
local M={}
local engines=setmetatable({}, {__mode='k'})

local function manager_for(runtime)
  local m=engines[runtime]
  if not m then
    m={runtime=runtime,commands=Channel.new(math.huge),start=Counter.range(1,0,1),
      users=Counter.new(0),stop_token=Counter.bounded(1),
      members={},order={},next=1,n=0}
    engines[runtime]=m
  end
  return m
end

local function result(kind,stream,value,err)
  return {kind=kind,stream=stream,value=value,err=err}
end

local function mark(cell,value)
  return perform(cell:write_op(value):or_else(Op.always(true)))
end

local function finish_input(stream,err)
  stream._rx_mode='done'
  perform(stream._rx:shutdown_write_op(err):or_else(Op.always(true)))
  mark(stream._rx_done,true)
end

local function finish_output(stream,err)
  if err then
    perform(Op.together({stream._status:write_op(err),
      stream._tx:shutdown_read_op(err)}):or_else(stream._status:write_op(err)))
  end
  stream._tx_mode='done'
  mark(stream._tx_done,true)
end

local function output_end(stream,why)
  if why~='eof' then return finish_output(stream,why or 'buffered output failed') end
  if stream._end_write=='shutdown' then
    local ok,err=perform(stream._raw:shutdown_op('write'))
    if not ok then return finish_output(stream,err or 'underlying shutdown failed') end
  elseif stream._end_write=='close' then
    local ok,err=stream._private:retire(stream._raw,'buffered output EOF')
    if not ok then return finish_output(stream,err or 'underlying close failed') end
    stream._raw_closed=true
  end
  finish_output(stream)
end

-- A selected I/O event performs at most one bounded raw syscall. Partial
-- writes retain their offset and are reoffered in the next global choice.

local function remove_member(m,s)
  assert(m.members[s],'unregistered buffered Stream')
  m.members[s]=nil
  for i,item in ipairs(m.order) do
    if item==s then
      table.remove(m.order,i)
      if i<m.next then m.next=m.next-1 end
      break
    end
  end
  if m.next>#m.order then m.next=1 end
  m.n=m.n-1
end

local function advance(event,m)
  local s=event.stream
  local k=event.kind
  if k=='rx_read' then
    if event.value==nil then
      if event.err~='again' then finish_input(s,event.err or 'read failed') end
    elseif event.value=='' then finish_input(s)
    else
      s._incoming=event.value
      s._rx_mode='deliver'
    end
  elseif k=='rx_deliver' then
    if event.value then
      s._incoming=nil
      s._rx_mode='read'
    else finish_input(s,event.err or 'buffered read side closed') end
  elseif k=='tx_take' then
    local row=event.value
    local bytes,err=row[1][1],row[1][2]
    if bytes then
      s._outgoing=bytes
      s._offset=1
      s._tx_mode='send'
    else
      perform(s._pending:take_op())
      output_end(s,err)
    end
  elseif k=='tx_send' then
    local n,err=event.value,event.err
    if n and n>0 then
      s._offset=s._offset+n
      if s._offset>#s._outgoing then
        s._outgoing=nil
        s._tx_mode='take'
        perform(s._pending:take_op())
      end
    elseif err~='again' then
      perform(s._pending:take_op())
      finish_output(s,err or 'write made no progress')
    end
  elseif k=='control' then
    local msg=event.value
    local s=msg.stream
    if msg.kind=='register' then
      assert(not m.members[s],'duplicate buffered registration')
      m.members[s]=true
      m.order[#m.order+1]=s
      m.n=m.n+1
      s._rx_mode=s._read_enabled and 'read' or 'done'
      s._tx_mode=s._write_enabled and 'take' or 'done'
      if not s._read_enabled then mark(s._rx_done,true) end
      if not s._write_enabled then mark(s._tx_done,true) end
      if m.failed then
        if s._rx_mode~='done' then finish_input(s,m.failed) end
        if s._tx_mode~='done' then finish_output(s,m.failed) end
      end
    elseif msg.kind=='stop_read' then
      if s._rx_mode~='done' then finish_input(s) end
    elseif msg.kind=='remove' then
      remove_member(m,s)
      mark(s._gone,true)
    elseif msg.kind=='abort' then
      if s._rx_mode~='done' then finish_input(s) end
      if s._tx_mode~='done' then finish_output(s) end
      remove_member(m,s)
      mark(s._gone,true)
    elseif msg.kind=='stop' then
      assert(m.n==0,'cannot stop a pump with registered Streams')
      return false
    else error('unknown shared pump command '..tostring(msg.kind)) end
  end
  if s and m.members[s] then
    -- Rotate the preferred group after a completed event. This is a scheduling
    -- policy for the coordinator, not an ordering rule for concurrent Ops.
    for i,member in ipairs(m.order) do
      if member==s then m.next=i%#m.order+1 break end
    end
    s._tx_first=not s._tx_first
  end
  return true
end

local function choices(m)
  local control=m.commands:get_op():map(function(msg)
    return result('control',nil,msg)
  end)
  local ops={}
  local n=#m.order

  local function input(s)
    if s._rx_mode=='read' then
      ops[#ops+1]=s._raw:read_op(s._chunk):wrap(function(data,err)
        return result('rx_read',s,data,err)
      end)
    elseif s._rx_mode=='deliver' then
      ops[#ops+1]=s._rx:write_op(s._incoming):map(function(count,err)
        return result('rx_deliver',s,count,err)
      end)
    end
  end

  local function output(s)
    if s._tx_mode=='take' then
      ops[#ops+1]=Op.together({s._tx:read_some_op(s._chunk),
        s._pending:give_op()}):map(function(row)
          return result('tx_take',s,row)
        end)
    elseif s._tx_mode=='send' then
      local count=math.min(65536,s._raw._max_write or s._chunk,s._chunk)
      local bytes=s._outgoing:sub(s._offset,s._offset+count-1)
      ops[#ops+1]=s._raw:write_op(bytes):wrap(function(wrote,err)
        return result('tx_send',s,wrote,err)
      end)
    end
  end
  for j=0,n-1 do
    local s=m.order[(m.next+j-1)%n+1]
    if s._tx_first then output(s) input(s) else input(s) output(s) end
  end
  if #ops==0 then return control end
  -- A wide flat choice has expensive negative search on many unavailable
  -- streams. Keep each choice bounded; strong fallback gives exact, current-
  -- world negative evidence before consulting the next rotating group.
  local groups={control}
  for i=1,#ops,4 do
    local part={}
    for j=i,math.min(i+3,#ops) do part[#part+1]=ops[j] end
    groups[#groups+1]=Op.choice(part)
  end
  return Op.prefer(groups)
end

local function engine_run(m)
  while true do
    -- A host adapter returning an ordinary error affects one Stream. An
    -- unexpected Lua exception invalidates the coordinator itself; publish
    -- that failure to every registered wrapper, but keep control/removal live
    -- so custody can still be retired by an explicit abort.
    local ok,event=pcall(function()
      if m.failed then
        return result('control',nil,perform(m.commands:get_op()))
      end
      return perform(choices(m))
    end)
    if ok then
      local continued,keep=pcall(advance,event,m)
      if not continued then ok,event=false,keep
      elseif not keep then return end
    end
    if not ok then
      m.failed=tostring(event)
      for stream in pairs(m.members) do
        if stream._rx_mode~='done' then finish_input(stream,m.failed) end
        if stream._tx_mode~='done' then finish_output(stream,m.failed) end
      end
    end
  end
end


local function stop_engine(m)
  perform(m.commands:put_op({kind='stop'}))
  local ok,err=perform(m.task:take_outcome_op(m.scope))
  perform(m.scope:seal_op())
  local errors=Scope._finish(m.scope,false,nil,false)
  -- Restore the same transactional start gate. Previously constructed wrap
  -- Ops can join a later generation without retaining a dead coordinator.
  m.scope=nil
  m.task=nil
  m.failed=nil
  perform(m.stop_token:give_op():and_then(m.start:give_op()))
  if not ok then return nil,err end
  if #errors>0 then return nil,table.concat(errors,'; ') end
  return true
end

function M.unregister(self,kind)
  if self._unregistered then return true end
  local m=self._manager
  perform(m.commands:put_op({kind=kind,stream=self}))
  perform(self._gone:wait_until_op(function(done) return done end))
  local last=perform(m.users:take_op():and_then(Op.guard(function()
    -- Exactly one final deregistration may claim coordinator shutdown, even
    -- if two independent removals participate in the same complete action.
    return Op.choice(
      m.users:zero_op():and_then(m.stop_token:take_op()):map(function() return true end),
      m.users:at_least_op(1):map(function() return false end),
      m.users:zero_op():and_then(m.stop_token:zero_op()):map(function() return false end))
  end)))
  self._unregistered=true
  if last then return stop_engine(m) end
  return true
end


local function start_op(m)
  return m.start:take_op():and_then(m.users:give_op()):and_then(Scope.new_op()):and_then(Op.guard(function(scope)
      return scope:spawn_op(function() engine_run(m) end):map(function(task)
        return {scope=scope,task=task}
      end)
    end))
end



function M.register_op(m,stream)
  -- A companion registration in `together` may be supported by the first
  -- registration's start-token take and user-count give, in the same world.
  -- Once the last user retires, users=0 prevents joining a stopping engine.
  local engage=Op.choice(start_op(m),m.start:zero_op():and_then(
    m.users:at_least_op(1)):and_then(m.users:give_op()):map(function() return false end))
  return engage:and_then(Op.guard(function(boot)
    return m.commands:put_op({kind='register',stream=stream}):map(function() return boot or false end)
  end)):wrap(function(boot)
    if boot then
      m.scope=boot.scope
      m.task=boot.task
    end
    return stream
  end)
end

function M.for_runtime()
  return manager_for(assert(Runtime.current(), 'buffered wrap requires a running Fibers runtime'))
end

function M.stop_read(stream)
  return perform(stream._manager.commands:put_op({kind='stop_read',stream=stream}))
end

return M
