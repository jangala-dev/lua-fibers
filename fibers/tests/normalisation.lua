package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Universe=require('fibers.universe')
local W=require('worlds')
local Channel=require('fibers.channel')

local assertions=0
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end

local function context(work)
  local u=Universe.new(); local owner=u:object({},'normalisation.owner')
  local b=W.builder(); local m=b:membrane(nil,'normalisation')
  local control=b:strand(m,{u:role('CONTROL'),owner},'control')
  return {u=u,world=b:finish(),control=control,owner=owner,
    note_work=function(k,n) work[k]=(work[k] or 0)+(n or 1) end}
end

-- Compilation collapses an authority-free subtree but does not execute user code.
do
  local calls=0
  local op=Op.each(
    Op.always(1):map(function(x) calls=calls+1; return x+1 end),
    Op.always(3):and_then(Op.always(4))
  )
  local c=Action.compile(op)
  eq(c.root.kind,'pure'); eq(#c.leaves,0); eq(calls,0,'pure map ran during compile')
  local q=Action.question(context({}),op)
  eq(calls,1,'pure map did not retain existing Question-construction timing')
  local k,h=q:step(100,100); eq(k,'Hit'); eq(calls,1)
  eq(h.values[1][1][1],2); eq(h.values[1][2][1],4)
end

-- A pure prefix in a mixed causal series collapses, but the protocol remains a
-- separate authority-bearing occurrence and retains the causal section split.
do
  local ch=Channel.new(1)
  local op=Op.always('ignored'):map(function(x) return x end):and_then(ch:put_op('x'))
  local c=Action.compile(op)
  eq(c.root.kind,'series'); eq(c.root.items[1].kind,'pure'); eq(c.root.items[2].kind,'protocol')
  ok(c.root.items[1].section~=c.root.items[2].section,'series causal sections collapsed')
end

-- Dynamic/alternative/post-commit syntax is deliberately not normalised.
do
  eq(Action.compile(Op.choice(Op.always(1),Op.always(2))).root.kind,'choice')
  eq(Action.compile(Op.guard(function() return Op.always(1) end)).root.kind,'guard')
  eq(Action.compile(Op.always(1):wrap(function(x) return x end)).root.kind,'wrap')
  eq(Action.compile(Op.always(1):or_else(Op.always(2))).root.kind,'or_else')
end

print('PASS normalisation',assertions,'assertions')
