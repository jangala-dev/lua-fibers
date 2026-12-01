-- Absolute deadlines must not restart at each stage.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local Timer=require('fibers.timer')
run(function()
  local deadline=Timer.now()+0.02
  local stage1=fibers.perform(Op.named_choice({
    ready=Timer.sleep_op(0.002),timeout=Timer.at_op(deadline)}))
  local stage2=fibers.perform(Op.named_choice({
    ready=Timer.sleep_op(0.04),timeout=Timer.at_op(deadline)}))
  assert(stage1=='ready' and stage2=='timeout')
end)
print('26 shared deadline: ok')
