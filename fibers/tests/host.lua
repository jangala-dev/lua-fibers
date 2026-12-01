local perform=require('fibers.perform')
local fibers=require('fibers')
local Op=require('fibers.op')
local Timer=require('fibers.timer')
local Host=require('fibers.host')
local Fake=require('fibers.host.fake')
local perform=fibers.perform
local W=require('worlds')
local function count_role_op(role)
  return Op._protocol(function(_,_,_,u,_,w)
    local mark,count=u:role(role),0
    for _,strand in ipairs(w:egress()) do local ps=W.points(strand); if ps[1]==mark then count=count+1 end end
    return {u:value(count)}
  end)
end
local n=0
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy value') end
local function eq(a,b,m) n=n+1; assert(a==b,m or (tostring(a)..' ~= '..tostring(b))) end

-- A timer is ordinary host authority: direct waiting advances only the fake clock.
do
  local h=Fake.new(10)
  local before,at,after=fibers.run(function()
    local a=Timer.now(); local b=perform(Timer.sleep_op(2.5)); return a,b,Timer.now()
  end,{host=h})
  eq(before,10); eq(at,12.5); eq(after,12.5)
end

-- Host interests discovered through a speculative dynamic continuation still reach the host seam.
do
  local h=Fake.new(3)
  local value=fibers.run(function()
    return perform(Op.always('go'):and_then(Op.guard(function(v)
      assert(v=='go'); return Timer.at_op(4):map(function() return 'dynamic-fired' end)
    end)))
  end,{host=h})
  eq(value,'dynamic-fired'); eq(h:now(),4)
end

-- Strong fallback does not block merely because its preferred branch advertises a host interest.
do
  local h=Fake.new(20)
  local value,after=fibers.run(function()
    local value=perform(Timer.at_op(25):map(function() return 'timer' end):or_else(Op.always('fallback')))
    return value,Timer.now()
  end,{host=h})
  eq(value,'fallback'); eq(after,20)
end


-- A complete action may accumulate distinct external facts before committing atomically.
do
  local h=Fake.new(0)
  local a,b,after,left=fibers.run(function()
    local rows=perform(Op.together({Timer.at_op(1),Timer.at_op(2)}))
    return rows[1][1],rows[2][1],Timer.now(),perform(count_role_op('HOST_EVENT'))
  end,{host=h})
  eq(a,1); eq(b,2); eq(after,2); eq(left,0)
end


-- Equal timer conditions remain distinct waits when they are concurrent lanes.
do
  local h=Fake.new(0)
  local rows=fibers.run(function()
    return perform(Op.together({Timer.at_op(1),Timer.at_op(1)}))
  end,{host=h})
  eq(rows[1][1],1); eq(rows[2][1],1); eq(h:now(),1)
end

-- The same identity law survives reconstruction of a complete product through guard.
do
  local h=Fake.new(0)
  local rows=fibers.run(function()
    return perform(Op.always('go'):and_then(Op.guard(function(v)
      assert(v=='go'); return Op.together({Timer.at_op(1),Timer.at_op(1)})
    end)))
  end,{host=h})
  eq(rows[1][1],1); eq(rows[2][1],1); eq(h:now(),1)
end

-- One observation at a time leaves no abandoned host authority when equal-time alternatives race.
do
  local h=Fake.new(0)
  local value,left=fibers.run(function()
    local value=perform(Op.choice(
      Timer.at_op(1):map(function() return 'a' end),
      Timer.at_op(1):map(function() return 'b' end)
    ))
    return value,perform(count_role_op('HOST_EVENT'))
  end,{host=h})
  ok(value=='a' or value=='b'); eq(left,0)
end

-- Cancellation can beat a far-future host wait without advancing host time.
do
  local Channel=require('fibers.channel')
  local Scope=require('fibers.scope')
  local h=Fake.new(30)
  local value,after=fibers.run(function()
    local scope=perform(Scope.new_op())
    local task=perform(scope:spawn_op(function(_,self)
      return perform(Op.choice(
        self:cancelled_op():map(function(reason) return 'cancel:'..reason end),
        Timer.at_op(100):map(function() return 'timer' end)
      ))
    end))
    assert(perform(task:request_cancel_op('stop')))
    local done,result=perform(task:take_outcome_op())
    return done and result,Timer.now()
  end,{host=h})
  eq(value,'cancel:stop'); eq(after,30)
end

-- A queued fd observation crosses the same generic bridge as Timer.
do
  local h=Fake.new(0); local token={}
  local value=fibers.run(function()
    h:push({token=token,kind='fd',fd=7,read=true})
    local observation=perform(Host.await_op({token=token,kind='fd',fd=7,read=true}))
    return observation.read and observation.fd
  end,{host=h})
  eq(value,7)
end

-- Relative sleeps may be constructed inside replayable guards; now is an ordinary host observation.
do
  local h=Fake.new(5)
  local value=fibers.run(function()
    return perform(Op.always('go'):and_then(Op.guard(function()
      return Timer.sleep_op(2):map(function(at) return at end)
    end)))
  end,{host=h})
  eq(value,7); eq(h:now(),7)
end

-- Repeated relative waits leave no semantic host authority behind; replay identity storage is weak by constitution.
do
  local h=Fake.new(0)
  local left=fibers.run(function()
    for _=1,200 do perform(Timer.sleep_op(0.001)) end
    collectgarbage('collect')
    return perform(count_role_op('HOST_EVENT'))
  end,{host=h})
  eq(left,0)
end

-- Real Linux x64 FFI vertical slice: epoll timer, pipe readiness and loopback TCP.
do
  local FFI=require('fibers.host.ffi_linux')

  -- Closed opaque handles wake stale interests instead of exposing/reusing raw fd integers.
  do
    local h=FFI.new(); local r,w=assert(h:pipe()); ok(type(r)=='function' and type(w)=='function','FFI handles must be opaque closures'); assert(h:close_fd(r))
    local observation=fibers.run(function() return perform(Host.readable_op(r)) end,{host=h})
    ok(observation.closed); eq(observation.handle,r)
    assert(h:close_fd(w)); assert(h:close())
  end

  -- Linux host policy explicitly ignores SIGPIPE; broken pipe is an ordinary host error.
  do
    local h=FFI.new(); local r,w=assert(h:pipe()); assert(h:close_fd(r))
    local wrote,err=h:write(w,'x'); eq(wrote,nil); ok(type(err)=='string' and err:find('Broken pipe',1,true))
    assert(h:close_fd(w)); assert(h:close())
  end

  -- Level-triggered readiness can satisfy two independent lanes for the same fd.
  do
    local h=FFI.new(); local r,w=assert(h:pipe()); assert(h:write(w,'x'))
    local rows=fibers.run(function()
      return perform(Op.together({Host.readable_op(r),Host.readable_op(r)}))
    end,{host=h})
    ok(rows[1][1].read); ok(rows[2][1].read); eq(assert(h:read(r,8)),'x')
    assert(h:close_fd(r)); assert(h:close_fd(w)); assert(h:close())
  end

  -- An idle fd and monotonic deadline share one epoll wait; the timer may win cleanly.
  do
    local h=FFI.new(); local r,w=assert(h:pipe())
    local winner=fibers.run(function()
      return perform(Op.choice(
        Host.readable_op(r):map(function() return 'fd' end),
        Timer.sleep_op(0.002):map(function() return 'timeout' end)
      ))
    end,{host=h})
    eq(winner,'timeout')
    assert(h:close_fd(r)); assert(h:close_fd(w)); assert(h:close())
  end

  local h=FFI.new(); local fd_waits=0
  local raw_wait=h.wait
  h.wait=function(self,interests)
    for _,x in ipairs(interests) do if x.kind=='io' then fd_waits=fd_waits+1; break end end
    return raw_wait(self,interests)
  end
  local timer_before=h:now()
  local timer_after=fibers.run(function() perform(Timer.sleep_op(0.002)); return Timer.now() end,{host=h})
  ok(timer_after>=timer_before,'real monotonic timer must not go backwards')

  local listener,port=assert(h:tcp_listen(0,8))
  local client,connected=assert(h:tcp_connect(port))
  local accepted
  local got_reply,eof=fibers.run(function()
    local Scope=require('fibers.scope')
    local scope=perform(Scope.new_op())
    local server=perform(scope:spawn_op(function()
      while not accepted do
        local fd,e=h:accept(listener)
        if fd then accepted=fd else assert(e=='again',e); perform(Host.readable_op(listener)) end
      end
      local request
      while true do
        local data,e=h:read(accepted,64)
        if data then request=data; break end
        assert(e=='again',e); perform(Host.readable_op(accepted))
      end
      eq(request,'ping')
      local at=1
      while at<=4 do
        local wrote,e=h:write(accepted,('pong'):sub(at))
        if wrote then at=at+wrote else assert(e=='again',e); perform(Host.writable_op(accepted)) end
      end
      assert(h:shutdown(accepted,'write'))
      return 'served'
    end))

    if not connected then perform(Host.writable_op(client)); assert(h:check_connect(client)) end
    local at=1
    while at<=4 do
      local wrote,e=h:write(client,('ping'):sub(at))
      if wrote then at=at+wrote else assert(e=='again',e); perform(Host.writable_op(client)) end
    end
    local reply=''
    while #reply<4 do
      local data,e=h:read(client,64)
      if data then
        if #data==0 then break end
        reply=reply..data
      else assert(e=='again',e); perform(Host.readable_op(client)) end
    end
    perform(Host.readable_op(client))
    local end_of_stream=assert(h:read(client,64))
    local done,value=perform(server:take_outcome_op())
    assert(done and value=='served')
    return reply,end_of_stream
  end,{host=h})
  eq(got_reply,'pong'); eq(eof,''); ok(fd_waits>0,'loopback slice must actually cross epoll fd readiness')
  if accepted then assert(h:close_fd(accepted)) end
  assert(h:close_fd(client)); assert(h:close_fd(listener)); assert(h:close())
end

print('PASS host',n,'assertions')
