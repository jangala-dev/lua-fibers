local fibers=require('fibers')
local perform=require('fibers.perform')
local Op=require('fibers.op')
local Scope=require('fibers.scope')

local n=0
local function eq(a,b,msg) n=n+1; assert(a==b,(msg or 'mismatch')..': '..tostring(a)..' ~= '..tostring(b)) end
local function ok(x,msg) n=n+1; assert(x,msg or 'assertion failed') end
ok(fibers.Scope==Scope,'fibers must expose the custody Scope surface')
local function scenario(fn)
  return fibers.run(function()
    local a=perform(Scope.new_op()):label('A')
    local b=perform(Scope.new_op()):label('B')
    local c=perform(Scope.new_op()):label('C')
    local r=perform(a:new_ownable_op()):label('R')
    return fn(a,b,c,r)
  end)
end

-- Admission creates one responsibility: the admitting scope has it and unrelated scopes do not.
do
  local ao,bo=scenario(function(a,b,_,r)
    return perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(ao,true); eq(bo,false)
end

-- An offer cannot commit without a compatible acceptance, so custody stays put.
do
  local result,ao,bo=scenario(function(a,b,_,r)
    local result=perform(a:offer_op(r,b):or_else(Op.always('no handover')))
    return result,perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(result,'no handover'); eq(ao,true); eq(bo,false)
end

-- An acceptance cannot commit without an offer and changes no custody.
do
  local result,ao,bo=scenario(function(a,b,_,r)
    local result=perform(b:accept_op():or_else(Op.always('no offer')))
    return result,perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(result,'no offer'); eq(ao,true); eq(bo,false)
end

-- Compatible offer + acceptance transfer responsibility atomically and carry terms.
do
  local terms={purpose='request-body'}
  local accepted,ao,bo=scenario(function(a,b,_,r)
    local rows=perform(Op.together({
      a:offer_op(r,b,terms),
      b:accept_op(function(x) return x.item==r and x.terms==terms end),
    }))
    return rows[2][1],perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(accepted.terms,terms); eq(ao,false); eq(bo,true)
end

-- An acceptance for another scope cannot steal the offer.
do
  local result,ao,bo,co=scenario(function(a,b,c,r)
    local result=perform(Op.together({a:offer_op(r,b),c:accept_op()}):or_else(Op.always('rejected')))
    return result,perform(a:owns_op(r)),perform(b:owns_op(r)),perform(c:owns_op(r))
  end)
  eq(result,'rejected'); eq(ao,true); eq(bo,false); eq(co,false)
end

-- Filter rejection refutes the complete prospective handover.
do
  local calls=0
  local result,ao,bo=scenario(function(a,b,_,r)
    local result=perform(Op.together({
      a:offer_op(r,b,{kind='wrong'}),
      b:accept_op(function() calls=calls+1; return false end),
    }):or_else(Op.always('filtered')))
    return result,perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(result,'filtered'); ok(calls>0); eq(ao,true); eq(bo,false)
end

-- A larger losing transaction leaves responsibility at its original custodian.
do
  local result,ao,bo=scenario(function(a,b,_,r)
    local result=perform(Op.together({a:offer_op(r,b),b:accept_op(),Op.never()}):or_else(Op.always('lost')))
    return result,perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(result,'lost'); eq(ao,true); eq(bo,false)
end

-- each does not grant sibling visibility; together does.
do
  local isolated,ao,bo,accepted,ao2,bo2=scenario(function(a,b,_,r)
    local isolated=perform(Op.each({a:offer_op(r,b),b:accept_op()}):or_else(Op.always('isolated')))
    local ao,bo=perform(a:owns_op(r)),perform(b:owns_op(r))
    local rows=perform(Op.together({a:offer_op(r,b),b:accept_op()}))
    return isolated,ao,bo,rows[2][1],perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(isolated,'isolated'); eq(ao,true); eq(bo,false)
  ok(accepted~=nil); eq(ao2,false); eq(bo2,true)
end

-- Sealing prevents new admission and acceptance, but does not erase existing responsibility.
do
  local admitted,accepted,ao,bo=scenario(function(a,b,_,r)
    perform(Op.together({a:offer_op(r,b),b:accept_op()}))
    perform(a:seal_op())
    local admitted=perform(a:new_ownable_op():map(function() return 'admitted' end):or_else(Op.always('sealed')))
    local accepted=perform(Op.together({b:offer_op(r,a),a:accept_op()}):map(function() return 'accepted' end):or_else(Op.always('sealed')))
    return admitted,accepted,perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(admitted,'sealed'); eq(accepted,'sealed'); eq(ao,false); eq(bo,true)
end

-- A sealed scope cannot settle while a custody duty remains.
do
  local first,owned=scenario(function(a,_,_,r)
    perform(a:seal_op())
    return perform(a:try_settle_op()),perform(a:owns_op(r))
  end)
  eq(first,false); eq(owned,true)
end

-- Handover may discharge a sealed scope; once its last duty moves away it can settle.
do
  local first,second,settled,ao,bo=scenario(function(a,b,_,r)
    perform(a:seal_op())
    local first=perform(a:try_settle_op())
    perform(Op.together({a:offer_op(r,b),b:accept_op()}))
    local second=perform(a:try_settle_op())
    return first,second,perform(a:settled_op()),perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(first,false); eq(second,true); eq(settled,true); eq(ao,false); eq(bo,true)
end

-- An empty sealed scope settles immediately.
do
  local settled=fibers.run(function()
    local s=perform(Scope.new_op())
    perform(s:seal_op())
    return perform(s:try_settle_op())
  end)
  eq(settled,true)
end

-- Handover of a live consequence moves responsibility but does not run cleanup.
do
  local cleanups=0
  local ao,bo=fibers.run(function()
    local a=perform(Scope.new_op())
    local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function() cleanups=cleanups+1 end))
    perform(Op.together({a:offer_op(r,b),b:accept_op()}))
    eq(cleanups,0)
    return perform(a:owns_op(r)),perform(b:owns_op(r))
  end)
  eq(ao,false); eq(bo,true); eq(cleanups,0)
end

-- Only the current custodian can begin retirement.
do
  local old_start,bo=fibers.run(function()
    local a=perform(Scope.new_op())
    local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op())
    perform(Op.together({a:offer_op(r,b),b:accept_op()}))
    local x=perform(a:start_retire_op(r):map(function() return 'started' end):or_else(Op.always('not owner')))
    return x,perform(b:owns_op(r))
  end)
  eq(old_start,'not owner'); eq(bo,true)
end

-- Beginning retirement does not consume the outstanding settlement obligation.
do
  local busy,owned=fibers.run(function()
    local a=perform(Scope.new_op())
    local r=perform(a:new_ownable_op())
    perform(a:seal_op())
    perform(a:start_retire_op(r))
    return perform(a:try_settle_op()),perform(a:owns_op(r))
  end)
  eq(busy,false); eq(owned,true)
end

-- Merely constructing an admission does not register cleanup or constrain a later commit.
do
  local first,second=0,0
  local retired=fibers.run(function()
    local s=perform(Scope.new_op())
    local item={}
    s:admit_op(item,function() first=first+1 end)
    perform(s:admit_op(item,function() second=second+1 end))
    return s:retire(item,'constructed only')
  end)
  eq(retired,true); eq(first,0); eq(second,1)
end

-- A losing admission leaves no cleanup authority behind.
do
  local first,second=0,0
  local lost,retired=fibers.run(function()
    local s=perform(Scope.new_op())
    local item={}
    local lost=perform(s:admit_op(item,function() first=first+1 end):and_then(Op.never()):or_else(
      Op.always('lost')))
    perform(s:admit_op(item,function() second=second+1 end))
    return lost,s:retire(item,'winner')
  end)
  eq(lost,'lost'); eq(retired,true); eq(first,0); eq(second,1)
end

-- A committed resource cannot be admitted a second time.
do
  local duplicate=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op()); local item={}
    perform(a:admit_op(item))
    return perform(b:admit_op(item):map(function() return 'duplicated' end):or_else(Op.always('owned')))
  end)
  eq(duplicate,'owned')
end

-- Successful cleanup consumes custody and its settlement obligation exactly once.
do
  local cleanups=0
  local retired,owned,settled=fibers.run(function()
    local a=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function() cleanups=cleanups+1 end))
    perform(a:seal_op())
    local retired=a:retire(r,'normal')
    return retired,perform(a:owns_op(r)),perform(a:try_settle_op())
  end)
  eq(retired,true); eq(cleanups,1); eq(owned,false); eq(settled,true)
end

-- Failed cleanup leaves responsibility represented; retry may later settle it.
do
  local attempts=0
  local failed,err,owned,busy,retried,settled=fibers.run(function()
    local a=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function()
      attempts=attempts+1
      if attempts==1 then error('cleanup failed') end
    end))
    perform(a:seal_op())
    local failed,err=a:retire(r,'first')
    local owned=perform(a:owns_op(r))
    local busy=perform(a:try_settle_op())
    local retried=a:retire(r,'retry')
    return failed,err,owned,busy,retried,perform(a:try_settle_op())
  end)
  eq(failed,nil); ok(type(err)=='string' and err:find('cleanup failed',1,true)~=nil)
  eq(owned,true); eq(busy,false); eq(retried,true); eq(attempts,2); eq(settled,true)
end


-- Failed cleanup responsibility can be handed over intact and retried by the new custodian.
do
  local attempts=0
  local values=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function()
      attempts=attempts+1
      if attempts==1 then error('first cleanup failed') end
    end))
    perform(a:seal_op())
    local first,err=a:retire(r,'first')
    local rows=perform(Op.together({
      a:offer_op(r,b,{purpose='recovery'}),
      b:accept_op(function(offer) return offer.item==r and offer.terms.purpose=='recovery' end),
    }))
    local after_transfer_attempts=attempts
    local old_retry=perform(a:start_retire_op(r):map(function() return 'started' end):or_else(Op.always('not owner')))
    local a_owned,b_owned=perform(a:owns_op(r)),perform(b:owns_op(r))
    local a_settled=perform(a:try_settle_op())
    perform(b:seal_op())
    local retried=b:retire(r,'retry')
    local b_settled=perform(b:try_settle_op())
    return {first,err,rows[2][1],after_transfer_attempts,old_retry,a_owned,b_owned,a_settled,retried,b_settled}
  end)
  eq(values[1],nil); ok(type(values[2])=='string' and values[2]:find('first cleanup failed',1,true)~=nil)
  eq(values[3].terms.purpose,'recovery'); eq(values[4],1); eq(values[5],'not owner')
  eq(values[6],false); eq(values[7],true); eq(values[8],true)
  eq(values[9],true); eq(attempts,2); eq(values[10],true)
end


-- A losing failed-cleanup handover leaves the original custodian able to retry.
do
  local attempts=0
  local lost,ao,bo,retried=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function()
      attempts=attempts+1
      if attempts==1 then error('retry me') end
    end))
    local first=a:retire(r,'first'); eq(first,nil)
    local lost=perform(Op.together({a:offer_op(r,b),b:accept_op(),Op.never()}):map(function() return 'moved' end):or_else(Op.always('lost')))
    local ao,bo=perform(a:owns_op(r)),perform(b:owns_op(r))
    local retried=a:retire(r,'retry')
    return lost,ao,bo,retried
  end)
  eq(lost,'lost'); eq(ao,true); eq(bo,false); eq(retried,true); eq(attempts,2)
end

-- Cleanup executes under the eventual custodian, and only once.
do
  local cleanups=0
  local ao,bo,settled=fibers.run(function()
    local a=perform(Scope.new_op())
    local b=perform(Scope.new_op())
    local r=perform(a:new_ownable_op(function() cleanups=cleanups+1 end))
    perform(Op.together({a:offer_op(r,b),b:accept_op()}))
    perform(b:seal_op())
    b:retire(r,'done')
    return perform(a:owns_op(r)),perform(b:owns_op(r)),perform(b:try_settle_op())
  end)
  eq(cleanups,1); eq(ao,false); eq(bo,false); eq(settled,true)
end


-- Persistent scope state is forward-only: unordered siblings cannot manufacture OPEN.
do
  local result,settled=fibers.run(function()
    local s=perform(Scope.new_op())
    perform(s:seal_op())
    local result=perform(Op.together({s:new_ownable_op(),s:new_ownable_op()}):map(function() return 'admitted' end):or_else(Op.always('sealed')))
    return result,perform(s:try_settle_op())
  end)
  eq(result,'sealed'); eq(settled,true)
end

-- SETTLED is equally non-manufacturable; a completed scope cannot regain responsibility.
do
  local result=fibers.run(function()
    local s=perform(Scope.new_op())
    perform(s:seal_op()); eq(perform(s:try_settle_op()),true)
    return perform(Op.together({s:new_ownable_op(),s:new_ownable_op()}):map(function() return 'admitted' end):or_else(Op.always('settled')))
  end)
  eq(result,'settled')
end

-- Two false custody probes cannot justify one another.
do
  local x,y=scenario(function(_,b,_,r)
    local rows=perform(Op.together({b:owns_op(r),b:owns_op(r)}))
    return rows[1][1],rows[2][1]
  end)
  eq(x,false); eq(y,false)
end

-- Two SETTLED probes cannot manufacture settled state for an open scope.
do
  local result=fibers.run(function()
    local s=perform(Scope.new_op())
    return perform(Op.together({s:settled_op(),s:settled_op()}):map(function() return 'settled' end):or_else(Op.always('open')))
  end)
  eq(result,'open')
end

-- Multiple offers cannot use cyclic OPEN preservation to transfer into a sealed scope.
do
  local result,a1,c1,b1,b2=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op()); local c=perform(Scope.new_op())
    local r1=perform(a:new_ownable_op()); local r2=perform(c:new_ownable_op())
    perform(b:seal_op())
    local result=perform(Op.together({a:offer_op(r1,b),c:offer_op(r2,b),b:accept_op(),b:accept_op()}):map(function() return 'moved' end):or_else(Op.always('sealed')))
    return result,perform(a:owns_op(r1)),perform(c:owns_op(r2)),perform(b:owns_op(r1)),perform(b:owns_op(r2))
  end)
  eq(result,'sealed'); eq(a1,true); eq(c1,true); eq(b1,false); eq(b2,false)
end

-- A rejected cyclic admission leaves the authoritative OPEN occurrence available.
do
  local blocked,single=fibers.run(function()
    local s=perform(Scope.new_op())
    local blocked=perform(Op.together({s:new_ownable_op(),s:new_ownable_op()}):map(function() return false end):or_else(Op.always(true)))
    local r=perform(s:new_ownable_op())
    return blocked,perform(s:owns_op(r))
  end)
  eq(blocked,true); eq(single,true)
end

-- Forward state threading remains transactional through dynamic and_then.
do
  local admitted=fibers.run(function()
    return perform(Scope.new_op():and_then(Op.guard(function(s)
      return s:new_ownable_op():and_then(Op.guard(function(r) return s:owns_op(r) end))
    end)))
  end)
  eq(admitted,true)
end

-- Directed scope state can flow from seal into settlement in one complete action.
do
  local settled=fibers.run(function()
    local s=perform(Scope.new_op())
    return perform(s:seal_op():and_then(s:try_settle_op()))
  end)
  eq(settled,true)
end

-- Custody rendezvous remains available between independently waiting fibres.
do
  local Runtime=require('fibers.runtime'); local Channel=require('fibers.channel')
  local rt=Runtime.new(); local ready=Channel.new(); local accepted,offered
  rt:spawn_raw(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op()); local r=perform(a:new_ownable_op())
    perform(ready:put_op(b)); offered=perform(a:offer_op(r,b))
  end)
  rt:spawn_raw(function()
    local b=perform(ready:get_op()); accepted=perform(b:accept_op())
  end)
  for _=1,20 do local st=rt:run(); if offered and accepted then break end; assert(st.tag=='found' or st.tag=='pending') end
  eq(offered,true); ok(accepted and accepted.to~=nil)
end

-- A speculative accept filter may mutate its descriptor, but not the exact resource being transferred.
do
  local ar,br,cd,bd=fibers.run(function()
    local a=perform(Scope.new_op()); local b=perform(Scope.new_op()); local c=perform(Scope.new_op())
    local r=perform(a:new_ownable_op()); local decoy=perform(c:new_ownable_op())
    perform(Op.together({
      a:offer_op(r,b),
      b:accept_op(function(x) x.item=decoy; return true end),
    }))
    return perform(a:owns_op(r)),perform(b:owns_op(r)),perform(c:owns_op(decoy)),perform(b:owns_op(decoy))
  end)
  eq(ar,false); eq(br,true); eq(cd,true); eq(bd,false)
end

-- Resource fields are not the authority for the cleanup registered at admission.
do
  local registered,tampered=0,0
  local retired=fibers.run(function()
    local s=perform(Scope.new_op())
    local r=perform(s:new_ownable_op(function() registered=registered+1 end))
    r._cleanup=function() tampered=tampered+1 end
    return s:retire(r,'hardening')
  end)
  eq(retired,true); eq(registered,1); eq(tampered,0)
end


print('PASS custody',n,'assertions')
