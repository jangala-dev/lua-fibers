local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Channel=require('fibers.channel')
local Universe=require('fibers.universe')
local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end
local function pack(...) return {n=select('#',...),...} end
local function one(op,opt)
  local rt=Runtime.new(opt); local got
  rt:spawn_raw(function() got=pack(perform(op)) end)
  local st=rt:run(); return st,got,rt
end

-- values and empty source
local st,v=one(Op.always('a',nil,'c')); eq(st.tag,'found'); eq(v.n,3); eq(v[1],'a'); eq(v[2],nil); eq(v[3],'c')
eq(one(Op.never()).tag,'quiescent')

-- host values are interpretations, not a persistent store: dead value Points are collectable.
do
  local u=Universe.new()
  do local p=u:value({payload='ephemeral'}); ok(u:decode(p)~=nil) end
  for _=1,4 do collectgarbage('collect') end
  local live=0; for _ in pairs(u.host) do live=live+1 end
  eq(live,0,'dead host-value Points must not be retained by the identity mint')
end

-- direct internal product law
local ch=Channel.new(); st,v=one(Op.together({ch:put_op('x'),ch:get_op()})); eq(st.tag,'found'); local rows=v[1]; eq(rows[1][1],true); eq(rows[2][1],'x')
ch=Channel.new(); eq(one(Op.each({ch:put_op('x'),ch:get_op()})).tag,'quiescent','each must not close siblings')

-- external rendezvous
local rt=Runtime.new(); ch=Channel.new(); local got,sent
rt:spawn_raw(function() got=perform(ch:get_op()) end)
rt:spawn_raw(function() sent=perform(ch:put_op('hello')) end)
eq(rt:run().tag,'found'); eq(got,'hello'); eq(sent,true)

-- each may recruit distinct external partners
rt=Runtime.new(); local a,b=Channel.new(),Channel.new(); local product
rt:spawn_raw(function() product=perform(Op.each({a:get_op(),b:get_op()})) end)
rt:spawn_raw(function() perform(a:put_op('A')) end)
rt:spawn_raw(function() perform(b:put_op('B')) end)
eq(rt:run().tag,'found'); eq(product[1][1],'A'); eq(product[2][1],'B')

-- sequencing is forward only
ch=Channel.new(); st,v=one(ch:put_op('x'):and_then(ch:get_op())); eq(st.tag,'found'); eq(v[1],'x')
ch=Channel.new(); eq(one(ch:get_op():and_then(ch:put_op('x'))).tag,'quiescent')

-- finite choice
st,v=one(Op.choice(Op.always('a'),Op.always('b'))); eq(st.tag,'found'); ok(v[1]=='a' or v[1]=='b')

-- strong preference: live primary dominates fallback
rt=Runtime.new(); ch=Channel.new(); got=nil
rt:spawn_raw(function() got=perform(ch:get_op():or_else(Op.always('fallback'))) end)
rt:spawn_raw(function() perform(ch:put_op('primary')) end)
eq(rt:run().tag,'found'); eq(got,'primary')

-- a preferred Hit must not even open a delayed fallback
rt=Runtime.new(); ch=Channel.new(); local opened=0; got=nil
rt:spawn_raw(function() got=perform(ch:get_op():or_else(Op.guard(function() opened=opened+1; return Op.always('fallback') end))) end)
rt:spawn_raw(function() perform(ch:put_op('primary')) end)
eq(rt:run().tag,'found'); eq(got,'primary'); eq(opened,0,'preferred Hit must leave fallback guard unopened')

-- preference is source-level: Unknown does not open the fallback source; exact refutation does.
local fallback_opened=0
rt=Runtime.new({query_fuel=0}); ch=Channel.new(); got=nil
rt:spawn_raw(function() got=perform(ch:get_op():or_else(Op.guard(function() fallback_opened=fallback_opened+1; return Op.always('late') end))) end)
eq(rt:run().tag,'pending'); eq(fallback_opened,0,'Unknown preferred source must leave fallback unopened')
rt.opts.query_fuel=math.huge; eq(rt:run().tag,'found'); eq(got,'late'); eq(fallback_opened,1,'exact refutation must admit fallback once')

-- preference is independent of waiting-fibre enumeration: an unseen preferred coalition blocks fallback.
rt=Runtime.new({search_budget=1,query_fuel=math.huge}); ch=Channel.new(); got=nil; local sender_done=false; local ordered_opened=0
rt:spawn_raw(function() perform(ch:put_op('ordered')); sender_done=true end) -- sender intentionally enumerated first
rt:spawn_raw(function() got=perform(ch:get_op():or_else(Op.guard(function() ordered_opened=ordered_opened+1; return Op.always('wrong') end))) end)
for _=1,12 do rt:run(); if got then break end end
eq(got,'ordered','fallback must not outrun a later-enumerated preferred coalition'); eq(sender_done,true); eq(ordered_opened,0)

-- low budgets, multiple fibres and nested preference preserve the same law across retained Unknown evidence.
rt=Runtime.new({search_budget=1,query_fuel=0}); local live,missing=Channel.new(),Channel.new(); got=nil; sender_done=false; local nested_opened=0
rt:spawn_raw(function() perform(live:put_op('nested-primary')); sender_done=true end)
rt:spawn_raw(function() got=perform(live:get_op():or_else(missing:get_op()):or_else(Op.guard(function() nested_opened=nested_opened+1; return Op.always('wrong') end))) end)
for _=1,12 do eq(rt:run().tag,'pending') end
eq(nested_opened,0,'Unknown nested preferred coalitions must leave fallback unopened')
rt.opts.query_fuel=1
for _=1,100 do rt:run(); if got then break end end
eq(got,'nested-primary'); eq(sender_done,true); eq(nested_opened,0,'nested fallback must remain unopened when a preferred coalition hits')

-- exact absence permits fallback
ch=Channel.new(); st,v=one(ch:get_op():or_else(Op.always('fallback'))); eq(st.tag,'found'); eq(v[1],'fallback')

-- Unknown is not absence
rt=Runtime.new({query_fuel=0}); ch=Channel.new(); got=nil
rt:spawn_raw(function() got=perform(ch:get_op():or_else(Op.always('fallback'))) end)
eq(rt:run().tag,'pending'); eq(got,nil); rt.opts.query_fuel=math.huge; eq(rt:run().tag,'found'); eq(got,'fallback')

-- internal together closure obeys the same finite fuel discipline; it is not drained eagerly.
rt=Runtime.new({query_fuel=0}); ch=Channel.new(); got=nil
rt:spawn_raw(function() got=perform(Op.together({ch:put_op('x'),ch:get_op()})) end)
eq(rt:run().tag,'pending'); eq(got,nil); rt.opts.query_fuel=math.huge; eq(rt:run().tag,'found'); eq(got[2][1],'x')

-- retained Worlds questions survive scheduler passes; delayed construction is not replayed on Unknown.
local reopened=0
rt=Runtime.new({query_fuel=0}); got=nil
rt:spawn_raw(function() got=perform(Op.guard(function() reopened=reopened+1; return Op.always('retained') end)) end)
eq(rt:run().tag,'pending'); eq(reopened,1); eq(rt:run().tag,'pending'); eq(reopened,1)
rt.opts.query_fuel=math.huge; eq(rt:run().tag,'found'); eq(got,'retained'); eq(reopened,1)

-- sequential delayed Lua construction, no prefix commit
st,v=one(Op.always(4):and_then(Op.guard(function(x) return Op.always(x*3) end))); eq(st.tag,'found'); eq(v[1],12)
rt=Runtime.new(); ch=Channel.new(); got=nil
rt:spawn_raw(function() got=perform(ch:get_op():and_then(Op.guard(function(x) return Op.always(x..'!') end))) end)
rt:spawn_raw(function() perform(ch:put_op('value')) end)
eq(rt:run().tag,'found'); eq(got,'value!')

-- failure after tentative receive leaves the send uncommitted and allows fallback
rt=Runtime.new(); ch=Channel.new(); local recv,send_done=false,false
rt:spawn_raw(function() recv=perform(ch:get_op():and_then(Op.guard(function() return Op.never() end)):or_else(Op.always('fallback'))) end)
rt:spawn_raw(function() perform(ch:put_op('x')); send_done=true end)
eq(rt:run().tag,'found'); eq(recv,'fallback'); eq(send_done,false,'tentative prefix must not commit its supplier')

-- dynamic together: sibling evidence may open a continuation inside the same atomic action.
ch=Channel.new(); st,v=one(Op.together({
  ch:get_op():and_then(Op.guard(function(x) return Op.always('got:'..x) end)),
  ch:put_op('payload'),
}))
eq(st.tag,'found'); eq(v[1][1][1],'got:payload'); eq(v[1][2][1],true)

-- A dynamic lane may introduce a new rendezvous which closes externally before the product commits.
local inside,outside=Channel.new(),Channel.new(); rt=Runtime.new(); got=nil; local outside_sent=false
rt:spawn_raw(function() got=perform(Op.together({
  inside:get_op():and_then(Op.guard(function(x)
    return outside:get_op():map(function(y) return x..':'..y end)
  end)),
  inside:put_op('in'),
})) end)
rt:spawn_raw(function() perform(outside:put_op('out')); outside_sent=true end)
eq(rt:run().tag,'found'); eq(got[1][1],'in:out'); eq(got[2][1],true); eq(outside_sent,true)

-- A suffix introduced by one lane can close with a residual sibling port in the same together.
inside,outside=Channel.new(),Channel.new(); st,v=one(Op.together({
  inside:get_op():and_then(Op.guard(function(x)
    return outside:get_op():map(function(y) return x..':'..y end)
  end)),
  inside:put_op('left'),
  outside:put_op('right'),
}))
eq(st.tag,'found'); eq(v[1][1][1],'left:right'); eq(v[1][2][1],true); eq(v[1][3][1],true)

-- Several dynamic lanes are completed one at a time without becoming semantic product state.
local ca,cb=Channel.new(),Channel.new(); st,v=one(Op.together({
  ca:get_op():and_then(Op.guard(function(x)return Op.always(x..'!')end)), ca:put_op('A'),
  cb:get_op():and_then(Op.guard(function(x)return Op.always(x..'?')end)), cb:put_op('B'),
}))
eq(st.tag,'found'); eq(v[1][1][1],'A!'); eq(v[1][3][1],'B?')

-- A zero-input delayed lane is also ordinary dynamic construction, not a special semantic case.
ch=Channel.new(); st,v=one(Op.together({
  Op.guard(function() return ch:put_op('dynamic') end),
  ch:get_op(),
}))
eq(st.tag,'found'); eq(v[1][1][1],true); eq(v[1][2][1],'dynamic')
ch=Channel.new(); eq(one(Op.each({Op.guard(function() return ch:put_op('hidden') end),ch:get_op()})).tag,'quiescent',
  'dynamic each lane must not gain sibling visibility')

-- Nested
-- dynamic continuations: each guard is constructed once at its causal point.
local nested=Op.always(1):and_then(Op.guard(function(x)return Op.always(x+1)end)):and_then(Op.guard(function(x)return Op.always(x+1)end))
local nst,nv=one(nested); eq(nst.tag,'found'); eq(nv[1],3)

-- host transforms stay outside Geometry; wrap runs only after commit
st,v=one(Op.always(2):map(function(x)return x+1 end)); eq(st.tag,'found'); eq(v[1],3)
local wrapped=0; st,v=one(Op.always('x'):wrap(function(x) wrapped=wrapped+1; return x..'!' end)); eq(st.tag,'found'); eq(v[1],'x!'); eq(wrapped,1)

-- wrap is ordinary participant code after commit: it may perform again in the same coroutine.
rt=Runtime.new(); local nested
rt:spawn_raw(function() nested=perform(Op.always('x'):wrap(function(x) return x..perform(Op.always('y')) end)) end)
eq(rt:run().tag,'found'); eq(nested,nil); eq(rt:run().tag,'found'); eq(nested,'xy')


-- map is speculative: it may run for a prefix whose complete action is later rejected.
local mapped=0
st,v=one(Op.always(2):map(function(x) mapped=mapped+1; return x+1 end):and_then(Op.guard(function() return Op.never() end)):or_else(Op.always('fallback')))
eq(st.tag,'found'); eq(v[1],'fallback'); ok(mapped>0,'map must run before complete-action commit')

-- wrap belongs to the committed branch only.
local wrapped_loser=0
st,v=one(Op.always('primary'):or_else(Op.always('fallback'):wrap(function(x) wrapped_loser=wrapped_loser+1; return x end)))
eq(st.tag,'found'); eq(v[1],'primary'); eq(wrapped_loser,0,'wrap on a losing branch must not run')

-- a committed Presentation frontier is the next perform envelope.
rt=Runtime.new(); local first,second
rt:spawn_raw(function() first=perform(Op.each({Op.always('a'),Op.always('b')})); second=perform(Op.always('next')) end)
eq(rt:run().tag,'found'); eq(first[1][1],'a'); eq(first[2][1],'b'); eq(second,nil)
eq(rt:run().tag,'found'); eq(second,'next'); eq(rt:run().tag,'idle')

-- public run drives successive perform envelopes.
local fibers=require('fibers')
local x,y=fibers.run(function() local a= require('fibers.perform')(Op.always(3)); local b=require('fibers.perform')(Op.always(a+4)); return a,b end)
eq(x,3); eq(y,7)

-- the convenience runner drives retained finite-fuel pending searches instead of treating pending as failure.
ch=Channel.new()
local low=fibers.run(function() return require('fibers.perform')(Op.together({ch:put_op('low'),ch:get_op()})) end,{query_fuel=1,search_budget=1})
eq(low[2][1],'low')
local pass0,err0=pcall(function() fibers.run(function() end,{query_fuel=0}) end); eq(pass0,false); ok(tostring(err0):find('positive search budgets',1,true)~=nil)

print('PASS algebra',n,'assertions')
