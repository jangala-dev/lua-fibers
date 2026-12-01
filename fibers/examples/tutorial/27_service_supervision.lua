-- Service coordinator selects shutdown and requests cooperative Task exit.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local Timer=require('fibers.timer')
local Channel=require('fibers.channel')
run(function()
  local shutdown=Channel.new()
  local commands=Channel.new()
  local engine=fibers.spawn(function(_,task)
    local result=fibers.perform(Op.choice(
      commands:get_op(),
      task:cancel_requested_op():map(function() return 'cancelled' end)))
    return result
  end)
  local operator=fibers.spawn(function()
    fibers.perform(Timer.sleep_op(0.003))
    shutdown:put('maintenance')
  end)
  local selected,why=fibers.perform(Op.named_choice({
    engine_exit=engine:outcome_op(),shutdown=shutdown:get_op()}))
  assert(selected=='shutdown' and why=='maintenance')
  assert(engine:request_cancel('maintenance'))
  assert(engine:await()=='cancelled')
  operator:await()
end)
print('27 service supervision: ok')
