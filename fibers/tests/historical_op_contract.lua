-- Behavioural conformance audit of historical tests/public/test_op.lua.
-- Only missing/strengthened laws are exercised here; already ported cases
-- are cross-referenced in docs/HISTORICAL_OP_AUDIT.csv.  No old instrumentation,
-- private resource state, choice seeding or scheduler internals are used.
package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Channel=require('fibers.channel')
local Cell=require('fibers.cell')
local perform=require('fibers.perform')
local fibers=require('fibers')
local n,counts=0,0
local function eq(a,b,msg) n=n+1; assert(a==b,(msg or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(v,msg) n=n+1; assert(v,msg or 'expected true') end
local function packed(...) return {n=select('#',...),...} end
local function one(op,opts,inspect)
  local rt=Runtime.new(opts or {}); local got,observed
  rt:spawn_raw(function()
    got=packed(perform(op))
    if inspect then observed=inspect() end
  end)
  local status=rt:run()
  if inspect then
    for _=1,50 do
      local next_status=rt:run()
      if next_status.tag=='idle' or next_status.tag=='quiescent' then break end
    end
  end
  return status,got,rt,observed
end
local function case(name,fn)
  local success,err=pcall(fn)
  if not success then error('historical test_op.lua / '..name..': '..tostring(err),0) end
  counts=counts+1
end
local function drain(rt)
  for _=1,30 do
    local st=rt:run()
    if st.tag=='idle' or st.tag=='quiescent' then return st end
  end
  error('runtime did not drain')
end
local function update_cell(cell)
  return cell:read_op():and_then(Op.guard(function(x)
    return cell:write_op(x+1):and_then(Op.always(x))
  end))
end

case('test_canonical_algebra_vocabulary',function()
  for _,v in ipairs({Op.always(),Op.never(),Op.guard(function()return Op.always(1)end),
    Op.always():and_then(Op.always()),Op.never():or_else(Op.always()),
    Op.each(Op.always(1)),Op.together(Op.always(1))}) do ok(Op.is_op(v)) end
  local st,v=one(Op.together(Op.always('a'),{Op.always('b'),{Op.always('c')}}))
  eq(st.tag,'found'); eq(v[1][1][1],'a');eq(v[1][2][1],'b');eq(v[1][3][1],'c')
  st,v=one(Op.each(Op.each(Op.always('inner')),Op.always('outer')))
  eq(st.tag,'found');eq(v[1][1][1][1][1],'inner');eq(v[1][2][1],'outer')
  for _,constructor in ipairs({Op.each,Op.together}) do
    st,v=one(constructor());eq(st.tag,'found');eq(type(v[1]),'table');eq(#v[1],0)
  end
  ok(type(Op.named_each)=='function');ok(type(Op.named_together)=='function')
end)

case('test_map_and_and_then_are_transactional',function()
  local v,committed=fibers.run(function()
    local cell=Cell.new(0)
    local value=perform(Op.always(2):map(function(x)return x+3 end)
      :and_then(Op.guard(function(x)return cell:write_op(x):and_then(cell:read_op()) end)))
    return value,perform(cell:read_op())
  end)
  eq(v,5);eq(committed,5)
end)

case('test_and_then_is_all_or_nothing',function()
  local rt=Runtime.new();local cell=Cell.new(0);local ch=Channel.new();local resumed=false
  local observed
  rt:spawn_raw(function()perform(cell:write_op(7):and_then(ch:get_op()));resumed=true end)
  rt:spawn_raw(function()observed=perform(cell:read_op())end)
  eq(rt:run().tag,'found');eq(observed,0);eq(resumed,false)
  eq(rt:run().tag,'quiescent');eq(resumed,false)
end)

case('test_choice_selects_one_world_and_discards_loser',function()
  local cell=Cell.new(0);local wraps={}
  local st,v,_,state=one(Op.choice(
    cell:write_op(1):and_then(Op.always('one')):wrap(function(x)wraps[#wraps+1]=x;return x end),
    cell:write_op(2):and_then(Op.always('two')):wrap(function(x)wraps[#wraps+1]=x;return x end)),nil,
    function()return perform(cell:read_op())end)
  eq(st.tag,'found');ok(v[1]=='one' or v[1]=='two')
  eq(state,v[1]=='one' and 1 or 2);eq(#wraps,1);eq(wraps[1],v[1])
  st,v=one(Op.choice(Op.never(),Op.always('right')));eq(st.tag,'found');eq(v[1],'right')
end)

case('test_or_else_preference_and_fallback',function()
  local calls={}
  local st,v=one(Op.always('preferred'):wrap(function(x)calls[#calls+1]=x;return x end)
    :or_else(Op.always('fallback'):wrap(function(x)calls[#calls+1]=x;return x end)))
  eq(st.tag,'found');eq(v[1],'preferred');eq(table.concat(calls,','),'preferred')
  st,v=one(Op.never():or_else(Op.always('fallback')));eq(st.tag,'found');eq(v[1],'fallback')
end)

case('test_or_else_primary_absence_is_checked_across_other_participants',function()
  -- No partner: fallback is possible.
  local ch=Channel.new();local st,v=one(ch:get_op():or_else(Op.always('fallback')))
  eq(st.tag,'found');eq(v[1],'fallback')
  -- One of two required partners exists: the whole primary is unavailable;
  -- the lone sender must not commit.
  local rt=Runtime.new();local a,b=Channel.new(),Channel.new();local got,sent
  rt:spawn_raw(function() got=perform(Op.each(a:get_op(),b:get_op())
    :map(function(rows)return rows[1][1]..rows[2][1] end):or_else(Op.always('fallback'))) end)
  rt:spawn_raw(function() sent=perform(a:put_op('a')) end)
  eq(rt:run().tag,'found');eq(got,'fallback');eq(sent,nil)
  -- Both partners exist: full primary wins over fallback.
  rt=Runtime.new();a,b=Channel.new(),Channel.new();local sa,sb;got=nil
  rt:spawn_raw(function() got=perform(Op.each(a:get_op(),b:get_op())
    :map(function(rows)return rows[1][1]..rows[2][1] end):or_else(Op.always('fallback'))) end)
  rt:spawn_raw(function() sa=perform(a:put_op('a')) end)
  rt:spawn_raw(function() sb=perform(b:put_op('b')) end)
  eq(rt:run().tag,'found');eq(got,'ab');eq(sa,true);eq(sb,true)
end)

case('test_guard_is_delayed_and_participates_in_search',function()
  local calls=0
  local guarded=Op.guard(function()calls=calls+1;return Op.always('value')end)
  eq(calls,0);local st,v=one(guarded);eq(st.tag,'found');eq(v[1],'value');eq(calls,1)
end)

case('test_wrap_is_post_commit_and_not_transactional_sequence',function()
  local timeline={};local cell=Cell.new(0)
  local value=fibers.run(function()
    local result=perform(cell:write_op(9):and_then(Op.always('x')):wrap(function(x)
      timeline[#timeline+1]='wrap'
      eq(perform(cell:read_op()),9)
      return x..'!'
    end))
    timeline[#timeline+1]='resume';return result
  end)
  eq(value,'x!');eq(table.concat(timeline,','),'wrap,resume')
  local wrapped=Op.always('x'):wrap(function(x)return x end)
  eq(pcall(function()wrapped:map(function(x)return x end)end),false)
  eq(pcall(function()wrapped:and_then(Op.always())end),false)
end)

case('test_deferred_map_and_and_then_after_rendezvous',function()
  local rt=Runtime.new();local ch=Channel.new();local result,done
  rt:spawn_raw(function()result=perform(ch:get_op():map(function(v)return v..'!' end))end)
  rt:spawn_raw(function()done=perform(ch:put_op('payload'))end)
  eq(rt:run().tag,'found');eq(result,'payload!');eq(done,true)
  local cell=Cell.new('unset');rt=Runtime.new();ch=Channel.new();result=nil
  rt:spawn_raw(function()result=perform(ch:get_op():and_then(Op.guard(function(v)
    return cell:write_op(v):and_then(cell:read_op():map(function(x)return x..':done' end))
  end)))end)
  rt:spawn_raw(function() perform(ch:put_op('message'))end)
  eq(rt:run().tag,'found');eq(result,'message:done')
end)

case('test_choice_discards_loser_resource_state_even_when_loser_is_locally_possible',function()
  local cell=Cell.new(0)
  local st,v,_,state=one(Op.choice(Op.always('unchanged'),cell:write_op(99):and_then(Op.always('changed'))),nil,
    function()return perform(cell:read_op())end)
  eq(st.tag,'found');ok(v[1]=='changed' or v[1]=='unchanged')
  eq(state,v[1]=='unchanged' and 0 or 99)
end)

case('test_choice_blocked_branch_does_not_partially_commit_before_right_branch_wins',function()
  local cell=Cell.new(0);local ch=Channel.new()
  local st,v,_,state=one(Op.choice(cell:write_op(1):and_then(ch:get_op()),
    cell:write_op(2):and_then(Op.always('right'))),nil,function()return perform(cell:read_op())end)
  eq(st.tag,'found');eq(v[1],'right')
  eq(state,2)
end)

case('test_together_is_parallel_not_sequential_for_cell_views',function()
  local cell=Cell.new(0)
  local st,v,_,state=one(Op.together(cell:write_op(1),cell:read_op()),nil,
    function()return perform(cell:read_op())end)
  eq(st.tag,'found');eq(v[1][1][1],true);eq(v[1][2][1],0)
  eq(state,1)
end)

case('test_together_or_else_prefers_internal_rendezvous_over_fallback',function()
  local ch=Channel.new()
  local st,v=one(Op.together(ch:get_op():or_else(Op.always('fallback')),ch:put_op('internal')))
  eq(st.tag,'found');eq(v[1][1][1],'internal');eq(v[1][2][1],true)
end)

case('test_or_else_primary_rendezvous_beats_fallback_when_partner_exists',function()
  local rt=Runtime.new();local ch=Channel.new();local cell=Cell.new(0);local got,observed
  rt:spawn_raw(function()
    got=perform(ch:get_op():or_else(cell:write_op(99):and_then(Op.always('fallback'))))
    observed=perform(cell:read_op())
  end)
  rt:spawn_raw(function()perform(ch:put_op('sent'))end)
  eq(rt:run().tag,'found');drain(rt);eq(got,'sent');eq(observed,0)
end)

case('test_or_else_blocked_primary_discards_partial_state_before_fallback',function()
  local cell=Cell.new(0);local ch=Channel.new()
  local st,v,_,state=one(cell:write_op(1):and_then(ch:get_op()):or_else(
    cell:write_op(2):and_then(Op.always('fallback'))),nil,function()return perform(cell:read_op())end)
  eq(st.tag,'found');eq(v[1],'fallback')
  eq(state,2)
end)

case('test_guard_memo_survives_refresh_of_stale_frontier',function()
  -- A suspended Question must retain its guard activation while it is resumed.
  local rt=Runtime.new({query_fuel=1,search_budget=8});local ch=Channel.new();local count,got=0,nil
  rt:spawn_raw(function()
    got=perform(ch:get_op():and_then(Op.guard(function(x)
      count=count+1;return Op.always(x..'!')
    end)))
  end)
  rt:spawn_raw(function()perform(ch:put_op('ok'))end)
  local st
  for _=1,300 do st=rt:run();if st.tag~='pending' then break end end
  eq(st.tag,'found');eq(got,'ok!');eq(count,1)
  local cell=Cell.new(0);rt=Runtime.new();local a,b,calls=nil,nil,0
  rt:spawn_raw(function()a=perform(update_cell(cell))end)
  rt:spawn_raw(function()b=perform(Op.guard(function()
    calls=calls+1;return update_cell(cell)
  end))end)
  eq(rt:run().tag,'found');drain(rt)
  ok((a==0 and b==1) or (a==1 and b==0));ok(calls>=1,
    'replayable guards may be reactivated after a separate committed world')
end)

case('test_product_lane_wraps_apply_inside_out_after_commit',function()
  local a,b=Channel.new(),Channel.new();local rt=Runtime.new();local timeline={};local got,sa,sb
  rt:spawn_raw(function()got=perform(Op.each(
    a:get_op():wrap(function(x) timeline[#timeline+1]='a';return x..'!'end),
    b:get_op():wrap(function(x) timeline[#timeline+1]='b';return x..'?'end))
    :wrap(function(rows) timeline[#timeline+1]='outer';return rows end))
    timeline[#timeline+1]='resume'
  end)
  rt:spawn_raw(function()sa=perform(a:put_op('A'))end)
  rt:spawn_raw(function()sb=perform(b:put_op('B'))end)
  eq(rt:run().tag,'found');eq(sa,true);eq(sb,true)
  eq(got[1][1],'A!');eq(got[2][1],'B?')
  eq(table.concat(timeline,','),'a,b,outer,resume')
end)

case('test_together_lane_wraps_apply_after_internal_rendezvous',function()
  local ch=Channel.new();local timeline={}
  local st,v=one(Op.together(
    ch:put_op('payload'):wrap(function(x)timeline[#timeline+1]='send';return x and 'sent' end),
    ch:get_op():wrap(function(x)timeline[#timeline+1]='receive';return x..'!' end))
    :wrap(function(rows)timeline[#timeline+1]='outer';return rows end))
  eq(st.tag,'found');eq(v[1][1][1],'sent');eq(v[1][2][1],'payload!')
  eq(table.concat(timeline,','),'send,receive,outer')
end)

case('test_map_and_and_then_reject_options_containing_wraps',function()
  local p=Op.each(Op.always('x'):wrap(function(x)return x end))
  eq(pcall(function()p:map(function(x)return x end)end),false)
  eq(pcall(function()p:and_then(Op.always())end),false)
  eq(pcall(function()p:wrap(function(x)return x end)end),true)
end)

case('test_choice_normalises_nested_lists_and_choice_nodes',function()
  local op=Op.choice(Op.never(),{Op.never(),{Op.always('that')}},Op.choice(Op.never(),Op.always('your')))
  local st,v=one(op)
  eq(st.tag,'found');ok(v[1]=='that' or v[1]=='your')
  eq(#op.items,2,'nested choices and empty options should normalise')
end)

case('test_choice_rejects_sparse_or_named_tables',function()
  eq(pcall(function()Op.choice({left=Op.always('bad')})end),false)
  eq(pcall(function()Op.choice({[1]=Op.always(1),[3]=Op.always(3)})end),false)
end)

case('test_each_and_together_require_ops_or_dense_arrays',function()
  for _,make in ipairs({Op.each,Op.together}) do
    for _,bad in ipairs({'bad',{left=Op.always(1)},{[1]=Op.always(1),[3]=Op.always(3)},
      {Op.always(1),'bad'}}) do
      eq(pcall(make,bad),false)
    end
  end
end)

case('test_each_and_together_copy_their_validated_lanes',function()
  local a={Op.always('a'),Op.always('b')};local b={Op.always('x'),Op.always('y')}
  local ea,tg=Op.each(a),Op.together(b)
  a[1]='bad';b[2]='bad';ok(Op.is_op(ea.items[1]));ok(Op.is_op(tg.items[2]))
  local st,v=one(ea);eq(st.tag,'found');eq(v[1][1][1],'a')
  st,v=one(tg);eq(st.tag,'found');eq(v[1][2][1],'y')
end)

case('test_named_choice_tags_the_winning_branch',function()
  local st,v=one(Op.named_choice({left=Op.never(),right=Op.always('value',7)}))
  eq(st.tag,'found');eq(v.n,3);eq(v[1],'right');eq(v[2],'value');eq(v[3],7)
end)

case('test_named_each_returns_record_values_and_raw_rows',function()
  local st,v=one(Op.named_each({a=Op.always('A'),b=Op.always('B',2)}))
  eq(st.tag,'found');eq(v[1].a,'A');eq(v[1].b.n,2);eq(v[1].b[1],'B');eq(v[1].b[2],2)
  eq(v[1]._rows.a[1],'A')
end)

case('test_named_together_returns_record_values_and_raw_rows',function()
  local st,v=one(Op.named_together({sent=Op.always('left'),received=Op.always('right',nil)}))
  eq(st.tag,'found');eq(v[1].sent,'left');eq(v[1].received.n,2)
  eq(v[1].received[1],'right');eq(v[1].received[2],nil)
  eq(v[1]._rows.sent[1],'left')
end)

case('test_or_else_primary_second_candidate_beats_fallback',function()
  local rt=Runtime.new();local cell=Cell.new('init');local bad,good=Channel.new(),Channel.new()
  local got,bad_sent,good_sent,fallback,observed= nil,nil,nil,0,nil
  local primary=Op.choice(
    bad:get_op():and_then(Op.guard(function(x)return cell:write_op('bad'):and_then(Op.always('bad:'..x))end)),
    good:get_op():and_then(Op.guard(function(x)return cell:write_op('good'):and_then(Op.always('good:'..x))end)))
  rt:spawn_raw(function()
    got=perform(primary:or_else(Op.always('fallback')
      :wrap(function(x)fallback=fallback+1;return x end)))
    observed=perform(cell:read_op())
  end)
  rt:spawn_raw(function()bad_sent=perform(Op.each(bad:put_op('payload'),cell:write_op('conflict')))end)
  rt:spawn_raw(function()good_sent=perform(good:put_op('payload'))end)
  eq(rt:run().tag,'found');drain(rt)
  eq(got,'good:payload');eq(good_sent,true);eq(bad_sent,nil);eq(fallback,0);eq(observed,'good')
end)

case('test_lane_and_then_returning_emit_contributes_to_selected_world',function()
  -- Op.emit was removed; the retained law is that a lane-local continuation
  -- can contribute a committed action and post-commit effect to the joint world.
  local ch=Channel.new();local cell=Cell.new(0);local wraps=0
  local st,v,_,state=one(Op.together(
    ch:get_op():and_then(Op.guard(function(x)
      return cell:write_op(6):and_then(Op.always('got:'..x))
        :wrap(function(y)wraps=wraps+1;return y end)
    end)),ch:put_op('payload')),nil,function()return perform(cell:read_op())end)
  eq(st.tag,'found');eq(v[1][1][1],'got:payload');eq(v[1][2][1],true);eq(wraps,1)
  eq(state,6)
end)

case('standalone_constructor_validation',function()
  eq(pcall(Op.guard,'not a function'),false)
  local a=Op.always('x')
  eq(pcall(function()return a:map('bad')end),false)
  eq(pcall(function()return a:and_then('bad')end),false)
  eq(pcall(function()return a:wrap('bad')end),false)
  eq(pcall(function()return a:or_else('bad')end),false)
end)

case('standalone_named_combinator_validation',function()
  for _,make in ipairs({Op.named_choice,Op.named_each,Op.named_together}) do
    eq(pcall(make,{{'ordered',Op.always(1)}}),false)
    eq(pcall(make,{[1]=Op.always(1)}),false)
  end
end)

case('standalone_freshness_of_always',function()
  local first,second=Op.always(true),Op.always(true)
  local empty_a,empty_b=Op.always(),Op.always()
  ok(first~=second);ok(empty_a~=empty_b);ok(empty_a.values~=empty_b.values)
  first.kind='choice';empty_a.values.n=1;empty_a.values[1]='mutated'
  eq(fibers.run(function()return perform(second)end),true)
  eq(fibers.run(function()return select('#',perform(empty_b))end),0)
end)


case('test_always_and_never',function()
  local st,v=one(Op.always('a',nil,'c'))
  eq(st.tag,'found');eq(v.n,3);eq(v[1],'a');eq(v[2],nil);eq(v[3],'c')
  st,v=one(Op.never());eq(st.tag,'quiescent');eq(v,nil)
end)

case('test_each_and_together_internal_rendezvous_topology',function()
  local ch=Channel.new();local st,v=one(Op.together(ch:put_op('payload'),ch:get_op()))
  eq(st.tag,'found');eq(v[1][1][1],true);eq(v[1][2][1],'payload')
  ch=Channel.new();st,v=one(Op.each(ch:put_op('payload'),ch:get_op()))
  eq(st.tag,'quiescent');eq(v,nil)
  local a,b=Channel.new(),Channel.new();local rt=Runtime.new();local rows,x,y
  rt:spawn_raw(function()rows=perform(Op.each(a:get_op(),b:get_op()))end)
  rt:spawn_raw(function()x=perform(a:put_op('A'))end)
  rt:spawn_raw(function()y=perform(b:put_op('B'))end)
  eq(rt:run().tag,'found');eq(rows[1][1],'A');eq(rows[2][1],'B');eq(x,true);eq(y,true)
end)

case('test_contending_cell_updates_retry',function()
  local rt=Runtime.new();local cell=Cell.new(0);local a,b,final
  rt:spawn_raw(function()a=perform(update_cell(cell))end)
  rt:spawn_raw(function()b=perform(update_cell(cell))end)
  rt:spawn_raw(function()final=perform(cell:wait_until_op(function(v)return v==2 end))end)
  eq(rt:run().tag,'found');drain(rt);eq(final,2)
  ok((a==0 and b==1) or (a==1 and b==0))
end)

case('test_conflicting_parallel_cell_writes_do_not_commit_partially',function()
  local rt=Runtime.new();local cell=Cell.new(0);local resumed=false;local observed
  rt:spawn_raw(function()perform(Op.together(cell:write_op(1),cell:write_op(2)));resumed=true end)
  rt:spawn_raw(function()observed=perform(cell:read_op())end)
  eq(rt:run().tag,'found');eq(observed,0);eq(resumed,false)
  eq(rt:run().tag,'quiescent');eq(resumed,false)
end)

case('test_nested_product_deferred_and_then_preserves_inner_lane_locality',function()
  local ch=Channel.new()
  local st,v=one(Op.together(
    Op.together(ch:get_op():and_then(Op.guard(function(x)return Op.always('inner:'..x)end)),
      ch:put_op('payload')),
    Op.always('outer')))
  eq(st.tag,'found');local outer=v[1];local inner=outer[1][1]
  eq(inner[1][1],'inner:payload');eq(inner[2][1],true);eq(outer[2][1],'outer')
end)

case('test_multiple_deferred_lane_and_thens_rewrite_only_their_own_lanes',function()
  local rt=Runtime.new();local a,b=Channel.new(),Channel.new();local rows,sa,sb
  rt:spawn_raw(function()rows=perform(Op.each(
    a:get_op():and_then(Op.guard(function(x)return Op.always('A:'..x)end)),
    b:get_op():and_then(Op.guard(function(x)return Op.always('B:'..x)end))))end)
  rt:spawn_raw(function()sa=perform(a:put_op('one'))end)
  rt:spawn_raw(function()sb=perform(b:put_op('two'))end)
  eq(rt:run().tag,'found');eq(rows[1][1],'A:one');eq(rows[2][1],'B:two')
  eq(sa,true);eq(sb,true)
end)


case('test_each_does_not_allow_internal_rendezvous_even_nested',function()
  local ch=Channel.new()
  local st,v=one(Op.each(Op.together(Op.always('irrelevant')),
    ch:put_op('x'),ch:get_op()))
  eq(st.tag,'quiescent');eq(v,nil)
end)

print('PASS historical test_op contract',counts,'cases',n,'assertions')
