package.path='./src/?.lua;./src/?/init.lua;'..package.path

local fibers=require('fibers')
local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local perform=require('fibers.perform')
local Action=require('fibers.action')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end

-- Minimal leaves preserve packed values, including nils, and never is exact
-- absence rather than a distinguished successful value.
do
  local hs=Action.outcomes({},Op.always(nil,'x',false))
  eq(#hs,1); eq(hs[1].values.n,3); eq(hs[1].values[1],nil); eq(hs[1].values[2],'x'); eq(hs[1].values[3],false)
  eq(#Action.outcomes({},Op.never()),0)
end

-- Choice enumerates alternatives; Question uses the same walk and merely stops
-- at the first proof. There is no second evaluator for run-to-answer search.
do
  local op=Op.choice(Op.never(),Op.always('a'),Op.always('b'))
  local hs=Action.outcomes({},op); eq(#hs,2); eq(hs[1].values[1],'a'); eq(hs[2].values[1],'b')
  local q=Action.question({},op); local k,h=q:step(); eq(k,'Hit'); eq(h.values[1],'a')
  local k2,h2=q:step(); eq(k2,'Hit'); eq(h2,h,'terminal Question evidence must be retained')
end

-- and_then is one transaction and exposes only the suffix result.  Failed
-- prefixes/suffixes backtrack through ordinary recursion without committing a
-- prefix or manufacturing a special series executor.
do
  local op=Op.choice(Op.never(),Op.always('prefix'))
    :and_then(Op.choice(Op.never(),Op.always('done'),Op.always('also')))
  local hs=Action.outcomes({},op); eq(#hs,2); eq(hs[1].values[1],'done'); eq(hs[2].values[1],'also')
end

-- Left-associated authority-free sequencing is now one pure residual node.
-- This remains structural normalisation rather than a cardinality executor.
do
  local n=128
  local op=Op.always(0)
  for i=1,n do op=op:and_then(Op.always(i)) end
  local c=Action.compile(op); eq(c.root.kind,'pure')
  local hs=Action.outcomes({},op); eq(#hs,1); eq(hs[1].values[1],n)
end

print('PASS action algebra',assertions,'assertions')
