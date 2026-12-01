package.path='./src/?.lua;./src/?/init.lua;'..package.path

local fibers=require('fibers')
local Op=require('fibers.op')
local perform=require('fibers.perform')
local Action=require('fibers.action')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end

-- Product presentation is the established Fibers row: one returned dense table,
-- each lane containing that lane's packed result. Nil preservation remains exact.
do
  for _,maker in ipairs{Op.each,Op.together} do
    local hs=Action.outcomes({},maker(Op.always('a',nil),Op.always(false,'b')))
    eq(#hs,1)
    local rows=hs[1].values[1]
    eq(hs[1].values.n,1); eq(#rows,2)
    eq(rows[1].n,2); eq(rows[1][1],'a'); eq(rows[1][2],nil)
    eq(rows[2].n,2); eq(rows[2][1],false); eq(rows[2][2],'b')
  end
end

-- All lanes are required. Empty products remain lawful empty products; any never
-- lane refutes the whole product.
do
  for _,maker in ipairs{Op.each,Op.together} do
    local empty=Action.outcomes({},maker())
    eq(#empty,1); eq(empty[1].values.n,1); eq(#empty[1].values[1],0)
    eq(#Action.outcomes({},maker(Op.always('x'),Op.never())),0)
  end
end

print('PASS action products',assertions,'assertions')
