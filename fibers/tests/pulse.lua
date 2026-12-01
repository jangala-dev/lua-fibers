local perform=require('fibers.perform')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Pulse=require('fibers.pulse')

local n=0
local function eq(a,b,m) n=n+1; assert(a==b,(m or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function found(rt,m) eq(rt:run().tag,'found',m) end

-- Pulse begins open at version zero and changed waits for something new.
do
  local rt=Runtime.new(); local p=Pulse.new(); local version,closed,waiting
  rt:spawn_raw(function()
    version=perform(p:version_op())
    closed=perform(p:is_closed_op())
    waiting=perform(p:changed_op(0):or_else(Op.always('waiting')))
  end)
  found(rt); eq(version,0)
  found(rt); eq(closed,false)
  found(rt); eq(waiting,'waiting')
end

-- Signals advance monotonically; unseen change is observable.
do
  local rt=Runtime.new(); local p=Pulse.new(); local s1,s2,v,changed,reason
  rt:spawn_raw(function()
    s1=perform(p:signal_op()); s2=perform(p:signal_op()); v=perform(p:version_op())
    changed,reason=perform(p:changed_op(0))
  end)
  found(rt); eq(s1,1)
  found(rt); eq(s2,2)
  found(rt); eq(v,2)
  found(rt); eq(changed,2); eq(reason,nil)
end

-- Unordered signals coalesce into one later observation without inventing order.
do
  local rt=Runtime.new(); local p=Pulse.new(); local rows,v
  rt:spawn_raw(function()
    rows=perform(Op.each({p:signal_op(),p:signal_op()}))
    v=perform(p:version_op())
  end)
  found(rt); eq(rows[1][1],2); eq(rows[2][1],2)
  found(rt); eq(v,2)
end

-- together may let a sibling signal satisfy changed; each may not.
do
  local rt=Runtime.new(); local p=Pulse.new(); local isolated,joint
  rt:spawn_raw(function()
    isolated=perform(Op.each({p:signal_op(),p:changed_op(0)}):or_else(Op.always('isolated')))
    joint=perform(Op.together({p:signal_op(),p:changed_op(0)}))
  end)
  found(rt); eq(isolated,'isolated')
  found(rt); eq(joint[1][1],1); eq(joint[2][1],1); eq(joint[2][2],nil)
end

-- Closure is terminal; sibling close may satisfy a waiter when no change is pending.
do
  local rt=Runtime.new(); local p=Pulse.new(); local joint,closed,why,signal,again
  rt:spawn_raw(function()
    joint=perform(Op.together({p:close_op('done'),p:changed_op(0)}))
    closed=perform(p:is_closed_op()); why=perform(p:why_op())
    signal=perform(p:signal_op()); again=perform(p:close_op('other'))
  end)
  found(rt); eq(joint[1][1],true); eq(joint[2][1],nil); eq(joint[2][2],'done')
  found(rt); eq(closed,true)
  found(rt); eq(why,'done')
  found(rt); eq(signal,nil)
  found(rt); eq(again,false)
end

-- False is a valid close reason and is preserved rather than collapsed to nil.
do
  local rt=Runtime.new(); local p=Pulse.new(); local closed,why,value,reason
  rt:spawn_raw(function()
    closed=perform(p:close_op(false)); why=perform(p:why_op())
    value,reason=perform(p:changed_op(0))
  end)
  found(rt); eq(closed,true)
  found(rt); eq(why,false)
  found(rt); eq(value,nil); eq(reason,false)
end

-- An unseen change is observed before terminal closure.
do
  local rt=Runtime.new(); local p=Pulse.new(); local v1,r1,v2,r2
  rt:spawn_raw(function()
    perform(Op.together({p:signal_op(),p:close_op('finished')}))
    v1,r1=perform(p:changed_op(0))
    v2,r2=perform(p:changed_op(1))
  end)
  found(rt)
  found(rt); eq(v1,1); eq(r1,nil)
  found(rt); eq(v2,nil); eq(r2,'finished')
end

-- A final signal and close may jointly support changed; the signal has semantic priority.
do
  local rt=Runtime.new(); local p=Pulse.new(); local rows
  rt:spawn_raw(function()
    rows=perform(Op.together({p:signal_op(),p:close_op('done'),p:changed_op(0)}))
  end)
  found(rt); eq(rows[1][1],1); eq(rows[2][1],true); eq(rows[3][1],1); eq(rows[3][2],nil)
end

-- Losing larger transactions leave the version untouched.
do
  local rt=Runtime.new(); local p=Pulse.new(); local lost,v
  rt:spawn_raw(function()
    lost=perform(p:signal_op():and_then(Op.never()):or_else(Op.always('lost')))
    v=perform(p:version_op())
  end)
  found(rt); eq(lost,'lost')
  found(rt); eq(v,0)
end

print('PASS pulse',n,'assertions')
