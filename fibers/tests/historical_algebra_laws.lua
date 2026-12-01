-- Behavioural ports of selected pre-Worlds Fibers public/test_op.lua cases.
-- These test observable laws, not old Runtime internals or Effect machinery.
package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Channel=require('fibers.channel')
local Cell=require('fibers.cell')
local perform=require('fibers.perform')
local fibers=require('fibers')

local n=0
local function ok(x,msg) n=n+1; assert(x,msg or 'expected truthy') end
local function eq(a,b,msg) n=n+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function drive(rt,limit)
  for i=1,limit or 100 do
    local st=rt:run()
    if st.tag=='idle' or st.tag=='quiescent' then return st end
    ok(st.tag=='found' or st.tag=='pending','unexpected runtime status '..tostring(st.tag))
  end
  error('historical law drive exhausted')
end
-- old test_canonical_te_triple_swap: a three-party cycle is one complete action.
do
  local rt=Runtime.new(); local ab,bc,ca=Channel.new(),Channel.new(),Channel.new()
  local a,b,c
  rt:spawn_raw(function() local rows=perform(Op.together(ab:put_op('A'),ca:get_op())); a=rows[2][1] end)
  rt:spawn_raw(function() local rows=perform(Op.together(ab:get_op(),bc:put_op('B'))); b=rows[1][1] end)
  rt:spawn_raw(function() local rows=perform(Op.together(bc:get_op(),ca:put_op('C'))); c=rows[1][1] end)
  eq(drive(rt).tag,'idle'); eq(a,'C'); eq(b,'A'); eq(c,'B')
end

-- old test_triple_swap_does_not_partially_commit_when_a_party_is_missing.
do
  local rt=Runtime.new(); local ab,bc,ca=Channel.new(),Channel.new(),Channel.new()
  local a,b
  rt:spawn_raw(function() a=perform(Op.together(ab:put_op('A'),ca:get_op())) end)
  rt:spawn_raw(function() b=perform(Op.together(ab:get_op(),bc:put_op('B'))) end)
  eq(drive(rt).tag,'quiescent'); eq(a,nil); eq(b,nil)
  -- An incomplete cycle did not manufacture a buffered message or a partial send.
end

-- old test_triple_swap_with_decoy_does_not_greedily_partially_commit.
do
  local rt=Runtime.new(); local ab,bc,ca=Channel.new(),Channel.new(),Channel.new()
  local a,b,c,decoy
  rt:spawn_raw(function() a=perform(Op.each(ab:put_op('A'),ca:get_op()))[2][1] end)
  rt:spawn_raw(function() b=perform(Op.each(bc:put_op('B'),ab:get_op()))[2][1] end)
  rt:spawn_raw(function() c=perform(Op.each(ca:put_op('C'),bc:get_op()))[2][1] end)
  rt:spawn_raw(function() decoy=perform(ab:get_op()) end)
  eq(drive(rt).tag,'quiescent'); eq(a,'C'); eq(b,'A'); eq(c,'B'); eq(decoy,nil)
end

-- old test_or_else_primary_needs_partner_backtracking: first local branch
-- being blocked does not make the preferred complete action unavailable.
do
  local rt=Runtime.new(); local wanted,dead=Channel.new(),Channel.new()
  local receiver,partner,wraps= nil,nil,0
  rt:spawn_raw(function()
    receiver=perform(wanted:get_op():map(function(v) return 'preferred:'..v end)
      :or_else(Op.always('fallback'):wrap(function(v) wraps=wraps+1; return v end)))
  end)
  rt:spawn_raw(function() partner=perform(Op.choice(dead:put_op('blocked'),wanted:put_op('ok'))) end)
  eq(drive(rt).tag,'idle'); eq(receiver,'preferred:ok'); eq(partner,true); eq(wraps,0)
end

-- old test_or_else_primary_resource_conflict_backtracks_partner_branch.
do
  local rt=Runtime.new(); local ch=Channel.new(); local cell=Cell.new(0)
  local receiver,partner,committed
  rt:spawn_raw(function()
    receiver=perform(ch:get_op():and_then(Op.guard(function(v)
      return cell:write_op(1):and_then(Op.always('preferred:'..v))
    end)):or_else(Op.always('fallback')))
    committed=perform(cell:read_op())
  end)
  rt:spawn_raw(function()
    partner=perform(Op.choice(
      Op.each(ch:put_op('bad'),cell:write_op(2)),
      Op.each(ch:put_op('good'),cell:write_op(1))))
  end)
  eq(drive(rt).tag,'idle'); eq(receiver,'preferred:good'); ok(partner~=nil); eq(committed,1)
end

-- old test_choice_backtracks_around_product_conflict: a choice must be
-- reconsidered if its first candidate conflicts with a sibling write.
do
  local result,committed=fibers.run(function()
    local cell=Cell.new(0)
    local rows=perform(Op.together(
      Op.choice(cell:write_op(1):map(function()return 'first' end),Op.always('second')),
      cell:write_op(2)))
    return rows[1][1],perform(cell:read_op())
  end)
  eq(result,'second'); eq(committed,2)
end

-- old test_or_else_absent_primary_discards_tentative_writes.
do
  local result,committed=fibers.run(function()
    local cell=Cell.new('original'); local unavailable=Channel.new()
    local candidate=cell:write_op('partial'):and_then(unavailable:get_op())
    local fallback=cell:write_op('fallback'):and_then(Op.always('fallback'))
    local picked=perform(candidate:or_else(fallback))
    return picked,perform(cell:read_op())
  end)
  eq(result,'fallback'); eq(committed,'fallback')
end

-- old test_nested_or_else_uses_nearest_available_world.
do
  local first=fibers.run(function() return perform(Op.never():or_else(Op.always('inner')):or_else(Op.always('outer'))) end)
  local second=fibers.run(function() return perform(Op.never():or_else(Op.never()):or_else(Op.always('outer'))) end)
  eq(first,'inner'); eq(second,'outer')
end

-- old test_together_internal_and_external_rendezvous_must_all_close.
do
  local rt=Runtime.new(); local inside,outside=Channel.new(),Channel.new()
  local a,b
  rt:spawn_raw(function()
    a=perform(Op.together(inside:put_op('in'),inside:get_op(),outside:get_op())
      :map(function(rows)return rows[2][1]..'+'..rows[3][1] end))
  end)
  rt:spawn_raw(function() b=perform(outside:put_op('out')) end)
  eq(drive(rt).tag,'idle'); eq(a,'in+out'); eq(b,true)
end

-- old test_multi_value_and_then_map_and_wrap_preserve_arity.
do
  local result=fibers.run(function()
    local function capture(...) return {n=select('#',...),...} end
    return capture(perform(Op.always('A','B')
      :and_then(Op.guard(function(a,b) return Op.always(b,a,'C') end))
      :map(function(x,y,z) return x..y..z,x,z end)
      :wrap(function(joined,x,z) return joined..':'..x..':'..z,z end)))
  end)
  eq(result.n,2); eq(result[1],'BAC:B:C'); eq(result[2],'C')
end

-- old test_multiple_wraps_run_in_order_after_discharge.
do
  local seen={}
  local value=fibers.run(function()
    local v=perform(Op.always('x'):wrap(function(x) seen[#seen+1]='inner';return x..'1' end)
      :wrap(function(x) seen[#seen+1]='outer';return x..'2' end))
    seen[#seen+1]='resume'; return v
  end)
  eq(value,'x12'); eq(table.concat(seen,','),'inner,outer,resume')
end

-- old test_wrap_may_perform_new_transaction_after_commit: the inner perform
-- observes committed state and is not part of the outer atomic action.
do
  local observed,value=fibers.run(function()
    local cell=Cell.new(0)
    local inner_seen
    local result=perform(cell:write_op(7):and_then(Op.always('a')):wrap(function(v)
      inner_seen=perform(cell:read_op())
      return v..perform(Op.always('b'))
    end))
    return inner_seen,result
  end)
  eq(observed,7); eq(value,'ab')
end

-- old test_dependent_cell_updates_are_serialisable_under_observation.
do
  local rt=Runtime.new(); local cell=Cell.new(0); local old={}
  for _=1,3 do
    rt:spawn_raw(function()
      local value=perform(cell:read_op():and_then(Op.guard(function(v)
        return cell:write_op(v+1):and_then(Op.always(v))
      end)))
      old[#old+1]=value
    end)
  end
  local last
  rt:spawn_raw(function() last=perform(cell:wait_until_op(function(v) return v==3 end)) end)
  eq(drive(rt).tag,'idle'); eq(last,3); table.sort(old)
  eq(#old,3); eq(old[1],0); eq(old[2],1); eq(old[3],2)
end

-- old test_wrap_failure_does_not_rollback_committed_resources:
-- participant-side failure after commit cannot undo a committed Cell write.
do
  local raised,err,value=fibers.run(function()
    local cell=Cell.new(0)
    local good,failure=pcall(function()
      return perform(cell:write_op(5):and_then(Op.always('x')):wrap(function()
        error('historical post-commit failure')
      end))
    end)
    return good,failure,perform(cell:read_op())
  end)
  eq(raised,false); ok(tostring(err):find('historical post-commit failure',1,true)); eq(value,5)
end

-- old test_together_lane_and_then_returned_wrap_is_lane_local:
-- the selected participant's continuation does not rewrite the sibling.
do
  local rows=fibers.run(function()
    local ch=Channel.new()
    return perform(Op.together(
      ch:get_op():and_then(Op.guard(function(v)
        return Op.always(v):wrap(function(x)return 'wrapped:'..x end)
      end)),
      ch:put_op('payload')))
  end)
  eq(rows[1][1],'wrapped:payload'); eq(rows[2][1],true)
end

-- old test_or_else_retries_stale_primary_instead_of_committing_fallback:
-- a first conflicting update cannot make a still-viable preferred update
-- count as unavailable. Both increments must commit.
do
  local rt=Runtime.new(); local cell=Cell.new(0)
  local a,b,finished
  local function inc()
    return cell:read_op():and_then(Op.guard(function(v)
      return cell:write_op(v+1):and_then(Op.always(v+1))
    end))
  end
  rt:spawn_raw(function() a=perform(inc()) end)
  rt:spawn_raw(function()
    b=perform(inc():map(function(v) return 'primary:'..v end)
      :or_else(Op.always('fallback')))
  end)
  rt:spawn_raw(function() finished=perform(cell:wait_until_op(function(v)return v==2 end)) end)
  eq(drive(rt).tag,'idle');eq(finished,2)
  ok(a==1 or a==2);ok(b=='primary:1' or b=='primary:2')
end

print('PASS historical algebra laws',n,'assertions')
