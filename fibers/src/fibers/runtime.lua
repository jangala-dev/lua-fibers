local W=require('worlds')
local Op=require('fibers.op')
local Action=require('fibers.action')
local Universe=require('fibers.universe')
local Execution=require('fibers.execution')

local M={}
local R={}
R.__index=R
local unpack=table.unpack or unpack

local function pack(...)
  return {n=select('#',...),...}
end

function M.current()
  local runtime=Execution.current()
  return runtime
end

function M.new(opts)
  return setmetatable({
    opts=opts or {},
    u=Universe.new(),
    fibers={},
    ready={},
    ready_head=1,
    started=false,
    world=nil,
    search=nil,
    state_index={},
  },R)
end

local function add_fiber(self,f,fn)
  f.state='new'
  f.co=coroutine.create(function()
    f.returned=pack(fn())
    return f.returned
  end)
  self.fibers[#self.fibers+1]=f
  return f
end

local function enqueue(self,f,packet)
  assert(f.state~='done','cannot enqueue a completed fiber')
  assert(not f.queued,'fiber already queued')
  f.queued=true
  f.packet=packet
  f.state='ready'
  self.ready[#self.ready+1]=f
end

function R:spawn_raw(fn)
  assert(not self.started,'spawn_raw must precede scheduling')
  assert(type(fn)=='function','spawn_raw expects a function')
  local f={}
  f.owner=self.u:object(f,'fibers.fiber')
  return add_fiber(self,f,fn)
end

local function initial_world(self)
  local b=W.builder()
  local m=b:membrane(nil,'fibers.live')

  for _,f in ipairs(self.fibers) do
    local s=b:strand(m,{self.u:role('CONTROL'),f.owner},'fiber control')
    f.control={s}
  end

  if self.opts.host then
    self.host_control=b:strand(m,{self.u:role('HOST_PORT')},'host port')
  end

  self.world=W.boundary(b:finish())
  self.started=true
  for _,f in ipairs(self.fibers) do enqueue(self,f) end
end

local function retire(self,f)
  if not f.control or #f.control==0 then return end
  local b=W.development_builder()
  local m=b:membrane(nil,'fibers.retire')
  local ins={}
  local seeds={}

  for i,s in ipairs(f.control) do
    assert(self.world:owns_strand(s),'retire control is not live')
    ins[i]=b:strand(m,W.points(s),'retire '..i)
    seeds[i]={from=s,to=ins[i]}
  end

  b:face(m,ins,{},'retire')
  self.world=W.advance(self.world,b:finish(),seeds)
  f.control={}
  self.search=nil
end

local function resume_fiber(self,f,packet)
  local previous_runtime,previous_fiber=Execution.enter(self,f)
  local ok,kind,payload=coroutine.resume(f.co,packet)
  Execution.leave(previous_runtime,previous_fiber)

  if not ok then
    f.state='error'
    error(kind,0)
  end

  if coroutine.status(f.co)=='dead' then
    f.state='done'
    retire(self,f)
    return
  end

  assert(kind==Execution.PERFORM and Op.is_op(payload),
    'fibers may yield only through perform')
  f.state='waiting'
  f.op=payload
end

local function drain_ready(self)
  while true do
    local i=self.ready_head
    local f=self.ready[i]

    if not f then
      self.ready={}
      self.ready_head=1
      return
    end

    self.ready[i]=false
    self.ready_head=i+1
    f.queued=false
    local packet=f.packet
    f.packet=nil
    resume_fiber(self,f,packet)
  end
end

local function waiting(self)
  local live={}
  local out={}

  for _,f in ipairs(self.fibers) do
    if f.state~='done' then
      live[#live+1]=f
      if f.state=='waiting' then out[#out+1]=f end
    end
  end

  self.fibers=live
  return out
end

local function same_waiters(st,world,ws)
  if not st or st.world~=world or #st.ws~=#ws then return false end

  for i,f in ipairs(ws) do
    if st.ws[i]~=f or st.ops[i]~=f.op then return false end
  end

  return true
end

local function action_participants(ws)
  local out={}

  for i,f in ipairs(ws) do
    out[i]={
      key=f,
      op=f.op,
      owner=f.owner,
      control=assert(f.control[1],'Action runtime expects one exact fibre control'),
    }
  end

  return out
end

local function search(self,ws)
  if same_waiters(self.search,self.world,ws) then return self.search end
  local st={world=self.world,ws={},ops={}}

  for i,f in ipairs(ws) do
    st.ws[i]=f
    st.ops[i]=f.op
  end

  local ctx={world=self.world,u=self.u,state_index=self.state_index}
  st.question=Action.waiting_question(ctx,action_participants(ws))
  self.search=st
  return st
end

local function update_live_states(self,live_states)
  for protocol,byresource in pairs(live_states or {}) do
    local by=self.state_index[protocol]

    if not by then
      by=setmetatable({}, {__mode='k'})
      self.state_index[protocol]=by
    end

    for resource,strand in pairs(byresource) do
      by[resource]=strand
    end
  end
end

local function make_new_fibers(self,strands)
  local starts={}

  for _,s in ipairs(strands or {}) do
    assert(self.world:owns_strand(s),'new fibre start is not live')
    local ps=W.points(s)
    assert(ps[1]==self.u:role('FIBER_START'),'invalid new fibre start evidence')
    local f={owner=ps[2],control={s}}
    starts[#starts+1]=add_fiber(self,f,self.u:decode(ps[3]))
  end

  return starts
end

local function publish(self,selection)
  local participants=assert(selection.participants)
  local hit=assert(selection.hit)
  local ctx={world=self.world,u=self.u,state_index=self.state_index}
  local result

  ctx.participants=participants
  result=Action.commit(ctx,hit)

  self.world=result.world
  self.search=nil
  update_live_states(self,result.live_states)
  local starts=make_new_fibers(self,result.fiber_starts)

  for i,participant in ipairs(participants) do
    local index=i
    local f=participant.key
    local control=result.controls and result.controls[i] or participant.control
    assert(self.world:owns_strand(control),'committed participant control is not live')
    f.control={assert(control)}
    local raw=assert(hit.participant_values and hit.participant_values[i])
    enqueue(self,f,{
      tag='commit',
      values=raw,
      post=function() return Action.post_participant_value(hit,index) end,
    })
  end

  for _,f in ipairs(starts) do enqueue(self,f) end
end

local function undelivered_interests(self,interests)
  local role=self.u:role('HOST_EVENT')
  local present={}

  for _,strand in ipairs(self.world:egress()) do
    local ps=W.points(strand)

    if ps[1]==role then present[ps[2]]=true end
  end

  local out={}

  for _,interest in ipairs(interests or {}) do
    local token=self.u:object(interest.token,'fibers.host.token')
    if not present[token] then out[#out+1]=interest end
  end

  return out
end

local function inject_host(self,observation)
  assert(self.host_control)
  assert(type(observation)=='table' and observation.token~=nil)
  local b=W.development_builder()
  local m=b:membrane(nil,'fibers.host')
  local input=b:strand(m,{self.u:role('HOST_PORT')},'host port in')
  local output=b:strand(m,{self.u:role('HOST_PORT')},'host port out')
  local value=b:point(m,'host observation value')
  local event=b:strand(m,{
    self.u:role('HOST_EVENT'),
    self.u:object(observation.token,'fibers.host.token'),
    value,
  },'host event')
  b:face(m,{input},{output,event},'host observation')
  local next_world,image=W.advance(self.world,b:finish(),{{from=self.host_control,to=input}})
  self.world=next_world
  self.host_control=assert(image[output])
  self.u:bind_value(assert(image[value]),observation)
  self.search=nil
end

function R:run()
  if not self.started then initial_world(self) end
  drain_ready(self)

  local ws=waiting(self)
  if #ws==0 then
    self.search=nil
    return {tag='idle'}
  end

  local kind,x=search(self,ws).question:step(self.opts.search_budget,self.opts.query_fuel)

  if kind=='Hit' then
    publish(self,x)
    drain_ready(self)
    return {tag='found'}
  end

  if kind=='Unknown' then return {tag='pending'} end
  self.search=nil
  local interests=undelivered_interests(self,x)

  if #interests>0 then
    local host=assert(self.opts.host,'host-backed operation requires runtime host')
    local observation=host:wait(interests)

    if not observation then return {tag='pending'} end
    inject_host(self,observation)
    return {tag='host'}
  end

  return {tag='quiescent'}
end

return setmetatable(M,{__call=function(_,...) return M.new(...) end})
