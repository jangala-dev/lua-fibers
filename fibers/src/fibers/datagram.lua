-- A datagram has message boundaries and a peer: it is not a byte Stream.
-- Host readiness permits one bounded, post-commit send or receive attempt.
local Runtime=require('fibers.runtime')
local Host=require('fibers.host')
local Op=require('fibers.op')
local Address=require('fibers.net.address')
local Stream=require('fibers.stream')
local perform=require('fibers.perform')
local Direct=require('fibers.internal.direct')
local M={}
local Datagram={}
Datagram.__index=Datagram

local function host()
  local rt=Runtime.current()
  local h=rt and rt.opts and rt.opts.host
  assert(h,'Datagram operation requires a running Fibers host')
  return h
end

function M.open_op(scope,endpoint)
  local h=host()
  local local_endpoint=Address.normalise(endpoint or {address='0.0.0.0',port=0})
  local udp=setmetatable({_host=h,_handle=nil},Datagram)
  return scope:admit_op(udp,Stream._cleanup):wrap(function()
    local handle,peer=h:udp_open(local_endpoint)
    if not handle then
      local ok,e=scope:retire(udp,'datagram open failed')
      if not ok then error(e,0) end
      return nil,peer
    end
    udp._handle=handle
    udp.local_endpoint=peer
    return udp,peer
  end)
end

function Datagram:send_to_op(data,destination)
  assert(type(data)=='string' and #data<=65535,'datagram must be at most 65535 bytes')
  local endpoint=Address.normalise(destination)
  local handle=self._handle
  if not handle then return Op.always(nil,'datagram is not open') end
  return Host.writable_op(handle):wrap(function()
    return self._host:udp_send_to(handle,data,endpoint)
  end)
end

function Datagram:receive_from_op(max_bytes)
  max_bytes=max_bytes or 65535
  assert(type(max_bytes)=='number' and max_bytes%1==0 and max_bytes>0 and max_bytes<=65535,
    'datagram receive capacity must be an integer from 1 to 65535')
  local handle=self._handle
  if not handle then return Op.always(nil,'datagram is not open') end
  return Host.readable_op(handle):wrap(function()
    return self._host:udp_receive_from(handle,max_bytes)
  end)
end

function Datagram:send_to(data,destination)
  while true do
    local n,err=perform(self:send_to_op(data,destination))
    if n~=nil or err~='again' then return n,err end
  end
end

function Datagram:receive_from(max_bytes)
  while true do
    local data,peer=perform(self:receive_from_op(max_bytes))
    if data~=nil or peer~='again' then return data,peer end
  end
end

function Datagram:handle() return self._handle end

function Datagram:offer_op(owner,target,terms) return owner:offer_op(self,target,terms) end

function Datagram:close(scope,reason) return scope:retire(self,reason or 'datagram close') end

function Datagram:label(name) self.name=name
  return self end
Direct.install_static(M,{'open'})
M.Datagram=Datagram
return M
