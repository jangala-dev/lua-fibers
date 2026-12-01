package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Universe=require('fibers.universe')
local W=require('worlds')

local assertions=0
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end

local u=Universe.new(); local b=W.builder(); b:membrane(nil,'monotone preference'); local world=b:finish()
local work={}
local participants={}
for i=1,6 do
  participants[i]={op=Op.never():or_else(Op.always(i))}
end
local q=Action.waiting_question({u=u,world=world,note_work=function(k,n) work[k]=(work[k] or 0)+(n or 1) end},participants)
local kind,selection=q:step()
eq(kind,'Hit'); ok(selection and selection.hit)
eq(work.preference_rounds,2,'all globally refuted preferences should admit in one monotone transition')
eq(work.fallback_admissions,6)
eq(work.preference_shells,nil,'fallback-set shell enumeration survived')

-- Permission remains only permission: if a stronger branch becomes complete after
-- another fallback is admitted, it is retried and its own fallback stays unused.
do
  local ch=require('fibers.channel').new(0)
  local got
  local ps={
    {op=ch:get_op():or_else(Op.always('get-fallback'))},
    {op=Op.never():or_else(ch:put_op('preferred'))},
  }
  local q2=Action.waiting_question({u=u,world=world},ps)
  local k2,s2=q2:step()
  eq(k2,'Hit')
  local vals=s2.hit.participant_values
  -- The put participant must use its admitted fallback to expose the put; once it
  -- does, the get participant's preferred branch is retried and wins.
  local seen_get=false
  for _,v in ipairs(vals or {}) do if v[1]=='preferred' then seen_get=true end end
  ok(seen_get,'admitted fallback forced a now-viable preferred branch to lose')
end

print('PASS preference',assertions,'assertions')
