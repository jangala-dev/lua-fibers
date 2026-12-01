local W=require('worlds')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Execution=require('fibers.execution')
local Direct=require('fibers.internal.direct')

local Task={}
Task.__index=Task
local run
local unpack=table.unpack or unpack

local function pack(...) return {n=select('#',...),...} end

local function point(u,x) return u:object(x,'fibers.task') end

local function scope_state(b,m,u,s,state,name)
  return b:strand(m,{u:role('SCOPE'),u:object(s,'fibers.scope'),u:role(state)},name)
end

local function custody(b,m,u,s,item,name)
  return b:strand(m,{u:role('CUSTODY'),u:object(s,'fibers.scope'),point(u,item)},name)
end

local function obligation(b,m,u,s,name)
  return b:strand(m,{u:role('CUSTODY_OBLIGATION'),u:object(s,'fibers.scope')},name)
end

local function resource_state(b,m,u,item,state,name)
  return b:strand(m,{u:role('RESOURCE_STATE'),point(u,item),u:role(state)},name)
end

local function exact(b,m,s,name) return b:strand(m,W.points(s),name) end

local function find(w,pred)
  for _,s in ipairs(w:egress()) do local ps=W.points(s)
  if pred(ps) then return s,ps end end
end

local function by_task(w,u,role,task)
  local r,t=u:role(role),point(u,task)
  return find(w,function(ps) return ps[1]==r and ps[2]==t end)
end

local function spawn(op,b,m,u)
  local task,work=op.task,op.work
  local t=point(u,task)
  local before=scope_state(b,m,u,op.scope,'SCOPE_OPEN','spawn scope in')
  local after=scope_state(b,m,u,op.scope,'SCOPE_OPEN','spawn scope out')
  local owned=custody(b,m,u,op.scope,task,'task custody')
  local token=obligation(b,m,u,op.scope,'task obligation')
  local live=resource_state(b,m,u,task,'RESOURCE_LIVE','task live')
  local running=b:strand(m,{u:role('TASK_RUNNING'),t},'task running')
  local clear=b:strand(m,{u:role('TASK_CANCEL_CLEAR'),t},'task cancellation clear')
  local open=scope_state(b,m,u,work,'SCOPE_OPEN','task work scope open')
  local boot=function() return run(task,work,op.fn) end
  local control=b:strand(m,{u:role('FIBER_START'),t,u:value(boot)},'task start')
  return {u:value(task)},{after,owned,token,live,running,clear,open,control},{before}
end

local function cancel(op,b,m,u)
  local t=point(u,op.task)
  local before=b:strand(m,{u:role('TASK_CANCEL_CLEAR'),t},'cancel clear')
  local after=b:strand(m,{u:role('TASK_CANCEL_REQUESTED'),t,u:value(op.reason)},'cancel requested')
  return {u:value(true)},{after},{before}
end

local function observe(op,b,m,u,_,w)
  local s,ps=by_task(w,u,op.role,op.task)
  local first=op.first or 3
  if not s and op.fallback then s,ps=by_task(w,u,op.fallback,op.task)
  first=op.fallback_first or 3 end
  if not s then return nil end
  local before=exact(b,m,s,'task observation in')
  local after=exact(b,m,s,'task observation out')
  local results={}
  for i=first,#ps do results[#results+1]=ps[i] end
  return results,{after},{before}
end

local function body_done(op,b,m,u,_,w)
  local t=point(u,op.task)
  local cancel_s=by_task(w,u,'TASK_CANCEL_CLEAR',op.task)
  if not cancel_s then cancel_s=by_task(w,u,'TASK_CANCEL_REQUESTED',op.task) end
  if not cancel_s then return nil end
  local running=b:strand(m,{u:role('TASK_RUNNING'),t},'task running in')
  local cancel_in=exact(b,m,cancel_s,'task cancel state in')
  local work_in=scope_state(b,m,u,op.work,'SCOPE_OPEN','task work scope in')
  local work_out=scope_state(b,m,u,op.work,'SCOPE_SEALED','task work scope sealed')
  local ps={u:role('TASK_BODY_DONE'),t}
  for i=1,op.values.n do ps[#ps+1]=u:value(op.values[i]) end
  local done=b:strand(m,ps,'task body done')
  return {u:value(true)},{done,work_out},{running,cancel_in,work_in}
end

local function finalize(op,b,m,u,_,w)
  local taskp=point(u,op.task)
  local custody_role=u:role('CUSTODY')
  local owned,owned_ps=find(w,function(ps) return #ps==3 and ps[1]==custody_role and ps[3]==taskp end)
  if not owned then return nil end
  local owner=owned_ps[2]
  local orole=u:role('CUSTODY_OBLIGATION')
  local token=find(w,function(ps) return #ps==2 and ps[1]==orole and ps[2]==owner end)
  local body,body_ps=by_task(w,u,'TASK_BODY_DONE',op.task)
  if not token or not body then return nil end
  local live=resource_state(b,m,u,op.task,'RESOURCE_LIVE','task live in')
  local settled_in=scope_state(b,m,u,op.work,'SCOPE_SETTLED','task work settled in')
  local settled_out=scope_state(b,m,u,op.work,'SCOPE_SETTLED','task work settled out')
  local body_in=exact(b,m,body,'task body result in')
  local failed=u:decode(body_ps[3])==false
  local outps={u:role('TASK_OUTCOME'),taskp,u:object(op.work,'fibers.scope')}
  if not failed and op.errors and #op.errors>0 then
    failed=true
    outps[#outps+1]=u:value(false)
    outps[#outps+1]=u:value(table.concat(op.errors,'; '))
  else
    for i=3,#body_ps do outps[#outps+1]=body_ps[i] end
    if failed and op.errors and #op.errors>0 then
      outps[5]=u:value(tostring(u:decode(body_ps[4]))..'; '..table.concat(op.errors,'; '))
    end
  end
  local outcome=b:strand(m,outps,'task outcome')
  local outputs={settled_out,outcome}
  if failed then
    local failure=b:strand(m,{u:role('TASK_FAILURE'),owner,taskp,outps[5]},'unhandled task failure')
    outputs[#outputs+1]=failure
    outputs[#outputs+1]=b:strand(m,{u:role('CUSTODY_OBLIGATION'),owner},'failure obligation')
  end
  return {u:value(true)},outputs,{exact(b,m,owned,'task custody in'),exact(b,m,token,
    'task obligation in'),live,body_in,settled_in}
end

local function take_outcome(op,b,m,u,_,w)
  local s,ps=by_task(w,u,'TASK_OUTCOME',op.task)
  if not s then return nil end
  local sr,done=u:role('SCOPE'),u:role('SCOPE_SETTLED')
  local work=ps[3]
  local settled=find(w,function(xs) return #xs==3 and xs[1]==sr and xs[2]==work and xs[3]==done end)
  if not settled then return nil end
  local results={}
  for i=4,#ps do results[#results+1]=ps[i] end
  local ins={exact(b,m,s,'task outcome take'),exact(b,m,settled,'task work scope take')}
  local role,t=u:role('TASK_FAILURE'),point(u,op.task)
  local marker,markers=find(w,function(xs) return #xs==4 and xs[1]==role and xs[3]==t end)
  if marker and (not op.claimant or u:object(op.claimant,'fibers.scope')~=markers[2]) then return nil end
  if marker then
    ins[#ins+1]=exact(b,m,marker,'task failure acknowledged')
    ins[#ins+1]=b:strand(m,{u:role('CUSTODY_OBLIGATION'),markers[2]},'task failure obligation acknowledged')
  end
  return results,nil,ins
end

run=function(task,work,fn)
  local perform=require('fibers.perform')
  local previous=Execution.set_scope(work)
  local values=pack(pcall(fn,work,task))
  perform(Op._protocol(body_done,{task=task,work=work,values=values}))
  local errors=Scope._finish(work,not values[1],task._recovery_scope,true)
  perform(Op._protocol(finalize,{task=task,work=work,errors=errors}))
  Execution.set_scope(previous)
end

local function options(scope,fn,opts)
  assert(Scope.is(scope),'spawn_op expects a Scope')
  assert(type(fn)=='function','spawn_op expects a function')
  if opts==nil then return {} end
  if type(opts)~='table' then error('spawn_op options must be a table or nil',3) end
  for key in pairs(opts) do
    if key~='label' and key~='adopt' and key~='recovery_scope' then
      error('unknown spawn_op option '..tostring(key),3)
    end
  end
  if opts.label~=nil and (type(opts.label)~='string' or opts.label=='') then
    error('spawn_op label must be a non-empty string',3)
  end
  if opts.recovery_scope~=nil then
    assert(Scope.is(opts.recovery_scope),'spawn recovery_scope must be a Scope')
  end
  if opts.adopt~=nil then
    if type(opts.adopt)~='table' then error('spawn_op adopt must be an array',3) end
    local n=#opts.adopt
    for key in pairs(opts.adopt) do
      if type(key)~='number' or key<1 or key>n or key%1~=0 then
        error('spawn_op adopt must be a dense array',3)
      end
    end
  end
  return opts
end

local function adoption(scope,work,task,spec)
  if type(spec)~='table' then error('spawn_op adoption entries must be tables',3) end
  for key in pairs(spec) do
    if key~='item' and key~='from' and key~='terms' then
      error('unknown spawn_op adoption field '..tostring(key),3)
    end
  end
  local item=spec.item
  if type(item)~='table' and type(item)~='userdata' then error('spawn_op adoption item must be an object',3) end
  local from=spec.from or scope
  if not Scope.is(from) then error('spawn_op adoption from must be a Scope',3) end
  local offer=from:offer_op(item,work,spec.terms)
  local accept=work:accept_op(function(candidate)
    return candidate.from==from and candidate.to==work and candidate.item==item
  end)
  return Op.together({offer,accept}):map(function() return task end)
end

function Task._spawn(scope,fn,opts)
  opts=options(scope,fn,opts)
  local work=Scope._new_handle({managed_lifecycle=true})
  local task=setmetatable({_work_scope=work,_recovery_scope=opts.recovery_scope},Task)
  if opts.label then
    task.name=opts.label
    work.name=opts.label..'.work'
  end
  local op=Op._protocol(spawn,{scope=scope,fn=fn,task=task,work=work})
  local adopt=opts.adopt or {}
  for i=1,#adopt do op=op:and_then(adoption(scope,work,task,adopt[i])) end
  return op
end

function Task.is(value) return getmetatable(value)==Task end

function Task:body_result_op() return Op._protocol(observe,{task=self,role='TASK_BODY_DONE',
  fallback='TASK_OUTCOME',fallback_first=4}) end

function Task:outcome_op() return Op._protocol(observe,{task=self,role='TASK_OUTCOME',first=4}) end

function Task:take_outcome_op(owner)
  if owner==nil then owner=Execution.current_scope() end
  assert(owner==nil or Scope.is(owner),'custodian must be a Scope')
  return Op._protocol(take_outcome,{task=self,claimant=owner})
end

function Task:cancel_requested_op()
  return Op._protocol(observe,{task=self,role='TASK_CANCEL_REQUESTED',no_peers=true})
end
Task.cancelled_op=Task.cancel_requested_op

function Task:request_cancel_op(reason) return Op._protocol(cancel,{task=self,reason=reason}):or_else(
  Op.always(false)) end

function Task:await(custodian)
  local values=pack(require('fibers.perform')(self:take_outcome_op(custodian)))
  if not values[1] then error(values[2],0) end
  return unpack(values,2,values.n)
end

function Task:label(...)
  if select('#',...)==0 then return self.name end
  local name=select(1,...)
  if name~=nil and (type(name)~='string' or name=='') then error('label expects a non-empty string or nil',2) end
  self.name=name
  return self
end

Direct.install(Task,{'request_cancel'})
return Task
