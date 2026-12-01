-- Historical pre-Worlds Scope/lifetime boundary laws, expressed through current Scope authority.
local fibers=require('fibers')
local Scope=require('fibers.scope')
local Op=require('fibers.op')
local Channel=require('fibers.channel')
local perform=fibers.perform
local assertions,cases=0,0
local function eq(actual,expected,message)
  assertions=assertions+1
  assert(actual==expected,(message or 'mismatch')..': '..tostring(actual)..' ~= '..tostring(expected))
end
local function ok(value,message)
  assertions=assertions+1
  assert(value,message or 'expected truthy value')
end
local function case(name,fn)
  local success,err=xpcall(fn,debug.traceback)
  if not success then error('historical Scope law '..name..': '..tostring(err),0) end
  cases=cases+1
end
local function handover(from,to,item,terms,filter)
  return perform(Op.together({
    from:offer_op(item,to,terms),
    to:accept_op(filter),
  }))
end

case('ambient scope restored on nested success and error',function()
  eq(fibers.current_scope(),nil)
  local outside=pcall(function() fibers.scope(function() end) end)
  eq(outside,false)
  fibers.run(function(root)
    eq(fibers.current_scope(),root)
    local inner
    local result=fibers.scope(function(scope)
      inner=scope
      eq(fibers.current_scope(),scope)
      return 'inside',nil,47
    end)
    eq(result,'inside')
    eq(fibers.current_scope(),root)
    eq(perform(inner:settled_op()),true)
    local fine,err=pcall(function()
      fibers.scope(function(scope)
        eq(fibers.current_scope(),scope)
        error('nested scope failure')
      end)
    end)
    eq(fine,false); ok(tostring(err):find('nested scope failure',1,true))
    eq(fibers.current_scope(),root)
  end)
  eq(fibers.current_scope(),nil)
end)

case('ambient scope is restored after suspended nested body',function()
  local gate=Channel.new(0)
  fibers.run(function(root)
    local child=fibers.spawn(function()
      eq(fibers.current_scope()~=root,true)
      perform(gate:put_op('resume'))
    end)
    local inner
    local got=fibers.scope(function(scope)
      inner=scope
      eq(fibers.current_scope(),scope)
      local message=perform(gate:get_op())
      eq(fibers.current_scope(),scope)
      return message
    end)
    eq(got,'resume'); eq(fibers.current_scope(),root)
    eq(perform(inner:settled_op()),true)
    local good=perform(child:outcome_op()); eq(good,true)
  end)
end)

case('nested Scope custody does not follow a returned Lua reference',function()
  local cleanups=0
  fibers.run(function(root)
    local child_scope
    local owned
    local returned=fibers.scope(function(child)
      child_scope=child
      owned=perform(child:new_ownable_op(function() cleanups=cleanups+1 end))
      local rows=handover(child,root,owned,{exit='escaped by offer/accept'})
      eq(rows[2][1].item,owned)
      return owned
    end)
    eq(returned,owned)
    eq(perform(child_scope:settled_op()),true)
    eq(perform(root:owns_op(owned)),true)
    eq(cleanups,0)
    eq(root:retire(owned,'owner-retirement'),true)
    eq(cleanups,1)
  end)
end)

case('scope-local return values preserve nil positions',function()
  fibers.run(function(root)
    local function packed(...) return {n=select('#',...),...} end
    local values=packed(fibers.scope(function(s)
      eq(fibers.current_scope(),s)
      return 'first',nil,'third',nil
    end))
    eq(values.n,4); eq(values[1],'first'); eq(values[2],nil)
    eq(values[3],'third'); eq(values[4],nil)
    eq(fibers.current_scope(),root)
  end)
end)

case('sealed recipient refuses incoming custody but source keeps it',function()
  fibers.run(function()
    local from=perform(Scope.new_op())
    local target=perform(Scope.new_op())
    local owned=perform(from:new_ownable_op())
    perform(target:seal_op())
    local outcome=perform(Op.together({from:offer_op(owned,target),target:accept_op()})
      :map(function() return 'bad' end):or_else(Op.always('blocked')))
    eq(outcome,'blocked')
    eq(perform(from:owns_op(owned)),true)
    eq(perform(target:owns_op(owned)),false)
    eq(from:retire(owned,'cleanup'),true)
    perform(from:seal_op()); eq(perform(from:try_settle_op()),true)
    eq(perform(target:try_settle_op()),true)
  end)
end)

case('filtered accept rejects non-matching offer without consuming it',function()
  fibers.run(function()
    local source_a=perform(Scope.new_op())
    local source_b=perform(Scope.new_op())
    local target=perform(Scope.new_op())
    local a=perform(source_a:new_ownable_op())
    local b=perform(source_b:new_ownable_op())
    local blocked=perform(Op.together({
      source_a:offer_op(a,target,{tag='A'}),
      target:accept_op(function(o) return o.item==b end),
    }):map(function() return false end):or_else(Op.always(true)))
    eq(blocked,true)
    eq(perform(source_a:owns_op(a)),true)
    local rows=handover(source_b,target,b,{tag='B'},function(o)
      return o.from==source_b and o.item==b and o.terms.tag=='B'
    end)
    eq(rows[2][1].item,b)
    eq(perform(source_a:owns_op(a)),true)
    eq(perform(source_b:owns_op(b)),false)
    eq(perform(target:owns_op(b)),true)
    eq(source_a:retire(a,'done'),true); eq(target:retire(b,'done'),true)
  end)
end)

case('handover descriptor mutation cannot change exact custody identity',function()
  fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local other=perform(Scope.new_op())
    local actual=perform(a:new_ownable_op())
    local decoy=perform(other:new_ownable_op())
    handover(a,b,actual,{purpose='actual'},function(offer)
      offer.item=decoy
      offer.to=other
      return true
    end)
    eq(perform(a:owns_op(actual)),false)
    eq(perform(b:owns_op(actual)),true)
    eq(perform(b:owns_op(decoy)),false)
    eq(perform(other:owns_op(decoy)),true)
    eq(b:retire(actual,'done'),true); eq(other:retire(decoy,'done'),true)
  end)
end)

case('losing handover with a competing status change leaves custody unchanged',function()
  fibers.run(function()
    local from=perform(Scope.new_op()); local to=perform(Scope.new_op())
    local item=perform(from:new_ownable_op())
    local lost=perform(Op.together({
      from:offer_op(item,to),to:accept_op(),Op.never(),
    }):map(function() return false end):or_else(Op.always(true)))
    eq(lost,true)
    eq(perform(from:owns_op(item)),true)
    eq(perform(to:owns_op(item)),false)
    eq(from:retire(item,'done'),true)
  end)
end)

case('construction and losing admission do not attach cleanup authority',function()
  local ignored,committed=0,0
  fibers.run(function()
    local s=perform(Scope.new_op())
    local item={}
    s:admit_op(item,function() ignored=ignored+1 end)
    local result=perform(s:admit_op(item,function() ignored=ignored+1 end)
      :and_then(Op.never()):or_else(Op.always('lost')))
    eq(result,'lost')
    perform(s:admit_op(item,function() committed=committed+1 end))
    eq(s:retire(item,'finally'),true)
  end)
  eq(ignored,0); eq(committed,1)
end)

case('cleanup callback is Worlds authority, not a mutable field on the handle',function()
  local correct,forged=0,0
  fibers.run(function()
    local s=perform(Scope.new_op())
    local r=perform(s:new_ownable_op(function() correct=correct+1 end))
    r._cleanup=function() forged=forged+1 end
    eq(s:retire(r,'true callback'),true)
  end)
  eq(correct,1); eq(forged,0)
end)

case('retirement passes the correct reason once to the eventual custodian',function()
  local seen,item_seen,count=nil,nil,0
  fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function(item,reason)
      count=count+1; seen=reason; item_seen=item
    end))
    handover(a,b,r)
    eq(count,0)
    eq(b:retire(r,'transferred cleanup'),true)
    eq(perform(a:owns_op(r)),false)
  end)
  eq(seen,'transferred cleanup'); ok(item_seen~=nil); eq(count,1)
end)

case('failed retirement remains visible and recoverable through handover',function()
  local attempts=0
  fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function()
      attempts=attempts+1
      if attempts==1 then error('recoverable cleanup') end
    end))
    local fine,err=a:retire(r,'first')
    eq(fine,nil); ok(tostring(err):find('recoverable cleanup',1,true))
    perform(a:seal_op())
    eq(perform(a:try_settle_op()),false)
    handover(a,b,r,{recovery=true},function(o) return o.terms.recovery==true end)
    eq(perform(a:try_settle_op()),true)
    eq(perform(b:owns_op(r)),true)
    eq(b:retire(r,'retry'),true)
    eq(perform(b:owns_op(r)),false)
  end)
  eq(attempts,2)
end)

case('retire transition does not discharge outstanding obligation',function()
  fibers.run(function()
    local s=perform(Scope.new_op())
    local r=perform(s:new_ownable_op())
    perform(s:seal_op())
    perform(s:start_retire_op(r))
    eq(perform(s:owns_op(r)),true)
    eq(perform(s:try_settle_op()),false)
    -- A started retirement is intentionally not public caller-recoverable until
    -- its cleanup outcome is published, so do not force a second start here.
  end)
end)

case('a sealed scope can discharge its final duty by handover',function()
  fibers.run(function()
    local s=perform(Scope.new_op())
    local recipient=perform(Scope.new_op())
    local r=perform(s:new_ownable_op())
    perform(s:seal_op())
    eq(perform(s:try_settle_op()),false)
    handover(s,recipient,r)
    eq(perform(s:try_settle_op()),true)
    eq(perform(s:settled_op()),true)
    eq(recipient:retire(r,'done'),true)
  end)
end)

case('scope and resource labels do not affect custody authority',function()
  fibers.run(function()
    local a=perform(Scope.new_op()):label('a')
    local b=perform(Scope.new_op()):label('b')
    local r=perform(a:new_ownable_op()):label('r')
    a:label('forged-label'); r:label('renamed')
    eq(perform(a:owns_op(r)),true)
    handover(a,b,r)
    eq(perform(b:owns_op(r)),true)
    eq(b:retire(r,'done'),true)
  end)
end)

-- Historic mixed claim/exchange test lived under lifetime tests, but its
-- surviving law is global Op backtracking across otherwise independent protocols.
case('global branch backtracking across Counter Channel and Cell',function()
  local Counter=require('fibers.counter')
  local Cell=require('fibers.cell')
  fibers.run(function(root)
    local count=Counter.new(0)
    local channel=Channel.new(0)
    local cell=Cell.new(0)
    local taker=perform(root:spawn_op(function()
      local rows=perform(Op.each({count:take_op(1),channel:get_op(),cell:write_op(2)}))
      return rows[1][1],rows[2][1]
    end))
    local sender=perform(root:spawn_op(function()
      return perform(Op.choice({
        Op.each({count:give_op(1),channel:put_op('bad'),cell:write_op(1)}):map(function()
          return 'bad'
        end),
        Op.each({count:give_op(1),channel:put_op('good'),cell:write_op(2)}):map(function()
          return 'good'
        end),
      }))
    end))
    local success,took,message=perform(taker:outcome_op())
    local yes,picked=perform(sender:outcome_op())
    eq(success,true); eq(took,true); eq(message,'good')
    eq(yes,true); eq(picked,'good')
    eq(perform(count:read_op()),0); eq(perform(cell:read_op()),2)
  end)
end)

print('PASS historical Scope contract',cases,'cases',assertions,'assertions')
