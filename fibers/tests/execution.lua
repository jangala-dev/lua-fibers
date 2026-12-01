package.path='./src/?.lua;./src/?/init.lua;'..package.path

local fibers=require('fibers')
local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local perform=require('fibers.perform')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end

-- perform is meaningful only while Runtime is actively executing a fibre.
do
  local pass,err=pcall(function() perform(Op.always(true)) end)
  ok(not pass,'perform outside fibers.run must fail')
  ok(tostring(err):find('running fiber',1,true)~=nil,'outside-perform error must name the execution boundary')
end

-- The root fibre uses the ordinary perform boundary and sees the current Runtime.
do
  local seen_runtime
  local value=fibers.run(function()
    seen_runtime=fibers.current_runtime()
    return perform(Op.always('root'))
  end)
  eq(value,'root')
  ok(seen_runtime~=nil,'root execution must publish its current Runtime context')
end

-- Invalid values are rejected by the one boundary before anything is yielded.
do
  local pass,err=fibers.run(function()
    local ok0,err0=pcall(function() perform({}) end)
    perform(Op.always()) -- keep this Step-1 test on the existing runtime lifecycle
    return ok0,err0
  end)
  ok(not pass,'perform must reject non-Ops')
  ok(tostring(err):find('expects an Op',1,true)~=nil,'invalid-op error must come from perform boundary')
end

-- wrap/post code still runs after commit on the resumed fibre and may use the
-- same perform boundary recursively.
do
  local value=fibers.run(function()
    return perform(Op.always(4):wrap(function(x)
      return perform(Op.always(x+1))
    end))
  end)
  eq(value,5,'post-commit wrap must regain the ordinary perform boundary')
end

-- A raw coroutine yield is not another scheduler protocol.
do
  local rt=Runtime.new()
  rt:spawn_raw(function() coroutine.yield('not perform') end)
  local pass,err=pcall(function() rt:run() end)
  ok(not pass,'raw coroutine yield must be rejected')
  ok(tostring(err):find('yield only through perform',1,true)~=nil,'raw-yield rejection must name perform')
end

print('PASS execution',assertions,'assertions')
