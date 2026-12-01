package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local perform=require('fibers.perform')
local Channel=require('fibers.channel')
local Scope=require('fibers.scope')
local Timer=require('fibers.timer')
local FakeHost=require('fibers.host.fake')
local Action=require('fibers.action')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end

local function drive(rt,limit)
  for _=1,limit or 400 do
    local st=rt:run()
    if st.tag=='idle' or st.tag=='quiescent' then return st end
  end
  error('exact-protocol drive limit exhausted')
end

-- wrap is participant code after commit, not speculative Action code.
do
  local rt=Runtime.new({}); local result,side
  side=0
  rt:spawn_raw(function()
    result=perform(Op.always(2):wrap(function(x) side=side+1; return x+3 end))
  end)
  drive(rt)
  eq(result,5); eq(side,1)
end

do
  local rt=Runtime.new({}); local result,side
  side=0
  rt:spawn_raw(function()
    result=perform(Op.never():wrap(function() side=side+1; return 'wrong' end):or_else(Op.always('fallback')))
  end)
  drive(rt)
  eq(result,'fallback'); eq(side,0,'losing wrap executed')
end

-- Product post continuations preserve lane presentation.
do
  local rt=Runtime.new({}); local rows
  rt:spawn_raw(function()
    rows=perform(Op.each(
      Op.always(1):wrap(function(x) return x+10 end),
      Op.always(2)
    ))
  end)
  drive(rt)
  eq(rows[1][1],11); eq(rows[2][1],2)
end

-- Exact Scope protocols run through the rebuilt Action bridge.
do
  local rt=Runtime.new({}); local owns
  rt:spawn_raw(function()
    local scope=perform(Scope.new_op())
    local item={}
    perform(scope:admit_op(item))
    owns=perform(scope:owns_op(item))
  end)
  drive(rt)
  eq(owns,true)
end

-- Compact causal state is exactified before an exact descendant, then later
-- compact work continues against the prospective exact world.
do
  local rt=Runtime.new({}); local got
  rt:spawn_raw(function()
    local ch=Channel.new(1)
    got=perform(ch:put_op('staged'):and_then(Scope.new_op()):and_then(ch:get_op()))
  end)
  drive(rt)
  eq(got,'staged')
end

-- An unordered compact sibling is still included in the final exact world; it
-- is not allowed to become positive support for the exact sibling merely by
-- being materialised later.
do
  local rt=Runtime.new({}); local got
  rt:spawn_raw(function()
    local ch=Channel.new(1)
    local rows=perform(Op.each(ch:put_op('unordered'),Scope.new_op()))
    ok(rows[1][1]); ok(getmetatable(rows[2][1])==Scope)
    got=perform(ch:get_op())
  end)
  drive(rt)
  eq(got,'unordered')
end

-- Host interest/refutation and dynamic guard both stay on the rebuilt path.
do
  local host=FakeHost.new(3)
  local rt=Runtime.new({host=host}); local before,after
  rt:spawn_raw(function()
    before=perform(Timer.now_op())
    after=perform(Timer.sleep_op(2))
  end)
  drive(rt)
  eq(before,3); eq(after,5)
end

-- Task admission creates the Task coroutine only after exact commit; its body
-- and observation protocols then re-enter the same rebuilt Action judgement.
do
  local rt=Runtime.new({}); local body
  rt:spawn_raw(function()
    local scope=perform(Scope.new_op())
    local task=perform(scope:spawn_op(function() return 'ok',42 end))
    body={perform(task:body_result_op())}
  end)
  drive(rt,800)
  eq(body[1],true); eq(body[2],'ok'); eq(body[3],42)
end

-- The clean Step-6 path still has no Fibers Source or search-coroutine layer.
do
  for _,path in ipairs({'src/fibers/action.lua','src/fibers/geometry_protocol.lua'}) do
    local f=assert(io.open(path,'rb')); local text=f:read('*a'); f:close()
    ok(not text:find("require%(['\"]fibers%.source"),path..' imported Source')
    ok(not text:find('coroutine%.create'),path..' created a Fibers search coroutine')
  end
end

print('PASS exact protocols',assertions,'assertions')
