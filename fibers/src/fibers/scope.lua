local W=require('worlds')
local Op=require('fibers.op')
local Execution=require('fibers.execution')
local Direct=require('fibers.internal.direct')

local Scope={}
Scope.__index=Scope
local Resource={}
Resource.__index=Resource
local lifecycle_managed=setmetatable({}, {__mode='k'})

function Scope.is(value)
  return getmetatable(value)==Scope
end

function Scope._new_handle(opts)
  local scope=setmetatable({},Scope)
  if opts and opts.managed_lifecycle then lifecycle_managed[scope]=true end
  return scope
end

local function public_lifecycle(scope,verb)
  assert(not lifecycle_managed[scope],verb..' is managed by the scope owner')
end

local function scope_state(b,m,u,scope,state,name)
  return b:strand(m,{u:role('SCOPE'),u:object(scope,'fibers.scope'),u:role(state)},name)
end

local function custody(b,m,u,scope,item,name)
  return b:strand(m,{u:role('CUSTODY'),u:object(scope,'fibers.scope'),u:object(item,'fibers.resource')},name)
end

local function obligation(b,m,u,scope,name)
  return b:strand(m,{u:role('CUSTODY_OBLIGATION'),u:object(scope,'fibers.scope')},name)
end

local function resource_state(b,m,u,item,state,name)
  return b:strand(m,{u:role('RESOURCE_STATE'),u:object(item,'fibers.resource'),u:role(state)},name)
end

local function cleanup_state(b,m,u,item,cleanup,name)
  if not cleanup then return nil end
  return b:strand(m,{
    u:role('RESOURCE_CLEANUP'),u:object(item,'fibers.resource'),u:value(cleanup),
  },name)
end

local function live_cleanup(world,u,item)
  local role,object=u:role('RESOURCE_CLEANUP'),u:object(item,'fibers.resource')
  local found
  for _,strand in ipairs(world:egress()) do
    local ps=W.points(strand)
    if #ps==3 and ps[1]==role and ps[2]==object then
      assert(found==nil,'resource has more than one cleanup authority')
      found=strand
    end
  end
  if not found then return nil,nil end
  return found,u:decode(W.points(found)[3])
end

local function new_scope(_,b,m,u)
  local scope=Scope._new_handle()
  local state=scope_state(b,m,u,scope,'SCOPE_OPEN','scope open')
  return {u:value(scope)},{state}
end

function Scope.new_op()
  return Op._protocol(new_scope)
end

local function new_resource(op,b,m,u,_,w)
  local item=op.item or setmetatable({},Resource)
  if op.item then
    local role,object=u:role('RESOURCE_STATE'),u:object(item,'fibers.resource')
    for _,strand in ipairs(w:egress()) do
      local ps=W.points(strand)
      if #ps==3 and ps[1]==role and ps[2]==object then return nil end
    end
  end
  local before=scope_state(b,m,u,op.scope,'SCOPE_OPEN','scope open in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_OPEN','scope open out')
  local owned=custody(b,m,u,op.scope,item,'custody live')
  local token=obligation(b,m,u,op.scope,'custody obligation')
  local live=resource_state(b,m,u,item,'RESOURCE_LIVE','resource live')
  local cleanup=cleanup_state(b,m,u,item,op.cleanup,'resource cleanup')
  local outs={after,owned,token,live}
  if cleanup then outs[#outs+1]=cleanup end
  return {u:value(item)},outs,{before}
end

function Scope:admit_op(item,cleanup)
  assert(type(item)=='table' or type(item)=='userdata','admit_op expects an object')
  assert(cleanup==nil or type(cleanup)=='function','cleanup must be a function or nil')
  return Op._protocol(new_resource,{scope=self,item=item,cleanup=cleanup})
end

function Scope:new_ownable_op(cleanup)
  assert(cleanup==nil or type(cleanup)=='function','cleanup must be a function or nil')
  return Op._protocol(new_resource,{scope=self,cleanup=cleanup})
end

local function owns(op,b,m,u,_,w)
  local role,scope,item=u:role('CUSTODY'),u:object(op.scope,'fibers.scope'),u:object(op.item,'fibers.resource')
  local live
  for _,s in ipairs(w:egress()) do local ps=W.points(s)
  if #ps==3 and ps[1]==role and ps[2]==scope and ps[3]==item then live=s
  break end end
  if not live then return {u:value(false)} end
  local before=b:strand(m,W.points(live),'custody probe in')
  local after=b:strand(m,W.points(live),'custody probe out')
  return {u:value(true)},{after},{before}
end

function Scope:owns_op(item) return Op._protocol(owns,{scope=self,item=item}) end
Scope.has_custody_op=Scope.owns_op

local function offer(op,b,m,u)
  local before=custody(b,m,u,op.from,op.item,'custody offer in')
  local before_obligation=obligation(b,m,u,op.from,'custody obligation in')
  local state_in=resource_state(b,m,u,op.item,op.state,'resource handover state in')
  local state_out=resource_state(b,m,u,op.item,op.state,'resource handover state out')
  local descriptor=u:value(op.offer)
  local exact=u:value(op.item)
  local out=b:strand(m,{
    u:role('CUSTODY_OFFER'),u:object(op.to,'fibers.scope'),u:object(op.from,'fibers.scope'),
    u:object(op.item,'fibers.resource'),descriptor,exact,
  },'custody offer')
  return {u:value(true)},{out,state_out},{before,before_obligation,state_in},{out},nil,{out}
end

function Scope:offer_op(item,target,terms)
  assert(getmetatable(target)==Scope,'offer target must be a Scope')
  local descriptor={from=self,to=target,item=item,terms=terms}
  return Op.choice(
    Op._protocol(offer,{from=self,to=target,item=item,offer=descriptor,state='RESOURCE_LIVE'}),
    Op._protocol(offer,{from=self,to=target,item=item,offer=descriptor,state='RESOURCE_FAILED'})
  )
end

local function accept_raw(op,b,m,u)
  local from=b:point(m,'offer from')
  local item=b:point(m,'offer item')
  local descriptor=b:point(m,'offer descriptor')
  local exact=b:point(m,'offer exact item')
  local incoming=b:strand(m,{u:role('CUSTODY_OFFER'),u:object(op.scope,'fibers.scope'),from,item,descriptor,
    exact},'custody accept')
  local before=scope_state(b,m,u,op.scope,'SCOPE_OPEN','accept scope in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_OPEN','accept scope out')
  return {descriptor,exact},{after},{before,incoming},nil,{incoming},nil,{incoming}
end

local function accept_finish(op,b,m,u)
  local owned=custody(b,m,u,op.scope,op.item,'custody accepted')
  local token=obligation(b,m,u,op.scope,'custody obligation accepted')
  return {u:value(op.offer)},{owned,token}
end

function Scope:accept_op(filter)
  if filter~=nil then assert(type(filter)=='function','accept filter must be a function or nil') end
  local scope=self
  return Op._protocol(accept_raw,{scope=scope}):and_then(Op.guard(function(offer,item)
    if filter and not filter(offer) then return Op.never() end
    return Op._protocol(accept_finish,{scope=scope,offer=offer,item=item})
  end))
end

local function seal(op,b,m,u)
  local before=scope_state(b,m,u,op.scope,'SCOPE_OPEN','scope seal in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_SEALED','scope sealed')
  return {u:value(true)},{after},{before}
end

function Scope:seal_op()
  public_lifecycle(self,'scope sealing')
  return Op._protocol(seal,{scope=self})
end

local function obligation_probe(op,b,m,u)
  local before=obligation(b,m,u,op.scope,'obligation probe in')
  local after=obligation(b,m,u,op.scope,'obligation probe out')
  return {u:value(false)},{after},{before}
end

local function settle(op,b,m,u)
  local before=scope_state(b,m,u,op.scope,'SCOPE_SEALED','scope settle in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_SETTLED','scope settled')
  return {u:value(true)},{after},{before}
end

function Scope:try_settle_op()
  public_lifecycle(self,'scope settlement')
  return Op._protocol(obligation_probe,{scope=self}):or_else(Op._protocol(settle,{scope=self}))
end

local function settle_when_empty(op,b,m,u,_,w)
  local role,scope=u:role('CUSTODY_OBLIGATION'),u:object(op.scope,'fibers.scope')
  for _,s in ipairs(w:egress()) do local ps=W.points(s)
  if #ps==2 and ps[1]==role and ps[2]==scope then return nil end end
  local before=scope_state(b,m,u,op.scope,'SCOPE_SEALED','scope settle wait in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_SETTLED','scope settle wait out')
  return {u:value(true)},{after},{before}
end

function Scope:settle_op()
  public_lifecycle(self,'scope settlement')
  return Op._protocol(settle_when_empty,{scope=self})
end

function Scope._settle_managed_op(scope)
  assert(lifecycle_managed[scope],'internal settlement expects a managed scope')
  return Op._protocol(settle_when_empty,{scope=scope})
end

-- A failure is an outstanding obligation held by the Task's final custodian.
-- Reading does not acknowledge it.  Taking consumes the precise failure and
-- one anonymous custody obligation in the same committed world.

local function task_failure(op,b,m,u,_,w)
  local role,owner=u:role('TASK_FAILURE'),u:object(op.scope,'fibers.scope')
  for _,strand in ipairs(w:egress()) do
    local ps=W.points(strand)
    if #ps==4 and ps[1]==role and ps[2]==owner then
      local before=b:strand(m,W.points(strand),'failure observation in')
      local outputs
      if not op.take then outputs={b:strand(m,W.points(strand),'failure observation out')} end
      local inputs={before}
      if op.take then inputs[#inputs+1]=obligation(b,m,u,op.scope,'failure obligation taken') end
      return {ps[3],ps[4]},outputs,inputs
    end
  end
end

function Scope:failure_op() return Op._protocol(task_failure,{scope=self}) end

function Scope:take_failure_op() return Op._protocol(task_failure,{scope=self,take=true}) end

-- Enumerate only authority currently present in Worlds, never a mutable
-- ownership list. Object Points decode to their associated handles.

local function next_owned(op,b,m,u,_,w)
  local role,owner=u:role('CUSTODY'),u:object(op.scope,'fibers.scope')
  local Task=require('fibers.task')
  for _,strand in ipairs(w:egress()) do
    local ps=W.points(strand)
    if #ps==3 and ps[1]==role and ps[2]==owner then
      local item=u:decode(ps[3])
      if item and Task.is(item)==op.task and not (op.skip and op.skip[item]) then
        local before=b:strand(m,W.points(strand),'owned probe in')
        local after=b:strand(m,W.points(strand),'owned probe out')
        return {ps[3]},{after},{before}
      end
    end
  end
end

function Scope._next_owned_op(scope,tasks,skip)
  return Op._protocol(next_owned,{scope=scope,task=tasks,skip=skip})
end

-- Finalisation is participant work; failed retirement retains custody.

function Scope._finish(scope,abnormal,recovery,managed)
  local perform=require('fibers.perform')
  local errors={}

  local function collect()
    while true do
      local task,why=perform(scope:take_failure_op():or_else(Op.always(nil)))
      if not task then break end
      errors[#errors+1]='unhandled Task '..tostring(task.name or task)..': '..tostring(why)
    end
  end

  local function retire_resources()
    while true do
      local item=perform(Scope._next_owned_op(scope,false):or_else(Op.always(nil)))
      if not item then return end
      local ok,err=scope:retire(item,'structured scope exit')
      if not ok then
        if recovery then
          errors[#errors+1]='cleanup failed: '..tostring(err)
          local offer=scope:offer_op(item,recovery)
          local accept=recovery:accept_op(function(x)
            return x.from==scope and x.item==item
          end)
          perform(Op.together({offer,accept}))
        else
          local runtime=Execution.current()
          if runtime then
            runtime.cleanup_blockers=runtime.cleanup_blockers or {}
            runtime.cleanup_blockers[#runtime.cleanup_blockers+1]={
              scope=scope,item=item,reason=tostring(err)
            }
          end
          return
        end
      end
    end
  end

  local function join_tasks()
    while true do
      collect()
      local task=perform(Scope._next_owned_op(scope,true):or_else(Op.always(nil)))
      if not task then return end
      if abnormal then perform(task:request_cancel_op('enclosing scope failed')) end
      perform(task:outcome_op())
    end
  end

  if abnormal then
    local seen={}
    while true do
      local task=perform(Scope._next_owned_op(scope,true,seen):or_else(Op.always(nil)))
      if not task then break end
      seen[task]=true
      perform(task:request_cancel_op('enclosing scope failed'))
    end
    retire_resources()
    join_tasks()
  else
    join_tasks()
    retire_resources()
  end
  collect()
  perform(managed and Scope._settle_managed_op(scope) or scope:settle_op())
  return errors
end

local function settled(op,b,m,u)
  local before=scope_state(b,m,u,op.scope,'SCOPE_SETTLED','scope settled probe in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_SETTLED','scope settled probe out')
  return {u:value(true)},{after},{before}
end

function Scope:settled_op()
  return Op._protocol(settled,{scope=self})
end

local function start_retire(op,b,m,u)
  local before=custody(b,m,u,op.scope,op.item,'retire custody in')
  local after=custody(b,m,u,op.scope,op.item,'retire custody out')
  local state_in=resource_state(b,m,u,op.item,op.from_state,'retire state in')
  local state_out=resource_state(b,m,u,op.item,'RESOURCE_RETIRING','resource retiring')
  return {u:value(true)},{after,state_out},{before,state_in}
end

function Scope:start_retire_op(item)
  assert(type(item)=='table' or type(item)=='userdata','start_retire_op expects an admitted object')
  return Op.choice(
    Op._protocol(start_retire,{scope=self,item=item,from_state='RESOURCE_LIVE'}),
    Op._protocol(start_retire,{scope=self,item=item,from_state='RESOURCE_FAILED'})
  )
end

local function retire_success(op,b,m,u,_,w)
  local owned=custody(b,m,u,op.scope,op.item,'retire success custody')
  local token=obligation(b,m,u,op.scope,'retire success obligation')
  local state=resource_state(b,m,u,op.item,'RESOURCE_RETIRING','retire success state')
  local ins={owned,token,state}
  local cleanup=live_cleanup(w,u,op.item)
  if cleanup then ins[#ins+1]=b:strand(m,W.points(cleanup),'retire success cleanup') end
  return {u:value(true)},nil,ins
end

local function retire_failure(op,b,m,u)
  local owned_in=custody(b,m,u,op.scope,op.item,'retire failure custody in')
  local owned_out=custody(b,m,u,op.scope,op.item,'retire failure custody out')
  local state_in=resource_state(b,m,u,op.item,'RESOURCE_RETIRING','retire failure state in')
  local state_out=resource_state(b,m,u,op.item,'RESOURCE_FAILED','resource cleanup failed')
  return {u:value(true)},{owned_out,state_out},{owned_in,state_in}
end

function Scope:retire(item,reason)
  local perform=require('fibers.perform')
  perform(self:start_retire_op(item))
  local runtime=Execution.current()
  assert(runtime and runtime.world,'Scope:retire must run inside Fibers')
  local _,cleanup=live_cleanup(runtime.world,runtime.u,item)
  local ok,err=pcall(function()
    if cleanup then
      local result,err=cleanup(item,reason)
      if result==nil and err~=nil then error(err,0) end
      if result==false then error(err or 'cleanup returned false',0) end
    end
  end)
  if ok then
    perform(Op._protocol(retire_success,{scope=self,item=item}))
    return true
  end
  perform(Op._protocol(retire_failure,{scope=self,item=item}))
  return nil,err
end

function Scope:spawn_op(fn,options)
  return require('fibers.task')._spawn(self,fn,options)
end

local function label(value,...)
  if select('#',...)==0 then return value.name end
  local name=select(1,...)
  if name~=nil and (type(name)~='string' or name=='') then error('label expects a non-empty string or nil',3) end
  value.name=name
  return value
end

function Scope:label(...) return label(self,...) end

function Resource:label(...) return label(self,...) end

Direct.install(Scope,{'spawn'})
return Scope
