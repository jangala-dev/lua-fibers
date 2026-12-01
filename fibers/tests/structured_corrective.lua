local fibers=require('fibers')
local Scope=require('fibers.scope')
local Op=require('fibers.op')
local Channel=require('fibers.channel')
local perform=fibers.perform
local assertions=0
local function check(value,msg)
  assertions=assertions+1
  assert(value,msg or 'expected true')
end
local function equal(actual,expected)
  assertions=assertions+1
  assert(actual==expected,tostring(actual)..' ~= '..tostring(expected))
end

-- A Task handle provides observation, not authority to acknowledge a failure
-- belonging to a different Scope. The owning Scope is an explicit capability.
equal(fibers.run(function()
  local owner=perform(Scope.new_op())
  local task=perform(owner:spawn_op(function() error('protected failure') end))
  local success,reason=perform(task:outcome_op())
  equal(success,false)
  check(tostring(reason):find('protected failure',1,true))

  local denied=fibers.scope(function()
    equal(perform(task:outcome_op()),false)
    return perform(task:take_outcome_op():or_else(Op.always('no authority')))
  end)
  equal(denied,'no authority')
  local reported,why=perform(owner:failure_op())
  equal(reported,task)
  check(tostring(why):find('protected failure',1,true))

  local valid=pcall(function() task:take_outcome_op(false) end)
  equal(valid,false)
  -- Deliberately using the owner's Scope capability permits delegation.
  local took,err=perform(task:take_outcome_op(owner))
  equal(took,false)
  check(tostring(err):find('protected failure',1,true))
  local again=perform(owner:failure_op():or_else(Op.always('acknowledged')))
  equal(again,'acknowledged')
  perform(owner:seal_op())
  check(perform(owner:settle_op()))
  return 'protected'
end),'protected')

-- Authority follows transactional custody, not the spawning Scope.
fibers.run(function(root)
  local original=perform(Scope.new_op())
  local gate=Channel.new()
  local task=perform(original:spawn_op(function()
    perform(gate:get_op())
    error('moved failure')
  end))
  perform(Op.together({original:offer_op(task,root),root:accept_op()}))
  perform(gate:put_op('go'))
  equal(perform(task:outcome_op()),false)
  equal(perform(task:take_outcome_op(original):or_else(Op.always('not custodian'))),'not custodian')
  equal(perform(task:take_outcome_op()),false)
  equal(perform(root:failure_op():or_else(Op.always('already handled'))),'already handled')
  perform(original:seal_op())
  check(perform(original:settle_op()))
end)

-- Persistent root cleanup errors remain diagnostic without falsely settling.
local success,err=pcall(function()
  fibers.run(function(scope)
    perform(scope:new_ownable_op(function() return nil,'intentional close failure' end))
  end)
end)
equal(success,false)
check(tostring(err):find('intentional close failure',1,true),tostring(err))
check(tostring(err):find('custody unsettled',1,true),tostring(err))
check(tostring(err):find('quiescent',1,true),tostring(err))

-- On abnormal exit, cancellation and resource retirement precede waiting for
-- children, so a child's shutdown dependency on an enclosing resource can run.
local cancelled,closed,joined=false,false,false
fibers.run(function()
  local passed,why=pcall(function()
    fibers.scope(function(scope)
      local gate=Channel.new()
      perform(scope:spawn_op(function(_,task)
        perform(task:cancel_requested_op())
        cancelled=true
        equal(perform(gate:get_op()),'closed')
        joined=true
      end))
      perform(scope:new_ownable_op(function()
        closed=true
        perform(gate:put_op('closed'))
        return true
      end))
      error('shutdown requested')
    end)
  end)
  equal(passed,false)
  check(tostring(why):find('shutdown requested',1,true))
end)
check(cancelled and closed and joined,'abnormal shutdown must close before joining')

-- Normal exit still lets children use their enclosing Scope's resource.
local retired=false
fibers.run(function()
  fibers.scope(function(scope)
    local object={}
    perform(scope:admit_op(object,function() retired=true end))
    perform(scope:spawn_op(function()
      check(not retired,'resource retired while normal child work was running')
      return 'done'
    end))
  end)
end)
check(retired)

-- Short task churn: consumed failures neither leak reports nor double-ack.
local function count_role_op(name)
  local W=require('worlds')
  return Op._protocol(function(_,_,_,u,_,w)
    local role,count=u:role(name),0
    for _,s in ipairs(w:egress()) do
      if W.points(s)[1]==role then count=count+1 end
    end
    return {u:value(count)}
  end)
end
fibers.run(function()
  for i=1,6 do
    local task=fibers.spawn(function() error('handled churn '..i) end)
    local done=perform(task:take_outcome_op())
    equal(done,false)
    equal(perform(count_role_op('TASK_FAILURE')),0)
  end
  equal(perform(count_role_op('TASK_OUTCOME')),0)
end)

print('PASS structured corrective',assertions,'assertions')
