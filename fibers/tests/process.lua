local perform=require('fibers.perform')
local fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Process=require('fibers.process')
local Timer=require('fibers.timer')
local FFI=require('fibers.host.ffi_linux')
local perform=fibers.perform

local n=0
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy value') end
local function eq(a,b,m) n=n+1; assert(a==b,m or (tostring(a)..' ~= '..tostring(b))) end
local function with_host(fn)
  local h=FFI.new(); local pass,a=pcall(fn,h); local closed,e=pcall(function() assert(h:close()) end)
  if not pass then error(a,0) end; if not closed then error(e,0) end; return a
end
local function settle(scope) perform(scope:seal_op()); ok(perform(scope:settle_op())) end

-- Exit status is persistent Worlds state; process exit and pipe EOF remain independent facts.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local proc,err=perform(Process.spawn_op(scope,{'/bin/sh','-c','printf hello; exit 7'},{stdout='pipe'})); assert(proc,err)
    ok(proc:pid()>0); ok(perform(scope:owns_op(proc))); ok(perform(scope:owns_op(proc:stdout())))
    local status=perform(proc:exit_op()); eq(status.kind,'exited'); eq(status.code,7); eq(status.success,false)
    local again=perform(proc:exit_op()); eq(again.code,7,'exit status must remain repeatably observable')
    eq(assert(proc:stdout():read(64)),'hello'); eq(assert(proc:stdout():read(64)),'')
    assert(proc:close(scope)); ok(perform(scope:owns_op(proc:stdout())),'closing process must not close stdout responsibility')
    assert(proc:stdout():close(scope)); settle(scope)
  end,{host=h})
end)

-- Parent stdin/stdout are ordinary accountable Streams; closing stdin supplies EOF to the child.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local proc=assert(perform(Process.spawn_op(scope,{'/bin/cat'},{stdin='pipe',stdout='pipe'})))
    assert(proc:stdin():write_all('request')); assert(proc:stdin():close(scope))
    eq(assert(proc:stdout():read(64)),'request'); eq(assert(proc:stdout():read(64)),'')
    local status=perform(proc:exit_op()); ok(Process.succeeded(status)); assert(proc:stdout():close(scope)); assert(proc:close(scope)); settle(scope)
  end,{host=h})
end)

-- stderr may share stdout without duplicating custody.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local proc=assert(perform(Process.spawn_op(scope,{'/bin/sh','-c','printf out; printf err >&2'},{stdout='pipe',stderr='stdout'})))
    eq(proc:stderr(),proc:stdout()); eq(assert(proc:stdout():read(64)),'outerr'); eq(assert(proc:stdout():read(64)),'')
    ok(Process.succeeded(perform(proc:exit_op()))); assert(proc:stdout():close(scope)); assert(proc:close(scope)); settle(scope)
  end,{host=h})
end)

-- A losing spawn candidate performs no process host effect and creates no responsibility.
with_host(function(h)
  local starts=0; local raw=h.spawn_process; h.spawn_process=function(self,...) starts=starts+1; return raw(self,...) end
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local value=perform(Op.always('skip'):or_else(Process.spawn_op(scope,{'/bin/true'})))
    eq(value,'skip'); eq(starts,0); settle(scope)
  end,{host=h})
end)

-- Timeout remains application policy: it can win, then TERM is a separate committed action and exit is observed normally.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local proc=assert(perform(Process.spawn_op(scope,{'/bin/sleep','5'})))
    local winner=perform(Op.choice(proc:exit_op():map(function() return 'exit' end),Timer.sleep_op(0.01):map(function() return 'timeout' end)))
    eq(winner,'timeout'); ok(perform(proc:terminate_op()))
    local status=perform(proc:exit_op()); eq(status.kind,'signalled'); eq(status.signal,15)
    assert(proc:close(scope)); settle(scope)
  end,{host=h})
end)

-- Stream custody can move independently of process custody.
with_host(function(h)
  fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local proc=assert(perform(Process.spawn_op(a,{'/bin/sh','-c','printf transferred'},{stdout='pipe'}))); local out=proc:stdout()
    local rows=perform(Op.together({a:offer_op(out,b,{purpose='stdout'}),b:accept_op(function(o) return o.item==out end)}))
    ok(rows[1][1]); eq(rows[2][1].item,out); eq(perform(a:owns_op(out)),false); ok(perform(b:owns_op(out))); ok(perform(a:owns_op(proc)))
    eq(assert(out:read(64)),'transferred'); eq(assert(out:read(64)),''); ok(Process.succeeded(perform(proc:exit_op())))
    assert(proc:close(a)); assert(out:close(b)); settle(a); settle(b)
  end,{host=h})
end)

-- A premature process retirement is an honest failed obligation and may be handed to a recovery scope.
with_host(function(h)
  fibers.run(function()
    local a=perform(Scope.new_op()); local recovery=perform(Scope.new_op()); local proc=assert(perform(Process.spawn_op(a,{'/bin/sleep','5'})))
    local closed,err=proc:close(a); eq(closed,nil); ok(type(err)=='string' and err:find('still running',1,true)); ok(perform(a:owns_op(proc)))
    local rows=perform(Op.together({a:offer_op(proc,recovery,{purpose='reap'}),recovery:accept_op(function(o) return o.item==proc end)}))
    ok(rows[1][1]); eq(rows[2][1].item,proc); eq(perform(a:owns_op(proc)),false); ok(perform(recovery:owns_op(proc)))
    ok(perform(proc:kill_op())); local status=perform(proc:exit_op()); eq(status.kind,'signalled'); eq(status.signal,9)
    assert(proc:close(recovery)); settle(a); settle(recovery)
  end,{host=h})
end)

-- Task body completion does not outrun a process consequence left in its work scope.
with_host(function(h)
  fibers.run(function()
    local root=perform(Scope.new_op()); local work,proc
    local task=perform(root:spawn_op(function(w) work=w; proc=assert(perform(Process.spawn_op(w,{'/bin/sleep','5'}))); return proc end))
    local body,p=perform(task:body_result_op()); ok(body); eq(p,proc)
    eq(perform(task:outcome_op():map(function() return 'done' end):or_else(Op.always('pending'))),'pending')
    ok(perform(work:owns_op(proc))); ok(perform(proc:kill_op())); local status=perform(proc:exit_op()); eq(status.signal,9); assert(proc:close(work))
    local done,result=perform(task:take_outcome_op()); ok(done); eq(result,proc); settle(root)
  end,{host=h})
end)

-- Spawn failure retires all provisional responsibilities rather than leaving an unusable process behind.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local proc,err=perform(Process.spawn_op(scope,{'/definitely/not/a/program'},{stdin='pipe',stdout='pipe',stderr='pipe'}))
    eq(proc,nil); ok(type(err)=='string' and err:find('posix_spawnp',1,true)); settle(scope)
  end,{host=h})
end)

-- Children get normal SIGPIPE semantics even though the parent FFI host suppresses SIGPIPE for its own writes.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local proc=assert(perform(Process.spawn_op(scope,{'/bin/sh','-c','kill -PIPE $$; exit 99'})))
    local status=perform(proc:exit_op()); eq(status.kind,'signalled'); eq(status.signal,13); assert(proc:close(scope)); settle(scope)
  end,{host=h})
end)


-- Multiple concurrent observers of one exit get independent host authority while sharing the reaped host fact.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op()); local proc=assert(perform(Process.spawn_op(scope,{'/bin/true'})))
    local rows=perform(Op.together({proc:exit_op(),proc:exit_op()}))
    ok(Process.succeeded(rows[1][1])); ok(Process.succeeded(rows[2][1]))
    assert(proc:close(scope)); settle(scope)
  end,{host=h})
end)

-- Spawn may be constructed inside replayable transactional continuation without consulting Runtime.current early.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local proc=assert(perform(Op.always('go'):and_then(Op.guard(function(v)
      assert(v=='go'); return Process.spawn_op(scope,{'/bin/true'})
    end))))
    ok(Process.succeeded(perform(proc:exit_op()))); assert(proc:close(scope)); settle(scope)
  end,{host=h})
end)


-- Rapid pidfd close/reuse cannot be confused with the adapter's mechanical epoll registration cache.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op())
    for i=1,40 do
      local proc=assert(perform(Process.spawn_op(scope,{'/bin/true'})))
      ok(Process.succeeded(perform(proc:exit_op()))); assert(proc:close(scope))
    end
    settle(scope)
  end,{host=h})
end)

print('PASS process',n,'assertions')
