local W=require('worlds')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')

local Pulse={}
Pulse.__index=Pulse
local Protocol={}

local function pack(...)
  return {n=select('#',...),...}
end

local function initial_value(pulse)
  return {version=pulse and pulse._initial or 0,closed=false,reason=nil}
end

local function live_state(world,u,pulse)
  local role,object=u:role('PULSE_STATE'),u:object(pulse,'fibers.pulse')
  local found
  for _,strand in ipairs(world:egress()) do
    local ps=W.points(strand)
    if #ps==3 and ps[1]==role and ps[2]==object then
      assert(found==nil,'Pulse has more than one live state')
      found=strand
    end
  end
  if not found then return {live=nil,value=initial_value(pulse)} end
  local value=u:decode(W.points(found)[3])
  assert(type(value)=='table' and type(value.version)=='number' and type(value.closed)=='boolean',
    'invalid Pulse state')
  return {live=found,value=value}
end

local function initial_state(ctx,pulse)
  if ctx.state_index then
    local by=ctx.state_index[Protocol]
    local live=by and by[pulse]
    if not live then return {live=nil,value=initial_value(pulse)} end
    local value=ctx.u:decode(W.points(live)[3])
    assert(type(value)=='table' and type(value.version)=='number' and type(value.closed)=='boolean',
      'invalid indexed Pulse state')
    return {live=live,value=value}
  end
  return live_state(ctx.world,ctx.u,pulse)
end

local function describe(op)
  return {protocol=Protocol,resource=op.pulse,kind=op.pulse_kind,last_seen=op.last_seen,
    reason=op.reason}
end

local function pulse_op(pulse,kind,t)
  t=t or {}
  t.pulse=pulse
  t.pulse_kind=kind
  t.action=describe
  return Op._protocol(nil,t)
end

local function non_negative_integer(value,label,level)
  if type(value)~='number' or value~=value or value%1~=0 or value<0 then
    error((label or 'Pulse version')..' must be a non-negative integer',level or 3)
  end
  return value
end

function Protocol.initial_state(ctx,pulse)
  return initial_state(ctx,pulse)
end

function Protocol.may_support(a,b)
  return b.kind=='changed' and (a.kind=='signal' or a.kind=='close')
end

function Protocol.state_source(state)
  return state.live
end

function Protocol.rebase_state(state,live)
  return {live=live,value=state.value}
end

function Protocol.state_points(u,pulse,state,point_for)
  return {u:role('PULSE_STATE'),u:object(pulse,'fibers.pulse'),point_for(state,state.value)}
end

function Protocol.complete_section(ctx,parent,actions,emit)
  local base=parent.value
  local results={}
  local supports={}
  local signals={}
  local closes={}
  local close_reason
  local has_close=false

  if not base.closed then
    for _,a in ipairs(actions) do
      if a.kind=='signal' then
        signals[#signals+1]=a
      elseif a.kind=='close' then
        if has_close and close_reason~=a.reason then return end
        has_close=true
        close_reason=a.reason
        closes[#closes+1]=a
      end
    end
  end

  local next_reason
  if base.closed then next_reason=base.reason elseif has_close then next_reason=close_reason end
  local next_value={
    version=base.version+(base.closed and 0 or #signals),
    closed=base.closed or has_close,
    reason=next_reason,
  }

  for _,a in ipairs(actions) do
    if a.kind=='version' then
      results[a]=pack(base.version)
    elseif a.kind=='is_closed' then
      results[a]=pack(base.closed)
    elseif a.kind=='why' then
      results[a]=pack(base.reason)
    elseif a.kind=='signal' then
      if base.closed then results[a]=pack(nil) else results[a]=pack(next_value.version) end
    elseif a.kind=='close' then
      results[a]=pack(not base.closed)
    elseif a.kind=='changed' then
      if base.version>a.last_seen then
        results[a]=pack(base.version,nil)
      else
        local supplied={}
        for _,signal in ipairs(signals) do
          if ctx.can_support(signal,a) then supplied[#supplied+1]=signal end
        end
        local version=base.version+#supplied
        if version>a.last_seen then
          results[a]=pack(version,nil)
          for _,signal in ipairs(supplied) do supports[#supports+1]={from=signal,to=a} end
        elseif base.closed then
          results[a]=pack(nil,base.reason)
        else
          local closed_by
          for _,close in ipairs(closes) do
            if ctx.can_support(close,a) then closed_by=close break end
          end
          if not closed_by then return end
          results[a]=pack(nil,close_reason)
          supports[#supports+1]={from=closed_by,to=a}
        end
      end
    else
      error('unknown Pulse action '..tostring(a.kind),2)
    end
  end

  return emit({live=parent.live,value=next_value},results,supports)
end

function Pulse.new(initial)
  initial=initial==nil and 0 or non_negative_integer(initial,'Pulse initial version',2)
  return setmetatable({_initial=initial},Pulse)
end

function Pulse:version_op()
  if not self._version_op then self._version_op=pulse_op(self,'version') end
  return self._version_op
end

function Pulse:signal_op()
  if not self._signal_op then self._signal_op=pulse_op(self,'signal') end
  return self._signal_op
end

function Pulse:changed_op(last_seen)
  return pulse_op(self,'changed',{last_seen=non_negative_integer(last_seen,'Pulse last_seen',2)})
end

function Pulse:next_op()
  local pulse=self
  return self:version_op():and_then(Op.guard(function(version)
    return pulse:changed_op(version)
  end))
end

function Pulse:close_op(reason)
  return pulse_op(self,'close',{reason=reason})
end

function Pulse:is_closed_op()
  if not self._closed_op then self._closed_op=pulse_op(self,'is_closed') end
  return self._closed_op
end

function Pulse:why_op()
  if not self._why_op then self._why_op=pulse_op(self,'why') end
  return self._why_op
end

function Pulse:label(s)
  self.name=s
  return self
end

Direct.install(Pulse,{'version','signal','changed','next','close','is_closed','why'})
return Pulse
