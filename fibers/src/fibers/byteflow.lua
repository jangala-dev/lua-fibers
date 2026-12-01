-- Transactional byte sequence: one Worlds-authoritative state, no driver or Task.
-- All Rope modifications are made to clones; committed Worlds snapshots are immutable.
local W=require('worlds')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')
local Rope=require('fibers.byteflow.rope')

local Flow={}
Flow.__index=Flow
local Protocol={}

local function pack(...) return {n=select('#',...),...} end

local function integer(n,label)
  assert(type(n)=='number' and n==n and n>=0 and n%1==0 and n<math.huge,
    label..' must be a non-negative finite integer')
  return n
end

local function initial(flow)
  return {rope=Rope.new(),capacity=flow._initial,read_open=true,write_open=true,read_error=nil,write_error=nil}
end

local function state_in(ctx,flow)
  local u=ctx.u
  local live
  if ctx.state_index then
    local by=ctx.state_index[Protocol]
    live=by and by[flow]
  else
    local role,object=u:role('BYTEFLOW_STATE'),u:object(flow,'fibers.byteflow')
    for _,strand in ipairs(ctx.world:egress()) do
      local ps=W.points(strand)
      if #ps==3 and ps[1]==role and ps[2]==object then
        assert(not live,'duplicate ByteFlow state')
        live=strand
      end
    end
  end
  if not live then return {live=nil,value=initial(flow)} end
  return {live=live,value=u:decode(W.points(live)[3])}
end

local function describe(op)
  return {protocol=Protocol,resource=op.flow,kind=op.flow_kind,n=op.n,
    bytes=op.bytes,separator=op.separator,max=op.maximum,include=op.include,
    reason=op.reason,line=op.line,max_capacity=op.max_capacity}
end

local function operation(flow,kind,args)
  args=args or {}
  args.flow=flow
  args.flow_kind=kind
  args.action=describe
  return Op._protocol(nil,args)
end

function Protocol.initial_state(ctx,flow) return state_in(ctx,flow) end

function Protocol.state_source(s) return s.live end

function Protocol.rebase_state(s,live) return {live=live,value=s.value} end

function Protocol.state_points(u,flow,s,point_for)
  return {u:role('BYTEFLOW_STATE'),u:object(flow,'fibers.byteflow'),point_for(s,s.value)}
end

function Protocol.may_support(a,b)
  if a.kind=='write' then return b.kind=='some' or b.kind=='exact' or b.kind=='until'
    or b.kind=='all' or b.kind=='peek' end
  if a.kind=='some' or a.kind=='exact' or a.kind=='until' or a.kind=='all' then
    return b.kind=='write' end
  return a.kind=='close_write' and (b.kind=='some' or b.kind=='exact' or b.kind=='all'
    or b.kind=='until' or b.kind=='peek')
end

local function clone(s)
  return {rope=s.rope:clone(),capacity=s.capacity,read_open=s.read_open,
    write_open=s.write_open,read_error=s.read_error,write_error=s.write_error}
end

local function capacity_for(flow,size,working)
  if size>flow._maximum then return nil end
  if working==math.huge then return working end
  local capacity=working
  while capacity<size do capacity=math.min(flow._maximum,math.max(capacity*2,capacity+1)) end
  return capacity
end

local function shrink(flow,s)
  if s.capacity<=flow._initial or s.capacity==math.huge then return end
  local retained=s.rope:length()
  if retained*4<=s.capacity then
    s.capacity=math.max(flow._initial,retained*2)
  end
end

local function read_rule(a,source,read_open,write_open,write_error)
  if not read_open then return nil,true,'closed' end
  local length=source:length()
  if a.kind=='some' then
    if length>0 then return source:take(math.min(a.n,length)),true end
    if not write_open then return nil,true,write_error or 'eof' end
    return nil
  elseif a.kind=='exact' then
    if length>=a.n then return source:take(a.n),true end
    if not write_open then return nil,true,write_error or 'eof' end
    return nil
  elseif a.kind=='until' then
    local start=source:find(a.separator)
    if start then
      if start>a.max then return nil,true,a.line and 'line_too_long' or 'too_large' end
      local all=source:take(start+#a.separator)
      return a.include and all or all:sub(1,start),true
    end
    if length>a.max+#a.separator-1 then
      return nil,true,a.line and 'line_too_long' or 'too_large'
    end
    if not write_open then return nil,true,write_error or 'eof' end
    if length>=a.max_capacity then return nil,true,'too_large' end
    return nil
  elseif a.kind=='all' then
    if length>a.max then return nil,true,'too_large' end
    if not write_open then return source:take(length),true end
    return nil
  elseif a.kind=='peek' then
    if length>=a.n then return source:peek(a.n),true end
    if not write_open then return nil,true,write_error or 'eof' end
    return nil
  end
end


-- Read at one causal point. The supplied source is private: observations never
-- consume the section's stored bytes or impose an order on a sibling reader.

local function evaluate(a,state,writer,closer,flow,ctx,supports)
  local source=state.rope:clone()
  local value,ok,err=read_rule(a,source,state.read_open,state.write_open,state.write_error)
  local supplied=false
  if not ok and writer and state.write_open and state.read_open
    and #writer.bytes<=flow._maximum and ctx.can_support(writer,a) then
    source=state.rope:clone()
    source:append(writer.bytes)
    value,ok,err=read_rule(a,source,true,true)
    if ok then
      supplied=true
      supports[#supports+1]={from=writer,to=a}
    end
  end
  if not ok and closer and state.read_open and ctx.can_support(closer,a) then
    source=state.rope:clone()
    value,ok,err=read_rule(a,source,true,false,closer.reason)
    if ok then supports[#supports+1]={from=closer,to=a} end
  end
  return source,value,ok,err,supplied
end

function Protocol.complete_section(ctx,parent,actions,emit)
  local base=parent.value
  local flow=actions[1].resource
  local state=clone(base)
  local reads,writes,read_close,write_close={},{},{},{}
  for _,a in ipairs(actions) do
    if a.kind=='write' then writes[#writes+1]=a
    elseif a.kind=='close_read' then read_close[#read_close+1]=a
    elseif a.kind=='close_write' then write_close[#write_close+1]=a
    else reads[#reads+1]=a end
  end
  -- Multiple unordered writers or consumers cannot acquire a fictitious byte order.
  local consumers=0
  for _,a in ipairs(reads) do
    if a.kind~='peek' and a.kind~='stats' and a.kind~='empty' then
      consumers=consumers+1
    end
  end
  if #writes>1 or consumers>1 or #read_close>1 or #write_close>1 then return end
  if #writes>0 and #write_close>0 then return end
  if #read_close>0 and consumers>0 then return end
  local results,supports={},{}
  local writer=writes[1]
  local reader
  for _,a in ipairs(reads) do if a.kind~='peek' and a.kind~='stats' and a.kind~='empty' then
    reader=a
    break
  end end
  local closer=write_close[1]
  local bytes=writer and writer.bytes or ''
  local size_before=state.rope:length()
  local source=state.rope:clone()
  local read_err,supplied_by_writer=nil,false
  -- Observations see the parent causal point, not a sibling's consumption.
  for _,a in ipairs(reads) do
    if a.kind=='empty' then
      if size_before~=0 then return end
      results[a]=pack(true)
    elseif a.kind=='stats' then
      results[a]=pack(size_before,state.capacity)
    else
      local view,value,ok,err,supplied=evaluate(a,state,writer,closer,flow,ctx,supports)
      if not ok then return end
      results[a]=err and pack(nil,err) or pack(value)
      if a==reader then
        source,read_err,supplied_by_writer=view,err,supplied
      end
    end
  end
  if writer then
    if not state.read_open then
      results[writer]=pack(nil,state.read_error or 'broken_pipe')
      state.rope=state.rope:clone()
      if reader and not supplied_by_writer then state.rope=source end
    elseif not state.write_open then
      results[writer]=pack(nil,'closed')
      state.rope=state.rope:clone()
      if reader and not supplied_by_writer then state.rope=source end
    elseif #bytes>flow._maximum then
      results[writer]=pack(nil,'too_large')
      state.rope=state.rope:clone()
      if reader and not supplied_by_writer then state.rope=source end
    else
      local retained=source:length()+(supplied_by_writer and 0 or #bytes)
      if retained>flow._maximum then return end
      if size_before+#bytes>flow._maximum then
        if not reader or not ctx.can_support(reader,writer) or read_err then return end
        supports[#supports+1]={from=reader,to=writer}
      end
      local cap=capacity_for(flow,retained,state.capacity)
      if not cap then return end
      state.capacity=cap
      state.rope=source
      if not supplied_by_writer then state.rope:append(bytes) end
      results[writer]=pack(#bytes)
    end
  else state.rope=source end
  if #read_close>0 then
    state.read_open=false
    state.read_error=read_close[1].reason
    state.rope=Rope.new()
    results[read_close[1]]=pack(true)
  end
  if closer then
    state.write_open=false
    state.write_error=closer.reason
    results[closer]=pack(true)
  end
  shrink(flow,state)
  return emit({live=parent.live,value=state},results,supports)
end

function Flow.new(options)
  options=options or {}
  assert(type(options)=='table','ByteFlow options must be a table')
  for key in pairs(options) do
    assert(key=='capacity' or key=='max_capacity','unknown ByteFlow option '..tostring(key))
  end
  local initial=integer(options.capacity==nil and 4096 or options.capacity,'capacity')
  local maximum=options.max_capacity==nil and initial or options.max_capacity
  if maximum~=math.huge then integer(maximum,'max_capacity') end
  assert(maximum>=initial,'maximum capacity must be at least initial capacity')
  return setmetatable({_initial=initial,_maximum=maximum},Flow)
end

function Flow:write_op(bytes)
  assert(type(bytes)=='string','ByteFlow write expects bytes')
  if #bytes==0 then return Op.always(0) end
  return operation(self,'write',{bytes=bytes})
end

function Flow:read_some_op(n)
  integer(n,'read size')
  if n==0 then return Op.always('') end
  return operation(self,'some',{n=n})
end

function Flow:read_exactly_op(n)
  integer(n,'exact read size')
  if n==0 then return Op.always('') end
  if n>self._maximum then return Op.always(nil,'too_large') end
  return operation(self,'exact',{n=n})
end

function Flow:peek_exactly_op(n)
  integer(n,'peek size')
  if n==0 then return Op.always('') end
  if n>self._maximum then return Op.always(nil,'too_large') end
  return operation(self,'peek',{n=n})
end

function Flow:read_until_op(separator,opts)
  assert(type(separator)=='string' and #separator>0,'separator must be a non-empty string')
  opts=opts or {}
  assert(type(opts)=='table','read_until options must be a table')
  local maximum=integer(opts.max==nil and 8192 or opts.max,'read limit')
  assert(opts.include==nil or type(opts.include)=='boolean',
    'read_until include must be a boolean')
  for key in pairs(opts) do
    assert(key=='max' or key=='include','unknown read_until option '..tostring(key))
  end
  return operation(self,'until',{separator=separator,maximum=maximum,
    include=opts.include==true,max_capacity=self._maximum})
end

function Flow:read_line_op(opts)
  opts=opts or {}
  assert(type(opts)=='table','read_line options must be a table')
  local separator=opts.terminator or '\n'
  assert(type(separator)=='string' and #separator>0,'line terminator must be non-empty')
  for key in pairs(opts) do
    assert(key=='max' or key=='terminator' or key=='keep_terminator',
      'unknown read_line option '..tostring(key))
  end
  assert(opts.keep_terminator==nil or type(opts.keep_terminator)=='boolean',
    'keep_terminator must be a boolean')
  return operation(self,'until',{separator=separator,
    maximum=integer(opts.max==nil and 8192 or opts.max,'line limit'),
    include=opts.keep_terminator==true,line=true,max_capacity=self._maximum})
end

function Flow:read_all_op(opts)
  assert(type(opts)=='table' and opts.max~=nil,'read_all_op requires max')
  for key in pairs(opts) do assert(key=='max','unknown read_all option '..tostring(key)) end
  return operation(self,'all',{maximum=integer(opts.max,'read_all maximum')})
end

function Flow:shutdown_read_op(reason) return operation(self,'close_read',{reason=reason}) end

function Flow:shutdown_write_op(reason) return operation(self,'close_write',{reason=reason}) end

function Flow:empty_op() return operation(self,'empty') end

function Flow:stats_op() return operation(self,'stats') end

function Flow:label(name) self.name=name
  return self end
Direct.install(Flow,{'write','read_some','read_exactly','peek_exactly','read_until','read_line','read_all',
  'shutdown_read','shutdown_write'})
return Flow
