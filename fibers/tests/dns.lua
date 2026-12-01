local Fibers=require('fibers')
local Scope=require('fibers.scope')
local Op=require('fibers.op')
local Datagram=require('fibers.datagram')
local Resolver=require('fibers.dns')
local Codec=require('fibers.dns.codec')
local FFI=require('fibers.host.ffi_linux')
local perform=Fibers.perform
local n=0
local function eq(actual,expected)
  n=n+1
  assert(actual==expected,tostring(actual)..' ~= '..tostring(expected))
end
local function ok(x) n=n+1; assert(x) end
local function with_host(fn)
  local h=FFI.new()
  local passed,err=pcall(function() Fibers.run(fn,{host=h}) end)
  local closed,close_error=pcall(function() assert(h:close()) end)
  if not passed then error(err,0) end
  if not closed then error(close_error,0) end
end
local function settle(scope)
  perform(scope:seal_op())
  assert(perform(scope:settle_op()))
end

with_host(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  assert(server)
  local task=perform(scope:spawn_op(function()
    for i=1,2 do
      local bytes,peer=server:receive_from()
      local query=assert(Codec.decode_message(bytes))
      local q=query.questions[1]
      local answer=Codec.encode_response({id=query.id,questions={q},answers={
        {name=q.name,type=q.type,address=q.type==1 and '192.0.2.10' or '2001:db8::10',ttl=50}
      }})
      assert(server:send_to(answer,peer))
    end
    return true
  end))
  local resolver,err=Resolver.open(scope,{nameservers={endpoint},timeout=.5,attempts=2})
  assert(resolver,err)
  local a,aaaa=perform(resolver:addresses_op('example.test'))
  ok(a~=nil and aaaa~=nil)
  local a_result=assert(a:result())
  local v6_result=assert(aaaa:result())
  eq(a_result.addresses[1],'192.0.2.10')
  eq(v6_result.addresses[1],'2001:db8::10')
  local done=perform(task:take_outcome_op())
  ok(done)
  ok(resolver:close(scope))
  ok(server:close(scope))
  settle(scope)
end)
print('PASS dns',n,'assertions')
