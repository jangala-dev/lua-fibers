package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Action=require('fibers.action')
local Op=require('fibers.op')
local Universe=require('fibers.universe')
local W=require('worlds')

local assertions=0
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end

local function context(work)
  local u=Universe.new(); local b=W.builder(); b:membrane(nil,'support fixed point')
  return {u=u,world=b:finish(),note_work=function(k,n) work[k]=(work[k] or 0)+(n or 1) end}
end

local Protocol={}
local resource={}
function Protocol.initial_state() return false end
function Protocol.may_support(a,b) return (a.name=='a' and (b.name=='b' or b.name=='cycle')) or (a.name=='b' and b.name=='c') or (a.name=='cycle' and b.name=='a') end
function Protocol.complete_section(_,parent,actions,emit)
  local results={}; for _,a in ipairs(actions) do results[a]={n=1,a.name} end
  local by={}; for _,a in ipairs(actions) do by[a.name]=a end
  local supports={}
  if by.a and by.b then supports[#supports+1]={from=by.a,to=by.b} end
  if by.b and by.c then supports[#supports+1]={from=by.b,to=by.c} end
  if by.cycle and by.a then supports[#supports+1]={from=by.cycle,to=by.a}; supports[#supports+1]={from=by.a,to=by.cycle} end
  emit(parent,results,supports)
end
local function item(name)
  return Op._protocol(nil,{action=function() return {protocol=Protocol,resource=resource,name=name} end})
end

-- Acyclic sibling support is grounded monotonically from dependency-free actions.
do
  local work={}
  local hs=Action.outcomes(context(work),Op.together(item('a'),item('b'),item('c')))
  eq(#hs,1); eq(hs[1].values[1][3][1],'c')
  eq(work.support_edges,2); ok((work.support_rounds or 0)>=1)
end

-- `each` supplies no sibling support, so the same claimed support edges are invalid.
do
  local hs=Action.outcomes(context({}),Op.each(item('a'),item('b'),item('c')))
  eq(#hs,0)
end

-- Circular positive justification is not a fixed point grounded in parent facts.
do
  local hs=Action.outcomes(context({}),Op.together(item('a'),item('cycle')))
  eq(#hs,0)
end

-- The Channel-specific cycle checker has been retired in favour of the shared rule.
do
  local f=assert(io.open('src/fibers/channel.lua','rb')); local text=f:read('*a'); f:close()
  ok(not text:find('acyclic_support',1,true),'Channel retained private support grounding')
end

print('PASS support',assertions,'assertions')
