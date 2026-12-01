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
  local b=W.builder(); b:membrane(nil,'section completion'); local world=b:finish()
  return {u=u,world=world,note_work=function(kind,n) work[kind]=(work[kind] or 0)+(n or 1) end}
end

-- The Action centre invokes one section law; it does not permute N compact operations.
do
  local Protocol={}
  local resource={}
  function Protocol.initial_state() return 0 end
  function Protocol.complete_section(_,parent,actions,emit)
    local results={}
    for _,a in ipairs(actions) do results[a]={n=1,true} end
    emit(parent+#actions,results)
  end
  local function compact()
    return Op._protocol(nil,{action=function() return {protocol=Protocol,resource=resource} end})
  end
  local items={}
  for i=1,8 do items[i]=compact() end
  local work={}
  local hs=Action.outcomes(context(work),Op.each(items))
  eq(#hs,1); eq(work.compact_groups,1); eq(work.section_actions,8); eq(work.compact_completions,1)
  eq(work.compact_steps,nil,'generic compact permutation work survived section completion')
end

-- The new compact facilities no longer expose the transitional stepping seam.
do
  for _,name in ipairs({'src/fibers/channel.lua','src/fibers/mailbox.lua','src/fibers/action.lua'}) do
    local f=assert(io.open(name,'rb')); local text=f:read('*a'); f:close()
    ok(not text:find('action_step',1,true),name..' retained action_step')
    ok(not text:find('action_finish',1,true),name..' retained action_finish')
  end
end

print('PASS section completion',assertions,'assertions')
