package.path='./src/?.lua;./src/?/init.lua;'..package.path
local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Channel=require('fibers.channel')
local Action=require('fibers.action')

local n=0
local function ok(v,m) n=n+1; assert(v,m or 'expected truthy') end
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function pack(...) return {n=select('#',...),...} end
local function run_one(op,opts)
  local rt=Runtime.new(opts or {}); local values={n=0}
  rt:spawn_raw(function() values=pack(perform(op)) end)
  return rt:run(),values,rt
end
local function phase_error(err,action)
  ok(type(err)=='table','dynamic phase failure should retain structured evidence')
  eq(err.kind,'phase_error','dynamic phase failure kind')
  eq(err.action,action,'dynamic phase failure action')
end

-- V1 embedding regression: delayed elaboration remains algebraically closed.
-- A rendezvous can reveal nested guards whose residual operation contains
-- strong fallback, all within the same transaction.
do
  local rt=Runtime.new(); local ch=Channel.new(0); local got,sent
  rt:spawn_raw(function()
    got=perform(ch:get_op():and_then(Op.guard(function(v)
      return Op.guard(function()
        return Op.never():or_else(Op.always('fallback:'..v))
      end)
    end)))
  end)
  rt:spawn_raw(function() sent=perform(ch:put_op('x')) end)
  eq(rt:run().tag,'found','dynamic residual or_else should complete')
  eq(got,'fallback:x'); eq(sent,true)
end

-- A dynamic fallback is still strong preference across scheduler coalitions:
-- if another participant makes the residual primary possible, the solo
-- fallback is dominated.
do
  local rt=Runtime.new(); local ch=Channel.new(0); local got,sent
  rt:spawn_raw(function()
    got=perform(Op.guard(function()
      return ch:get_op():or_else(Op.always('fallback'))
    end))
  end)
  rt:spawn_raw(function() sent=perform(ch:put_op('primary')) end)
  eq(rt:run().tag,'found','dynamic primary should dominate solo fallback')
  eq(got,'primary'); eq(sent,true)
end

-- Guard elaboration is closed over ordinary unordered choice as well as
-- preference.  A dead residual branch must not prevent another branch.
do
  local st,v=run_one(Op.guard(function()
    return Op.choice(Op.never(),Op.always('chosen'))
  end))
  eq(st.tag,'found'); eq(v[1],'chosen')
end

-- The exhaustive proving interface applies the same preference law to
-- dynamically introduced or_else nodes; fallback is not an extra outcome when
-- the dynamic primary is already a complete world.
do
  local hs=Action.outcomes({},Op.guard(function()
    return Op.always('primary'):or_else(Op.always('fallback'))
  end))
  eq(#hs,1,'dynamic fallback leaked from exhaustive Action outcomes')
  eq(hs[1].values[1],'primary')
end

-- The same residual law must survive bounded/resumed search without replaying
-- the guards merely because the Question was suspended.
do
  local rt=Runtime.new{query_fuel=1,search_budget=8}; local ch=Channel.new(0)
  local got,sent,calls= nil,nil,0
  rt:spawn_raw(function()
    got=perform(ch:get_op():and_then(Op.guard(function(v)
      calls=calls+1
      return Op.guard(function()
        return Op.never():or_else(Op.always('cursor-fallback:'..v))
      end)
    end)))
  end)
  rt:spawn_raw(function() sent=perform(ch:put_op('y')) end)
  local st
  for _=1,400 do st=rt:run(); if st.tag~='pending' then break end end
  eq(st.tag,'found','bounded dynamic fallback should complete')
  eq(got,'cursor-fallback:y'); eq(sent,true); eq(calls,1,'bounded search replayed a guard activation')
end

-- V1 canonical phase law: map cannot cross a wrap which is only revealed by
-- delayed construction. Neither the wrap nor the map callback may run.
do
  local rt=Runtime.new(); local wrapped,mapped=0,0
  local hidden=Op.guard(function()
    return Op.always('x'):wrap(function(v) wrapped=wrapped+1; return v..':wrapped' end)
  end)
  rt:spawn_raw(function()
    perform(hidden:map(function(v) mapped=mapped+1; return v..':mapped' end))
  end)
  local pass,err=pcall(function() return rt:run() end)
  eq(pass,false,'map crossing dynamic wrap should fail')
  phase_error(err,'map'); eq(wrapped,0); eq(mapped,0)
end

-- V1 canonical phase law: and_then likewise cannot cross a dynamically
-- revealed post-commit boundary, and its RHS must not be entered.
do
  local rt=Runtime.new(); local wrapped,rhs=0,0
  local hidden=Op.guard(function()
    return Op.always('x'):wrap(function(v) wrapped=wrapped+1; return v end)
  end)
  rt:spawn_raw(function()
    perform(hidden:and_then(Op.guard(function()
      rhs=rhs+1; return Op.always('next')
    end)))
  end)
  local pass,err=pcall(function() return rt:run() end)
  eq(pass,false,'and_then crossing dynamic wrap should fail')
  phase_error(err,'and_then'); eq(wrapped,0); eq(rhs,0)
end

-- A dynamically revealed wrap is valid when it is terminal transactionally.
do
  local st,v=run_one(Op.always('prefix'):and_then(Op.guard(function()
    return Op.always('result'):wrap(function(x) return x..':wrapped' end)
  end)))
  eq(st.tag,'found'); eq(v[1],'result:wrapped')
end

-- Lane-local dynamic wraps remain legal; an enclosing wrap observes the lane
-- post-values in presentation order after commit.
do
  local ch=Channel.new(0); local timeline={}
  local st,v=run_one(Op.together({
    ch:get_op():and_then(Op.guard(function(x)
      return Op.always(x):wrap(function(y) timeline[#timeline+1]='lane'; return y..'!' end)
    end)),
    ch:put_op('a'),
  }):wrap(function(rows)
    timeline[#timeline+1]='outer'; return rows[1][1]..':'..tostring(rows[2][1])
  end))
  eq(st.tag,'found'); eq(v[1],'a!:true'); eq(table.concat(timeline,','),'lane,outer')
end

-- Reusing a guard expression creates a new activation for each perform attempt.
do
  local runs=0
  local guarded=Op.guard(function() runs=runs+1; return Op.always('attempt-'..runs) end)
  local s1,v1=run_one(guarded); local s2,v2=run_one(guarded)
  eq(s1.tag,'found'); eq(v1[1],'attempt-1'); eq(s2.tag,'found'); eq(v2[1],'attempt-2'); eq(runs,2)
end

-- V1 subtle preference regression: a partner must backtrack through an
-- unordered choice before the receiver's fallback is permitted.
do
  local rt=Runtime.new(); local wanted,dead=Channel.new(0),Channel.new(0); local receiver,partner
  rt:spawn_raw(function()
    receiver=perform(wanted:get_op():map(function(v) return 'primary:'..v end):or_else(Op.always('fallback')))
  end)
  rt:spawn_raw(function()
    partner=perform(Op.choice(dead:put_op('dead'),wanted:put_op('ok')))
  end)
  eq(rt:run().tag,'found'); eq(receiver,'primary:ok'); eq(partner,true)
end

-- Nested strong fallback chooses the nearest available world.
do
  local absent=Channel.new(0)
  local st,v=run_one(absent:get_op():or_else(Op.always('inner')):or_else(Op.always('outer')))
  eq(st.tag,'found'); eq(v[1],'inner')
  st,v=run_one(Op.never():or_else(Op.never()):or_else(Op.always('outer')))
  eq(st.tag,'found'); eq(v[1],'outer')
end

-- Coalition post-commit callbacks are participant-local.  A participant must
-- neither execute another participant's wrap nor cause either wrap to replay.
do
  local rt=Runtime.new()
  local ch=Channel.new(0)
  local recv_wraps,send_wraps=0,0
  local received,sent

  rt:spawn_raw(function()
    received=perform(ch:get_op():wrap(function(value)
      recv_wraps=recv_wraps+1
      return value
    end))
  end)

  rt:spawn_raw(function()
    sent=perform(ch:put_op('once'):wrap(function(value)
      send_wraps=send_wraps+1
      return value
    end))
  end)

  eq(rt:run().tag,'found')
  eq(received,'once')
  eq(sent,true)
  eq(recv_wraps,1,'receiver wrap must run exactly once')
  eq(send_wraps,1,'sender wrap must run exactly once')
end

print('PASS dynamic algebra',n,'assertions')
