local fibers=require('fibers')
local Scope=require('fibers.scope')
local Op=require('fibers.op')
local Task=require('fibers.task')
local Channel=require('fibers.channel')
local perform=fibers.perform
local n=0
local function ok(x,msg) n=n+1; assert(x,msg or 'expected truthy') end
local function eq(x,y,msg) n=n+1; assert(x==y,msg or (tostring(x)..' ~= '..tostring(y))) end
local function fails(fn,text)
  local success,why=pcall(fn)
  eq(success,false)
  ok(tostring(why):find(text,1,true),tostring(why))
end

-- Unawaited failed child must fail a structured root.
fails(function()
  fibers.run(function()
    fibers.spawn(function() error('lost child failure') end)
    return 'apparently successful'
  end)
end,'lost child failure')

-- Pure observation does not consume the failure obligation.
fails(function()
  fibers.run(function()
    local t=fibers.spawn(function() error('observed but unhandled') end)
    local succeeded=perform(t:outcome_op())
    eq(succeeded,false)
  end)
end,'observed but unhandled')

-- Consuming the failed Task outcome is an explicit acknowledgment.
eq(fibers.run(function()
  local t=fibers.spawn(function() error('handled failure') end)
  local succeeded,why=perform(t:take_outcome_op())
  eq(succeeded,false)
  ok(tostring(why):find('handled failure',1,true))
  return 'handled'
end),'handled')

-- Non-consuming Scope observation and consuming acknowledgement are distinct.
eq(fibers.run(function()
  local child=fibers.spawn(function() error('scope failure') end)
  local t,reason=perform(fibers.current_scope():failure_op())
  eq(t,child)
  ok(tostring(reason):find('scope failure',1,true))
  local t2,reason2=perform(fibers.current_scope():take_failure_op())
  eq(t2,child); eq(reason2,reason)
  return 'scope handled'
end),'scope handled')

-- A failed larger transaction cannot acknowledge a Scope failure.
eq(fibers.run(function(scope)
  local child=fibers.spawn(function() error('surviving failure') end)
  perform(child:outcome_op())
  local lost=perform(scope:take_failure_op():and_then(Op.never())
    :or_else(Op.always('lost')))
  eq(lost,'lost')
  local t,err=perform(scope:take_failure_op())
  eq(t,child); ok(tostring(err):find('surviving failure',1,true))
  return 'preserved'
end),'preserved')

-- Multiple child failures are all surfaced, not one winner chosen by scheduler order.
fails(function()
  fibers.run(function()
    fibers.spawn(function() error('failure alpha') end)
    fibers.spawn(function() error('failure beta') end)
  end)
end,'failure alpha')
fails(function()
  fibers.run(function()
    fibers.spawn(function() error('failure alpha') end)
    fibers.spawn(function() error('failure beta') end)
  end)
end,'failure beta')

-- Structured lexical boundary closes untransferred resources on normal exit.
local object,closes={},{0}
fibers.run(function()
  fibers.scope(function(s)
    perform(s:admit_op(object,function() closes[1]=closes[1]+1 end))
    eq(perform(s:owns_op(object)),true)
  end)
end)
eq(closes[1],1)

-- Task work-Scope finalisation closes abandoned resource before complete outcome.
local closed=0
fibers.run(function()
  local task=fibers.spawn(function(work)
    perform(work:new_ownable_op(function() closed=closed+1 end))
    return 12
  end)
  local success,value=perform(task:take_outcome_op())
  eq(success,true); eq(value,12); eq(closed,1)
end)

-- Cleanup callback nil, err must not be interpreted as success.
local attempts=0
local recovered=fibers.run(function(parent)
  local did_close=false
  local result,err=pcall(function()
    fibers.scope({recovery_scope=parent},function(s)
      perform(s:new_ownable_op(function()
        attempts=attempts+1
        if attempts==1 then return nil,'nil-error close failure' end
        did_close=true
        return true
      end))
    end)
  end)
  eq(result,false); ok(tostring(err):find('nil-error close failure',1,true))
  -- The failed custody is transferred to parent before the nested boundary reports.
  eq(did_close,false)
  return 'recovery enabled'
end)
eq(recovered,'recovery enabled'); eq(attempts,2)

-- Task failing after body has completed still propagates to custodian.
fails(function()
  fibers.run(function()
    local parent=fibers.spawn(function(work)
      perform(work:spawn_op(function() error('nested unhandled failure') end))
      return 'parent returned'
    end)
    local done=perform(parent:outcome_op())
    eq(done,false)
  end)
end,'nested unhandled failure')

-- The last current custodian, not the spawning Scope, reports a failure.
fails(function()
  fibers.run(function(root)
    local first=perform(Scope.new_op())
    local gate=Channel.new()
    local task=perform(first:spawn_op(function()
      perform(gate:get_op())
      error('transferred child failure')
    end))
    perform(Op.together({first:offer_op(task,root),root:accept_op()}))
    perform(gate:put_op('go'))
  end)
end,'transferred child failure')

-- A body error requests cooperative cancellation of its still-running child.
local cancelled=false
fails(function()
  fibers.run(function()
    fibers.scope(function(scope)
      perform(scope:spawn_op(function(_,task)
        perform(task:cancel_requested_op())
        cancelled=true
      end))
      error('lexical body failed')
    end)
  end)
end,'lexical body failed')
eq(cancelled,true)

-- A resource with no remaining application reference is still reachable through
-- its exact custody Strand until its structured cleanup has run.
local collected=0
fibers.run(function()
  fibers.scope(function(scope)
    do
      local object={}
      perform(scope:admit_op(object,function() collected=collected+1 end))
    end
    collectgarbage('collect')
  end)
end)
eq(collected,1)

-- A Task can transfer a failed cleanup duty to an explicitly open recovery
-- Scope, and report the failure to a caller who consumes its outcome.
local worker_attempts=0
fibers.run(function(root)
  local task=fibers.spawn(function(work)
    perform(work:new_ownable_op(function()
      worker_attempts=worker_attempts+1
      if worker_attempts==1 then error('worker cleanup failed') end
    end))
    return 'body succeeded'
  end,{recovery_scope=root})
  local yes,err=perform(task:take_outcome_op())
  eq(yes,false); ok(tostring(err):find('worker cleanup failed',1,true))
end)
eq(worker_attempts,2)

-- A Task may be awaited with a consuming convenience without duplicate reporting.
eq(fibers.run(function()
  local t=fibers.spawn(function() return 'done' end)
  return t:await()
end),'done')

-- No failure obligation should be created by a defeated Task admission.
eq(fibers.run(function(scope)
  return perform(scope:spawn_op(function() error('should not start') end):and_then(Op.never())
    :or_else(Op.always('defeated')))
end),'defeated')

print('PASS structured',n,'assertions')
