local perform=require('fibers.perform')
local fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Socket=require('fibers.socket')
local Stream=require('fibers.stream')
local Timer=require('fibers.timer')
local FFI=require('fibers.host.ffi_linux')
local perform=fibers.perform

local n=0
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy value') end
local function eq(a,b,m) n=n+1; assert(a==b,m or (tostring(a)..' ~= '..tostring(b))) end

local function with_host(fn)
  local h=FFI.new()
  local ok_run,a,b,c,d=pcall(fn,h)
  local ok_close,err_close=pcall(function() assert(h:close()) end)
  if not ok_run then error(a,0) end
  if not ok_close then error(err_close,0) end
  return a,b,c,d
end

-- Accountable listen/connect/accept supports ordinary stream I/O, half-close and EOF.
with_host(function(h)
  local reply,eof,served=fibers.run(function()
    local scope=perform(Scope.new_op())
    local listener,port=perform(Socket.listen_op(scope,0,8)); ok(listener); ok(port>0)
    ok(perform(scope:owns_op(listener)))
    local server=perform(scope:spawn_op(function(work)
      local peer,err=listener:accept(work); assert(peer,err)
      ok(perform(work:owns_op(peer)))
      local request,e=peer:read(64); assert(request~=nil,e); eq(request,'ping')
      assert(peer:write_all('pong'))
      assert(peer:shutdown('write'))
      assert(peer:close(work))
      return 'served'
    end))
    local client,err=Socket.connect(scope,port); assert(client,err)
    ok(perform(scope:owns_op(client)))
    assert(client:write_all('ping'))
    assert(client:shutdown('write'))
    local data,e=client:read(64); assert(data~=nil,e)
    local end_of_stream,ee=client:read(64); assert(end_of_stream~=nil,ee)
    assert(client:close(scope))
    local done,value=perform(server:take_outcome_op()); ok(done)
    assert(listener:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
    return data,end_of_stream,value
  end,{host=h})
  eq(reply,'pong'); eq(eof,''); eq(served,'served')
end)

-- Custody of a live accepted socket may move without closing it; the eventual custodian settles it.
with_host(function(h)
  fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local listener,port=perform(Socket.listen_op(a,0,8)); assert(listener)
    local client=assert(Socket.connect(a,port))
    local peer=assert(listener:accept(a))
    ok(perform(a:owns_op(peer))); eq(perform(b:owns_op(peer)),false)
    local rows=perform(Op.together({
      a:offer_op(peer,b,{purpose='handover'}),
      b:accept_op(function(offer) return offer.item==peer and offer.terms.purpose=='handover' end),
    }))
    ok(rows[1][1]); eq(rows[2][1].item,peer)
    eq(perform(a:owns_op(peer)),false); ok(perform(b:owns_op(peer)))
    assert(peer:write_all('x')); eq(assert(client:read(8)),'x')
    assert(peer:close(b)); eq(perform(b:owns_op(peer)),false)
    assert(client:close(a)); assert(listener:close(a))
    perform(a:seal_op()); perform(b:seal_op()); ok(perform(a:settle_op())); ok(perform(b:settle_op()))
  end,{host=h})
end)

-- Body completion is observable while an accepted socket keeps the Task work Scope unsettled.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local listener,port=perform(Socket.listen_op(scope,0,8)); assert(listener)
    local peer,work
    local task=perform(scope:spawn_op(function(w)
      work=w; peer=assert(listener:accept(w)); return 'body-done'
    end))
    local client=assert(Socket.connect(scope,port))
    local ok_body,value=perform(task:body_result_op()); ok(ok_body); eq(value,'body-done')
    local outcome=perform(task:outcome_op():map(function() return 'outcome' end):or_else(Op.always('pending')))
    eq(outcome,'pending','outcome must wait for accepted-socket responsibility')
    ok(perform(work:owns_op(peer))); assert(peer:close(work))
    local done,final=perform(task:take_outcome_op()); ok(done); eq(final,'body-done')
    assert(client:close(scope)); assert(listener:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- Timeout can win over an idle socket read without performing a read side effect.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local listener,port=perform(Socket.listen_op(scope,0,8)); assert(listener)
    local client=assert(Socket.connect(scope,port))
    local peer=assert(listener:accept(scope))
    local winner=perform(Op.choice(
      peer:read_op(8),
      Timer.sleep_op(0.003):map(function() return 'timeout' end)
    ))
    eq(winner,'timeout')
    assert(peer:write_all('z')); eq(assert(client:read(8)),'z','losing read must not consume data')
    assert(peer:close(scope)); assert(client:close(scope)); assert(listener:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- Cooperative cancellation can beat a blocked socket read; cleanup still has to settle the socket.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local listener,port=perform(Socket.listen_op(scope,0,8)); assert(listener)
    local task=perform(scope:spawn_op(function(work,self)
      local peer=assert(perform(listener:accept_op(work)))
      local result=perform(Op.choice(
        self:cancelled_op():map(function(reason) return 'cancel:'..reason end),
        peer:read_op(8)
      ))
      assert(peer:close(work)); return result
    end))
    local client=assert(Socket.connect(scope,port))
    ok(perform(task:request_cancel_op('stop')))
    local done,result=perform(task:take_outcome_op()); ok(done); eq(result,'cancel:stop')
    assert(client:close(scope)); assert(listener:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)


-- Stream is reusable below Socket: raw pipe ends can become ordinary accountable byte streams.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local r,w=assert(h:pipe())
    local input=perform(Stream.admit_op(scope,r,h)); local output=perform(Stream.admit_op(scope,w,h))
    ok(perform(scope:owns_op(input))); ok(perform(scope:owns_op(output)))
    assert(output:write_all('pipe')); eq(assert(input:read(16)),'pipe')
    assert(input:close(scope)); assert(output:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- A losing accept branch admits no phantom socket responsibility.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local listener=assert(perform(Socket.listen_op(scope,0,8)))
    local task=perform(scope:spawn_op(function(work,self)
      return perform(Op.choice(
        self:cancelled_op():map(function(reason) return 'cancel:'..reason end),
        listener:accept_op(work)
      ))
    end))
    ok(perform(task:request_cancel_op('before-accept')))
    local done,result=perform(task:take_outcome_op()); ok(done); eq(result,'cancel:before-accept')
    assert(listener:close(scope)); perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)


-- Stream tolerates a transient stale readiness and write_all handles forced partial writes.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local r,w=assert(h:pipe())
    local input=perform(Stream.admit_op(scope,r,h)); local output=perform(Stream.admit_op(scope,w,h))
    local raw_write=h.write; local writes=0
    h.write=function(self,fd,data) writes=writes+1; return raw_write(self,fd,data:sub(1,2)) end
    assert(output:write_all('abcdef')); ok(writes>=3,'write_all must continue after partial writes')
    h.write=raw_write
    local raw_read=h.read; local stale=true
    h.read=function(self,fd,count)
      if stale and fd==r then stale=false; return nil,'again' end
      return raw_read(self,fd,count)
    end
    eq(assert(input:read(16)),'abcdef'); h.read=raw_read
    assert(input:close(scope)); assert(output:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- Each readiness commit permits one syscall attempt; stale readiness returns "again" to the caller.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local r,w=assert(h:pipe())
    local input=perform(Stream.admit_op(scope,r,h)); local output=perform(Stream.admit_op(scope,w,h))
    assert(output:write_all('q'))
    local raw_read=h.read; local calls=0
    h.read=function(self,handle,count)
      calls=calls+1
      if calls==1 then return nil,'again' end
      return raw_read(self,handle,count)
    end
    local data,err=perform(input:read_op(8)); eq(data,nil); eq(err,'again'); eq(calls,1)
    eq(assert(input:read(8)),'q'); h.read=raw_read
    assert(input:close(scope)); assert(output:close(scope)); perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- After stale readiness, policy regains control and cancellation can win the fresh wait.
with_host(function(h)
  fibers.run(function()
    local Channel=require('fibers.channel'); local notice=Channel.new()
    local scope=perform(Scope.new_op()); local r,w=assert(h:pipe())
    local input=perform(Stream.admit_op(scope,r,h)); local output=perform(Stream.admit_op(scope,w,h))
    assert(output:write_all('x'))
    local raw_read=h.read; local stale=true
    h.read=function(self,handle,count)
      if stale and handle==r then stale=false; return nil,'again' end
      return raw_read(self,handle,count)
    end
    local task=perform(scope:spawn_op(function(_,self)
      local data,err=perform(input:read_op(8)); assert(data==nil and err=='again')
      perform(notice:put_op(true))
      return perform(Op.choice(
        self:cancelled_op():map(function(reason) return 'cancel:'..reason end),
        input:read_op(8):wrap(function(bytes,e) return bytes or e end)
      ))
    end))
    assert(perform(notice:get_op())); assert(perform(task:request_cancel_op('after-stale')))
    local done,result=perform(task:take_outcome_op()); ok(done); eq(result,'cancel:after-stale')
    h.read=raw_read; assert(input:close(scope)); assert(output:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- Closing a handle while another fibre is waiting cannot turn a stale integer into a new resource.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local r,w=assert(h:pipe())
    local input=perform(Stream.admit_op(scope,r,h)); local output=perform(Stream.admit_op(scope,w,h))
    local waiter=perform(scope:spawn_op(function()
      local data,err=perform(input:read_op(8)); return data,err
    end))
    perform(Timer.sleep_op(0.001)); assert(input:close(scope))
    local done,data,err=perform(waiter:take_outcome_op()); ok(done); eq(data,nil); eq(err,'closed')
    assert(output:close(scope)); perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- Connection initiation and completion are separate, so completion can be composed with later policy.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local listener,port=perform(Socket.listen_op(scope,0,8)); assert(listener)
    local client,already=perform(Socket.start_connect_op(scope,port)); assert(client)
    if not already then local connected,err=perform(client:connected_op()); assert(connected,err) end
    local peer=assert(listener:accept(scope))
    assert(peer:close(scope)); assert(client:close(scope)); assert(listener:close(scope))
    perform(scope:seal_op()); ok(perform(scope:settle_op()))
  end,{host=h})
end)

-- A real socket close failure remains an honest transferable settlement obligation.
with_host(function(h)
  fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op()); local recovery=perform(Scope.new_op())
    local listener,port=perform(Socket.listen_op(a,0,8)); assert(listener)
    local client=assert(Socket.connect(a,port))
    local peer=assert(perform(listener:accept_op(b)))
    local target=peer:handle(); local raw_close=h.close_fd; local fail_once=true
    h.close_fd=function(self,fd)
      if fd==target and fail_once then fail_once=false; return nil,'forced close failure' end
      return raw_close(self,fd)
    end
    local closed,err=peer:close(b); eq(closed,nil); eq(err,'forced close failure'); ok(perform(b:owns_op(peer)))
    local rows=perform(Op.together({
      b:offer_op(peer,recovery,{purpose='cleanup-recovery'}),
      recovery:accept_op(function(offer) return offer.item==peer end),
    }))
    ok(rows[1][1]); eq(rows[2][1].item,peer); eq(perform(b:owns_op(peer)),false); ok(perform(recovery:owns_op(peer)))
    h.close_fd=raw_close; assert(peer:close(recovery)); eq(perform(recovery:owns_op(peer)),false)
    assert(client:close(a)); assert(listener:close(a))
    perform(a:seal_op()); perform(b:seal_op()); perform(recovery:seal_op())
    ok(perform(a:settle_op())); ok(perform(b:settle_op())); ok(perform(recovery:settle_op()))
  end,{host=h})
end)

print('PASS socket',n,'assertions')
