package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Channel=require('fibers.channel')
local Universe=require('fibers.universe')
local W=require('worlds')

local assertions=0
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function context(work)
  local u=Universe.new(); local b=W.builder(); b:membrane(nil,'dependencies')
  return {u=u,world=b:finish(),note_work=function(k,n) work[k]=(work[k] or 0)+(n or 1) end}
end

-- A direct zero-capacity pair is connected from its declared hard dependency;
-- neither side is first proved as an impossible solo action.
do
  local work={}; local ch=Channel.new(0)
  local kind,selection=Action.waiting_question(context(work),{
    {op=ch:put_op('x')},{op=ch:get_op()},
  }):step()
  eq(kind,'Hit'); eq(#selection.participants,2)
  eq(work.coalitions,1,'rendezvous still used failed solo coalitions')
  eq(work.compact_groups,1,'rendezvous protocol was probed before the recruited pair')
  eq(work.dependency_prerecruits,1)
end

-- Unrelated hard demands are not combined merely because both are rendezvous
-- operations: resource identity is part of the offer/demand key.
do
  local work={}; local a,b=Channel.new(0),Channel.new(0)
  local kind=Action.waiting_question(context(work),{{op=a:put_op(1)},{op=b:get_op()}}):step()
  eq(kind,'Refuted'); eq(work.coalitions,nil); eq(work.compact_groups,nil)
end

-- Alternative syntax is deliberately not pre-bound. It retains the ordinary
-- strong-preference/dynamic-recruitment semantics instead of claiming a hard
-- dependency from one branch.
do
  local work={}; local ch=Channel.new(0)
  local op=ch:get_op():or_else(Op.always('fallback'))
  local kind,selection=Action.waiting_question(context(work),{{op=op}}):step()
  eq(kind,'Hit'); eq(selection.hit.participant_values[1][1],'fallback')
  ok((work.coalitions or 0)>=1); eq(work.dependency_prerecruits,nil)
end

print('PASS dependencies',assertions,'assertions')
