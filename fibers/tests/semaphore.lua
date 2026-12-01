local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Semaphore=require('fibers.semaphore')

local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function found(rt,m) eq(rt:run().tag,'found',m) end

-- Semaphore is only bounded Counter vocabulary.
do
  local rt=Runtime.new(); local s=Semaphore.new(2); local a,b,blocked,released,c
  rt:spawn_raw(function()
    a=perform(s:acquire_op()); b=perform(s:acquire_op())
    blocked=perform(s:acquire_op():or_else(Op.always('empty')))
    released=perform(s:release_op()); c=perform(s:acquire_op())
  end)
  found(rt); eq(a,true)
  found(rt); eq(b,true)
  found(rt); eq(blocked,'empty')
  found(rt); eq(released,true)
  found(rt); eq(c,true)
end

-- Counter together-support is inherited without a Semaphore-specific law.
do
  local rt=Runtime.new(); local s=Semaphore.new(1); local isolated,joint
  rt:spawn_raw(function()
    perform(s:acquire_op())
    isolated=perform(Op.each({s:release_op(),s:acquire_op()}):or_else(Op.always('isolated')))
    joint=perform(Op.together({s:release_op(),s:acquire_op()}))
  end)
  found(rt)
  found(rt); eq(isolated,'isolated')
  found(rt); eq(joint[1][1],true); eq(joint[2][1],true)
end

print('PASS semaphore',n,'assertions')
