-- Host-neutral numeric endpoint descriptions; no name resolution or OS calls.
local M={}

local function port(value)
  assert(type(value)=='number' and value%1==0 and value>=0 and value<=65535,
    'endpoint port must be an integer from 0 to 65535')
  return value
end

local function ipv4(s)
  local a,b,c,d=s:match('^(%d+)%.(%d+)%.(%d+)%.(%d+)$')
  if not a then return nil end
  local result={}
  for i,item in ipairs({a,b,c,d}) do
    local n=tonumber(item)
    if n>255 or tostring(n)~=item then return nil end
    result[i]=n
  end
  return result
end

local function ipv6(s)
  s=s:lower()
  local address,tail=s:match('^(.-):(%d+%.%d+%.%d+%.%d+)$')
  if address then
    local octets=ipv4(tail)
    if not octets then return nil end
    s=address..string.format(':%x:%x',octets[1]*256+octets[2],octets[3]*256+octets[4])
  end
  if s:find('[^%x:]') then return nil end
  local first,last=s:find('::',1,true)
  if first and s:find('::',last+1,true) then return nil end
  local result={}

  local function append(part)
    if part=='' then return true end
    for field in part:gmatch('[^:]+') do
      if #field>4 or field=='' then return false end
      result[#result+1]=tonumber(field,16)
    end
    return true
  end
  if first then
    local left,right=s:sub(1,first-1),s:sub(last+1)
    if not append(left) then return nil end
    local left_count=#result
    local tail_groups={}
    if not append(right) then return nil end
    for i=left_count+1,#result do tail_groups[#tail_groups+1]=result[i]
      result[i]=nil end
    local total=left_count+#tail_groups
    if total>=8 then return nil end
    for _=1,8-total do result[#result+1]=0 end
    for _,n in ipairs(tail_groups) do result[#result+1]=n end
  else
    if s:sub(1,1)==':' or s:sub(-1)==':' or not append(s) then return nil end
  end
  if #result~=8 then return nil end
  return result
end

function M.normalise(value,default_port)
  if type(value)=='string' then
    local ip,p=value:match('^%[([^%]]+)%]:(%d+)$')
    if not ip then ip,p=value:match('^(%d+%.%d+%.%d+%.%d+):(%d+)$') end
    value={address=ip or value,port=tonumber(p) or default_port or 0}
  end
  assert(type(value)=='table','numeric endpoint must be a table or address string')
  local ip=value.address or value.host
  assert(type(ip)=='string' and #ip>0,'numeric endpoint requires an address')
  local family=value.family or value.kind or (ip:find(':',1,true) and 'inet6' or 'inet4')
  assert(family=='inet4' or family=='inet6','endpoint family must be inet4 or inet6')
  assert((family=='inet4' and ipv4(ip)) or (family=='inet6' and ipv6(ip)),
    'invalid numeric IP address')
  return {family=family,address=ip,port=port(value.port or default_port or 0)}
end

local function same_numbers(a,b)
  if not a or not b then return false end
  for i=1,#a do if a[i]~=b[i] then return false end end
  return true
end

function M.equal(a,b)
  return a.family==b.family and a.port==b.port and
    same_numbers(a.family=='inet4' and ipv4(a.address) or ipv6(a.address),
      b.family=='inet4' and ipv4(b.address) or ipv6(b.address))
end
return M
