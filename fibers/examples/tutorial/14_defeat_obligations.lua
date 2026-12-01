-- Reformulated: losing alternatives have no effect; cleanup is explicit custody.
-- There is no old on_defeat Effect attachment in Fibers–Worlds.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local retirements=0
run(function(scope)
  local trajectory=fibers.perform(scope:new_ownable_op(function()
    retirements=retirements+1
    return true
  end))
  local chosen=fibers.perform(Op.always('cautious route')
    :or_else(Op.always('high-speed route')))
  assert(chosen=='cautious route')
  assert(scope:retire(trajectory,'discard unused trajectory'))
end)
assert(retirements==1)
print('14 explicit defeat cleanup: ok')
