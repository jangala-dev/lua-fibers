local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Cell=require('fibers.cell')

local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end
local function found(rt,m) eq(rt:run().tag,'found',m) end

-- Cell captures finite plain value trees and rejects identity-bearing object graphs.
do
  ok(Cell.new(nil)); ok(Cell.new(false)); ok(Cell.new(1)); ok(Cell.new('x')); ok(Cell.new({a=1,b={2}}))
  eq(pcall(function() Cell.new(function() end) end),false)
  eq(pcall(function() Cell.new(setmetatable({},{})) end),false)
  local cycle={}; cycle.self=cycle
  eq(pcall(function() Cell.new(cycle) end),false)
  local shared={}; eq(pcall(function() Cell.new({a=shared,b=shared}) end),false)
end

-- Ingress and egress are copied, so ordinary Lua mutation cannot change Cell authority.
do
  local input={name='kept',nested={n=1}}
  local c=Cell.new(input); input.name='mutated'; input.nested.n=9
  local rt=Runtime.new(); local first,second,third
  rt:spawn_raw(function()
    first=perform(c:read_op()); first.name='outside'; first.nested.n=7
    second=perform(c:read_op())
    local next_value={name='written',nested={n=2}}
    local write=c:write_op(next_value); next_value.name='changed after op'; next_value.nested.n=8
    perform(write); third=perform(c:read_op())
  end)
  found(rt); eq(first.name,'outside')
  found(rt); eq(second.name,'kept'); eq(second.nested.n,1)
  found(rt)
  found(rt); eq(third.name,'written'); eq(third.nested.n,2)
end

-- Read, replacement and causal observation use one authoritative value.
do
  local rt=Runtime.new(); local c=Cell.new('A'); local a,w,b
  rt:spawn_raw(function()
    a=perform(c:read_op())
    w=perform(c:write_op('B'))
    b=perform(c:read_op())
  end)
  found(rt); eq(a,'A')
  found(rt); eq(w,true)
  found(rt); eq(b,'B')
end

-- An unordered sibling read observes the common parent, not a sibling replacement.
do
  local rt=Runtime.new(); local c=Cell.new('old'); local rows,after
  rt:spawn_raw(function()
    rows=perform(Op.each({c:write_op('new'),c:read_op()}))
    after=perform(c:read_op())
  end)
  found(rt); eq(rows[1][1],true); eq(rows[2][1],'old')
  found(rt); eq(after,'new')
end

-- and_then places the read after replacement inside the complete transaction.
do
  local rt=Runtime.new(); local c=Cell.new('old'); local value
  rt:spawn_raw(function() value=perform(c:write_op('new'):and_then(c:read_op())) end)
  found(rt); eq(value,'new')
end

-- Equal unordered replacements merge; conflicting replacements have no coherent world.
do
  local rt=Runtime.new(); local c=Cell.new(0); local equal,conflict,after
  rt:spawn_raw(function()
    equal=perform(Op.each({c:write_op(1),c:write_op(1)}))
    conflict=perform(Op.together({c:write_op(2),c:write_op(3)}):or_else(Op.always('conflict')))
    after=perform(c:read_op())
  end)
  found(rt); eq(equal[1][1],true); eq(equal[2][1],true)
  found(rt); eq(conflict,'conflict')
  found(rt); eq(after,1)
end

-- Expect plus replacement gives compare-and-replace without a separate primitive.
do
  local rt=Runtime.new(); local c=Cell.new('v1'); local good,bad,after
  rt:spawn_raw(function()
    good=perform(c:expect_op('v1'):and_then(c:write_op('v2')))
    bad=perform(c:expect_op('v1'):and_then(c:write_op('lost')):or_else(Op.always('mismatch')))
    after=perform(c:read_op())
  end)
  found(rt); eq(good,true)
  found(rt); eq(bad,'mismatch')
  found(rt); eq(after,'v2')
end

-- wait_until and match are replayable observations of the value at their causal point.
do
  local rt=Runtime.new(); local c=Cell.new(4); local wait0,wait1,a,b
  rt:spawn_raw(function()
    wait0=perform(c:wait_until_op(function(v) return v>4 end):or_else(Op.always('waiting')))
    perform(c:write_op(5))
    wait1=perform(c:wait_until_op(function(v) return v>4 end))
    a,b=perform(c:match_op(function(v) return v==5,v*2,'matched' end))
  end)
  found(rt); eq(wait0,'waiting')
  found(rt)
  found(rt); eq(wait1,5)
  found(rt); eq(a,10); eq(b,'matched')
end

-- Cell deliberately has no positive sibling-supply law, even under together.
do
  local rt=Runtime.new(); local c=Cell.new('old'); local result,after
  rt:spawn_raw(function()
    result=perform(Op.together({c:write_op('new'),c:expect_op('new')}):or_else(Op.always('no support')))
    after=perform(c:read_op())
  end)
  found(rt); eq(result,'no support')
  found(rt); eq(after,'old')
end

-- A losing larger transaction leaves no replacement behind.
do
  local rt=Runtime.new(); local c=Cell.new('kept'); local lost,after
  rt:spawn_raw(function()
    lost=perform(c:write_op('lost'):and_then(Op.never()):or_else(Op.always('fallback')))
    after=perform(c:read_op())
  end)
  found(rt); eq(lost,'fallback')
  found(rt); eq(after,'kept')
end

print('PASS cell',n,'assertions')
