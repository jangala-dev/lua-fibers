local perform=require('fibers.perform')
local fibers=require('fibers')
local Scope=require('fibers.scope')
local Channel=require('fibers.channel')
local Op=require('fibers.op')
local W=require('worlds')
local perform=fibers.perform
local n=0
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy value') end
local function eq(a,b) n=n+1; assert(a==b,tostring(a)..' ~= '..tostring(b)) end

local function count_role_op(role)
  return Op._protocol(function(_,_,_,u,_,w)
    local r,n=u:role(role),0
    for _,strand in ipairs(w:egress()) do local ps=W.points(strand); if ps[1]==r then n=n+1 end end
    return {u:value(n)}
  end)
end

local function count_scope_state_op(state)
  return Op._protocol(function(_,_,_,u,_,w)
    local scope,mark,n=u:role('SCOPE'),u:role(state),0
    for _,strand in ipairs(w:egress()) do local ps=W.points(strand); if ps[1]==scope and ps[3]==mark then n=n+1 end end
    return {u:value(n)}
  end)
end

-- A losing admission starts no task.
do
  local ran=0
  local result=fibers.run(function()
    local s=perform(Scope.new_op())
    return perform(s:spawn_op(function() ran=ran+1 end):and_then(Op.never()):or_else(Op.always('lost')))
  end)
  eq(result,'lost'); eq(ran,0)
end

-- A committed spawn runs once and exposes body completion and full outcome.
do
  local ran=0
  local body_ok,body_value,out_ok,out_value=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function(work,task) ok(work~=nil); ok(task~=nil); ran=ran+1; return 42 end))
    local a,b=perform(t:body_result_op())
    local c,d=perform(t:outcome_op())
    return a,b,c,d
  end)
  eq(ran,1); eq(body_ok,true); eq(body_value,42); eq(out_ok,true); eq(out_value,42)
end

-- Body completion precedes full outcome while the task work scope retains a child.
do
  local release=Channel.new()
  local body_seen,child_seen,outcome=fibers.run(function()
    local root=perform(Scope.new_op())
    local t=perform(root:spawn_op(function(work)
      perform(work:spawn_op(function() local x=perform(release:get_op()); return x end))
      return 'parent-body'
    end))
    local body_ok,body=perform(t:body_result_op())
    local sender=perform(root:spawn_op(function() perform(release:put_op('child')); return 'sent' end))
    local child_ok,child=perform(sender:outcome_op())
    local out_ok,out=perform(t:outcome_op())
    return body_ok and body,child_ok and child,out_ok and out
  end)
  eq(body_seen,'parent-body'); eq(child_seen,'sent'); eq(outcome,'parent-body')
end

-- Cancellation is a persistent transactional request observed cooperatively by the body.
do
  local requested,again,ok_result,reason=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function(_,self) return perform(self:cancelled_op()) end))
    local a=perform(t:request_cancel_op('stop'))
    local b=perform(t:request_cancel_op('other'))
    local c,d=perform(t:outcome_op())
    return a,b,c,d
  end)
  eq(requested,true); eq(again,false); eq(ok_result,true); eq(reason,'stop')
end

-- Custody may move while a task is running; finalisation consumes the eventual owner's duty.
do
  local gate=Channel.new()
  local a_owned,b_owned,b_settled,out=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local t=perform(a:spawn_op(function() return perform(gate:get_op()) end))
    perform(Op.together({a:offer_op(t,b),b:accept_op()}))
    perform(b:seal_op())
    local sender=perform(a:spawn_op(function() perform(gate:put_op('done')); return true end))
    perform(sender:outcome_op())
    local okr,v=perform(t:outcome_op())
    local ao,bo=perform(a:owns_op(t)),perform(b:owns_op(t))
    local settled=perform(b:settle_op())
    return ao,bo,settled,okr and v
  end)
  eq(a_owned,false); eq(b_owned,false); eq(b_settled,true); eq(out,'done')
end

-- Errors are published as body/outcome data rather than tearing down the runtime.
do
  local bok,berr,ook,oerr=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function() error('task boom') end))
    local a,b=perform(t:body_result_op()); local c,d=perform(t:outcome_op())
    return a,b,c,d
  end)
  eq(bok,false); ok(type(berr)=='string' and berr:find('task boom',1,true)~=nil)
  eq(ook,false); ok(type(oerr)=='string' and oerr:find('task boom',1,true)~=nil)
end

-- A sealed parent can block until task finalisation removes its last obligation.
do
  local settled=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function() return 'done' end))
    perform(s:seal_op())
    perform(t:outcome_op())
    return perform(s:settle_op())
  end)
  eq(settled,true)
end

-- Request rendezvous and handler admission can be one complete action.
do
  local requests=Channel.new(); local ran=0
  local value=fibers.run(function()
    local s=perform(Scope.new_op())
    local rows=perform(Op.together({
      requests:put_op('request'),
      requests:get_op():and_then(Op.guard(function(request)
        return s:spawn_op(function() ran=ran+1; return 'handled '..request end)
      end)),
    }))
    local task=rows[2][1]; local done,result=perform(task:outcome_op())
    return done and result
  end)
  eq(value,'handled request'); eq(ran,1)
end

-- If handler admission is impossible, the rendezvous does not partially occur.
do
  local requests=Channel.new(); local ran=0
  local result=fibers.run(function()
    local s=perform(Scope.new_op()); perform(s:seal_op())
    return perform(Op.together({
      requests:put_op('request'),
      requests:get_op():and_then(Op.guard(function()
        return s:spawn_op(function() ran=ran+1 end)
      end)),
    }):map(function() return 'admitted' end):or_else(Op.always('blocked')))
  end)
  eq(result,'blocked'); eq(ran,0)
end

-- Full outcome subsumes body completion; observations remain repeatable until explicitly taken.
do
  local values=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function(work) return 73,work end))
    local o1,v1,work=perform(t:outcome_op())
    local b2,v2,work2=perform(t:body_result_op())
    local o2,v3,work3=perform(t:outcome_op())
    local body_count=perform(count_role_op('TASK_BODY_DONE'))
    local outcome_count=perform(count_role_op('TASK_OUTCOME'))
    local settled_count=perform(count_scope_state_op('SCOPE_SETTLED'))
    local work_live=perform(work:settled_op():map(function() return true end):or_else(Op.always(false)))
    local tk,v4,work4=perform(t:take_outcome_op())
    local outcome_after=perform(count_role_op('TASK_OUTCOME'))
    local settled_after=perform(count_scope_state_op('SCOPE_SETTLED'))
    local work_after=perform(work:settled_op():map(function() return true end):or_else(Op.always(false)))
    local seen_after=perform(t:outcome_op():map(function() return true end):or_else(Op.always(false)))
    local body_after=perform(t:body_result_op():map(function() return true end):or_else(Op.always(false)))
    return {o1,v1,work,b2,v2,work2,o2,v3,work3,body_count,outcome_count,settled_count,work_live,tk,v4,work4,outcome_after,settled_after,work_after,seen_after,body_after}
  end)
  eq(values[1],true); eq(values[2],73); ok(values[3]~=nil)
  eq(values[4],true); eq(values[5],73); eq(values[6],values[3])
  eq(values[7],true); eq(values[8],73); eq(values[9],values[3])
  eq(values[10],0); eq(values[11],1); eq(values[12],1); eq(values[13],true)
  eq(values[14],true); eq(values[15],73); eq(values[16],values[3])
  eq(values[17],0); eq(values[18],0); eq(values[19],false); eq(values[20],false); eq(values[21],false)
end

-- A consuming outcome wait is sufficient on its own and leaves no terminal Task state behind.
do
  local value,count=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function() return 'taken' end))
    local done,result=perform(t:take_outcome_op())
    return done and result,perform(count_role_op('TASK_OUTCOME'))
  end)
  eq(value,'taken'); eq(count,0)
end


-- Completed scheduler fibres are reclaimed rather than accumulating with task churn.
do
  local Runtime=require('fibers.runtime')
  local rt=Runtime.new(); local completed=0
  local root=rt:spawn_raw(function()
    local s=perform(Scope.new_op())
    for i=1,40 do
      local t=perform(s:spawn_op(function() return i end))
      local done,value=perform(t:take_outcome_op())
      if done and value==i then completed=completed+1 end
    end
  end)
  while not root.returned do
    local st=rt:run(); assert(st.tag=='found' or st.tag=='pending')
  end
  eq(completed,40)
  local st=rt:run()
  eq(st.tag,'idle'); eq(#rt.fibers,0)
end

-- A task body cannot seal the private work Scope that Task owns and settles.
do
  local done,err=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function(work)
      perform(work:seal_op())
      return 'unreachable'
    end))
    return perform(t:outcome_op())
  end)
  eq(done,false)
  ok(type(err)=='string' and err:find('managed by the scope owner',1,true)~=nil,
    'task work scope lifecycle must remain Task-managed')
end



-- Cancellation and custody handover may commit as one complete action.
-- The task remains blocked after observing cancellation so the transferred custody is observable.
do
  local gate=Channel.new()
  local a_owned,b_owned,outcome,b_settled=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local t=perform(a:spawn_op(function(_,self)
      local reason=perform(self:cancelled_op())
      perform(gate:get_op())
      return reason
    end))
    perform(Op.together({
      t:request_cancel_op('handover-stop'),
      Op.together({a:offer_op(t,b),b:accept_op()}),
    }))
    local ao,bo=perform(a:owns_op(t)),perform(b:owns_op(t))
    perform(b:seal_op())
    perform(gate:put_op('release'))
    local done,value=perform(t:outcome_op())
    local settled=perform(b:settle_op())
    return ao,bo,done and value,settled
  end)
  eq(a_owned,false); eq(b_owned,true); eq(outcome,'handover-stop'); eq(b_settled,true)
end

-- If a larger action containing cancellation plus handover loses, neither change leaks.
do
  local gate=Channel.new()
  local result,a_owned,b_owned,real_cancel,outcome=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local t=perform(a:spawn_op(function(_,self)
      local reason=perform(self:cancelled_op())
      perform(gate:get_op())
      return reason
    end))
    local attempted=perform(Op.together({
      t:request_cancel_op('ghost'),
      Op.together({a:offer_op(t,b),b:accept_op()}),
    }):and_then(Op.never()):or_else(Op.always('lost')))
    local ao,bo=perform(a:owns_op(t)),perform(b:owns_op(t))
    local cancelled=perform(t:request_cancel_op('real'))
    perform(gate:put_op('release'))
    local done,value=perform(t:outcome_op())
    return attempted,ao,bo,cancelled,done and value
  end)
  eq(result,'lost'); eq(a_owned,true); eq(b_owned,false); eq(real_cancel,true); eq(outcome,'real')
end

-- Cancellation may race with ordinary progress; a request committed alongside a rendezvous
-- is visible to the task before body completion, without becoming an implicit abort.
do
  local gate=Channel.new()
  local received,reason=fibers.run(function()
    local s=perform(Scope.new_op())
    local t=perform(s:spawn_op(function(_,self)
      local value=perform(gate:get_op())
      local why=perform(self:cancelled_op())
      return value,why
    end))
    perform(Op.together({gate:put_op('ready'),t:request_cancel_op('stop')}))
    local done,value,why=perform(t:outcome_op())
    assert(done)
    return value,why
  end)
  eq(received,'ready'); eq(reason,'stop')
end

-- Body completion does not imply full outcome while the work Scope retains an ownable resource.
do
  local cleanup_count=0
  local body_seen,outcome_seen,parent_settled=fibers.run(function()
    local parent=perform(Scope.new_op())
    local t=perform(parent:spawn_op(function(work)
      local r=perform(work:new_ownable_op(function() cleanup_count=cleanup_count+1 end))
      return work,r,'body-done'
    end))
    local body_ok,work,r,body=perform(t:body_result_op())
    assert(body_ok)
    local premature=perform(t:outcome_op():map(function() return true end):or_else(Op.always(false)))
    assert(premature==false,'task outcome must wait for work-scope responsibility')
    local retired=work:retire(r,'test')
    assert(retired==true)
    local done,work2,r2,out=perform(t:outcome_op())
    assert(done and work2==work and r2==r)
    perform(parent:seal_op())
    local settled=perform(parent:settle_op())
    return body,out,settled
  end)
  eq(body_seen,'body-done'); eq(outcome_seen,'body-done'); eq(cleanup_count,1); eq(parent_settled,true)
end

-- Cancellation does not bypass an outstanding consequence created by the task body.
do
  local cleanup_count=0
  local body_reason,outcome_reason=fibers.run(function()
    local parent=perform(Scope.new_op())
    local t=perform(parent:spawn_op(function(work,self)
      local r=perform(work:new_ownable_op(function() cleanup_count=cleanup_count+1 end))
      local reason=perform(self:cancelled_op())
      return reason,work,r
    end))
    assert(perform(t:request_cancel_op('cancel-with-resource'))==true)
    local body_ok,reason,work,r=perform(t:body_result_op())
    assert(body_ok)
    local premature=perform(t:outcome_op():map(function() return true end):or_else(Op.always(false)))
    assert(premature==false,'cancellation must not discharge work-scope custody')
    assert(work:retire(r,'after-cancel')==true)
    local done,out=perform(t:outcome_op())
    assert(done)
    return reason,out
  end)
  eq(body_reason,'cancel-with-resource'); eq(outcome_reason,'cancel-with-resource'); eq(cleanup_count,1)
end

print('PASS task',n,'assertions')
