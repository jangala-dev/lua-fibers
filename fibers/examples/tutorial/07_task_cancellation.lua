-- Cancellation is a composable request; a cooperative worker observes it.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local Channel=require('fibers.channel')
run(function()
  local gate=Channel.new()
  local planner=fibers.spawn(function(_,self)
    return fibers.perform(Op.choice(
      self:cancel_requested_op():map(function(reason) return 'stopped: '..reason end),
      gate:get_op():map(function() return 'approved' end)))
  end)
  assert(planner:request_cancel('emergency stop'))
  assert(planner:await()=='stopped: emergency stop')
end)
print('07 cooperative task cancellation: ok')
