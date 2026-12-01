local W=require('worlds')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')

local Counter={}
Counter.__index=Counter
local Protocol={}

local function pack(...)
  return {n=select('#',...),...}
end

local function integer(value,label,level)
  if type(value)~='number' or value~=value or value%1~=0 then
    error((label or 'Counter value')..' must be an integer',level or 3)
  end
  return value
end

local function live_state(world,u,counter)
  local role,object=u:role('COUNTER_STATE'),u:object(counter,'fibers.counter')
  local found
  for _,strand in ipairs(world:egress()) do
    local ps=W.points(strand)
    if #ps==3 and ps[1]==role and ps[2]==object then
      assert(found==nil,'Counter has more than one live state')
      found=strand
    end
  end
  if not found then return {live=nil,value=counter._initial} end
  return {live=found,value=u:decode(W.points(found)[3])}
end

local function initial_state(ctx,counter)
  if ctx.state_index then
    local by=ctx.state_index[Protocol]
    local live=by and by[counter]
    if not live then return {live=nil,value=counter._initial} end
    return {live=live,value=ctx.u:decode(W.points(live)[3])}
  end
  return live_state(ctx.world,ctx.u,counter)
end

local function describe(op)
  return {protocol=Protocol,resource=op.counter,kind=op.counter_kind,delta=op.delta,
    threshold=op.threshold}
end

local function counter_op(counter,kind,t)
  t=t or {}
  t.counter=counter
  t.counter_kind=kind
  t.action=describe
  return Op._protocol(nil,t)
end

local function providers(ctx,actions,target,want_positive)
  local found={}
  local total=0
  for _,a in ipairs(actions) do
    if a~=target and a.kind=='adjust' and ((want_positive and a.delta>0) or
      (not want_positive and a.delta<0)) and ctx.can_support(a,target) then
      found[#found+1]=a
      total=total+a.delta
    end
  end
  return found,total
end

local function add_supports(out,from,to)
  for _,a in ipairs(from) do out[#out+1]={from=a,to=to} end
end

function Protocol.initial_state(ctx,counter)
  return initial_state(ctx,counter)
end

function Protocol.may_support(a,b)
  if a.kind~='adjust' then return false end
  if b.kind=='adjust' then return a.delta*b.delta<0 end
  if b.kind=='at_least' then return a.delta>0 end
  if b.kind=='at_most' then return a.delta<0 end
  if b.kind=='equal' then return a.delta~=0 end
  return false
end

function Protocol.state_source(state)
  return state.live
end

function Protocol.rebase_state(state,live)
  return {live=live,value=state.value}
end

function Protocol.state_points(u,counter,state,point_for)
  return {u:role('COUNTER_STATE'),u:object(counter,'fibers.counter'),point_for(state,state.value)}
end

function Protocol.complete_section(ctx,parent,actions,emit)
  local counter=actions[1].resource
  local base=parent.value
  local total=base
  local results={}
  local supports={}

  for _,a in ipairs(actions) do
    if a.kind=='adjust' then total=total+a.delta end
  end
  if total<counter._minimum or (counter._maximum and total>counter._maximum) then return end

  for _,a in ipairs(actions) do
    if a.kind=='read' then
      results[a]=pack(base)
    elseif a.kind=='adjust' then
      local own=base+a.delta
      if a.delta<0 and own<counter._minimum then
        local supply,delta=providers(ctx,actions,a,true)
        if own+delta<counter._minimum then return end
        add_supports(supports,supply,a)
      elseif a.delta>0 and counter._maximum and own>counter._maximum then
        local supply,delta=providers(ctx,actions,a,false)
        if own+delta>counter._maximum then return end
        add_supports(supports,supply,a)
      end
      results[a]=pack(true)
    elseif a.kind=='at_least' then
      local value=base
      if value<a.threshold then
        local supply,delta=providers(ctx,actions,a,true)
        value=value+delta
        if value<a.threshold then return end
        add_supports(supports,supply,a)
      end
      results[a]=pack(value)
    elseif a.kind=='at_most' then
      local value=base
      if value>a.threshold then
        local supply,delta=providers(ctx,actions,a,false)
        value=value+delta
        if value>a.threshold then return end
        add_supports(supports,supply,a)
      end
      results[a]=pack(value)
    elseif a.kind=='equal' then
      local value=base
      if value~=a.threshold then
        local supply,delta=providers(ctx,actions,a,value<a.threshold)
        value=value+delta
        if value~=a.threshold then return end
        add_supports(supports,supply,a)
      end
      results[a]=pack(value)
    else
      error('unknown Counter action '..tostring(a.kind),2)
    end
  end

  return emit({live=parent.live,value=total},results,supports)
end

local function create(initial,minimum,maximum,level)
  initial=integer(initial,'counter initial value',level)
  minimum=integer(minimum,'counter minimum',level)
  if maximum~=nil then maximum=integer(maximum,'counter maximum',level) end
  if maximum and minimum>maximum then error('counter minimum must not exceed maximum',level) end
  if initial<minimum or (maximum and initial>maximum) then
    error('counter initial value is outside its range',level)
  end
  return setmetatable({_initial=initial,_minimum=minimum,_maximum=maximum},Counter)
end

function Counter.new(initial)
  return create(initial==nil and 0 or initial,0,nil,2)
end

function Counter.bounded(maximum)
  maximum=integer(maximum,'counter maximum',2)
  if maximum<0 then error('counter maximum must be non-negative',2) end
  return create(maximum,0,maximum,2)
end

function Counter.range(initial,minimum,maximum)
  return create(initial,minimum,maximum,2)
end

function Counter:read_op()
  if not self._read_op then self._read_op=counter_op(self,'read') end
  return self._read_op
end

function Counter:adjust_op(delta)
  delta=integer(delta,'counter adjustment',2)
  if delta==0 then return Op.always(true) end
  return counter_op(self,'adjust',{delta=delta})
end

function Counter:add_op(amount)
  amount=integer(amount,'counter addition',2)
  if amount<0 then error('counter addition must be non-negative',2) end
  return self:adjust_op(amount)
end

function Counter:bump_op()
  return self:adjust_op(1)
end

function Counter:give_op(amount)
  amount=integer(amount==nil and 1 or amount,'counter give',2)
  if amount<0 then error('counter give must be non-negative',2) end
  return self:adjust_op(amount)
end

function Counter:take_op(amount)
  amount=integer(amount==nil and 1 or amount,'counter take',2)
  if amount<0 then error('counter take must be non-negative',2) end
  return self:adjust_op(-amount)
end

function Counter:at_least_op(value)
  return counter_op(self,'at_least',{threshold=integer(value,'counter threshold',2)})
end

function Counter:at_most_op(value)
  return counter_op(self,'at_most',{threshold=integer(value,'counter threshold',2)})
end

function Counter:equal_op(value)
  return counter_op(self,'equal',{threshold=integer(value,'counter threshold',2)})
end

function Counter:zero_op()
  return self:equal_op(0)
end

function Counter:label(s)
  self.name=s
  return self
end

Direct.install(Counter,{'read','adjust','add','bump','give','take','at_least','at_most','equal','zero'})
return Counter
