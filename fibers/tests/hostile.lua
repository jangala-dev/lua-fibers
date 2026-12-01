local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Channel=require('fibers.channel')

local n=0
local function ok(v,m) n=n+1; assert(v,m or 'expected truthy') end
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function run_one(op,opts)
  local rt=Runtime.new(opts or {}); local values={n=0}
  rt:spawn_raw(function() values={n=select('#',perform(op)),perform(op)} end)
end
-- Preserve exact multiple results without evaluating perform twice.
run_one=function(op,opts)
  local rt=Runtime.new(opts or {}); local values={n=0}
  rt:spawn_raw(function()
    local function capture(...) values={n=select('#',...),...} end
    capture(perform(op))
  end)
  return rt:run(),values,rt
end

-- Internal sibling evidence opens a lane continuation.
do
  local ch=Channel.new(); local st,v=run_one(Op.together({
    ch:get_op():and_then(Op.guard(function(x)return Op.always('got:'..x)end)), ch:put_op('payload'),
  }))
  eq(st.tag,'found'); eq(v[1][1][1],'got:payload'); eq(v[1][2][1],true)
end

-- A returned wrap stays attached to its lane and runs once after commit.
do
  local ch=Channel.new(); local wrapped=0
  local st,v=run_one(Op.together({
    ch:get_op():and_then(Op.guard(function(x)
      return Op.always(x):wrap(function(y) wrapped=wrapped+1; return 'wrapped:'..y end)
    end)), ch:put_op('payload'),
  }))
  eq(st.tag,'found'); eq(v[1][1][1],'wrapped:payload'); eq(v[1][2][1],true); eq(wrapped,1)
end

-- Rejecting one exact sibling proof rejects that proof rather than committing a prefix.
do
  local ch=Channel.new(); local st,v=run_one(Op.together({
    ch:get_op():and_then(Op.guard(function(x) if x=='wanted' then return Op.always(x) end return Op.never() end)),
    ch:put_op('wrong'),
  }))
  eq(st.tag,'quiescent'); eq(v.n,0)
end

-- A lane continuation may introduce another rendezvous which closes externally.
do
  local rt=Runtime.new(); local inside,outside=Channel.new(),Channel.new(); local rows,sent
  rt:spawn_raw(function() rows=perform(Op.together({
    inside:get_op():and_then(Op.guard(function(x)return outside:get_op():map(function(y)return x..':'..y end)end)),
    inside:put_op('in'),
  })) end)
  rt:spawn_raw(function() sent=perform(outside:put_op('out')) end)
  eq(rt:run().tag,'found'); eq(rows[1][1],'in:out'); eq(rows[2][1],true); eq(sent,true)
end

-- Nested products complete inside-out while preserving nested row shape.
do
  local ch=Channel.new(); local st,v=run_one(Op.together({
    Op.together({
      ch:get_op():and_then(Op.guard(function(x)return Op.always('inner:'..x)end)), ch:put_op('payload'),
    }),
    Op.always('outer'),
  }))
  eq(st.tag,'found'); local outer=v[1]; local inner=outer[1][1]
  eq(inner[1][1],'inner:payload'); eq(inner[2][1],true); eq(outer[2][1],'outer')
end

-- each allows external completion but not dynamic sibling visibility.
do
  local rt=Runtime.new(); local ch=Channel.new(); local rows,sent
  rt:spawn_raw(function() rows=perform(Op.each({
    ch:get_op():and_then(Op.guard(function(x)return Op.always('got:'..x)end)), Op.always('side'),
  })) end)
  rt:spawn_raw(function() sent=perform(ch:put_op('payload')) end)
  eq(rt:run().tag,'found'); eq(rows[1][1],'got:payload'); eq(rows[2][1],'side'); eq(sent,true)

  ch=Channel.new(); st=run_one(Op.each({Op.guard(function() return ch:put_op('dynamic') end),ch:get_op()}))
  eq(st.tag,'quiescent','dynamic sibling supply must not pierce each isolation')
end

-- Several deferred each lanes retain independent control chains.
do
  local rt=Runtime.new(); local a,b=Channel.new(),Channel.new(); local rows,sa,sb
  rt:spawn_raw(function() rows=perform(Op.each({
    a:get_op():and_then(Op.guard(function(x)return Op.always('A:'..x)end)),
    b:get_op():and_then(Op.guard(function(x)return Op.always('B:'..x)end)),
  })) end)
  rt:spawn_raw(function() sa=perform(a:put_op('one')) end)
  rt:spawn_raw(function() sb=perform(b:put_op('two')) end)
  eq(rt:run().tag,'found'); eq(rows[1][1],'A:one'); eq(rows[2][1],'B:two'); eq(sa,true); eq(sb,true)
end

-- Dynamic supply is visible under together.
do
  local ch=Channel.new(); local st,v=run_one(Op.together({Op.guard(function() return ch:put_op('dynamic') end),ch:get_op()}))
  eq(st.tag,'found'); eq(v[1][1][1],true); eq(v[1][2][1],'dynamic')
end

-- Outer transforms wait for dynamic product finalisation.
do
  local ch=Channel.new(); local st,v=run_one(Op.together({
    ch:get_op():and_then(Op.guard(function(x)return Op.always(x..'!')end)), ch:put_op('x'),
  }):map(function(rows)return rows[1][1]..':'..tostring(rows[2][1])end))
  eq(st.tag,'found'); eq(v[1],'x!:true')

  ch=Channel.new(); local wrapped=0
  st,v=run_one(Op.together({ch:get_op():and_then(Op.guard(function(x)return Op.always(x)end)),ch:put_op('x')}):wrap(function(rows)
    wrapped=wrapped+1; return rows[1][1]..':wrapped'
  end))
  eq(st.tag,'found'); eq(v[1],'x:wrapped'); eq(wrapped,1)
end

-- Sibling matching backtracks when a continuation rejects the first exact pairing.
do
  local ch=Channel.new(); local lanes={ch:put_op(1),ch:put_op(2),ch:put_op(3),ch:put_op(4)}
  lanes[#lanes+1]=ch:get_op():and_then(Op.guard(function(x) if x==4 then return Op.never() end return Op.always(x) end))
  lanes[#lanes+1]=ch:get_op(); lanes[#lanes+1]=ch:get_op(); lanes[#lanes+1]=ch:get_op()
  local st,v=run_one(Op.together(lanes):map(function()return 'preferred'end):or_else(Op.always('fallback')))
  eq(st.tag,'found'); eq(v[1],'preferred')
end

-- Structural reuse creates independent guard activations.
do
  local calls=0; local guarded=Op.guard(function() calls=calls+1; return Op.always(calls) end)
  local st,v=run_one(Op.together({guarded,guarded}))
  eq(st.tag,'found'); eq(calls,2); ok(v[1][1][1]~=v[1][2][1])
end

-- Equal Lua values reached by distinct exact proofs still create distinct activations.
do
  local ch=Channel.new(); local calls=0
  local guarded=ch:get_op():and_then(Op.guard(function(x)
    calls=calls+1; if calls==1 then return Op.never() end; return Op.always(x)
  end))
  local st=run_one(Op.together({ch:put_op('same'),ch:put_op('same'),guarded,ch:get_op()}))
  eq(st.tag,'found'); eq(calls,2)
end

-- A continuation may return a nested product containing further delayed work.
do
  local ch=Channel.new(); local st,v=run_one(Op.together({
    ch:get_op():and_then(Op.guard(function(x)
      return Op.together({Op.guard(function()return Op.always('nested:'..x)end),Op.always('side')})
    end)), ch:put_op('payload'),
  }))
  eq(st.tag,'found'); local nested=v[1][1][1]
  eq(nested[1][1],'nested:payload'); eq(nested[2][1],'side')
end

-- Finite Worlds fuel retains dynamic product completion rather than replaying guards.
do
  local ch=Channel.new(); local calls=0; local got
  local rt=Runtime.new{query_fuel=1,search_budget=8}
  rt:spawn_raw(function() got=perform(Op.together({
    ch:get_op():and_then(Op.guard(function(x) calls=calls+1; return Op.always(x..'!') end)), ch:put_op('x'),
  })) end)
  local status
  for _=1,200 do status=rt:run(); if status.tag~='pending' then break end end
  eq(status.tag,'found'); eq(got[1][1],'x!'); eq(calls,1)
end

print('PASS hostile',n,'assertions')
