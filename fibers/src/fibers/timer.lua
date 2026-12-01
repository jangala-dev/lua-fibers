local Host=require('fibers.host')
local Op=require('fibers.op')
local perform=require('fibers.perform')
local Direct=require('fibers.internal.direct')

local M={}
local NOW={}

function M.now_op()
  return Host.await_op({kind='now'},NOW):map(function(observation) return observation.at end)
end

function M.at_op(deadline)
  assert(type(deadline)=='number','numeric deadline required')
  return Host.await_op({kind='timer',at=deadline},deadline):map(function(observation)
    return observation.at or deadline
  end)
end

function M.sleep_op(seconds)
  assert(type(seconds)=='number' and seconds>=0,'sleep_op expects non-negative seconds')
  return M.now_op():and_then(Op.guard(function(now) return M.at_op(now+seconds) end))
end

function M.now() return perform(M.now_op()) end
Direct.install_static(M,{'at','sleep'})
return M
