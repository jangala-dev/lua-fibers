local Action=require('fibers.action')
local Op=require('fibers.op')

local c=Action.compile_coalition({Op.always('a'),Op.always('b')})
assert(c.root==false,'coalition should not manufacture a programme root')
assert(#c.participant_roots==2)
assert(c.participant_roots[1].parent==false and c.participant_roots[2].parent==false)
assert(c.participant_roots[1].participant==1 and c.participant_roots[2].participant==2)

local t=Action.compile(Op.together(Op.guard(function() return Op.always(1) end),Op.always(2)))
assert(t.root.kind=='product' and t.root.mode=='together','programme products must remain syntax')

print('PASS coalition 7 assertions')
