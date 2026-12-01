local fibers=require('fibers')
local Scope=require('fibers.scope')
local Datagram=require('fibers.datagram')
local DNS=require('fibers.dns')
local Codec=require('fibers.dns.codec')
local FFI=require('fibers.host.ffi_linux')
local perform=fibers.perform
local N=tonumber(os.getenv('DNS_STRESS_N')) or 100
local h=FFI.new()
fibers.run(function()
  local s=perform(Scope.new_op())
  local server,endpoint=Datagram.open(s,{address='127.0.0.1',port=0})
  local service=perform(s:spawn_op(function()
    for _=1,N do
      local packet,peer=server:receive_from()
      local req=assert(Codec.decode_message(packet))
      assert(server:send_to(Codec.encode_response({id=req.id,questions=req.questions,
        answers={{name=req.questions[1].name,type='A',address='192.0.2.1'}}}),peer))
    end
  end))
  local r=assert(DNS.open(s,{nameservers={endpoint},timeout=5}))
  local queries={}
  for i=1,N do queries[i]=assert(r:query('test-'..i..'.example','A')) end
  for i=1,N do
    local result=assert(queries[i]:result())
    assert(result.addresses[1]=='192.0.2.1')
  end
  assert(perform(service:take_outcome_op()))
  assert(r:close(s))
  assert(server:close(s))
  perform(s:seal_op())
  perform(s:settle_op())
end,{host=h})
assert(h:close())
print('PASS dns stress',N,'queries, one resolver engine')
