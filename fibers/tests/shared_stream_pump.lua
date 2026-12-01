-- Shared coordinator: many independent buffered Streams, one accountable Task.
local fibers=require('fibers')
local Stream=require('fibers.stream')
local Op=require('fibers.op')
local perform=fibers.perform
local checks=0

local function eq(a,b)
  checks=checks+1
  assert(a==b,tostring(a)..' ~= '..tostring(b))
end

local function ok(value)
  checks=checks+1
  assert(value)
end

fibers.run(function(scope)
  local active={}
  local pump
  for i=1,12 do
    local raw,peer=Stream.memory_pair(scope,{capacity=64,max_capacity=64})
    local buffer=Stream.buffered(scope,raw,{chunk=8,capacity=8,max_capacity=64,
      end_write='none'})
    pump=pump or buffer._manager.task
    eq(buffer._manager.task,pump)
    active[i]={buffer=buffer,peer=peer}
  end
  local runtime=fibers.current_runtime()
  eq(#runtime.fibers,2) -- root and one shared Task, not two per wrapper
  for i,item in ipairs(active) do
    local text='message-'..i..'\n'
    eq(item.buffer:write_all(text),true)
    eq(item.buffer:flush(),true)
    eq(perform(item.peer:read_exactly_op(#text)),text)
    eq(item.peer:write_all('reply-'..i..'\n'),true)
    eq(item.buffer:read_line(),'reply-'..i)
  end
  for i,item in ipairs(active) do
    ok(item.buffer:close(scope))
    ok(item.peer:close(scope))
    if i<#active then eq(item.buffer._manager.task,pump) end
  end
  local raw,peer=Stream.memory_pair(scope,{capacity=32,max_capacity=32})
  local later=Stream.buffered(scope,raw,{chunk=8,capacity=8,max_capacity=64,end_write='none'})
  ok(later._manager.task~=pump)
  eq(later:write_all('again'),true)
  eq(later:flush(),true)
  eq(perform(peer:read_exactly_op(5)),'again')
  ok(later:close(scope))
  ok(peer:close(scope))
end)

-- An Op constructed before the old pump stops can start the next generation.
fibers.run(function(scope)
  local raw1,peer1=Stream.memory_pair(scope,{capacity=8,max_capacity=8})
  local old=Stream.buffered(scope,raw1,{chunk=2,capacity=2,max_capacity=8,end_write='none'})
  local raw2,peer2=Stream.memory_pair(scope,{capacity=8,max_capacity=8})
  local pending=Stream.buffered_op(scope,raw2,{chunk=2,capacity=2,max_capacity=8,end_write='none'})
  ok(old:close(scope))
  local fresh=perform(pending)
  eq(fresh:write_all('ok'),true)
  eq(fresh:flush(),true)
  eq(perform(peer2:read_exactly_op(2)),'ok')
  ok(fresh:close(scope))
  ok(peer1:close(scope))
  ok(peer2:close(scope))
end)

-- A failed transfer on one Stream must not kill progress of unrelated Streams.
fibers.run(function(scope)
  local badraw,badpeer=Stream.memory_pair(scope,{capacity=4,max_capacity=4})
  badraw.write_op=function()
    return Op.always(nil,'test output failure')
  end
  local bad=Stream.buffered(scope,badraw,{chunk=2,capacity=2,max_capacity=8,end_write='none'})
  eq(perform(bad:write_op('xx')),2)
  eq(bad:flush(),nil)
  local goodraw,peer=Stream.memory_pair(scope,{capacity=4,max_capacity=4})
  local good=Stream.buffered(scope,goodraw,{chunk=2,capacity=2,max_capacity=8,end_write='none'})
  eq(good:write_all('good'),true)
  eq(good:flush(),true)
  eq(perform(peer:read_exactly_op(4)),'good')
  ok(good:close(scope))
  ok(bad:abort(scope))
  ok(badpeer:close(scope))
  ok(peer:close(scope))
end)

-- Distinct Task-owned Scopes still register with the same runtime coordinator.
fibers.run(function(scope)
  local a,ap=Stream.memory_pair(scope,{capacity=16,max_capacity=16})
  local root=Stream.buffered(scope,a,{chunk=4,capacity=4,max_capacity=16,end_write='none'})
  local pump=root._manager.task
  local worker=perform(scope:spawn_op(function(work)
    local raw,peer=Stream.memory_pair(work,{capacity=16,max_capacity=16})
    local local_buffer=Stream.buffered(work,raw,{chunk=4,capacity=4,max_capacity=16,end_write='none'})
    eq(local_buffer._manager.task,pump)
    eq(local_buffer:write_all('data'),true)
    eq(local_buffer:flush(),true)
    eq(perform(peer:read_exactly_op(4)),'data')
    ok(local_buffer:close(work))
    ok(peer:close(work))
  end))
  eq(perform(worker:take_outcome_op()),true)
  eq(root:write_all('root'),true)
  eq(root:flush(),true)
  eq(perform(ap:read_exactly_op(4)),'root')
  ok(root:close(scope))
  ok(ap:close(scope))
end)

print('shared stream pump:',checks,'assertions')

-- Readiness beyond the first choice group must not be masked by other idle
-- sockets. This uses the real Linux host, not a simulated ByteFlow peer.
local FFI=require('fibers.host.ffi_linux')
local Socket=require('fibers.socket')
local host=FFI.new()
local success,why=pcall(function()
  fibers.run(function(scope)
    local listener,port=perform(Socket.listen_op(scope,0,32))
    local clients={}
    for i=1,10 do
      local raw=assert(Socket.connect(scope,port))
      local peer=assert(listener:accept(scope))
      local buffered=Stream.buffered(scope,raw,{chunk=3,capacity=4,max_capacity=64})
      clients[i]={buffered=buffered,peer=peer}
    end
    local shared=clients[1].buffered._manager.task
    for i=2,#clients do eq(clients[i].buffered._manager.task,shared) end
    for i,item in ipairs(clients) do
      eq(item.peer:write_all('line-'..i..'\n'),true)
    end
    for i,item in ipairs(clients) do
      eq(item.buffered:read_line(),'line-'..i)
      ok(item.buffered:close(scope))
      ok(item.peer:close(scope))
    end
    ok(listener:close(scope))
  end,{host=host})
end)
local host_ok,host_err=pcall(function()assert(host:close())end)
if not success then error(why,0) end
if not host_ok then error(host_err,0) end
print('shared stream pump with sockets:',checks,'assertions')

-- Two independent custody accounts may register together: the start token and
-- the user-count contribution support the joint initial registration.
local Scope=require('fibers.scope')
fibers.run(function()
  local a=perform(Scope.new_op())
  local b=perform(Scope.new_op())
  local raw1,peer1=perform(Stream.memory_pair_op(a,{capacity=8,max_capacity=8}))
  local raw2,peer2=perform(Stream.memory_pair_op(b,{capacity=8,max_capacity=8}))
  local pair=perform(Op.together({
    Stream.buffered_op(a,raw1,{chunk=2,capacity=2,max_capacity=8,end_write='none'}),
    Stream.buffered_op(b,raw2,{chunk=2,capacity=2,max_capacity=8,end_write='none'}),
  }))
  local first,second=pair[1][1],pair[2][1]
  eq(first._manager.task,second._manager.task)
  eq(first:write_all('A'),true)
  eq(second:write_all('B'),true)
  eq(first:flush(),true)
  eq(second:flush(),true)
  eq(perform(peer1:read_exactly_op(1)),'A')
  eq(perform(peer2:read_exactly_op(1)),'B')
  ok(first:close(a))
  ok(second:close(b))
  ok(peer1:close(a))
  ok(peer2:close(b))
  perform(a:seal_op())
  perform(b:seal_op())
  ok(perform(a:settle_op()))
  ok(perform(b:settle_op()))
end)

-- A simultaneous zero-user transition has exactly one shutdown claimant.
local Counter=require('fibers.counter')
fibers.run(function()
  local users,claim=Counter.new(2),Counter.bounded(1)
  local function retire_one()
    return users:take_op():and_then(Op.guard(function()
      return Op.choice(
        users:zero_op():and_then(claim:take_op()):map(function() return true end),
        users:at_least_op(1):map(function() return false end),
        users:zero_op():and_then(claim:zero_op()):map(function() return false end))
    end))
  end
  local outcomes=perform(Op.together({retire_one(),retire_one()}))
  eq(outcomes[1][1]~=outcomes[2][1],true)
  ok(perform(users:zero_op()))
  ok(perform(claim:zero_op()))
end)

-- Real concurrent finalisation must not attempt two coordinator retirements.
fibers.run(function(scope)
  local all={}
  for i=1,2 do
    local raw,peer=Stream.memory_pair(scope,{capacity=8,max_capacity=8})
    all[i]={Stream.buffered(scope,raw,{chunk=2,capacity=2,max_capacity=8,end_write='none'}),peer}
  end
  local t1=perform(scope:spawn_op(function() return all[1][1]:close(scope) end))
  local t2=perform(scope:spawn_op(function() return all[2][1]:close(scope) end))
  eq(perform(t1:take_outcome_op()),true)
  eq(perform(t2:take_outcome_op()),true)
  ok(all[1][2]:close(scope))
  ok(all[2][2]:close(scope))
end)

-- A surprising Lua exception in one raw host callback must be reported
-- to registered wrappers; it must not leave the coordinator dead and prevent
-- their remaining custody from being explicitly aborted and retired.
fibers.run(function(scope)
  local raw,peer=Stream.memory_pair(scope,{capacity=2,max_capacity=2})
  local calls=0
  raw.write_op=function()
    return Op.always(true):wrap(function()
      calls=calls+1
      error('injected shared pump exception')
    end)
  end
  local broken=Stream.buffered(scope,raw,{chunk=2,capacity=2,max_capacity=8,end_write='none'})
  local raw2,peer2=Stream.memory_pair(scope,{capacity=2,max_capacity=2})
  local companion=Stream.buffered(scope,raw2,{chunk=2,capacity=2,max_capacity=8,end_write='none'})
  eq(broken._manager.task,companion._manager.task)
  eq(perform(broken:write_op('xx')),2)
  local flushed,err=broken:flush()
  eq(flushed,nil)
  ok(type(err)=='string' and err:find('injected shared pump exception',1,true))
  eq(calls,1)
  local other_ok,other_err=companion:flush()
  eq(other_ok,nil)
  ok(type(other_err)=='string' and other_err:find('injected shared pump exception',1,true))
  ok(broken:abort(scope))
  ok(companion:abort(scope))
  ok(peer:close(scope))
  ok(peer2:close(scope))
end)

print('shared pump complete:',checks,'assertions')
