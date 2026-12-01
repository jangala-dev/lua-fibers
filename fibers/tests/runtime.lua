package.path='./src/?.lua;./src/?/init.lua;'..package.path

local fibers=require('fibers')
local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local perform=require('fibers.perform')
local Scope=require('fibers.scope')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end

-- A root which never performs is still an ordinary fibre and may simply return.
do
  local a,b=fibers.run(function() return 'plain-root',42 end)
  eq(a,'plain-root'); eq(b,42)
end

-- Publication queues the resumed fibre; the outer scheduler drains it. A resumed
-- fibre may therefore submit its next request before run() returns, but a second
-- transaction is never committed in the same scheduler decision.
do
  local rt=Runtime.new(); local first,second
  rt:spawn_raw(function()
    first=perform(Op.always('one'))
    second=perform(Op.always('two'))
  end)
  eq(rt:run().tag,'found'); eq(first,'one'); eq(second,nil)
  eq(rt:run().tag,'found'); eq(second,'two')
  eq(rt:run().tag,'idle')
end

-- Task starts are queued by publication rather than recursively resumed inside
-- it. They nevertheless reach their first perform before the committing run()
-- returns, preserving the existing scheduler cadence.
do
  local rt=Runtime.new(); local child_started=false; local child_done=false; local root_done=false
  rt:spawn_raw(function()
    local scope=perform(Scope.new_op())
    local task=perform(scope:spawn_op(function()
      child_started=true
      perform(Op.always())
      child_done=true
      return 'child'
    end))
    local done,value=perform(task:outcome_op())
    root_done=done and value=='child'
  end)
  local guard=0
  while not root_done do
    guard=guard+1; assert(guard<50,'task ready-queue test stalled')
    local st=rt:run()
    ok(st.tag=='found' or st.tag=='pending','task ready-queue test made unexpected progress')
    if child_started then break end
  end
  ok(child_started,'committed task start was not drained from the ready queue')
  while not root_done do
    guard=guard+1; assert(guard<100,'task completion test stalled')
    local st=rt:run(); ok(st.tag=='found' or st.tag=='pending','task completion made unexpected progress')
  end
  ok(child_done); ok(root_done)
end

-- Completed fibres are compacted out of Runtime.fibers by the scheduler loop.
do
  local rt=Runtime.new(); local root=rt:spawn_raw(function() return true end)
  eq(rt:run().tag,'idle'); ok(root.returned and root.returned[1]); eq(#rt.fibers,0)
end

print('PASS runtime',assertions,'assertions')
