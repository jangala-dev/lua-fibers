package.path='./src/?.lua;./src/?/init.lua;'..package.path
local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local perform=require('fibers.perform')
local Channel=require('fibers.channel')
local Mailbox=require('fibers.mailbox')
local Action=require('fibers.action')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function run1(fn)
  local rt=Runtime.new({}); local out={}
  rt:spawn_raw(function() out={fn(rt)} end)
  for _=1,50 do local st=rt:run(); if st.tag=='idle' or st.tag=='quiescent' then break end end
  return out,rt
end

-- map is speculative value transformation on the same proof.
do
  local out=run1(function(rt) return perform(Op.always(2):map(function(x) return x+3 end)) end)
  eq(out[1],5)
end

-- Buffered Channel serial state and causal observation.
do
  local out=run1(function(rt)
    local ch=Channel.new(2)
    local a=perform(ch:put_op('A'))
    local b=perform(ch:put_op('B'))
    local x=perform(ch:get_op())
    local y=perform(ch:get_op())
    return a,b,x,y
  end)
  eq(out[1],true); eq(out[2],true); eq(out[3],'A'); eq(out[4],'B')
end

-- each cannot gain sibling support; together can.
do
  local out=run1(function(rt)
    local ch=Channel.new(1)
    local a=perform(Op.each(ch:put_op('x'),ch:get_op()):or_else(Op.always('blocked')))
    local b=perform(Op.together(ch:put_op('y'),ch:get_op()))
    return a,b
  end)
  eq(out[1],'blocked')
  eq(out[2][1][1],true); eq(out[2][2][1],'y')
end

-- Cross-fibre zero-capacity rendezvous is one complete action, no solo executor.
do
  local rt=Runtime.new({}); local got,sent
  rt:spawn_raw(function() local ch=rt._test_ch; got=perform(ch:get_op()) end)
  local ch=Channel.new(0); rt._test_ch=ch
  -- first fibre does not run until scheduling, so the channel is available now
  rt:spawn_raw(function() sent=perform(ch:put_op('peer')) end)
  for _=1,20 do local st=rt:run(); if st.tag=='idle' then break end end
  eq(got,'peer'); eq(sent,true)
end

-- Strong fallback: sibling receive makes normal send available, so reject does not fire.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.reject_newest(1)
    perform(tx:send_op('old'))
    local rows=perform(Op.together(tx:send_op('new'),rx:recv_op()))
    local dropped=perform(rx:dropped_op())
    local tail=perform(rx:recv_op())
    return rows,dropped,tail
  end)
  eq(out[1][1][1],true); eq(out[1][2][1],'old'); eq(out[2],0); eq(out[3],'new')
end

-- Genuine unavailability opens reject fallback.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.reject_newest(1)
    perform(tx:send_op('A'))
    local ok1,why=perform(tx:send_op('B'))
    local dropped=perform(rx:dropped_op())
    local x=perform(rx:recv_op())
    return ok1,why,dropped,x
  end)
  eq(out[1],false); eq(out[2],'full'); eq(out[3],1); eq(out[4],'A')
end

-- Last close may positively support terminal receive under together, but not each.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.new(0)
    local each=perform(Op.each(tx:close_op('no'),rx:recv_op()):or_else(Op.always('blocked')))
    -- each fallback means the close did not commit; close and receive jointly now.
    local joint=perform(Op.together(tx:close_op('done'),rx:recv_op()))
    return each,joint
  end)
  eq(out[1],'blocked')
  eq(out[2][1][1],true); eq(out[2][2][1],nil); eq(out[2][2][2],'done')
end

-- Preference coordinates are stable across coalition compilation: a preferred
-- cross-fibre rendezvous dominates the same waiter's solo fallback, and the
-- dominated fallback guard is never constructed.
do
  local rt=Runtime.new({}); local ch=Channel.new(0); local got,opened
  opened=0
  rt:spawn_raw(function()
    got=perform(ch:get_op():or_else(Op.guard(function()
      opened=opened+1
      return Op.always('fallback')
    end)))
  end)
  rt:spawn_raw(function() perform(ch:put_op('preferred')) end)
  for _=1,20 do local st=rt:run(); if st.tag=='idle' then break end end
  eq(got,'preferred'); eq(opened,0,'dominated cross-coalition fallback guard opened')
end

-- Guard is supported only as the small dynamic bridge Mailbox clone needs in Action.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.new(1)
    local clone=perform(tx:clone_op())
    perform(tx:close_op('first'))
    local sent=perform(clone:send_op('ok'))
    local msg=perform(rx:recv_op())
    return clone,sent,msg
  end)
  ok(getmetatable(out[1])==Mailbox.Tx); eq(out[2],true); eq(out[3],'ok')
end

-- No search coroutine or Source machinery was reintroduced.
do
  local original=coroutine.create; local creates=0
  coroutine.create=function(fn) creates=creates+1; return original(fn) end
  local q=Action.question({world=false,u=false},Op.always('x'):or_else(Op.always('y')))
  local k,h=q:step(); coroutine.create=original
  eq(k,'Hit'); eq(h.values[1],'x'); eq(creates,0)
  local f=assert(io.open('src/fibers/action.lua','rb')); local text=f:read('*a'); f:close()
  ok(not text:find("require%(['\"]fibers%.source"),'Action imported Source')
  ok(not text:find('coroutine%.create'),'Action created a search coroutine')
end

-- Causal Channel state: staged put is visible to later get, but reverse order is blocked.
do
  local out=run1(function(rt)
    local ch=Channel.new(1)
    local x=perform(ch:put_op('x'):and_then(ch:get_op()))
    local y=perform(ch:get_op():and_then(ch:put_op('y')):or_else(Op.always('blocked')))
    return x,y
  end)
  eq(out[1],'x'); eq(out[2],'blocked')
end

-- Losing larger transaction leaves no buffered state behind.
do
  local out=run1(function(rt)
    local ch=Channel.new(1)
    local x=perform(ch:put_op('lost'):and_then(Op.guard(function() return Op.never() end)):or_else(Op.always('fallback')))
    local y=perform(ch:get_op():or_else(Op.always('empty')))
    return x,y
  end)
  eq(out[1],'fallback'); eq(out[2],'empty')
end

-- Unordered buffered puts do not acquire Lua lane order: both FIFO successors are lawful.
do
  local out=run1(function(rt)
    local ch=Channel.new(2)
    perform(Op.each(ch:put_op('A'),ch:put_op('B')))
    local a=perform(ch:get_op()); local b=perform(ch:get_op())
    return a,b
  end)
  ok((out[1]=='A' and out[2]=='B') or (out[1]=='B' and out[2]=='A'),'unordered puts acquired invalid FIFO contents')
end

-- drop_oldest is fallback only: full mailbox replaces oldest and increments count.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.drop_oldest(2)
    perform(tx:send_op('A')); perform(tx:send_op('B'))
    local okc=perform(tx:send_op('C'))
    local d=perform(rx:dropped_op())
    local x=perform(rx:recv_op()); local y=perform(rx:recv_op())
    return okc,d,x,y
  end)
  eq(out[1],true); eq(out[2],1); eq(out[3],'B'); eq(out[4],'C')
end

-- Zero-capacity reject is a real try-send; a joint receiver rescues preferred admission.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.reject_newest(0)
    local a,why=perform(tx:send_op('none'))
    local d1=perform(rx:dropped_op())
    local rows=perform(Op.together(tx:send_op('peer'),rx:recv_op()))
    local d2=perform(rx:dropped_op())
    return a,why,d1,rows,d2
  end)
  eq(out[1],false); eq(out[2],'full'); eq(out[3],1)
  eq(out[4][1][1],true); eq(out[4][2][1],'peer'); eq(out[5],1)
end

-- Closing an already closed sender is idempotent and preserves first reason.
do
  local out=run1(function(rt)
    local tx,rx=Mailbox.new(1)
    local a=perform(tx:close_op('first'))
    local b=perform(tx:close_op('second'))
    local why=perform(rx:why_op())
    return a,b,why
  end)
  eq(out[1],true); eq(out[2],false); eq(out[3],'first')
end

print('PASS protocol semantics',assertions,'assertions')
