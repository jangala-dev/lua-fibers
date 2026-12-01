local W=require('worlds')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')

local C={}
C.__index=C
local Rendezvous={state_transient=true}
local Buffered={}

local function pack(...) return {n=select('#',...),...} end

local function validate_capacity(capacity)
  capacity=capacity==nil and 0 or capacity
  if type(capacity)~='number' or capacity<0 or capacity~=capacity or (capacity~=math.huge and
    capacity%1~=0) then error('invalid channel capacity',3) end
  return capacity
end

local function describe(op)
  return {protocol=op.channel._capacity==0 and Rendezvous or Buffered,resource=op.channel,
    kind=op.put and 'put' or 'get',value=op.value}
end

local function decode_frontiers(ps,u)
  local marker=u:role('CHANNEL_FRONTIER')
  local frontiers,current={},false
  for i=3,#ps do
    if ps[i]==marker then current={}
      frontiers[#frontiers+1]=current
    else assert(current,'channel message preceded frontier marker')
      current[#current+1]={point=ps[i],provider=false} end
  end
  return frontiers
end

local function state_in(g,u,channel)
  local role,object=u:role('CHANNEL_STATE'),u:object(channel,'fibers.channel')
  local found,frontiers
  for _,strand in ipairs(g:egress()) do
    local ps=W.points(strand)
    if #ps>=2 and ps[1]==role and ps[2]==object then
      assert(found==nil,'duplicate channel state')
      found=strand
      frontiers=decode_frontiers(ps,u)
    end
  end
  return found,frontiers
end

local function acopy(xs)
  local r={}
  for i,x in ipairs(xs or {}) do r[i]=x end
  return r
end

local function rcopy(results)
  local r={}
  for k,v in pairs(results) do r[k]=v end
  return r
end

local function partition(actions)
  local puts,gets={},{}
  for _,a in ipairs(actions) do
    local xs=a.kind=='put' and puts or gets
    xs[#xs+1]=a
  end
  return puts,gets
end

local function copy_frontiers(frontiers)
  local out={}
  for i,frontier in ipairs(frontiers or {}) do out[i]=acopy(frontier) end
  return out
end

local function count_frontiers(frontiers)
  local n=0
  for _,frontier in ipairs(frontiers or {}) do n=n+#frontier end
  return n
end

local function compact_frontiers(frontiers)
  local out={}
  for _,frontier in ipairs(frontiers) do if #frontier>0 then out[#out+1]=acopy(frontier) end end
  return out
end

function Rendezvous.may_support(a,b) return a.kind~=b.kind end

function Rendezvous.initial_state() return {pending={}} end

function Rendezvous.state_valid(state) return state and #state.pending==0 end

function Rendezvous.complete_section(ctx,parent,actions,emit)
  local puts,gets=partition(actions)
  local available=acopy(parent.pending)
  local results={}
  local supports={}
  local current={}
  for _,a in ipairs(actions) do current[a]=true end
  for _,a in ipairs(puts) do
    available[#available+1]={provider=a,value=a.value}
    results[a]=pack(true)
  end

  local function assign(i)
    if i>#gets then return emit({pending=acopy(available)},rcopy(results),acopy(supports)) end
    local get=gets[i]
    for j,x in ipairs(available) do
      if ctx.can_support(x.provider,get) then
        table.remove(available,j)
        results[get]=pack(x.value)
        local added=false
        if current[x.provider] then
          supports[#supports+1]={from=x.provider,to=get}
          added=true
        end
        local stop=assign(i+1)==false
        if added then supports[#supports]=nil end
        results[get]=nil
        table.insert(available,j,x)
        if stop then return false end
      end
    end
  end
  return assign(1)
end

local function initial_free(capacity,n)
  local r={}
  if capacity~=math.huge then for _=1,capacity-n do r[#r+1]=false end end
  return r
end

local function indexed_state(ctx,channel)
  if not ctx.state_index then return nil,false end
  local by=ctx.state_index[Buffered]
  return by and by[channel] or nil,true
end

local function decoded_state(live,u,channel)
  local frontiers=live and decode_frontiers(W.points(live),u) or {}
  return {live=live,frontiers=frontiers,free=initial_free(channel._capacity,count_frontiers(frontiers))}
end

local function live_state(world,u,channel)
  local live,frontiers=state_in(world,u,channel)
  frontiers=frontiers or {}
  return {live=live,frontiers=frontiers,free=initial_free(channel._capacity,count_frontiers(frontiers))}
end

function Buffered.initial_state(ctx,channel)
  local live,indexed=indexed_state(ctx,channel)
  if indexed then return decoded_state(live,ctx.u,channel) end
  return live_state(ctx.world,ctx.u,channel)
end

function Buffered.may_support(a,b) return a.kind~=b.kind end

local function entry_value(u,x) if x.point then return u:decode(x.point) end return x.value end

local function message_assignments(ctx,gets,frontiers,base_results,current,visit)
  local work=copy_frontiers(frontiers)
  local results=rcopy(base_results)
  local supplied={}

  local function walk(i)
    if i>#gets then return visit(compact_frontiers(work),results,supplied) end
    local get=gets[i]
    local fi
    for j,frontier in ipairs(work) do if #frontier>0 then fi=j break end end
    if not fi then return end
    local frontier=work[fi]
    for j=#frontier,1,-1 do
      local x=frontier[j]
      if x.provider==false or ctx.can_support(x.provider,get) then
        table.remove(frontier,j)
        results[get]=pack(entry_value(ctx.u,x))
        supplied[get]=current[x.provider] and x.provider or nil
        local stop=walk(i+1)==false
        supplied[get]=nil
        results[get]=nil
        table.insert(frontier,j,x)
        if stop then return false end
      end
    end
  end
  return walk(1)
end

local function capacity_assignments(ctx,puts,tokens,current,visit)
  local work=acopy(tokens)
  local supplied={}

  local function walk(i)
    if i>#puts then return visit(acopy(work),supplied) end
    local put=puts[i]
    local seen={}
    for j,provider in ipairs(work) do
      local key=provider==false and false or provider
      if not seen[key] and (provider==false or ctx.can_support(provider,put)) then
        seen[key]=true
        table.remove(work,j)
        supplied[put]=current[provider] and provider or nil
        local stop=walk(i+1)==false
        supplied[put]=nil
        table.insert(work,j,provider)
        if stop then return false end
      end
    end
  end
  return walk(1)
end



function Buffered.complete_section(ctx,parent,actions,emit)
  local puts,gets=partition(actions)
  local current={}
  for _,a in ipairs(actions) do current[a]=true end
  local capacity=actions[1].resource._capacity
  local parent_count=count_frontiers(parent.frontiers)
  local final_count=parent_count+#puts-#gets
  if final_count<0 or (capacity~=math.huge and final_count>capacity) then return end

  local base_results={}
  for _,a in ipairs(puts) do base_results[a]=pack(true) end
  local frontiers=copy_frontiers(parent.frontiers)
  if #puts>0 then
    local frontier={}
    for _,a in ipairs(puts) do frontier[#frontier+1]={value=a.value,provider=a} end
    frontiers[#frontiers+1]=frontier
  end

  return message_assignments(ctx,gets,frontiers,base_results,current,function(remaining,results,message_from)

    local function evidence(capacity_from)
      local supports={}
      for get,put in pairs(message_from) do if put then supports[#supports+1]={from=put,to=get} end end
      for put,get in pairs(capacity_from or {}) do if get then supports[#supports+1]={from=get,to=put} end end
      return supports
    end
    if capacity==math.huge then
      return emit({live=parent.live,frontiers=copy_frontiers(remaining),free=parent.free},rcopy(results),evidence())
    end
    local tokens=acopy(parent.free)
    for _,get in ipairs(gets) do tokens[#tokens+1]=get end
    return capacity_assignments(ctx,puts,tokens,current,function(free,capacity_from)
      local state={live=parent.live,frontiers=copy_frontiers(remaining),free=free}
      return emit(state,rcopy(results),evidence(capacity_from))
    end)
  end)
end

function Buffered.state_points(u,channel,state,point_for)
  local points={u:role('CHANNEL_STATE'),u:object(channel,'fibers.channel')}
  local marker=u:role('CHANNEL_FRONTIER')
  for _,frontier in ipairs(state.frontiers) do
    points[#points+1]=marker
    for _,x in ipairs(frontier) do
      points[#points+1]=x.point or (point_for and point_for(x.provider,x.value) or u:value(x.value))
    end
  end
  return points
end

function Buffered.state_source(state) return state.live end

function Buffered.rebase_state(state,live)
  return {live=live,frontiers=state.frontiers,free=state.free}
end

local function deps(op)
  local kind=op.put and 'put' or 'get'
  return {protocol=Rendezvous,resource=op.channel,profile={offers={kind},requires={kind=='put' and 'get' or 'put'}}}
end

local function op(channel,put,value)
  local t={channel=channel,put=put,value=value,action=describe}
  if channel._capacity==0 then t.dependencies=deps end
  return Op._protocol(nil,t)
end

function C.new(capacity)
  local self=setmetatable({_capacity=validate_capacity(capacity)},C)
  self._get_op=op(self,false)
  return self
end

function C:get_op() return self._get_op end

function C:put_op(v) return op(self,true,v) end

function C:label(s) self.name=s
return self end

Direct.install(C,{'put','get'})
return C
