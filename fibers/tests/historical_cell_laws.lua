-- Behavioural ports of historical tests/resources/test_cell.lua.
package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Op=require('fibers.op')
local Cell=require('fibers.cell')
local Channel=require('fibers.channel')
local Runtime=require('fibers.runtime')
local fibers=require('fibers')
local perform=require('fibers.perform')
local n=0
local function eq(a,b,msg) n=n+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(v,msg) n=n+1; assert(v,msg or 'assertion failed') end
local function rejected(fn,needle)
  local good,err=pcall(fn)
  eq(good,false)
  ok(tostring(err):find(needle,1,true),tostring(err))
end
local function drain(rt,max)
  for i=1,max or 100 do
    local st=rt:run()
    if st.tag=='idle' or st.tag=='quiescent' then return st end
  end
  error('historical Cell law drive exhausted')
end

-- Constructor and result exposure copy ordinary tables. Aliasing cannot alter
-- committed state without an Op (old managed_values_capture_and_expose_tables).
do
  local input={state='idle',nested={count=1}}
  local c=Cell.new(input)
  input.nested.count=100
  local a,b=fibers.run(function()
    local first=perform(c:read_op())
    first.nested.count=50
    return first,perform(c:read_op())
  end)
  eq(a.nested.count,50)
  eq(b.nested.count,1)
end

-- A write/expect captures its input at Op-construction, not commit time.
do
  local got,matched=fibers.run(function()
    local c=Cell.new({value=0})
    local intended={value=4}
    local write=c:write_op(intended)
    intended.value=99
    perform(write)
    local expectation={value=4}
    local check=c:expect_op(expectation)
    expectation.value=100
    return perform(c:read_op()),perform(check)
  end)
  eq(got.value,4); eq(matched,true)
end

-- Mutating the value supplied to a speculative wait predicate cannot change
-- either the observed answer or committed authority.
do
  local observed,unchanged=fibers.run(function()
    local c=Cell.new({ready=true,nested={count=1}})
    local seen=perform(c:wait_until_op(function(v)
      v.ready=false; v.nested.count=50; return true
    end))
    return seen,perform(c:read_op())
  end)
  eq(observed.ready,true); eq(observed.nested.count,1)
  eq(unchanged.ready,true); eq(unchanged.nested.count,1)
end

-- Historical alias_mutation_cannot_change_certified_fallback: negative
-- evidence cannot be invalidated by mutating an external Lua table.
do
  local source={gate={ready=false}}
  local expected={gate={ready=true}}
  local c=Cell.new(source)
  local preferred=c:expect_op(expected):and_then(Op.always('primary'))
  local action=preferred:or_else(Op.always('fallback'))
  source.gate.ready=true; expected.gate.ready=false
  local picked,still=fibers.run(function()
    local exposed=perform(c:read_op()); exposed.gate.ready=true
    return perform(action),perform(c:read_op())
  end)
  eq(picked,'fallback'); eq(still.gate.ready,false)
end

-- Nil remains a legal authoritative value, not a missing Cell.
do
  local yes,after=fibers.run(function()
    local c=Cell.new(nil)
    return perform(c:expect_op(nil)),perform(c:read_op())
  end)
  eq(yes,true); eq(after,nil)
end

-- Sequential replacement observes staged state; a losing suffix rolls back
-- the entire candidate, including more than one attempted replacement.
do
  local committed,result,after=fibers.run(function()
    local c=Cell.new(0)
    local initial=perform(c:write_op(1):and_then(c:write_op(2)))
    local fallback=perform(c:write_op(3):and_then(c:write_op(4)):and_then(Op.never())
      :or_else(Op.always('fallback')))
    return initial,fallback,perform(c:read_op())
  end)
  eq(committed,true); eq(result,'fallback'); eq(after,2)
end

-- Shared waiters must be re-evaluated as independent occurrences after each
-- actual replacement, rather than collapsing into the same state slot.
do
  local rt=Runtime.new(); local c=Cell.new(0); local barrier=Channel.new()
  local first,second
  rt:spawn_raw(function()
    first=perform(c:wait_until_op(function(v)return v>=1 end))
    perform(barrier:put_op(true))
  end)
  rt:spawn_raw(function() second=perform(c:wait_until_op(function(v)return v>=2 end)) end)
  rt:spawn_raw(function()
    perform(c:write_op(1)); perform(barrier:get_op()); perform(c:write_op(2))
  end)
  eq(drain(rt).tag,'idle'); eq(first,1); eq(second,2)
end

-- Old malformed managed-value cases, adapted to current error vocabulary.
do
  rejected(function() Cell.new({callback=function() end}) end,'function')
  rejected(function() Cell.new(setmetatable({x=1},{})) end,'metatable')
  local cycle={};cycle.self=cycle
  rejected(function()Cell.new(cycle)end,'cycle')
  local common={x=1}
  rejected(function()Cell.new({a=common,b=common})end,'shared table')
  rejected(function()Cell.new({[{}]=true})end,'table key')
  rejected(function()Cell.new(0):write_op({bad=coroutine.create(function()end)})end,'thread')
end

print('PASS historical Cell laws',n,'assertions')
