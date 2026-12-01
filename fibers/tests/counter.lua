local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Counter=require('fibers.counter')

local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end
local function found(rt,m) eq(rt:run().tag,'found',m) end

-- Constructors enforce integer ranges; bounded counters begin full.
do
  ok(Counter.new()); ok(Counter.new(3)); ok(Counter.range(0,-2,2)); ok(Counter.bounded(3))
  eq(pcall(function() Counter.new(-1) end),false)
  eq(pcall(function() Counter.range(3,0,2) end),false)
  eq(pcall(function() Counter.range(0,2,1) end),false)
  eq(pcall(function() Counter.bounded(-1) end),false)
end

do
  local rt=Runtime.new(); local c=Counter.bounded(2); local a,b,curr
  rt:spawn_raw(function()
    a=perform(c:take_op())
    b=perform(c:give_op())
    curr=perform(c:read_op())
  end)
  found(rt); eq(a,true)
  found(rt); eq(b,true)
  found(rt); eq(curr,2)
end

-- Unordered deltas commute and merge additively.
do
  local rt=Runtime.new(); local c=Counter.range(5,0,20); local rows,value
  rt:spawn_raw(function()
    rows=perform(Op.each({c:adjust_op(3),c:adjust_op(-2),c:give_op(4)}))
    value=perform(c:read_op())
  end)
  found(rt); eq(rows[1][1],true); eq(rows[2][1],true); eq(rows[3][1],true)
  found(rt); eq(value,10)
end

-- Complete-world bounds reject combinations which are individually plausible.
do
  local rt=Runtime.new(); local c=Counter.range(1,0,2); local result,value
  rt:spawn_raw(function()
    result=perform(Op.each({c:take_op(),c:take_op()}):or_else(Op.always('bounded')))
    value=perform(c:read_op())
  end)
  found(rt); eq(result,'bounded')
  found(rt); eq(value,1)
end

-- each cannot borrow sibling supply; together may use a give to support a take.
do
  local rt=Runtime.new(); local c=Counter.range(0,0,1); local isolated,joint,value
  rt:spawn_raw(function()
    isolated=perform(Op.each({c:give_op(),c:take_op()}):or_else(Op.always('isolated')))
    joint=perform(Op.together({c:give_op(),c:take_op()}))
    value=perform(c:read_op())
  end)
  found(rt); eq(isolated,'isolated')
  found(rt); eq(joint[1][1],true); eq(joint[2][1],true)
  found(rt); eq(value,0)
end

-- The symmetric maximum-bound case also requires together support.
do
  local rt=Runtime.new(); local c=Counter.range(1,0,1); local isolated,joint,value
  rt:spawn_raw(function()
    isolated=perform(Op.each({c:give_op(),c:take_op()}):or_else(Op.always('isolated')))
    joint=perform(Op.together({c:give_op(),c:take_op()}))
    value=perform(c:read_op())
  end)
  found(rt); eq(isolated,'isolated')
  found(rt); eq(joint[1][1],true); eq(joint[2][1],true)
  found(rt); eq(value,1)
end

-- Predicates can receive explicit directional support under together, not each.
do
  local rt=Runtime.new(); local c=Counter.range(0,0,2); local isolated,joint,after
  rt:spawn_raw(function()
    isolated=perform(Op.each({c:give_op(),c:at_least_op(1)}):or_else(Op.always('isolated')))
    joint=perform(Op.together({c:give_op(),c:at_least_op(1)}))
    after=perform(c:read_op())
  end)
  found(rt); eq(isolated,'isolated')
  found(rt); eq(joint[1][1],true); eq(joint[2][1],1)
  found(rt); eq(after,1)
end

-- Reads remain at their causal point; and_then observes a staged delta.
do
  local rt=Runtime.new(); local c=Counter.range(2,0,5); local rows,after
  rt:spawn_raw(function()
    rows=perform(Op.each({c:give_op(),c:read_op()}))
    after=perform(c:give_op():and_then(c:read_op()))
  end)
  found(rt); eq(rows[1][1],true); eq(rows[2][1],2)
  found(rt); eq(after,4)
end

-- Threshold vocabulary observes the relevant value and zero is ordinary equality.
do
  local rt=Runtime.new(); local c=Counter.range(2,-2,4); local a,b,d,z
  rt:spawn_raw(function()
    a=perform(c:at_least_op(2)); b=perform(c:at_most_op(2)); d=perform(c:equal_op(2))
    perform(c:adjust_op(-2)); z=perform(c:zero_op())
  end)
  found(rt); eq(a,2)
  found(rt); eq(b,2)
  found(rt); eq(d,2)
  found(rt)
  found(rt); eq(z,0)
end

-- A losing larger transaction leaves the quantity unchanged.
do
  local rt=Runtime.new(); local c=Counter.new(1); local lost,value
  rt:spawn_raw(function()
    lost=perform(c:give_op(3):and_then(Op.never()):or_else(Op.always('lost')))
    value=perform(c:read_op())
  end)
  found(rt); eq(lost,'lost')
  found(rt); eq(value,1)
end

print('PASS counter',n,'assertions')
