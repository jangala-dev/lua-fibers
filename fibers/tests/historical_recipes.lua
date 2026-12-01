-- Ports of behavioural scenarios from pre-Worlds recipes/tests.  The retired
-- PriorityQueue and CountdownLatch implementations are deliberately not ported:
-- priority is derived from Op.prefer and countdown from Counter's exact law.
package.path='./src/?.lua;./src/?/init.lua;'..package.path
local fibers=require('fibers')
local perform=fibers.perform
local Op=require('fibers.op')
local Mailbox=require('fibers.mailbox')
local Pulse=require('fibers.pulse')
local Counter=require('fibers.counter')
local Runtime=require('fibers.runtime')
local n=0
local function ok(v,msg) n=n+1; assert(v,msg or 'expected truthy') end
local function eq(a,b,msg) n=n+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function drive(rt,limit)
  for _=1,limit or 100 do
    local st=rt:run()
    if st.tag=='idle' or st.tag=='quiescent' then return st end
  end
  error('historical recipe drive limit')
end

-- Old priority-queue recipe: queued high priority is selected before queued
-- low priority, without a PriorityQueue resource kind or separate selector.
do
  local first,second,pending=fibers.run(function()
    local high_tx,high_rx=Mailbox.new(2)
    local low_tx,low_rx=Mailbox.new(2)
    perform(low_tx:send_op('low-1'))
    perform(high_tx:send_op('high-1'))
    local take=function()
      return perform(Op.prefer(
        high_rx:recv_op():map(function(v)return 'high:'..v end),
        low_rx:recv_op():map(function(v)return 'low:'..v end)))
    end
    local one,two=take(),take()
    local no_more=perform(Op.prefer(high_rx:recv_op(),low_rx:recv_op())
      :or_else(Op.always('empty')))
    return one,two,no_more
  end)
  eq(first,'high:high-1'); eq(second,'low:low-1'); eq(pending,'empty')
end

-- Old priority queue's same-transaction handoff: a high-priority send and
-- receive can complete in one joint world without an intermediate Task.
do
  local value=fibers.run(function()
    local tx,rx=Mailbox.new(0)
    local rows=perform(Op.together({tx:send_op('urgent'),rx:recv_op()}))
    eq(rows[1][1],true)
    return rows[2][1]
  end)
  eq(value,'urgent')
end

-- Old countdown latch recipe, minus the old compound framework: a final take
-- may supply zero_op in together; each cannot borrow a sibling's decrement.
do
  local isolated,rows,after=fibers.run(function()
    local count=Counter.range(1,0,3)
    local absent=perform(Op.each({count:take_op(1),count:zero_op()})
      :or_else(Op.always('not done')))
    local joint=perform(Op.together({count:take_op(1),count:zero_op()}))
    return absent,joint,perform(count:read_op())
  end)
  eq(isolated,'not done'); eq(rows[1][1],true); eq(rows[2][1],0); eq(after,0)
end

-- A zero-to-negative countdown is absent and cannot partially debit quantity.
do
  local outcome,remaining=fibers.run(function()
    local count=Counter.range(0,0,3)
    return perform(count:take_op():or_else(Op.always('no negative'))),perform(count:read_op())
  end)
  eq(outcome,'no negative'); eq(remaining,0)
end

-- Old messaging recipe: last sender close is observed only after messages
-- drain; a cloned active sender keeps the receive endpoint live.
do
  local payload,ending,reason=fibers.run(function()
    local first,rx=Mailbox.new(2)
    local second=perform(first:clone_op())
    perform(first:close_op('first'))
    eq(perform(rx:recv_op():or_else(Op.always('open'))),'open')
    eq(perform(second:send_op('message')),true)
    perform(second:close_op('second'))
    local data=perform(rx:recv_op())
    local terminal,why=perform(rx:recv_op())
    return data,terminal,why
  end)
  eq(payload,'message'); eq(ending,nil); eq(reason,'first')
end

-- Old pulse recipe: terminal closure wakes a blocked change observation;
-- no lost wake-up or extra Task is required.
do
  local rt=Runtime.new(); local p=Pulse.new(); local observed,reason
  rt:spawn_raw(function() observed,reason=perform(p:changed_op(0)) end)
  rt:spawn_raw(function() perform(p:close_op('shutdown')) end)
  eq(drive(rt).tag,'idle'); eq(observed,nil); eq(reason,'shutdown')
end

print('PASS historical recipes',n,'assertions')
