local fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Task=require('fibers.task')
local Channel=require('fibers.channel')
local Mailbox=require('fibers.mailbox')
local Cell=require('fibers.cell')
local Counter=require('fibers.counter')
local Pulse=require('fibers.pulse')
local Semaphore=require('fibers.semaphore')

local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,m) n=n+1; assert(x,m or 'expected truthy') end

-- The public centre follows the original V1 shape without restoring its old
-- Lifetime/supervision machinery: run supplies a root Scope and current_scope
-- is mechanical execution context only.
eq(fibers.current_scope(),nil)
local root_seen,child_seen,nested_seen,restored,unawaited=false,false,false,false,false
local a,b=fibers.run(function(root)
  ok(Scope.is(root)); eq(fibers.current_scope(),root)
  root_seen=true

  local task=fibers.spawn(function(work)
    ok(Scope.is(work)); eq(fibers.current_scope(),work)
    child_seen=true
    return 'child',7
  end,{label='public-child'})
  ok(Task.is(task)); eq(task:label(),'public-child'); task:label(nil); eq(task:label(),nil); task:label('public-child')
  local x,y=task:await(); eq(x,'child'); eq(y,7)

  fibers.scope({label='nested'},function(inner)
    eq(fibers.current_scope(),inner); eq(inner:label(),'nested'); inner:label(nil); eq(inner:label(),nil); inner:label('nested')
    nested_seen=true
  end)
  restored=fibers.current_scope()==root

  fibers.spawn(function() unawaited=true end)
  return 'root',9
end)
eq(a,'root'); eq(b,9); ok(root_seen); ok(child_seen); ok(nested_seen); ok(restored); ok(unawaited)
eq(fibers.current_scope(),nil)

eq(pcall(function() fibers.spawn(function() end) end),false)
eq(pcall(function() fibers.scope(function() end) end),false)

-- Direct methods are exact performing twins of the _op surface.
fibers.run(function()
  local ch=Channel.new(1)
  eq(ch:put('message'),true); eq(ch:get(),'message')

  local tx,rx=Mailbox.new(1)
  eq(tx:send('mail'),true); eq(rx:recv(),'mail')
  local tx2=tx:clone(); ok(tx2~=tx); eq(tx2:close('clone done'),true); eq(tx:close('done'),true)
  local ended,reason=rx:recv(); eq(ended,nil); eq(reason,'clone done')

  local cell=Cell.new({x=1})
  local v=cell:read(); eq(v.x,1); v.x=99; eq(cell:read().x,1)
  eq(cell:expect({x=1}),true); eq(cell:write({x=2}),true); eq(cell:wait_until(function(x) return x.x==2 end).x,2)
  eq(cell:match(function(x) return x.x==2,x.x end),2)

  local counter=Counter.new(1)
  eq(counter:read(),1); eq(counter:add(2),true); eq(counter:bump(),true); eq(counter:take(1),true)
  eq(counter:give(1),true); eq(counter:equal(4),4); eq(counter:at_least(3),4); eq(counter:at_most(5),4)

  local pulse=Pulse.new(3)
  eq(pulse:version(),3); eq(pulse:signal(),4); local changed,why=pulse:changed(3); eq(changed,4); eq(why,nil)
  eq(pulse:close('done'),true); eq(pulse:is_closed(),true); eq(pulse:why(),'done')

  local sem=Semaphore.new(2)
  eq(sem:available(),2); eq(sem:acquire(),true); eq(sem:available(),1); eq(sem:release(),true)
end)

-- Named combinators are presentation sugar; prefer is nested strong fallback.
fibers.run(function()
  local name,value=fibers.perform(Op.named_choice({ready=Op.always(5)}))
  eq(name,'ready'); eq(value,5)
  local rows=fibers.perform(Op.named_each({one=Op.always(1),many=Op.always(2,3)}))
  eq(rows.one,1); eq(rows.many[1],2); eq(rows.many[2],3); eq(rows._rows.one[1],1)
  local joint=fibers.perform(Op.named_together({left=Op.always('l'),right=Op.always('r')}))
  eq(joint.left,'l'); eq(joint.right,'r')
  eq(fibers.perform(Op.prefer({Op.never(),Op.always('second'),Op.always('third')})),'second')
  ok(Op.is_op(Op.prefer()))
end)

-- Initial adoption is part of the complete spawn transaction. Losing admission
-- starts no coroutine and leaves every responsibility at its source Scope.
local started=0
local final=fibers.run(function(root)
  local r1=fibers.perform(root:new_ownable_op())
  local r2=fibers.perform(root:new_ownable_op())
  local losing=root:spawn_op(function() started=started+1 end,{adopt={{item=r1},{item=r2}}})
    :and_then(Op.never()):or_else(Op.always('lost'))
  eq(fibers.perform(losing),'lost'); eq(started,0)
  eq(fibers.perform(root:owns_op(r1)),true); eq(fibers.perform(root:owns_op(r2)),true)

  local task=fibers.spawn(function(work)
    started=started+1
    eq(fibers.perform(work:owns_op(r1)),true); eq(fibers.perform(work:owns_op(r2)),true)
    eq(fibers.perform(root:owns_op(r1)),false); eq(fibers.perform(root:owns_op(r2)),false)
    ok(work:retire(r1,'done')); ok(work:retire(r2,'done'))
    return 'adopted'
  end,{adopt={{item=r1},{item=r2}}})
  return task:await()
end)
eq(final,'adopted'); eq(started,1)

-- Participant-side await raises the task body failure after complete outcome.
local pass,err=pcall(function()
  fibers.run(function()
    local task=fibers.spawn(function() error('public task failure') end)
    task:await()
  end)
end)
eq(pass,false); ok(tostring(err):find('public task failure',1,true)~=nil)

-- Public option validation is strict enough to catch accidental API drift.
eq(pcall(function() fibers.run(function() end,{unknown=true}) end),false)
eq(pcall(function() fibers.run(function() fibers.spawn(function() end,{unknown=true}) end) end),false)
eq(pcall(function()
  fibers.run(function(root)
    local item=fibers.perform(root:new_ownable_op())
    fibers.spawn(function() end,{adopt={[2]={item=item}}})
  end)
end),false)
eq(pcall(function()
  fibers.run(function(root)
    local item=fibers.perform(root:new_ownable_op())
    fibers.spawn(function() end,{adopt={{item=item,unknown=true}}})
  end)
end),false)
eq(pcall(function() fibers.run(function() fibers.scope({unknown=true},function() end) end) end),false)

print('PASS public centre',n,'assertions')
