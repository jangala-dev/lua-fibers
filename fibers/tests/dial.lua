local Fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Socket=require('fibers.socket')
local DNS=require('fibers.dns')
local FFI=require('fibers.host.ffi_linux')
local perform=Fibers.perform
local Datagram=require('fibers.datagram')
local Codec=require('fibers.dns.codec')
local Timer=require('fibers.timer')
local n=0
local function ok(x,why) n=n+1; assert(x,why) end
local function eq(a,b) n=n+1; assert(a==b,tostring(a)..' ~= '..tostring(b)) end
local function run(fn)
  local h=FFI.new()
  local success,err=pcall(function() Fibers.run(fn,{host=h}) end)
  local closed,close_err=pcall(function() assert(h:close()) end)
  if not success then error(err,0) end
  if not closed then error(close_err,0) end
end

-- A preferred IPv6 candidate may fail; the successful IPv4 socket is
-- handed from the dial Scope into caller custody and remains a Stream.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{family='inet4',address='127.0.0.1',port=0}))
  ok(listener)
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='::1 dual.test\n127.0.0.1 dual.test\n'}))
  local socket,err=Socket.dial(scope,resolver,'dual.test',port,{delay=.005,timeout=1})
  ok(socket,err)
  ok(perform(scope:owns_op(socket)))
  local peer=assert(listener:accept(scope))
  assert(socket:write_all('hi'))
  eq(peer:read(2),'hi')
  ok(socket:close(scope))
  ok(peer:close(scope))
  ok(resolver:close(scope))
  ok(listener:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

-- A name without address records returns an error, leaving neither a
-- resource nor a hidden temporary Scope requiring settlement.
run(function()
  local scope=perform(Scope.new_op())
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='',timeout=.02,attempts=1}))
  local sock,err=Socket.dial(scope,resolver,'missing.test',45789,{timeout=.15})
  eq(sock,nil)
  ok(err)
  ok(resolver:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)
-- If A resolves first, preserve the short preferred-family grace period.
-- The arriving AAAA result then wins without a speculative IPv4 attempt.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{family='inet6',address='::1',port=0}))
  ok(listener)
  local server,endpoint=Datagram.open(scope,{address='127.0.0.1',port=0})
  local service=perform(scope:spawn_op(function()
    local packets={}
    for _=1,2 do
      local wire,peer=server:receive_from()
      local req=assert(Codec.decode_message(wire))
      packets[req.questions[1].type]={req=req,peer=peer}
    end
    local a=assert(packets[Codec.TYPE_A])
    assert(server:send_to(Codec.encode_response({id=a.req.id,questions=a.req.questions,
      answers={{name='grace.test',type='A',address='127.0.0.1'}}}),a.peer))
    perform(Timer.sleep_op(.012))
    local aaaa=assert(packets[Codec.TYPE_AAAA])
    assert(server:send_to(Codec.encode_response({id=aaaa.req.id,questions=aaaa.req.questions,
      answers={{name='grace.test',type='AAAA',address='::1'}}}),aaaa.peer))
  end))
  local resolver=assert(DNS.open(scope,{nameservers={endpoint},read_hosts=false,timeout=.3}))
  local host=Fibers.current_runtime().opts.host
  local tcp_connect=host.tcp_connect
  local attempted={}
  host.tcp_connect=function(self,address)
    attempted[#attempted+1]=address.family
    return tcp_connect(self,address)
  end
  local socket,err=Socket.dial(scope,resolver,'grace.test',port,
    {delay=.005,resolution_delay=.05,timeout=1})
  host.tcp_connect=tcp_connect
  ok(socket,err)
  eq(attempted[1],'inet6')
  eq(#attempted,1)
  local peer=assert(listener:accept(scope))
  ok(socket:close(scope))
  ok(peer:close(scope))
  ok(perform(service:take_outcome_op()))
  ok(resolver:close(scope))
  ok(server:close(scope))
  ok(listener:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

-- A failed close of a losing attempt must remain a represented responsibility
-- and be returned to the caller for recovery, not dropped with the dial Scope.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{family='inet4',address='127.0.0.1',port=0}))
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='::1 recovery.test\n127.0.0.1 recovery.test\n'}))
  local host=Fibers.current_runtime().opts.host
  local original_connect,original_close=host.tcp_connect,host.close_fd
  local failing_handle
  local failures=0
  host.tcp_connect=function(self,address)
    local handle,connected=original_connect(self,address)
    if handle and address.family=='inet6' then failing_handle=handle end
    return handle,connected
  end
  host.close_fd=function(self,handle)
    if handle==failing_handle and failures<2 then
      failures=failures+1
      return nil,'injected close failure'
    end
    return original_close(self,handle)
  end
  local winner,err,recovery=Socket.dial(scope,resolver,'recovery.test',port,
    {delay=.005,timeout=1})
  host.tcp_connect,host.close_fd=original_connect,original_close
  ok(winner,err)
  eq(failures,2)
  eq(err,'failed to retire losing dial attempts')
  eq(#recovery,1)
  ok(perform(scope:owns_op(recovery[1].socket)))
  ok(recovery[1].socket:close(scope))
  local peer=assert(listener:accept(scope))
  ok(winner:close(scope))
  ok(peer:close(scope))
  ok(resolver:close(scope))
  ok(listener:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

-- Destination ordering is stable within one family. A failed first IPv4
-- candidate must accelerate the next, irrespective of the stagger delay.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{family='inet4',address='127.0.0.1',port=0}))
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='127.0.0.2 ordered.test\n127.0.0.1 ordered.test\n'}))
  local host=Fibers.current_runtime().opts.host
  local original_connect=host.tcp_connect
  local attempted={}
  host.tcp_connect=function(self,address)
    attempted[#attempted+1]=address.address
    return original_connect(self,address)
  end
  local before=host:now()
  local winner,err=Socket.dial(scope,resolver,'ordered.test',port,
    {delay=.25,resolution_delay=0,timeout=1})
  local elapsed=host:now()-before
  host.tcp_connect=original_connect
  ok(winner,err)
  eq(attempted[1],'127.0.0.2')
  eq(attempted[2],'127.0.0.1')
  ok(elapsed<.25,'failed attempt should accelerate the next address')
  local peer=assert(listener:accept(scope))
  ok(winner:close(scope))
  ok(peer:close(scope))
  ok(resolver:close(scope))
  ok(listener:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

-- An immediately available cancellation must exclude a prospective connect.
-- This is a priority law over the entire Socket admission, not a later
-- Boolean check after selecting an unconditional launch marker.
run(function()
  local scope=perform(Scope.new_op())
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='127.0.0.1 cancelled.test\n'}))
  local host=Fibers.current_runtime().opts.host
  local previous=host.tcp_connect
  local attempts=0
  host.tcp_connect=function(self,address)
    attempts=attempts+1
    return previous(self,address)
  end
  local winner,err=Socket.dial(scope,resolver,'cancelled.test',40001,
    {cancel_op=Op.always('stop'),delay=0,timeout=1})
  host.tcp_connect=previous
  eq(winner,nil)
  eq(err,'stop')
  eq(attempts,0)
  ok(resolver:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

-- A finished connection takes priority over launching a second candidate
-- when both its readiness and the zero-delay launch are available.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{family='inet4',address='127.0.0.1',port=0}))
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='127.0.0.1 priority.test\n127.0.0.2 priority.test\n'}))
  local host=Fibers.current_runtime().opts.host
  local previous=host.tcp_connect
  local attempted={}
  host.tcp_connect=function(self,endpoint)
    attempted[#attempted+1]=endpoint.address
    local handle,connected=previous(self,endpoint)
    if handle then return handle,false end -- Make readiness a separate Op.
    return handle,connected
  end
  local winner,err=Socket.dial(scope,resolver,'priority.test',port,
    {delay=0,resolution_delay=0,timeout=1})
  host.tcp_connect=previous
  ok(winner,err)
  eq(#attempted,1)
  eq(attempted[1],'127.0.0.1')
  local peer=assert(listener:accept(scope))
  ok(winner:close(scope))
  ok(peer:close(scope))
  ok(resolver:close(scope))
  ok(listener:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

-- A stale writable report (SO_ERROR still in progress) must not cause
-- repeated preferred completions to starve the overall deadline. The
-- continuation is re-armed with a short timer before another host check.
-- Nor may the engine exceed the attempt limit when another address is queued.
run(function()
  local scope=perform(Scope.new_op())
  local listener,port=perform(Socket.listen_op(scope,{family='inet4',address='127.0.0.1',port=0}))
  local resolver=assert(DNS.open(scope,{nameservers={'127.0.0.1'},read_hosts=false,
    hosts_file='127.0.0.1 stale.test\n127.0.0.2 stale.test\n'}))
  local host=Fibers.current_runtime().opts.host
  local previous_connect,previous_check,previous_close=host.tcp_connect,host.check_connect,host.close_fd
  local checks,active,peak=0,0,0
  local tracked={}
  host.tcp_connect=function(self,endpoint)
    local handle,connected=previous_connect(self,endpoint)
    if handle then
      tracked[handle]=true
      active=active+1
      peak=math.max(peak,active)
      return handle,false
    end
    return handle,connected
  end
  host.close_fd=function(self,handle)
    local result,err=previous_close(self,handle)
    if result and tracked[handle] then
      tracked[handle]=nil
      active=active-1
    end
    return result,err
  end
  host.check_connect=function()
    checks=checks+1
    return nil,'again'
  end
  local winner,err=Socket.dial(scope,resolver,'stale.test',port,
    {timeout=.35,attempt_timeout=.2,delay=0,maximum_active=1})
  host.tcp_connect,host.check_connect,host.close_fd=previous_connect,previous_check,previous_close
  eq(winner,nil)
  ok(err=='dial timeout' or err=='connection attempt timeout',err)
  ok(checks>0 and checks<120,'repeated stale readiness starved Timer')
  eq(peak,1)
  eq(active,0)
  ok(resolver:close(scope))
  ok(listener:close(scope))
  ok(perform(scope:seal_op()))
  ok(perform(scope:settle_op()))
end)

local valid,validation_error=pcall(function()
  Socket.dial({},nil,'example.test',80)
end)
eq(valid,false)
ok(tostring(validation_error):find('Scope',1,true))

print('PASS dial',n,'assertions')
