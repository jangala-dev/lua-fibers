-- Reformulated: verify a complete committed plan before a host-facing wrap.
-- The old typed Effect.merge/plan API has no Fibers–Worlds equivalent.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local Cell=require('fibers.cell')
local desired=Cell.new({channel=1,power=1})
local applied={}
local function configure(channel,power)
  return desired:read_op():and_then(Op.guard(function(old)
    if channel>11 then return Op.never() end
    return desired:write_op({channel=channel,power=power})
      :map(function() return {channel=channel,power=power,old=old} end)
  end))
end
run(function()
  assert(fibers.perform(configure(6,4):and_then(Op.never())
    :or_else(Op.always('unchanged'))) == 'unchanged')
  assert(#applied==0 and desired:read().channel==1)
  local config=fibers.perform(configure(99,2):or_else(configure(11,3))
    :wrap(function(c) applied[#applied+1]=c; return c end))
  assert(config.channel==11 and config.power==3)
  assert(desired:read().channel==11 and #applied==1)
end)
print('13 validated committed effect: ok')
