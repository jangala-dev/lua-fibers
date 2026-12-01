-- A single accountable Resolver engine multiplexes ordinary Query states over
-- a small number of UDP sockets, generic host interests and one earliest timer.
-- TCP fallback progresses through the same engine, without per-question Tasks.
local Op=require('fibers.op')
local Cell=require('fibers.cell')
local Pulse=require('fibers.pulse')
local Channel=require('fibers.channel')
local Datagram=require('fibers.datagram')
local Socket=require('fibers.socket')
local Timer=require('fibers.timer')
local Codec=require('fibers.dns.codec')
local Config=require('fibers.dns.config')
local Address=require('fibers.net.address')
local Runtime=require('fibers.runtime')
local perform=require('fibers.perform')
local M={}
local Resolver,Query={},{}
Resolver.__index=Resolver
Query.__index=Query
local PENDING={state='pending'}

-- Keep absolute and search-relative lookups distinct.

local function cache_key(name,qtype,absolute)
  return name..(absolute and './' or '/')..qtype
end

local function candidate_names(name,absolute,config)
  if absolute or name=='' then return {name} end
  local dots=select(2,name:gsub('%.',''))
  local search={}
  local seen={}

  local function add(s)
    if not seen[s] then
      seen[s]=true
      search[#search+1]=s
    end
  end
  if dots>=config.ndots then add(name) end
  for _,suffix in ipairs(config.search or {}) do
    add(Codec.normalise_name(name..'.'..suffix))
  end
  add(name)
  return search
end

local function state_op(q,result,err)
  local new={state='done',result=result,error=err}
  return q._state:expect_op(PENDING):and_then(q._state:write_op(new)):map(function() return true end)
    :or_else(Op.always(false))
end

local function publish(q,result,err)
  return perform(state_op(q,result,err))
end

function Query:result_op()
  return self._state:match_op(function(value)
    if value.state=='pending' then return false end
    return true,value.result,value.error
  end)
end

function Query:cancel_op()
  local cancellation=self._state:expect_op(PENDING):and_then(
    Op.together({self._state:write_op({state='cancelled',error='cancelled'}),
      self._resolver._pulse:signal_op()}))
  return cancellation:map(function() return true end):or_else(Op.always(false))
end

function Query:result() return perform(self:result_op()) end

function Query:cancel() return perform(self:cancel_op()) end

function Query:label(s) self.name=s
  return self end

function Resolver:query_op(name,qtype,options)
  assert(options==nil or type(options)=='table','DNS query options must be a table')
  options=options or {}
  local allowed={timeout=true,attempts=true,edns=true,udp_payload_size=true,
    maximum_cnames=true,tcp_timeout=true}
  for key in pairs(options) do
    assert(allowed[key],'unsupported DNS Query option '..tostring(key))
  end
  local normal=Codec.normalise_name(name)
  local kind=Codec.type_code(qtype or 'A')
  local q=setmetatable({_resolver=self,_state=Cell.new(PENDING),_name=normal,_type=kind,
    _absolute=name:sub(-1)=='.',_options=options},Query)
  return self._stop:expect_op(false):and_then(self._inbox:put_op(q))
    :map(function() return q end):or_else(Op.always(nil,'resolver closed'))
end

function Resolver:query(name,qtype,options) return perform(self:query_op(name,qtype,options)) end

function Resolver:addresses_op(name)
  local q4=self:query_op(name,'A')
  local q6=self:query_op(name,'AAAA')
  return Op.together({q4,q6}):map(function(rows) return rows[1][1],rows[2][1] end)
end

function Resolver:addresses(name)
  local a,aaaa=perform(self:addresses_op(name))
  if not a then return nil,aaaa end
  return a,aaaa
end

function Resolver:close_op()
  return self._stop:expect_op(false):and_then(self._stop:write_op(true))
    :map(function() return true end):or_else(Op.always(false))
end

-- Resolver cleanup is part of its Scope custody, so direct Scope retirement
-- and the public close convenience have identical settlement obligations.

local function cleanup(self)
  perform(self:close_op())
  if self._task and not self._task_taken then
    local ok,err=perform(self._task:take_outcome_op())
    self._task_taken=true
    self._task_result={ok,err}
  end
  for socket in pairs(self._live_tcp) do
    local closed,err=socket:close(self._scope)
    if not closed then error(err,0) end
    self._live_tcp[socket]=nil
  end
  for family,udp in pairs(self._udp) do
    local closed,err=udp:close(self._scope)
    if not closed then error(err,0) end
    self._udp[family]=nil
  end
end

function Resolver:close(scope)
  assert(scope==nil or scope==self._scope,'Resolver close requires its owning Scope')
  local closed,err=self._scope:retire(self,'resolver close')
  if not closed then return nil,err end
  if self._task_result and not self._task_result[1] then
    return nil,self._task_result[2]
  end
  return true
end

function Resolver:label(s) self.name=s
  return self end

local function next_id(res,used)
  local seed,err
  if res._random then seed=res._random() else seed,err=res._host:random_u16() end
  if seed==nil then return nil,err end
  assert(type(seed)=='number' and seed>=0 and seed<=65535 and seed%1==0,'invalid DNS ID source')
  for step=0,65535 do
    local id=(seed+step)%65536
    if not used[id] then return id end
  end
  return nil,'DNS transaction ID space exhausted'
end

local function negative_ttl(message)
  for _,rr in ipairs(message.authority) do
    if rr.type==Codec.TYPE_SOA and rr.soa then
      return math.min(rr.ttl,rr.soa.minimum)
    end
  end
  return 0
end

-- Only answers whose owners participate in the verified CNAME chain count.
-- A referral or unrelated additional record is never an answer.

local function extract(entry,message,max_cnames)
  if message.rcode==3 then return nil,'nxdomain',negative_ttl(message) end
  if message.rcode~=0 then return nil,'dns rcode '..tostring(message.rcode),0 end
  local cursor=entry.name
  local seen=entry.seen
  local lifetime=entry.ttl
  for _=0,max_cnames do
    local records={}
    local cname
    for _,rr in ipairs(message.answers) do
      if rr.name==cursor and rr.class==Codec.CLASS_IN then
        if rr.type==entry.query._type and rr.address then
          records[#records+1]={address=rr.address,ttl=rr.ttl}
          lifetime=math.min(lifetime,rr.ttl)
        elseif rr.type==Codec.TYPE_CNAME and rr.target then
          if cname and cname~=rr.target then return nil,'conflicting CNAMEs',0 end
          cname=rr.target
          lifetime=math.min(lifetime,rr.ttl)
        end
      end
    end
    if #records>0 then
      if cname then return nil,'CNAME conflicts with address data',0 end
      local addresses={}
      for _,rr in ipairs(records) do addresses[#addresses+1]=rr.address end
      return {name=entry.query._name,canonical=cursor,type=Codec.type_name(entry.query._type),
        addresses=addresses,records=records,ttl=lifetime,rcode=0},nil,lifetime
    end
    if not cname then
      if cursor~=entry.name then
        -- The alias target was not present in this response: chase separately.
        return nil,nil,lifetime,cursor
      end
      return {name=entry.query._name,canonical=cursor,type=Codec.type_name(entry.query._type),
        addresses={},records={},ttl=negative_ttl(message),rcode=0},nil,negative_ttl(message)
    end
    if seen[cname] then return nil,'CNAME loop',0 end
    seen[cname]=true
    entry.cnames=entry.cnames+1
    if entry.cnames>max_cnames then return nil,'CNAME chain too long',0 end
    cursor=cname
  end
  return nil,'CNAME chain too long',0
end

-- Mechanical deadline index. Causal validity remains in each Query Cell.

local function heap_push(heap,entry,at)
  entry.generation=(entry.generation or 0)+1
  entry.deadline=at
  local item={entry=entry,at=at,generation=entry.generation}
  local i=#heap+1
  while i>1 do
    local parent=math.floor(i/2)
    if heap[parent].at<=at then break end
    heap[i]=heap[parent]
    i=parent
  end
  heap[i]=item
end

local function heap_pop(heap)
  local size=#heap
  if size==0 then return nil end
  local first=heap[1]
  local last=heap[size]
  heap[size]=nil
  if size==1 then return first end
  local count=size-1
  local at=1
  while at*2<=count do
    local child=at*2
    if child<count and heap[child+1].at<heap[child].at then child=child+1 end
    if heap[child].at>=last.at then break end
    heap[at]=heap[child]
    at=child
  end
  heap[at]=last
  return first
end

local function run_engine(res)
  local active,cache={},{}
  local queue,first,last={},1,0
  local inflight=0
  local max_inflight=res._options.maximum_inflight or 64
  assert(type(max_inflight)=='number' and max_inflight%1==0 and max_inflight>0 and
    max_inflight<=1024,'maximum_inflight must be an integer from 1 to 1024')
  local deadlines={}
  local stopped=false
  local pumping=false
  local pump
  local pulse_version=perform(res._pulse:version_op())
  local pending={}
  res._pending=pending
  local max_cnames=res._options.maximum_cnames or 8
  local cache_limit=res._options.maximum_cache_entries or 512
  local cache_count=0
  local ttl_limit=res._options.maximum_ttl or 86400

  local function remove(entry)
    if entry.id~=nil then active[entry.id]=nil
      entry.id=nil end
    if entry.tcp then
      local socket=entry.tcp.socket
      local ok,e=socket:close(res._scope)
      if not ok then error(e,0) end
      res._live_tcp[socket]=nil
      entry.tcp=nil
    end
    pending[entry.query]=nil
    if entry.started then
      inflight=inflight-1
      entry.started=false
    end
    if pump and not stopped then pump() end
  end

  local function finish(entry,value,err,ttl)
    remove(entry)
    if publish(entry.query,value,err) and ttl and ttl>0 and cache_limit>0 then
      local key=cache_key(entry.query._name,err=='nxdomain' and 'NX'
        or entry.query._type,entry.query._absolute)
      if not cache[key] then
        if cache_count>=cache_limit then
          local oldest,expires=nil,math.huge
          for name,item in pairs(cache) do
            if item.until_time<expires then oldest,expires=name,item.until_time end
          end
          if oldest then
            cache[oldest]=nil
            cache_count=cache_count-1
          end
        end
        cache_count=cache_count+1
      end
      cache[key]={result=value,error=err,until_time=res._host:now()+math.min(ttl,ttl_limit)}
    end
  end

  local function start_udp(entry)
    if entry.id~=nil then active[entry.id]=nil
      entry.id=nil end
    if perform(entry.query._state:read_op()).state~='pending' then remove(entry)
      return end
    local attempts=entry.query._options.attempts or res._config.attempts
    if entry.tries>=attempts*#res._config.nameservers then
      finish(entry,nil,'dns timeout',0)
      return
    end
    entry.tries=entry.tries+1
    local id,err=next_id(res,active)
    if not id then finish(entry,nil,err,0)
      return end
    local index=(entry.tries-1)%#res._config.nameservers+1
    local server=res._config.nameservers[index]
    local udp=res._udp[server.family]
    local opts=entry.query._options
    local wire=Codec.encode_query(id,entry.name,entry.query._type,{
      edns=opts.edns==nil and res._options.edns or opts.edns,
      udp_payload_size=opts.udp_payload_size or res._options.udp_payload_size})
    entry.id=id
    entry.server=server
    entry.wire=wire
    heap_push(deadlines,entry,res._host:now()+(opts.timeout or res._config.timeout)
      *math.min(8,2^math.floor((entry.tries-1)/#res._config.nameservers)))
    active[id]=entry
    local sent,e=udp:send_to(wire,server)
    if not sent or sent~=#wire then
      active[id]=nil
      entry.id=nil
      local attempts=entry.query._options.attempts or res._config.attempts
    if entry.tries>=attempts*#res._config.nameservers then finish(entry,nil,e or 'short DNS send',0)
      else start_udp(entry) end
    end
  end

  local function start_tcp(entry)
    local socket,connected=perform(Socket.start_connect_op(res._scope,entry.server))
    if not socket then
      heap_push(deadlines,entry,res._host:now())
      return
    end
    res._live_tcp[socket]=entry
    entry.tcp={socket=socket,phase=connected and 'write' or 'connect',
      data=Codec.frame_tcp(entry.wire),offset=1,buffer='',wanted=2}
    heap_push(deadlines,entry,res._host:now()+
      (entry.query._options.tcp_timeout or res._options.tcp_timeout or res._config.timeout))
  end

  pump=function()
    if pumping then return end
    pumping=true
    while inflight<max_inflight and first<=last do
      local entry=queue[first]
      queue[first]=nil
      first=first+1
      if first>last then first,last=1,0 end
      if pending[entry.query] then
        entry.started=true
        inflight=inflight+1
        start_udp(entry)
      end
    end
    pumping=false
  end

  local function earliest_deadline()
    while deadlines[1] do
      local item=deadlines[1]
      if pending[item.entry.query] and item.generation==item.entry.generation then
        return item.at
      end
      heap_pop(deadlines)
    end
  end

  local function accept_response(entry,message)
    local value,err,ttl,follow=extract(entry,message,
      entry.query._options.maximum_cnames or max_cnames)
    if follow then
      entry.ttl=ttl
      if entry.tcp then
        local closed,e=entry.tcp.socket:close(res._scope)
        if not closed then error(e,0) end
        res._live_tcp[entry.tcp.socket]=nil
        entry.tcp=nil
      end
      entry.name=follow
      entry.tries=0
      start_udp(entry)
    elseif err and err:match('^dns rcode') then
      if entry.tcp then
        local closed,e=entry.tcp.socket:close(res._scope)
        if not closed then error(e,0) end
        res._live_tcp[entry.tcp.socket]=nil
        entry.tcp=nil
      end
      start_udp(entry)
    else
      local empty=value and #value.addresses==0
      if (empty or err=='nxdomain') and entry.candidate_index<#entry.names then
        if empty then entry.last_empty=value end
        entry.candidate_index=entry.candidate_index+1
        entry.name=entry.names[entry.candidate_index]
        entry.cnames=0
        entry.seen={[entry.name]=true}
        entry.ttl=math.huge
        entry.tries=0
        start_udp(entry)
      else
        if err=='nxdomain' and entry.last_empty then
          finish(entry,entry.last_empty,nil,ttl)
        else finish(entry,value,err,ttl) end
      end
    end
  end

  local function checked_message(entry,data,peer)
    if not data or not Address.equal(peer,entry.server) then return nil end
    local message=Codec.decode_message(data,{max_message_size=res._options.maximum_message_size or 65535})
    if not message or not message.qr or message.opcode~=0 or #message.questions~=1 then return nil end
    local q=message.questions[1]
    if q.class~=Codec.CLASS_IN or q.name~=entry.name or q.type~=entry.query._type then return nil end
    if message.id~=entry.id or message.trailing_bytes~=0 then return nil end
    return message
  end

  local function on_tcp(entry,data,err)
    local tcp=entry.tcp
    if not tcp then return end
    if tcp.phase=='connect' then
      if not data then heap_push(deadlines,entry,res._host:now())
        return end
      tcp.phase='write'
    elseif tcp.phase=='write' then
      if not data or data==0 then heap_push(deadlines,entry,res._host:now())
        return end
      tcp.offset=tcp.offset+data
      if tcp.offset>#tcp.data then tcp.phase='prefix'
        tcp.buffer=''
        tcp.wanted=2 end
    else
      if not data or data=='' then heap_push(deadlines,entry,res._host:now())
        return end
      tcp.buffer=tcp.buffer..data
      if #tcp.buffer>=tcp.wanted then
        if tcp.phase=='prefix' then
          local wanted=Codec.read_u16(tcp.buffer)
          if not wanted or wanted<12 or wanted>(res._options.maximum_tcp_message_size or 65535) then
            heap_push(deadlines,entry,res._host:now())
        return
          end
          tcp.phase='body'
          tcp.wanted=wanted
          tcp.buffer=''
        else
          local message=checked_message(entry,tcp.buffer,entry.server)
          if message then accept_response(entry,message)
          else heap_push(deadlines,entry,res._host:now()) end
        end
      end
    end
  end

  while true do
    local ops={
      res._stop:wait_until_op(function(v) return v end):map(function() return {kind='stop'} end),
      res._inbox:get_op():map(function(q) return {kind='new',query=q} end),
      res._pulse:changed_op(pulse_version):map(function(v) return {kind='wake',version=v} end),
    }
    for family,udp in pairs(res._udp) do
      local selected_family=family
      ops[#ops+1]=udp:receive_from_op(65535):wrap(function(data,peer)
        return {kind='udp',data=data,peer=peer,family=selected_family}
      end)
    end
    local earliest=earliest_deadline()
    for socket,entry in pairs(res._live_tcp) do
      if pending[entry.query] and entry.tcp then
        local selected_entry=entry
        local tcp=entry.tcp
        local op
        if tcp.phase=='connect' then op=socket:connected_op()
        elseif tcp.phase=='write' then op=socket:write_op(tcp.data:sub(tcp.offset))
        else op=socket:read_op(tcp.wanted-#tcp.buffer) end
        ops[#ops+1]=op:wrap(function(data,err)
          return {kind='tcp',entry=selected_entry,data=data,error=err}
        end)
      end
    end
    if earliest then
      ops[#ops+1]=Timer.at_op(earliest):map(function() return {kind='deadline'} end)
    end
    local event=perform(Op.choice(ops))
    if event.kind=='stop' then
      stopped=true
      for _,entry in pairs(pending) do finish(entry,nil,'resolver closed',0) end
      while true do
        local q=perform(res._inbox:get_op():or_else(Op.always(nil)))
        if not q then break end
        publish(q,nil,'resolver closed')
      end
      break
    elseif event.kind=='new' then
      local q=event.query
      if perform(q._state:read_op()).state=='pending' then
        local key=cache_key(q._name,q._type,q._absolute)
        local hosts=res._config.hosts
        local hosted
        for _,candidate in ipairs(candidate_names(q._name,q._absolute,res._config)) do
          local row=hosts[candidate]
          local answers=row and row[Codec.type_name(q._type)]
          if answers and #answers>0 then
            hosted={name=q._name,canonical=candidate,type=Codec.type_name(q._type),
              addresses=answers,records={},ttl=math.huge,rcode=0}
            break
          end
        end
        if hosted then
          publish(q,hosted)
        else
        local cached=cache[key]
        if not cached or cached.until_time<=res._host:now() then
          cached=cache[cache_key(q._name,'NX',q._absolute)]
        end
        if cached and cached.until_time>res._host:now() then
          publish(q,cached.result,cached.error)
        else
          local names=candidate_names(q._name,q._absolute,res._config)
          local entry={query=q,name=names[1],names=names,candidate_index=1,tries=0,
            cnames=0,ttl=math.huge,seen={[names[1]]=true}}
          pending[q]=entry
          last=last+1
          queue[last]=entry
          pump()
        end
        end
      end
    elseif event.kind=='wake' then
      pulse_version=event.version
      for _,entry in pairs(pending) do
        if perform(entry.query._state:read_op()).state~='pending' then remove(entry) end
      end
    elseif event.kind=='udp' then
      if event.data then
        local id=Codec.read_u16(event.data)
        local entry=id and active[id]
        if entry and not entry.tcp and entry.server.family==event.family then
          local message=checked_message(entry,event.data,event.peer)
          if message then
            if message.truncated then start_tcp(entry)
            else accept_response(entry,message) end
          end
        end
      end
    elseif event.kind=='tcp' then
      if pending[event.entry.query] then on_tcp(event.entry,event.data,event.error) end
    elseif event.kind=='deadline' then
      local now=res._host:now()
      while true do
        local earliest=earliest_deadline()
        if not earliest or earliest>now then break end
        local item=heap_pop(deadlines)
        local entry=item.entry
        if pending[entry.query] and item.generation==entry.generation then
          if entry.tcp then
            local socket=entry.tcp.socket
            local closed,e=socket:close(res._scope)
            if not closed then error(e,0) end
            res._live_tcp[socket]=nil
            entry.tcp=nil
          end
          start_udp(entry)
        end
      end
    end
  end
  return true
end

local function run_protected(res)
  local ok,err=pcall(run_engine,res)
  if not ok then
    perform(res._stop:write_op(true))
    for q in pairs(res._pending or {}) do publish(q,nil,'resolver engine failed: '..tostring(err)) end
    while true do
      local q=perform(res._inbox:get_op():or_else(Op.always(nil)))
      if not q then break end
      publish(q,nil,'resolver engine failed: '..tostring(err))
    end
    error(err,0)
  end
  return true
end

function M.open_op(scope,options)
  options=options or {}
  assert(type(options)=='table','DNS Resolver options must be a table')
  local allowed={nameservers=true,port=true,timeout=true,attempts=true,search=true,ndots=true,
    resolv_conf=true,resolv_conf_path=true,hosts_file=true,hosts_path=true,read_hosts=true,
    maximum_inflight=true,maximum_cache_entries=true,maximum_ttl=true,
    maximum_cnames=true,maximum_message_size=true,maximum_tcp_message_size=true,
    tcp_timeout=true,edns=true,udp_payload_size=true,random_u16=true}
  for key in pairs(options) do
    assert(allowed[key],'unsupported DNS Resolver option '..tostring(key))
  end
  if options.maximum_inflight~=nil then
    assert(type(options.maximum_inflight)=='number' and
      options.maximum_inflight%1==0 and options.maximum_inflight>=1 and
      options.maximum_inflight<=1024,'maximum_inflight must be 1..1024')
  end
  if options.maximum_cache_entries~=nil then
    assert(type(options.maximum_cache_entries)=='number' and
      options.maximum_cache_entries%1==0 and options.maximum_cache_entries>=0 and
      options.maximum_cache_entries<=4096,'maximum_cache_entries must be 0..4096')
  end
  local runtime=Runtime.current()
  local h=runtime and runtime.opts and runtime.opts.host
  assert(h and h.udp_open and h.random_u16,'Resolver requires a datagram-capable host with secure randomness')
  local res=setmetatable({_scope=scope,_host=h,_options=options,_udp={},_stop=Cell.new(false),
    _inbox=Channel.new(math.huge),_pulse=Pulse.new(),_random=options.random_u16,
    _live_tcp={}},Resolver)
  return scope:admit_op(res,cleanup):wrap(function()
    local config,err=Config.load(scope,options)
    if not config then
      assert(scope:retire(res,'DNS configuration failure'))
      return nil,err
    end
    res._config=config
    local families={}
    for _,server in ipairs(config.nameservers) do families[server.family]=true end
    for family in pairs(families) do
      local address=family=='inet4' and '0.0.0.0' or '::'
      local udp,e=Datagram.open(scope,{family=family,address=address,port=0})
      if not udp then
        assert(scope:retire(res,'DNS UDP opening failure'))
        return nil,e
      end
      res._udp[family]=udp
    end
    res._task=perform(scope:spawn_op(function() return run_protected(res) end,{label='dns.resolver'}))
    return res
  end)
end

function M.open(scope,options) return perform(M.open_op(scope,options)) end
M.Query=Query
M.Resolver=Resolver
return M
