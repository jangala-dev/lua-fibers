local Fibers=require('fibers')
local Scope=require('fibers.scope')
local Op=require('fibers.op')
local Timer=require('fibers.timer')
local Datagram=require('fibers.datagram')
local Socket=require('fibers.socket')
local DNS=require('fibers.dns')
local Codec=require('fibers.dns.codec')
local FFI=require('fibers.host.ffi_linux')
local perform=Fibers.perform
local n=0
local function ok(x,why) n=n+1; assert(x,why) end
local function eq(x,y) n=n+1; assert(x==y,tostring(x)..' ~= '..tostring(y)) end
local function run(fn)
  local h=FFI.new()
  local passed,err=pcall(function() Fibers.run(fn,{host=h}) end)
  local closed,close_error=pcall(function() assert(h:close()) end)
  if not passed then error(err,0) end
  if not closed then error(close_error,0) end
end
local function done(scope)
  assert(perform(scope:seal_op()))
  assert(perform(scope:settle_op()))
end

-- The packet's source, ID and question all have to agree. The engine ignores
-- both a forged peer and a reply with a valid ID but the wrong question.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local wrong=assert(Datagram.open(scope,{address='127.0.0.1',port=0}))
  local answered=perform(scope:spawn_op(function()
    local bytes,peer=server:receive_from()
    local req=assert(Codec.decode_message(bytes))
    local question=req.questions[1]
    local fake=Codec.encode_response({id=req.id,questions={question},answers={
      {name=question.name,type='A',address='203.0.113.100'} }})
    assert(wrong:send_to(fake,peer))
    local wrong_id=Codec.encode_response({id=(req.id+1)%65536,questions={question},answers={
      {name=question.name,type='A',address='203.0.113.101'}}})
    assert(server:send_to(wrong_id,peer))
    local malformed=Codec.encode_response({id=req.id,questions={{name='wrong.test',type='A'}},answers={
      {name='wrong.test',type='A',address='203.0.113.99'} }})
    assert(server:send_to(malformed,peer))
    local good=Codec.encode_response({id=req.id,questions={question},answers={
      {name=question.name,type='A',address='192.0.2.42'} }})
    assert(server:send_to(good,peer))
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},timeout=.5}))
  local query=assert(resolver:query('correct.test','A'))
  local result=assert(query:result())
  eq(result.addresses[1],'192.0.2.42')
  ok(perform(answered:take_outcome_op()))
  ok(resolver:close(scope))
  ok(wrong:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- TTL caching and response-copy isolation. Only the first lookup hits UDP.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local seen=0
  local service=perform(scope:spawn_op(function()
    local packet,peer=server:receive_from()
    seen=seen+1
    local request=assert(Codec.decode_message(packet))
    assert(server:send_to(Codec.encode_response({id=request.id,questions=request.questions,
      answers={{name='cache.test',type='A',address='198.51.100.20',ttl=20}}}),peer))
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint}}))
  local first=assert(resolver:query('cache.test','A'))
  local r1=assert(first:result())
  r1.addresses[1]='198.51.100.99'
  local second=assert(resolver:query('cache.test','A'))
  local r2=assert(second:result())
  eq(r2.addresses[1],'198.51.100.20')
  eq(seen,1)
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- A search-expanded relative name and an absolute name are different cache
-- questions even if the caller's normalised spelling is the same.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local requested={}
  local service=perform(scope:spawn_op(function()
    for i=1,2 do
      local packet,peer=server:receive_from()
      local req=assert(Codec.decode_message(packet))
      local q=req.questions[1]
      requested[#requested+1]=q.name
      local address=(q.name=='host.example.test') and '192.0.2.80' or '192.0.2.90'
      assert(server:send_to(Codec.encode_response({id=req.id,questions={q},
        answers={{name=q.name,type='A',address=address,ttl=60}}}),peer))
    end
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},search={'example.test'},
    ndots=1,timeout=.1,attempts=1,read_hosts=false}))
  local relative=assert(resolver:query('host','A'))
  eq(assert(relative:result()).addresses[1],'192.0.2.80')
  local absolute=assert(resolver:query('host.','A'))
  eq(assert(absolute:result()).addresses[1],'192.0.2.90')
  eq(requested[1],'host.example.test')
  eq(requested[2],'host')
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- Cancel is transactional and no later response can publish over it.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},timeout=.01,attempts=1}))
  local q=assert(resolver:query('cancel.test','A'))
  eq(q:cancel(),true)
  eq(q:cancel(),false)
  local result,err=q:result()
  eq(result,nil)
  eq(err,'cancelled')
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- A silent server retries within the prescribed bound then fails, not hangs.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},timeout=.015,attempts=2}))
  local q=assert(resolver:query('missing.test','A'))
  local result,err=q:result()
  eq(result,nil)
  eq(err,'dns timeout')
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- CNAME traversal across packets must preserve the alias target and reject loops.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local task=perform(scope:spawn_op(function()
    for i=1,2 do
      local data,peer=server:receive_from()
      local req=assert(Codec.decode_message(data))
      local q=req.questions[1]
      local answers
      if i==1 then
        eq(q.name,'alias.test')
        answers={{name=q.name,type='CNAME',target='target.test',ttl=30}}
      else
        eq(q.name,'target.test')
        answers={{name=q.name,type='A',address='192.0.2.7',ttl=10}}
      end
      assert(server:send_to(Codec.encode_response({id=req.id,questions={q},answers=answers}),peer))
    end
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},timeout=.5}))
  local q=assert(resolver:query('alias.test','A'))
  local result=assert(q:result())
  eq(result.addresses[1],'192.0.2.7')
  eq(result.canonical,'target.test')
  ok(perform(task:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- Truncated UDP answers fall back to TCP, with length-framed Stream I/O.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,0,8))
  assert(listener)
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=port})
  assert(server)
  local function read_exact(stream,wanted)
    local out={}
    local n=0
    while n<wanted do
      local x=assert(stream:read(wanted-n))
      assert(#x>0,'unexpected EOF in DNS TCP test')
      n=n+#x
      out[#out+1]=x
    end
    return table.concat(out)
  end
  local service=perform(scope:spawn_op(function(work)
    local packet,peer=server:receive_from()
    local req=assert(Codec.decode_message(packet))
    assert(server:send_to(Codec.encode_response({id=req.id,questions=req.questions,
      truncated=true}),peer))
    local connection=assert(listener:accept(work))
    local size=Codec.read_u16(read_exact(connection,2))
    local second=assert(Codec.decode_message(read_exact(connection,size)))
    eq(second.id,req.id)
    local answer=Codec.encode_response({id=req.id,questions=req.questions,
      answers={{name='tcp.test',type='A',address='203.0.113.11'}}})
    assert(connection:write_all(Codec.frame_tcp(answer)))
    assert(connection:close(work))
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},timeout=.3,tcp_timeout=.3}))
  local query=assert(resolver:query('tcp.test','A'))
  local result=assert(query:result())
  eq(result.addresses[1],'203.0.113.11')
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  ok(listener:close(scope))
  done(scope)
end)

-- The legacy test set checks an empty AAAA success separately from NXDOMAIN.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local service=perform(scope:spawn_op(function()
    for i=1,2 do
      local data,peer=server:receive_from()
      local req=assert(Codec.decode_message(data))
      local answer=Codec.encode_response({id=req.id,questions=req.questions,
        rcode=i==1 and 0 or 3,
        authority={{name='negative.test',type='SOA',ttl=60,
          soa={mname='ns.test',rname='admin.test',minimum=10}}}})
      assert(server:send_to(answer,peer))
    end
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint}}))
  local noaaaa=assert(resolver:query('negative.test','AAAA'))
  local empty=assert(noaaaa:result())
  eq(#empty.addresses,0)
  local nxdomain=assert(resolver:query('nxdomain.test','A'))
  local result,e=nxdomain:result()
  eq(result,nil)
  eq(e,'nxdomain')
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- Search suffixes are used when there are fewer than ndots dots.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local seen
  local service=perform(scope:spawn_op(function()
    local packet,peer=server:receive_from()
    local req=assert(Codec.decode_message(packet))
    seen=req.questions[1].name
    assert(server:send_to(Codec.encode_response({id=req.id,questions=req.questions,
      answers={{name=seen,type='A',address='192.0.2.80'}}}),peer))
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},search={'example.test'},ndots=1}))
  local q=assert(resolver:query('host','A'))
  local result=assert(q:result())
  eq(seen,'host.example.test')
  eq(result.addresses[1],'192.0.2.80')
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- Retirement of a live Resolver must settle the engine even when callers have
-- not performed a separate stop. Outstanding queries are completed as closed.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},timeout=.2}))
  local q=assert(resolver:query('still-pending.test','A'))
  ok(scope:retire(resolver,'release resolver'))
  local value,e=q:result()
  eq(value,nil)
  eq(e,'resolver closed')
  ok(server:close(scope))
  done(scope)
end)

-- A recoverable host-close failure preserves Resolver Scope custody.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local resolver=assert(DNS.open(scope,{nameservers={endpoint}}))
  local h=Fibers.current_runtime().opts.host
  local raw=h.close_fd
  local fail_once=true
  h.close_fd=function(self,...)
    if fail_once then
      fail_once=false
      return nil,'injected close failure'
    end
    return raw(self,...)
  end
  local result,e=resolver:close(scope)
  eq(result,nil)
  ok(e:find('injected close failure',1,true))
  eq(perform(scope:owns_op(resolver)),true)
  h.close_fd=raw
  ok(resolver:close(scope))
  eq(perform(scope:owns_op(resolver)),false)
  ok(server:close(scope))
  done(scope)
end)

-- A CNAME cycle must terminate with an error, not issue queries forever.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local service=perform(scope:spawn_op(function()
    for i=1,2 do
      local packet,peer=server:receive_from()
      local req=assert(Codec.decode_message(packet))
      local q=req.questions[1]
      local target=i==1 and 'cycle2.test' or 'cycle1.test'
      assert(server:send_to(Codec.encode_response({id=req.id,questions={q},
        answers={{name=q.name,type='CNAME',target=target,ttl=60}}}),peer))
    end
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint}}))
  local q=assert(resolver:query('cycle1.test','A'))
  local value,e=q:result()
  eq(value,nil)
  eq(e,'CNAME loop')
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- The local hosts map is looked up by family before any DNS traffic is sent.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local sent=0
  local h=Fibers.current_runtime().opts.host
  local raw=h.udp_send_to
  h.udp_send_to=function(self,...)
    sent=sent+1
    return raw(self,...)
  end
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},read_hosts=false,
    hosts_file='192.0.2.10 mylocal.test\n2001:db8::8 mylocal.test\n'}))
  local a=assert(resolver:query('mylocal.test','A'))
  local six=assert(resolver:query('mylocal.test','AAAA'))
  eq(assert(a:result()).addresses[1],'192.0.2.10')
  eq(assert(six:result()).addresses[1],'2001:db8::8')
  eq(sent,0)
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- Historical resolver law: NXDOMAIN without an SOA has no negative TTL.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local received=0
  local service=perform(scope:spawn_op(function()
    for _=1,2 do
      local packet,peer=server:receive_from()
      local msg=assert(Codec.decode_message(packet))
      received=received+1
      assert(server:send_to(Codec.encode_response({id=msg.id,questions=msg.questions,
        rcode=Codec.RCODE.NXDOMAIN}),peer))
    end
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},read_hosts=false,
    maximum_cache_entries=8,timeout=.2,attempts=1}))
  for _=1,2 do
    local q=assert(resolver:query('uncached.test.','A'))
    local value,err=q:result()
    eq(value,nil)
    eq(err,'nxdomain')
  end
  ok(perform(service:take_outcome_op()))
  eq(received,2)
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- Historical resolver law: an authoritative NXDOMAIN with SOA applies to
-- the name independently of the requested A/AAAA record type.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local received=0
  local service=perform(scope:spawn_op(function()
    for i=1,2 do
      local packet,peer
      if i==1 then packet,peer=server:receive_from()
      else
        local event=perform(Op.choice({
          server:receive_from_op(4096):wrap(function(data,source)
            return {data=data,source=source} end),
          Timer.sleep_op(.06):map(function() return false end),
        }))
        if not event then break end
        packet,peer=event.data,event.source
      end
      local req=assert(Codec.decode_message(packet))
      received=received+1
      assert(server:send_to(Codec.encode_response({id=req.id,questions=req.questions,
        rcode=Codec.RCODE.NXDOMAIN,authority={{name='absent.test',type='SOA',
          ttl=60,soa={mname='ns.absent.test',rname='hostmaster.absent.test',
            serial=1,refresh=60,retry=10,expire=600,minimum=30}}}}),peer))
    end
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},read_hosts=false,
    maximum_cache_entries=8,timeout=.2,attempts=1}))
  for _,kind in ipairs({'A','AAAA'}) do
    local q=assert(resolver:query('absent.test.',kind))
    local value,err=q:result()
    eq(value,nil)
    eq(err,'nxdomain')
  end
  ok(perform(service:take_outcome_op()))
  eq(received,1)
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

-- The maximum CNAME depth applies within one answer, not only across UDP exchanges.
run(function()
  local scope=perform(Scope.new_op())
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local service=perform(scope:spawn_op(function()
    local packet,peer=server:receive_from()
    local req=assert(Codec.decode_message(packet))
    assert(server:send_to(Codec.encode_response({id=req.id,questions=req.questions,
      answers={{name='a.test',type='CNAME',target='b.test'},
        {name='b.test',type='CNAME',target='c.test'},
        {name='c.test',type='A',address='192.0.2.11'}}}),peer))
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},read_hosts=false,
    maximum_cnames=1,timeout=.2,attempts=1}))
  local q=assert(resolver:query('a.test.','A'))
  local value,err=q:result()
  eq(value,nil)
  eq(err,'CNAME chain too long')
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  done(scope)
end)

print('PASS dns cases',n,'assertions')
