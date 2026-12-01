local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Mailbox=require('fibers.mailbox')

local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end
local function found(rt,m) eq(rt:run().tag,'found',m) end

-- Construction, options and nil-payload contract.
do
  local tx,rx=Mailbox.new(); ok(tx); ok(rx)
  tx,rx=Mailbox.new(2,{full='reject_newest'}); ok(tx); ok(rx)
  local pass=pcall(function() Mailbox.new(1,{full='unknown'}) end); eq(pass,false)
  pass=pcall(function() Mailbox.new(1,'reject_newest') end); eq(pass,false)
  pass=pcall(function() tx:send_op(nil) end); eq(pass,false)
end

-- Default mailbox blocks when full and preserves FIFO.
do
  local tx,rx=Mailbox.new(1); local rt=Runtime.new(); local a,b,r
  rt:spawn_raw(function()
    a=perform(tx:send_op('A'))
    b=perform(tx:send_op('B'))
    r=perform(rx:recv_op())
  end)
  found(rt); eq(a,true)
  eq(rt:run().tag,'quiescent'); eq(b,nil); eq(r,nil)
end

-- Zero-capacity default mailbox is a true rendezvous.
do
  local tx,rx=Mailbox.new(0); local rt=Runtime.new(); local joint
  rt:spawn_raw(function() joint=perform(Op.together({tx:send_op('x'),rx:recv_op()})) end)
  found(rt); eq(joint[1][1],true); eq(joint[2][1],'x')
  local tx2,rx2=Mailbox.new(0)
  local rt2=Runtime.new(); local lone
  rt2:spawn_raw(function() lone=perform(tx2:send_op('x')) end)
  eq(rt2:run().tag,'quiescent'); eq(lone,nil)
end

-- Closing the final sender terminates receive and preserves the first close reason.
do
  local tx,rx=Mailbox.new(1); local rt=Runtime.new(); local why0,closed,v,reason,why1
  rt:spawn_raw(function()
    why0=perform(rx:why_op())
    closed=perform(tx:close_op('finished'))
    v,reason=perform(rx:recv_op())
    why1=perform(tx:why_op())
  end)
  found(rt); eq(why0,nil)
  found(rt); eq(closed,true)
  found(rt); eq(v,nil); eq(reason,'finished')
  found(rt); eq(why1,'finished')
end

-- Closing an already inactive Tx is observable and does not rewrite the first reason.
do
  local tx,rx=Mailbox.new(1); local rt=Runtime.new(); local first,again,reason
  rt:spawn_raw(function()
    first=perform(tx:close_op('first'))
    again=perform(tx:close_op('second'))
    reason=perform(rx:why_op())
  end)
  found(rt); eq(first,true)
  found(rt); eq(again,false)
  found(rt); eq(reason,'first')
end

-- Already admitted messages drain before terminal closure is observed.
do
  local tx,rx=Mailbox.new(2); local rt=Runtime.new(); local sent,closed,a,b,reason
  rt:spawn_raw(function()
    sent=perform(tx:send_op('queued'))
    closed=perform(tx:close_op('done'))
    a=perform(rx:recv_op())
    b,reason=perform(rx:recv_op())
  end)
  found(rt); eq(sent,true)
  found(rt); eq(closed,true)
  found(rt); eq(a,'queued')
  found(rt); eq(b,nil); eq(reason,'done')
end

-- Clone is independently active; last-sender closure, not first close, is terminal.
do
  local tx,rx=Mailbox.new(1); local rt=Runtime.new(); local clone,c1,pending,sent,c2,msg,terminal,reason
  rt:spawn_raw(function()
    clone=perform(tx:clone_op())
    c1=perform(tx:close_op('first'))
    pending=perform(rx:recv_op():or_else(Op.always('open')))
    sent=perform(clone:send_op('from clone'))
    c2=perform(clone:close_op('second'))
    msg=perform(rx:recv_op())
    terminal,reason=perform(rx:recv_op())
  end)
  found(rt); ok(getmetatable(clone)==Mailbox.Tx)
  found(rt); eq(c1,true)
  found(rt); eq(pending,'open','one live clone must keep mailbox open')
  found(rt); eq(sent,true)
  found(rt); eq(c2,true)
  found(rt); eq(msg,'from clone')
  found(rt); eq(terminal,nil); eq(reason,'first')
end

-- Cloning an inactive endpoint yields an inactive endpoint with the same terminal reason.
do
  local tx,rx=Mailbox.new(1); local rt=Runtime.new(); local clone,sent,reason,terminal
  rt:spawn_raw(function()
    perform(tx:close_op('closed'))
    clone=perform(tx:clone_op())
    sent,reason=perform(clone:send_op('no'))
    terminal=perform(rx:recv_op())
  end)
  found(rt); found(rt); ok(getmetatable(clone)==Mailbox.Tx)
  found(rt); eq(sent,nil); eq(reason,'closed')
  found(rt); eq(terminal,nil)
end

-- A final close can positively support terminal receive under together, but not under each.
do
  local tx,rx=Mailbox.new(0); local rt=Runtime.new(); local joint
  rt:spawn_raw(function() joint=perform(Op.together({tx:close_op('joint'),rx:recv_op()})) end)
  found(rt); eq(joint[1][1],true); eq(joint[2][1],nil); eq(joint[2][2],'joint')

  tx,rx=Mailbox.new(0); rt=Runtime.new(); local separate
  rt:spawn_raw(function() separate=perform(Op.each({tx:close_op('no'),rx:recv_op()})) end)
  eq(rt:run().tag,'quiescent'); eq(separate,nil,'each must not let sibling close establish terminal receive')
end

-- reject_newest rejects only when the normal complete send is unavailable now.
do
  local tx,rx=Mailbox.reject_newest(1); local rt=Runtime.new(); local a,b,br,d0,r
  rt:spawn_raw(function()
    a=perform(tx:send_op('A'))
    b,br=perform(tx:send_op('B'))
    d0=perform(rx:dropped_op())
    r=perform(rx:recv_op())
  end)
  found(rt); eq(a,true)
  found(rt); eq(b,false); eq(br,'full')
  found(rt); eq(d0,1)
  found(rt); eq(r,'A')
end

-- A sibling receive which creates capacity prevents reject_newest fallback.
do
  local tx,rx=Mailbox.new(1,{full='reject_newest'}); local rt=Runtime.new(); local primed,joint,dropped,tail
  rt:spawn_raw(function()
    primed=perform(tx:send_op('old'))
    joint=perform(Op.together({tx:send_op('new'),rx:recv_op()}))
    dropped=perform(rx:dropped_op())
    tail=perform(rx:recv_op())
  end)
  found(rt); eq(primed,true)
  found(rt); eq(joint[1][1],true); eq(joint[2][1],'old')
  found(rt); eq(dropped,0,'preferred ordinary send must avoid rejection')
  found(rt); eq(tail,'new')
end

-- Capacity-zero reject_newest is a transactional try-send, not a local probe.
do
  local tx,rx=Mailbox.reject_newest(0); local rt=Runtime.new(); local rejected,why,d1,joint,d2
  rt:spawn_raw(function()
    rejected,why=perform(tx:send_op('none'))
    d1=perform(rx:dropped_op())
    joint=perform(Op.together({tx:send_op('peer'),rx:recv_op()}))
    d2=perform(rx:dropped_op())
  end)
  found(rt); eq(rejected,false); eq(why,'full')
  found(rt); eq(d1,1)
  found(rt); eq(joint[1][1],true); eq(joint[2][1],'peer')
  found(rt); eq(d2,1,'successful rendezvous must not count as rejected')
end

-- drop_oldest atomically evicts the oldest message only after ordinary admission is refuted.
do
  local tx,rx=Mailbox.drop_oldest(2); local rt=Runtime.new(); local a,b,c,dropped,x,y
  rt:spawn_raw(function()
    a=perform(tx:send_op('A'))
    b=perform(tx:send_op('B'))
    c=perform(tx:send_op('C'))
    dropped=perform(rx:dropped_op())
    x=perform(rx:recv_op())
    y=perform(rx:recv_op())
  end)
  found(rt); eq(a,true)
  found(rt); eq(b,true)
  found(rt); eq(c,true)
  found(rt); eq(dropped,1)
  found(rt); eq(x,'B')
  found(rt); eq(y,'C')
end

-- A sibling receive which makes normal admission possible prevents drop_oldest fallback.
do
  local tx,rx=Mailbox.new(1,{full='drop_oldest'}); local rt=Runtime.new(); local primed,joint,dropped,tail
  rt:spawn_raw(function()
    primed=perform(tx:send_op('old'))
    joint=perform(Op.together({tx:send_op('new'),rx:recv_op()}))
    dropped=perform(rx:dropped_op())
    tail=perform(rx:recv_op())
  end)
  found(rt); eq(primed,true)
  found(rt); eq(joint[1][1],true); eq(joint[2][1],'old')
  found(rt); eq(dropped,0,'preferred ordinary send must avoid eviction')
  found(rt); eq(tail,'new')
end

-- Capacity-zero drop_oldest reduces to reject_newest semantics.
do
  local tx,rx=Mailbox.drop_oldest(0); local rt=Runtime.new(); local rejected,reason,dropped
  rt:spawn_raw(function()
    rejected,reason=perform(tx:send_op('x'))
    dropped=perform(rx:dropped_op())
  end)
  found(rt); eq(rejected,false); eq(reason,'full')
  found(rt); eq(dropped,1)
end

-- Losing larger transactions leave mailbox queue and metadata unchanged.
do
  local tx,rx=Mailbox.reject_newest(1); local rt=Runtime.new(); local x,dropped,empty
  rt:spawn_raw(function()
    x=perform(tx:send_op('lost'):and_then(Op.never()):or_else(Op.always('fallback')))
    dropped=perform(rx:dropped_op())
    empty=perform(rx:recv_op():or_else(Op.always('empty')))
  end)
  found(rt); eq(x,'fallback')
  found(rt); eq(dropped,0)
  found(rt); eq(empty,'empty')
end


print('PASS mailbox',n,'assertions')
