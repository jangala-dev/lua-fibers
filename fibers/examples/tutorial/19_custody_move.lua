-- A mode transition and negotiated custody handover commit together.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Cell=require('fibers.cell')
local perform=fibers.perform
run(function()
  local cinematic=perform(Scope.new_op())
  local gameplay=perform(Scope.new_op())
  local camera=perform(cinematic:new_ownable_op(function() return true end))
  local mode=Cell.new('cinematic')
  local action=Op.together({
    mode:write_op('player'),
    cinematic:offer_op(camera,gameplay),
    gameplay:accept_op(function(x) return x.from==cinematic and x.item==camera end),
  })
  perform(action)
  assert(mode:read()=='player')
  assert(perform(gameplay:owns_op(camera)))
  assert(not perform(cinematic:owns_op(camera)))
  assert(gameplay:retire(camera,'scene complete'))
  perform(cinematic:seal_op()); perform(cinematic:settle_op())
  perform(gameplay:seal_op()); perform(gameplay:settle_op())
end)
print('19 custody transfer: ok')
