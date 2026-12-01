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
  local u=Universe.new(); local b=W.builder(); b:membrane(nil,'dependency closure')
  return {u=u,world=b:finish(),note_work=function(k,n) work[k]=(work[k] or 0)+(n or 1) end}
end

-- Unrelated waiters are proved only as solos: no participant powerset exists.
do
  local work={}; local ps={}
  for i=1,12 do ps[i]={op=Op.never()} end
  local kind=Action.waiting_question(context(work),ps):step()
  eq(kind,'Refuted'); eq(work.coalitions,12)
  eq(work.recruitments,nil); eq(work.recruitment_checks,nil)
end

-- One actual blocked rendezvous recruits its possible peer, not unrelated waiters.
do
  local work={}; local ch=Channel.new(0); local ps={{op=ch:get_op()},{op=ch:put_op('x')}}
  for i=1,10 do ps[#ps+1]={op=Op.never()} end
  local kind,selection=Action.waiting_question(context(work),ps):step()
  eq(kind,'Hit'); eq(#selection.participants,2)
  ok((work.dependency_prerecruits or 0)>=1,'rendezvous pair was not dependency-seeded')
  ok((work.coalitions or 0)<=11,'rendezvous search grew with unrelated coalition subsets')
  ok((work.recruitment_checks or 0)<=2,'rendezvous recruitment scanned unrelated waiters')
end

-- Dependency closure can grow through a newly exposed later frontier.
do
  local work={}; local a,b=Channel.new(0),Channel.new(0)
  local ps={
    {op=a:get_op():and_then(b:put_op('bridge'))},
    {op=a:put_op('start')},
    {op=b:get_op()},
  }
  local kind,selection=Action.waiting_question(context(work),ps):step()
  eq(kind,'Hit'); eq(#selection.participants,3)
  ok((work.recruitments or 0)>=2,'dependency chain did not recruit through later frontier')
end

-- Powerset machinery has disappeared from the clean Action centre.
do
  local f=assert(io.open('src/fibers/action.lua','rb')); local text=f:read('*a'); f:close()
  ok(not text:find('local function subsets',1,true),'participant powerset helper survived dependency closure')
end

print('PASS recruitment',assertions,'assertions')
