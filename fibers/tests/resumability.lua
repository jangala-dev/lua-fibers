package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Universe=require('fibers.universe')
local W=require('worlds')
local Scope=require('fibers.scope')

local assertions=0
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end

local function controlled_context(work)
  local u=Universe.new(); local owner=u:object({},'resumability.owner')
  local b=W.builder(); local m=b:membrane(nil,'retained question')
  local control=b:strand(m,{u:role('CONTROL'),owner},'control')
  return {u=u,world=b:finish(),control=control,owner=owner,
    note_work=function(k,n) work[k]=(work[k] or 0)+(n or 1) end}
end

-- Source construction can advance while semantic admission has no fuel, and is
-- retained rather than replayed on later scheduler passes.
do
  local work,calls={},0
  local q=Action.question(controlled_context(work),Op.guard(function()
    calls=calls+1
    return Op.always('retained')
  end))
  eq(q:step(100,0),'Unknown'); eq(calls,1)
  eq(q:step(100,0),'Unknown'); eq(calls,1,'guard replayed across Unknown')
  local k,h=q:step(100,1); eq(k,'Hit'); eq(h.values[1],'retained'); eq(calls,1)
end

-- A small search budget suspends the same DFS rather than rebuilding it.
do
  local q=Action.question(controlled_context({}),Op.choice(Op.always('a'),Op.always('b')))
  eq(q:step(1,100),'Unknown')
  local k,h=q:step(1,100); eq(k,'Hit'); eq(h.values[1],'a')
end

-- Exact Geometry owns a retained Worlds Question: zero query fuel may construct
-- the exact section, but cannot drain it or turn uncertainty into refutation.
do
  local work={}
  local q=Action.question(controlled_context(work),Scope.new_op())
  eq(q:step(100,0),'Unknown')
  eq(work.worlds_question_steps,nil,'zero exact fuel stepped Worlds')
  local k
  for _=1,200 do
    k=q:step(100,1)
    if k~='Unknown' then break end
  end
  eq(k,'Hit'); ok((work.worlds_question_steps or 0)>0,'retained exact Question never advanced')
end

-- Waiting-set discovery is itself retained under a one-unit source budget.
do
  local work={}; local ctx=controlled_context(work)
  local ps={}
  for i=1,8 do ps[i]={op=Op.never()} end
  local q=Action.waiting_question(ctx,ps)
  eq(q:step(1,100),'Unknown')
  local k
  for _=1,50 do k=q:step(1,100); if k~='Unknown' then break end end
  eq(k,'Refuted'); eq(work.coalitions,8,'retained waiting search repeated coalitions')
end

-- The clean evaluator has no recursive explore/search coroutine or Source seam.
do
  local f=assert(io.open('src/fibers/action.lua','rb')); local text=f:read('*a'); f:close()
  ok(not text:find('local explore',1,true),'recursive explore survived resumable search')
  ok(text:find("return 'Unknown'",1,true)~=nil,'retained Question does not expose Unknown')
end

print('PASS resumability',assertions,'assertions')
