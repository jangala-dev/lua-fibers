-- Numeric DNS configuration. Reads resolv.conf through the accountable File Stream.
local Address=require('fibers.net.address')
local File=require('fibers.file')
local M={}

local function numeric(value,port)
  local endpoint=Address.normalise(value,port)
  assert(endpoint.family=='inet4' or endpoint.family=='inet6','name server must be numeric')
  return endpoint
end

function M.parse_resolv_conf(text,default_port)
  local result={nameservers={},search={},timeout=1,attempts=2,ndots=1}
  for line in (text or ''):gmatch('[^\r\n]+') do
    line=line:gsub('[#;].*$','')
    local words={}
    for part in line:gmatch('%S+') do words[#words+1]=part end
    if words[1]=='nameserver' and words[2] and #result.nameservers<3 then
      local ok,server=pcall(numeric,words[2],default_port or 53)
      if ok then result.nameservers[#result.nameservers+1]=server end
    elseif words[1]=='search' then
      result.search={}
      for i=2,#words do result.search[#result.search+1]=words[i] end
    elseif words[1]=='domain' and #result.search==0 and words[2] then
      result.search={words[2]}
    elseif words[1]=='options' then
      for i=2,#words do
        local k,v=words[i]:match('^([^:]+):(.+)$')
        local n=tonumber(v)
        if n and k=='timeout' then result.timeout=math.max(.01,math.min(30,n))
        elseif n and k=='attempts' then result.attempts=math.max(1,math.min(16,math.floor(n)))
        elseif n and k=='ndots' then result.ndots=math.max(0,math.min(15,math.floor(n))) end
      end
    end
  end
  return result
end

function M.parse_hosts(text)
  local entries={}
  for line in (text or ''):gmatch('[^\r\n]+') do
    line=line:gsub('#.*$','')
    local words={}
    for word in line:gmatch('%S+') do words[#words+1]=word end
    if #words>1 then
      local ok,address=pcall(Address.normalise,words[1],0)
      if ok then
        local kind=address.family=='inet4' and 'A' or 'AAAA'
        for i=2,#words do
          local name=words[i]:lower():gsub('%.$','')
          if #name>0 then
            local row=entries[name] or {A={},AAAA={}}
            row[kind][#row[kind]+1]=address.address
            entries[name]=row
          end
        end
      end
    end
  end
  return entries
end

local function read_config(scope,path)
  local file,err=File.open(scope,path,'r')
  if not file then return nil,err end
  local out,size={},0
  while size<65536 do
    local part,e=file:read(math.min(8192,65536-size))
    if not part then file:close(scope)
      return nil,e end
    if #part==0 then break end
    size=size+#part
    out[#out+1]=part
  end
  if size==65536 then
    local extra=file:read(1)
    if extra and #extra>0 then
      assert(file:close(scope))
      return nil,'configuration file exceeds 65536 bytes'
    end
  end
  local success,close_error=file:close(scope)
  if not success then return nil,close_error end
  return table.concat(out)
end

function M.load(scope,options)
  options=options or {}
  local configured={nameservers={},search=options.search,timeout=1,attempts=2,ndots=1}
  if options.nameservers then
    for _,ns in ipairs(options.nameservers) do
      configured.nameservers[#configured.nameservers+1]=numeric(ns,options.port or 53)
    end
  else
    local contents=options.resolv_conf
    if contents==nil then contents=read_config(scope,options.resolv_conf_path or '/etc/resolv.conf') end
    if contents then configured=M.parse_resolv_conf(contents,options.port or 53) end
  end
  if #configured.nameservers==0 then return nil,'no DNS name servers configured' end
  configured.timeout=options.timeout or configured.timeout
  configured.attempts=options.attempts or configured.attempts
  configured.search=options.search or configured.search
  configured.ndots=options.ndots or configured.ndots
  local hosts_text=options.hosts_file
  if hosts_text==nil and options.read_hosts~=false then
    hosts_text=read_config(scope,options.hosts_path or '/etc/hosts')
  end
  configured.hosts=M.parse_hosts(hosts_text or '')
  assert(type(configured.timeout)=='number' and configured.timeout>0 and configured.timeout<=30,
    'DNS timeout out of range')
  assert(type(configured.attempts)=='number' and configured.attempts%1==0 and
    configured.attempts>=1 and configured.attempts<=16,'DNS attempts out of range')
  return configured
end
M.numeric_address=numeric
return M
