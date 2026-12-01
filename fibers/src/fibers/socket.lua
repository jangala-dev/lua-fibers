local Runtime=require('fibers.runtime')
local Op=require('fibers.op')
local Host=require('fibers.host')
local Stream=require('fibers.stream')
local perform=require('fibers.perform')
local Address=require('fibers.net.address')

local M={}
local Socket={}
local Listener={}
Socket.__index=Socket
Listener.__index=Listener
setmetatable(Socket,{__index=Stream})

local function host()
  local rt=Runtime.current()
  local h=rt and rt.opts and rt.opts.host
  assert(h,'socket operation requires a running Fibers host')
  return h
end

local function new(kind,h)
  return setmetatable({_host=h,_handle=nil},kind=='listener' and Listener or Socket)
end

local function abandon(scope,x,why)
  local ok,err=scope:retire(x,why)
  if not ok then error(err,0) end
end

function M.listen_op(scope,port,backlog)
  local h=host()
  if type(port)=='table' then port=Address.normalise(port) end
  local listener=new('listener',h)
  return scope:admit_op(listener,Stream._cleanup):wrap(function()
    local handle,actual=h:tcp_listen(port or 0,backlog or 16)
    if not handle then abandon(scope,listener,'listen failed')
    return nil,actual end
    listener._handle=handle
    listener.port=actual
    return listener,actual
  end)
end

-- Initiation is the accountable irreversible step.  Completion remains a
-- separate ordinary Op so callers may race it against timeout/cancellation.

function M.start_connect_op(scope,port)
  assert(type(port)=='number' or type(port)=='table','start_connect_op expects a numeric port or endpoint')
  if type(port)=='table' then port=Address.normalise(port) end
  local h=host()
  local socket=new('socket',h)
  return scope:admit_op(socket,Stream._cleanup):wrap(function()
    local handle,connected=h:tcp_connect(port)
    if not handle then abandon(scope,socket,'connect failed')
    return nil,connected end
    socket._handle=handle
    return socket,not not connected
  end)
end
M.connect_op=M.start_connect_op

function Socket:connected_op()
  local handle=self._handle
  if handle==nil then return Op.always(nil,'socket is not open') end
  return Host.writable_op(handle):wrap(function() return self._host:check_connect(handle) end)
end

function M.connect(scope,port)
  local socket,connected=perform(M.start_connect_op(scope,port))
  if not socket then return nil,connected end
  if connected then return socket end
  local ok,err=perform(socket:connected_op())
  if ok then return socket end
  abandon(scope,socket,'connect failed')
  return nil,err
end

function Listener:accept_op(scope)
  local handle=self._handle
  assert(handle~=nil,'listener is not open')
  local h=self._host
  local socket=new('socket',h)
  return Op.together({Host.readable_op(handle),scope:admit_op(socket,Stream._cleanup)}):wrap(function()
    local accepted,err=h:accept(handle)
    if accepted then socket._handle=accepted
    return socket end
    abandon(scope,socket,err=='again' and 'stale accept readiness' or 'accept failed')
    return nil,err
  end)
end

function Listener:accept(scope)
  while true do
    local socket,err=perform(self:accept_op(scope))
    if socket or err~='again' then return socket,err end
  end
end

function Listener:handle() return self._handle end

function Listener:close(scope,reason) return scope:retire(self,reason or 'listener close') end

function Socket:offer_op(owner,target,terms) return owner:offer_op(self,target,terms) end

Listener.offer_op=Socket.offer_op

function Socket:label(s) self.name=s
return self end

Listener.label=Socket.label


-- Named dialling is deliberately multi-commit: it is not a prepared _op.

function M.dial(scope,resolver,name,port,options)
  return require('fibers.socket.dial').dial(M,scope,resolver,name,port,options)
end

M.udp_open_op=require('fibers.datagram').open_op
M.Socket=Socket
M.Listener=Listener
return M
