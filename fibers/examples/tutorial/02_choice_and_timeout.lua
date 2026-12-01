-- Either a sensor message or a time limit may settle the decision.
local run = require('examples.support.run')
local fibers = require('fibers')
local Op = require('fibers.op')
local Timer = require('fibers.timer')
local Channel = require('fibers.channel')
local messages = Channel.new()
run(function()
  fibers.spawn(function()
    fibers.perform(Timer.sleep_op(0.03))
    messages:put('river sensor confirmed')
  end)
  local result = fibers.perform(Op.choice(
    messages:get_op(),
    Timer.sleep_op(0.005):map(function() return 'precautionary dispatch' end)))
  assert(result == 'precautionary dispatch')
  -- The worker is accountable, not cancelled by merely leaving this branch.
  assert(messages:get() == 'river sensor confirmed')
end)
print('02 choice and timeout: ok')
