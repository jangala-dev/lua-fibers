local Op=require('fibers.op')

local M={}

local function weak_values() return setmetatable({}, {__mode='v'}) end
local owner_tokens=setmetatable({}, {__mode='k'})

local function token(owner,key,sub)
  local by=owner_tokens[owner]
  if not by then by=weak_values()
  owner_tokens[owner]=by end
  local slot=by[key]
  if not slot then slot=weak_values()
  by[key]=slot end
  sub=sub or false
  local x=slot[sub]
  if not x then x={slot}
  slot[sub]=x end
  return x
end

local function await_event(op,b,m,u,owner)
  local x={}
  for k,v in pairs(op.host_interest) do x[k]=v end
  x.token=x.token or token(owner,op.host_key,op.host_subkey)
  local observation=b:point(m,'host observation')
  local incoming=b:strand(m,{u:role('HOST_EVENT'),u:object(x.token,'fibers.host.token'),observation},'host event in')
  return {observation},nil,{incoming},nil,nil,nil,nil,x
end

function M.await_op(interest,key,subkey)
  assert(type(interest)=='table','host interest must be a table')
  return Op._protocol(await_event,{host_interest=interest,host_key=key or {},host_subkey=subkey})
end

function M.io_op(handle,readable,writable)
  assert(handle~=nil)
  readable,writable=not not readable,not not writable
  local mode=(readable and 'r' or '')..(writable and 'w' or '')
  return M.await_op({kind='io',handle=handle,read=readable,write=writable},handle,mode)
end

function M.readable_op(handle) return M.io_op(handle,true,false) end

function M.writable_op(handle) return M.io_op(handle,false,true) end
M.fd_op=M.io_op
return M
