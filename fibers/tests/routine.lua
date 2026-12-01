local Fibers=require('fibers')
local Op=require('fibers.op')
local Routine=require('fibers.routine')
local Cell=require('fibers.cell')
local Scope=require('fibers.scope')
local perform=Fibers.perform
local n=0
local function eq(a,b) n=n+1; assert(a==b,tostring(a)..' ~= '..tostring(b)) end
local function truth(x) n=n+1; assert(x) end

-- Every await crosses a genuine commit; the continuation cannot run for a
-- losing alternative, and can itself construct further ordinary Ops.
Fibers.run(function()
  local cell=Cell.new(0)
  local called=0
  local routine=Routine.await(cell:write_op(1),function()
    called=called+1
    return Routine.await(cell:read_op(),function(value)
      return Routine.done('done',value,nil,'end')
    end)
  end)
  eq(called,0)
  local losing=perform(Op.always('preferred'):or_else(routine:step_op()))
  eq(losing,'preferred'); eq(called,0)
  local a,b,c,d=Routine.run(routine)
  eq(a,'done'); eq(b,1); eq(c,nil); eq(d,'end'); eq(called,1)
  truth(Routine.is_routine(routine)); eq(Routine.is_routine({}),false)
end)

-- An await is ordinary Op composition, including timeout and explicit
-- cancellation. The Routine owns no Task, Scope, coroutine or event loop.
Fibers.run(function()
  local scope=perform(Scope.new_op())
  local cell=Cell.new(false)
  local runner=Routine.await(cell:read_op(),function(value)
    return Routine.done(value)
  end)
  eq(Routine.run(runner),false)
  truth(perform(scope:seal_op())); truth(perform(scope:settle_op()))
end)

local success,error_message=pcall(function() Routine.await('not an Op',function() end) end)
eq(success,false)
truth(tostring(error_message):find('Op',1,true))
print('PASS routine',n,'assertions')
