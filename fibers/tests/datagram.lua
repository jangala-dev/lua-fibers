local Fibers=require('fibers')
local Scope=require('fibers.scope')
local Datagram=require('fibers.datagram')
local Socket=require('fibers.socket')
local Op=require('fibers.op')
local FFI=require('fibers.host.ffi_linux')
local Address=require('fibers.net.address')
local perform=Fibers.perform
local n=0
local function ok(x,msg) n=n+1; assert(x,msg) end
local function eq(x,y) n=n+1; assert(x==y,tostring(x)..' ~= '..tostring(y)) end
local function with_host(fn)
  local h=FFI.new()
  local pass,err=pcall(function() Fibers.run(fn,{host=h}) end)
  local closed,e=pcall(function() assert(h:close()) end)
  if not pass then error(err,0) end
  if not closed then error(e,0) end
end
local function settle(s)
  assert(perform(s:seal_op()))
  assert(perform(s:settle_op()))
end

with_host(function()
  local scope=perform(Scope.new_op())
  local a,p=Datagram.open(scope,{address='127.0.0.1',port=0})
  local b,peer=Datagram.open(scope,{address='127.0.0.1',port=0})
  ok(a and b)
  eq(Address.equal(p,p),true)
  eq(Address.equal(p,peer),false)
  eq(perform(scope:owns_op(a)),true)
  local sent=perform(a:send_to_op('payload',peer))
  eq(sent,7)
  local data,source=perform(b:receive_from_op(32))
  eq(data,'payload')
  eq(Address.equal(source,p),true)
  eq(b:receive_from_op(1)~=nil,true)
  ok(a:send_to('abcdef',peer))
  local truncated,err=b:receive_from(2)
  eq(truncated,nil)
  eq(err,'truncated')
  ok(a:close(scope))
  ok(b:close(scope))
  settle(scope)
end)

-- A losing admission creates no socket, and a failed bind leaves no phantom custody.
with_host(function()
  local scope=perform(Scope.new_op())
  local calls=0
  local raw=Fibers.current_runtime().opts.host.udp_open
  local h=Fibers.current_runtime().opts.host
  h.udp_open=function(self,...)
    calls=calls+1
    return raw(self,...)
  end
  local winner=perform(Op.always('winner'):or_else(Datagram.open_op(scope)))
  eq(winner,'winner')
  eq(calls,0)
  local a,p=Datagram.open(scope,{address='127.0.0.1',port=0})
  ok(a)
  local b,err=Datagram.open(scope,p)
  eq(b,nil)
  ok(type(err)=='string' and err:find('bind',1,true))
  ok(a:close(scope))
  settle(scope)
end)

-- Pure endpoint identity is independent of textual IPv6 compression.
local first=Address.normalise('[2001:0db8:0:0:0:0:0:1]:53')
local second=Address.normalise('[2001:db8::1]:53')
eq(Address.equal(first,second),true)
ok(not pcall(Address.normalise,'example.com'))
ok(not pcall(Address.normalise,'999.0.0.1'))

-- TCP numeric endpoints retain the common Stream abstraction.
with_host(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{address='127.0.0.1',port=0}))
  ok(listener)
  local server=perform(scope:spawn_op(function(work)
    local peer=assert(listener:accept(work))
    local data=peer:read(32)
    eq(data,'bytes')
    assert(peer:close(work))
  end))
  local client=assert(Socket.connect(scope,{address='127.0.0.1',port=port}))
  ok(client:write_all('bytes'))
  ok(perform(server:take_outcome_op()))
  ok(client:close(scope))
  ok(listener:close(scope))
  settle(scope)
end)
print('PASS datagram',n,'assertions')
