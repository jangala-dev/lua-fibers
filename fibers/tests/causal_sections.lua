package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Channel=require('fibers.channel')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end

local a,b,c=Channel.new(1),Channel.new(1),Channel.new(1)
local op=Op.each({
  a:put_op('a'),
  b:put_op('b'):and_then(c:put_op('c')),
})
local compiled=Action.compile(op)
local left=compiled.root.items[1]
local series=compiled.root.items[2]
local first,second=series.items[1],series.items[2]

eq(left.section,compiled.root.section,'product lane left its causal section')
ok(first.section~=second.section,'and_then did not create distinct causal sections')
eq(first.section.parent,compiled.root.section,'first ordered section lost parent section')
eq(second.section.parent,compiled.root.section,'second ordered section lost parent section')
eq(first.section.frame,second.section.frame,'ordered sibling sections lost shared frame')
eq(first.section.index,1,'first ordered section lost position')
eq(second.section.index,2,'second ordered section lost position')
ok(left.section~=second.section,'product sibling collapsed into ordered section')

-- Product operations share a section; together changes support, not causal sectioning.
local x=Action.compile(Op.together({a:put_op(1),b:put_op(2)}))
eq(x.root.items[1].section,x.root.items[2].section,'together lanes should share one causal section')
eq(x.root.items[1].section,x.root.items[2].section)

print('PASS causal sections',assertions,'assertions')
