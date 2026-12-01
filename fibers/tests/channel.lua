local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Channel=require('fibers.channel')
local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end
local function pack(...) return {n=select('#',...),...} end
local function one(op,opt)
  local rt=Runtime.new(opt); local got
  rt:spawn_raw(function() got=pack(perform(op)) end)
  local st=rt:run(); return st,got,rt
end

-- Capacity validation and the zero-capacity rendezvous law.
do
  local pass=pcall(function() Channel.new(-1) end); eq(pass,false)
  pass=pcall(function() Channel.new(1.5) end); eq(pass,false)
  pass=pcall(function() Channel.new(0/0) end); eq(pass,false)
  ok(Channel.new(0)); ok(Channel.new(2)); ok(Channel.new(math.huge))
  local ch=Channel.new(0); eq(one(Op.each({ch:put_op('x'),ch:get_op()})).tag,'quiescent')
  local st,v=one(Op.together({ch:put_op('x'),ch:get_op()})); eq(st.tag,'found'); eq(v[1][2][1],'x')
end

-- Capacity is constructor policy, not mutable public protocol state.
do
  local ch=Channel.new(1); eq(ch.capacity,nil)
  ch.capacity=0
  local st,v=one(ch:put_op('still buffered'))
  eq(st.tag,'found'); eq(v[1],true)
end

-- Buffered completion honours candidate-source fuel rather than monopolising one scheduler step.
do
  local rt=Runtime.new({query_fuel=1,search_budget=1}); local ch=Channel.new(4); local result
  rt:spawn_raw(function() result=perform(Op.each({
    ch:put_op('A'),ch:put_op('B'),ch:put_op('C'),ch:put_op('D'),
  })) end)
  local pending=false
  for _=1,200 do
    local st=rt:run()
    if st.tag=='pending' then pending=true
    elseif st.tag=='found' and result then break
    else assert(st.tag~='quiescent','fuelled Channel completion became unavailable') end
  end
  ok(pending,'small fuel must be able to suspend Channel candidate search')
  ok(result,'fuelled Channel candidate search must eventually progress')
end

-- Complete-world cardinality rejects impossible batches before frontier completion.
do
  local ch=Channel.new(8); local puts={}
  for i=1,9 do puts[i]=ch:put_op(i) end
  local st,_,rt=one(Op.each(puts),{query_fuel=1,search_budget=1}); local steps=1
  while st.tag=='pending' and steps<20 do st=rt:run(); steps=steps+1 end
  eq(st.tag,'quiescent','over-capacity complete world must be rejected')
  ok(steps<20,'over-capacity complete world must not enter message assignment')
end

-- Bounded buffering persists only through Worlds authority and obeys FIFO across commits.
do
  local ch=Channel.new(2); local rt=Runtime.new(); local a,b,c,d
  rt:spawn_raw(function()
    a=perform(ch:put_op('A'))
    b=perform(ch:put_op('B'))
    c=perform(ch:get_op())
    d=perform(ch:get_op())
  end)
  eq(rt:run().tag,'found'); eq(a,true); eq(b,nil)
  eq(rt:run().tag,'found'); eq(b,true); eq(c,nil)
  eq(rt:run().tag,'found'); eq(c,'A'); eq(d,nil)
  eq(rt:run().tag,'found'); eq(d,'B')
end

-- Empty gets and full puts are unavailable without support.
do
  local ch=Channel.new(1); eq(one(ch:get_op()).tag,'quiescent')
  local rt=Runtime.new(); local first,second
  rt:spawn_raw(function() first=perform(ch:put_op('A')); second=perform(ch:put_op('B')) end)
  eq(rt:run().tag,'found'); eq(first,true); eq(second,nil)
  eq(rt:run().tag,'quiescent'); eq(second,nil)
end

-- `each` never gains sibling supply from a put/get pair.
do
  local ch=Channel.new(1)
  eq(one(Op.each({ch:put_op('A'),ch:get_op()})).tag,'quiescent','empty each get must not consume sibling put')
  local rt=Runtime.new(); local primed,got
  rt:spawn_raw(function()
    primed=perform(ch:put_op('old'))
    got=perform(Op.each({ch:get_op(),ch:put_op('new')}))
  end)
  eq(rt:run().tag,'found'); eq(primed,true)
  eq(rt:run().tag,'quiescent','full each put must not use sibling-freed capacity'); eq(got,nil)
end

-- `together` may use sibling supply in either direction.
do
  local ch=Channel.new(1); local st,v=one(Op.together({ch:put_op('A'),ch:get_op()}))
  eq(st.tag,'found'); eq(v[1][1][1],true); eq(v[1][2][1],'A')

  local rt=Runtime.new(); ch=Channel.new(1); local primed,joint,tail
  rt:spawn_raw(function()
    primed=perform(ch:put_op('old'))
    joint=perform(Op.together({ch:get_op(),ch:put_op('new')}))
    tail=perform(ch:get_op())
  end)
  eq(rt:run().tag,'found'); eq(primed,true)
  eq(rt:run().tag,'found'); eq(joint[1][1],'old'); eq(joint[2][1],true)
  eq(rt:run().tag,'found'); eq(tail,'new')
end

-- Separate fibres are ordinary coalition peers: a waiting get can supply capacity and a put can supply a get.
do
  local rt=Runtime.new(); local ch=Channel.new(1); local got,sent
  rt:spawn_raw(function() got=perform(ch:get_op()) end)
  rt:spawn_raw(function() sent=perform(ch:put_op('peer')) end)
  eq(rt:run().tag,'found'); eq(sent,true)
  eq(rt:run().tag,'found'); eq(got,'peer')

end

-- Strong fallback is about the complete preferred action, including peer-created room.
do
  local rt=Runtime.new(); local ch=Channel.new(1); local primed,joint,tail
  rt:spawn_raw(function()
    primed=perform(ch:put_op('old'))
    joint=perform(Op.together({
      ch:put_op('new'):or_else(Op.always(false)),
      ch:get_op(),
    }))
    tail=perform(ch:get_op())
  end)
  eq(rt:run().tag,'found'); eq(primed,true)
  eq(rt:run().tag,'found'); eq(joint[1][1],true,'sibling receive must keep preferred put available'); eq(joint[2][1],'old')
  eq(rt:run().tag,'found'); eq(tail,'new')
end

-- Transactional sequencing sees staged queue state; reverse causality does not.
do
  local ch=Channel.new(1); local st,v=one(ch:put_op('x'):and_then(ch:get_op()))
  eq(st.tag,'found'); eq(v[1],'x')
  ch=Channel.new(1); eq(one(ch:get_op():and_then(ch:put_op('x'))).tag,'quiescent')
end

-- A rejected suffix leaves the queue unchanged.
do
  local rt=Runtime.new(); local ch=Channel.new(1); local x,got
  rt:spawn_raw(function()
    x=perform(ch:put_op('kept'):and_then(Op.guard(function() return Op.never() end)):or_else(Op.always('fallback')))
    got=perform(ch:get_op():or_else(Op.always('empty')))
  end)
  eq(rt:run().tag,'found'); eq(x,'fallback')
  eq(rt:run().tag,'found'); eq(got,'empty','losing put must not leave queue state')
end

-- Two unordered puts can both commit when parent capacity supports both; both values remain exactly once.
do
  local rt=Runtime.new(); local ch=Channel.new(2); local pair,x,y
  rt:spawn_raw(function()
    pair=perform(Op.each({ch:put_op('A'),ch:put_op('B')}))
    x=perform(ch:get_op()); y=perform(ch:get_op())
  end)
  eq(rt:run().tag,'found'); eq(pair[1][1],true); eq(pair[2][1],true)
  eq(rt:run().tag,'found'); eq(rt:run().tag,'found')
  ok((x=='A' and y=='B') or (x=='B' and y=='A'),'unordered puts must retain both messages without specifying lane order')
end

-- Unbounded channels have no capacity dependency but retain FIFO for causal sends.
do
  local rt=Runtime.new(); local ch=Channel.new(math.huge); local done,a,b
  rt:spawn_raw(function()
    for i=1,12 do perform(ch:put_op(i)) end
    done=true
    a=perform(ch:get_op()); b=perform(ch:get_op())
  end)
  for _=1,14 do rt:run() end
  eq(done,true); eq(a,1); eq(b,2)
end

print('PASS channel',n,'assertions')
