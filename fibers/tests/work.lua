package.path='./src/?.lua;./src/?/init.lua;'..package.path
local perform=require('fibers.perform')

local W=require('worlds')
local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local Action=require('fibers.action')
local Universe=require('fibers.universe')
local Channel=require('fibers.channel')
local Mailbox=require('fibers.mailbox')
local Cell=require('fibers.cell')
local Counter=require('fibers.counter')
local Pulse=require('fibers.pulse')

local n=0
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end

-- Count exact semantic/mechanical edge operations rather than elapsed time.
-- The wrappers are test-only and mutate the shared Worlds module table, so the
-- the already-loaded runtime observes them without production hooks.
local names={'advance','join','solve','development_builder','builder'}
local original,work={},{}
for _,name in ipairs(names) do
  original[name]=W[name]
  W[name]=function(...)
    work[name]=(work[name] or 0)+1
    return original[name](...)
  end
end

local function reset()
  for _,name in ipairs(names) do work[name]=0 end
  work.runs,work.found,work.pending,work.quiescent=0,0,0,0
end
local function drive(rt,done,limit)
  limit=limit or 100000
  for _=1,limit do
    if done() then return end
    local st=rt:run(); work.runs=work.runs+1; work[st.tag]=(work[st.tag] or 0)+1
    if st.tag=='quiescent' and not done() then error('ratchet workload became quiescent',0) end
  end
  error('ratchet workload exceeded scheduler-step guard',0)
end
local function no_reference_path(label)
  eq(work.solve,0,label..' must not invoke Worlds Match search')
  eq(work.join,0,label..' must not invoke generic Worlds join')
end

local N=8

-- Data-only actions remain data-only.  N successful `always` commits require no
-- semantic materialisation at all; the sole advance is final fibre retirement.
do
  reset(); local rt=Runtime.new(); local done=false
  rt:spawn_raw(function() for i=1,N do eq(perform(Op.always(i)),i) end; done=true end)
  drive(rt,function() return done end)
  eq(work.runs,N,'always must need one scheduler decision per result')
  eq(work.found,N,'always must commit on each scheduler decision')
  eq(work.advance,1,'always must not materialise Worlds Geometry per operation')
  eq(work.development_builder,2,'always must only build initial/retirement developments')
  eq(work.builder,1,'runtime must build its live world once')
  no_reference_path('always')
end

-- A rendezvous coalition is one complete action.  The N message transfers each
-- consume one Worlds advance; the two extra advances are the two fibre retirements.
do
  reset(); local rt=Runtime.new(); local ch=Channel.new(0); local sent,received=0,0
  rt:spawn_raw(function() for i=1,N do assert(perform(ch:put_op(i))); sent=sent+1 end end)
  rt:spawn_raw(function() for i=1,N do eq(perform(ch:get_op()),i); received=received+1 end end)
  drive(rt,function() return sent==N and received==N end)
  eq(work.runs,N,'rendezvous must need one scheduler decision per delivered message')
  eq(work.advance,N+2,'rendezvous must materialise once per message plus fibre retirement')
  eq(work.development_builder,N+3,'rendezvous must build one action development per message')
  no_reference_path('rendezvous')
end

-- Serial buffered traffic necessarily has one state transition for put and one
-- for get.  No hidden query/join round trip may reappear.
do
  reset(); local rt=Runtime.new(); local ch=Channel.new(1); local done=false
  rt:spawn_raw(function()
    for i=1,N do assert(perform(ch:put_op(i))); eq(perform(ch:get_op()),i) end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,2*N,'buffered serial traffic must need one scheduler decision per operation')
  eq(work.advance,2*N+1,'buffered serial traffic must advance exactly once per operation plus retirement')
  eq(work.development_builder,2*N+2,'buffered serial traffic must build exactly one development per operation')
  no_reference_path('buffered Channel')
end

-- Joint put/get is deliberately wider: two protocol operations share one exact
-- development and one exact advance.  This is the performance property which
-- lets transactional width amortise the kernel rather than multiplying it.
do
  reset(); local rt=Runtime.new(); local ch=Channel.new(1); local done=false
  rt:spawn_raw(function()
    for i=1,N do
      local rows=perform(Op.together({ch:put_op(i),ch:get_op()}))
      eq(rows[1][1],true); eq(rows[2][1],i)
    end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,N,'joint put/get must need one scheduler decision per complete action')
  eq(work.advance,N+1,'joint put/get must advance once per complete action plus retirement')
  eq(work.development_builder,N+2,'joint put/get must build one development per complete action')
  no_reference_path('joint Channel')
end

-- Ordinary Mailbox send/receive uses the same compact Action path.  Metadata and
-- queue law are reconciled inside the complete action rather than via separate
-- Worlds transactions.
do
  reset(); local rt=Runtime.new(); local tx,rx=Mailbox.new(1); local done=false
  rt:spawn_raw(function()
    for i=1,N do assert(perform(tx:send_op(i))); eq(perform(rx:recv_op()),i) end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,2*N,'Mailbox block path must need one scheduler decision per operation')
  eq(work.advance,2*N+1,'Mailbox block path must advance once per operation plus retirement')
  eq(work.development_builder,2*N+2,'Mailbox block path must build one development per operation')
  no_reference_path('Mailbox block path')
end

-- Strong fallback remains inside the unified Action preference path. Filling a reject_newest
-- mailbox, rejecting the next send and draining the old message are three
-- complete actions, not a second Match/Close executor.
do
  reset(); local rt=Runtime.new(); local tx,rx=Mailbox.reject_newest(1); local done=false
  rt:spawn_raw(function()
    for i=1,N do
      assert(perform(tx:send_op(i)))
      local accepted,reason=perform(tx:send_op('rejected'))
      eq(accepted,false); eq(reason,'full')
      eq(perform(rx:recv_op()),i)
    end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,3*N,'static strong fallback must remain one scheduler decision per complete action')
  eq(work.advance,3*N+1,'static strong fallback must advance once per complete action plus retirement')
  eq(work.development_builder,3*N+2,'static strong fallback must build one development per complete action')
  no_reference_path('Mailbox strong fallback')
end

-- Cell replacement/read uses the same compact state path: one publication per
-- operation, with no reference Match/Join executor.
do
  reset(); local rt=Runtime.new(); local cell=Cell.new(0); local done=false
  rt:spawn_raw(function()
    for i=1,N do assert(perform(cell:write_op(i))); eq(perform(cell:read_op()),i) end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,2*N,'Cell traffic must need one scheduler decision per operation')
  eq(work.advance,2*N+1,'Cell traffic must advance once per operation plus retirement')
  eq(work.development_builder,2*N+2,'Cell traffic must build one development per operation')
  no_reference_path('Cell')
end

-- Counter arithmetic remains a direct section law rather than a hidden Cell or
-- resource evaluator.
do
  reset(); local rt=Runtime.new(); local counter=Counter.bounded(1); local done=false
  rt:spawn_raw(function()
    for _=1,N do assert(perform(counter:take_op())); assert(perform(counter:give_op())) end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,2*N,'Counter traffic must need one scheduler decision per operation')
  eq(work.advance,2*N+1,'Counter traffic must advance once per operation plus retirement')
  eq(work.development_builder,2*N+2,'Counter traffic must build one development per operation')
  no_reference_path('Counter')
end

-- A joint Pulse signal/wait is one compact completion and one exact publication.
do
  reset(); local rt=Runtime.new(); local pulse=Pulse.new(); local done=false
  rt:spawn_raw(function()
    for i=1,N do
      local rows=perform(Op.together({pulse:signal_op(),pulse:changed_op(i-1)}))
      eq(rows[1][1],i); eq(rows[2][1],i)
    end
    done=true
  end)
  drive(rt,function() return done end)
  eq(work.runs,N,'Pulse joint traffic must need one scheduler decision per action')
  eq(work.advance,N+1,'Pulse joint traffic must advance once per action plus retirement')
  eq(work.development_builder,N+2,'Pulse joint traffic must build one development per action')
  no_reference_path('Pulse')
end

-- Unified-shape ratchets: the common surface must compile directly into the one
-- Action representation.  Fresh clone construction remains dynamic, but it is
-- represented as an Action guard rather than falling back to another executor.
do
  local ch=Channel.new(1); local tx=select(1,Mailbox.new(1)); local cell=Cell.new(0)
  local counter=Counter.new(); local pulse=Pulse.new(); local u=Universe.new(); local token={}
  local owner=u:object(token,'fibers.work.owner')
  local function compiled(op)
    local c=Action.compile(op); ok(c and c.root,'Action compilation failed'); return c
  end
  local a=compiled(Op.always(1)); eq(#a.actions,0,'always acquired protocol actions')
  local g=compiled(ch:get_op()); eq(#g.actions,1,'Channel get lost compact Action lowering')
  local p=compiled(ch:put_op('x')); eq(#p.actions,1,'Channel put lost compact Action lowering')
  local m=compiled(tx:send_op('x')); ok(#m.actions>=1,'Mailbox send lost Action lowering')
  eq(#compiled(cell:read_op()).actions,1,'Cell read lost compact Action lowering')
  eq(#compiled(counter:give_op()).actions,1,'Counter give lost compact Action lowering')
  eq(#compiled(pulse:signal_op()).actions,1,'Pulse signal lost compact Action lowering')
  local clone=compiled(tx:clone_op()); eq(clone.root.kind,'guard','fresh Mailbox clone must remain explicit dynamic construction')
end

for _,name in ipairs(names) do W[name]=original[name] end
print('PASS work ratchets',n,'assertions')
