-- map is replayable; wrap is participant work after commitment.
-- The old typed Effect system is deliberately not restored.
local run=require('examples.support.run')
local fibers=require('fibers')
local Op=require('fibers.op')
local Cell=require('fibers.cell')
local state=Cell.new('quiet')
local alerts={}
run(function()
  local outcome=fibers.perform(state:write_op('alert')
    :map(function() return 'river response' end)
    :wrap(function(team)
      alerts[#alerts+1]='page '..team
      return team
    end))
  assert(outcome=='river response')
  assert(state:read()=='alert')
  assert(#alerts==1)
  local defeated=state:write_op('wrong'):and_then(Op.never())
    :wrap(function() alerts[#alerts+1]='wrong' end)
    :or_else(Op.always('not selected'))
  assert(fibers.perform(defeated)=='not selected')
  assert(#alerts==1 and state:read()=='alert')
end)
print('12 callback phases: ok')
