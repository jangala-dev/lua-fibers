package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Universe=require('fibers.universe')
local W=require('worlds')

local assertions=0
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end

local function context(work)
  local u=Universe.new()
  local b=W.builder(); b:membrane(nil,'work'); local world=b:finish()
  return {u=u,world=world,note_work=function(kind,n) work[kind]=(work[kind] or 0)+(n or 1) end}
end

-- Instrumentation is observational only: ordinary algebra remains unchanged.
do
  local work={}
  local hs=Action.outcomes(context(work),Op.each({Op.always(1),Op.always(2)}))
  eq(#hs,1); eq(hs[1].values[1][1][1],1); eq(hs[1].values[1][2][1],2)
  eq(work.node_activations,1,'pure residual should activate once')
  eq(work.pure_evaluations,1,'pure residual evaluation counter absent')
  eq(work.compact_steps,nil,'pure algebra must not report compact protocol work')
end

-- Waiting coalition enumeration is made visible without changing its law.
do
  local work={}
  local ctx=context(work)
  local participants={}
  for i=1,5 do participants[i]={op=Op.never()} end
  local q=Action.waiting_question(ctx,participants)
  local tag=q:step()
  eq(tag,'Refuted')
  eq(work.coalitions,5,'dependency closure should visit unrelated waiters only as solos')
  ok((work.preference_rounds or 0)>=1)
end

print('PASS instrumentation',assertions,'assertions')
