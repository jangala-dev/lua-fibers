local Host=require('fibers.host')
local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local perform=require('fibers.perform')

local Stream={}
Stream.__index=Stream

function Stream._new(host,handle)
  assert(host==nil or type(host)=='table','Stream host must be a table or nil')
  return setmetatable({_host=host,_handle=handle},Stream)
end

function Stream._cleanup(self)
  local handle=self._handle
  if handle==nil then return true end
  local ok,err=self._host:close_fd(handle)
  if not ok then error(err,0) end
  self._handle=nil
  return true
end

function Stream.admit_op(scope,handle,host)
  host=host or (Runtime.current() and Runtime.current().opts.host)
  assert(host,'Stream.admit_op requires a running Fibers host or explicit host')
  local stream=Stream._new(host,handle)
  return scope:admit_op(stream,Stream._cleanup)
end

function Stream:_set_handle(handle) self._handle=handle
return self end

function Stream:handle() return self._handle end

local function handle(self)
  local x=self._handle
  if x==nil then return nil,'stream is not open' end
  return x
end

-- One readiness observation authorises one bounded host syscall attempt.  A
-- stale observation may therefore return "again"; direct helpers retry by
-- constructing a fresh Op, which keeps cancellation/timeout races explicit.

function Stream:read_op(n)
  n=n or 65536
  assert(type(n)=='number' and n>0,'read_op expects a positive byte count')
  local x,e=handle(self)
  if not x then return Op.always(nil,e) end
  return Host.readable_op(x):wrap(function() return self._host:read(x,n) end)
end

function Stream:write_op(data)
  assert(type(data)=='string','write_op expects a string')
  if #data==0 then return Op.always(0) end
  local x,e=handle(self)
  if not x then return Op.always(nil,e) end
  return Host.writable_op(x):wrap(function() return self._host:write(x,data) end)
end

function Stream:read(n)
  while true do
    local data,err=perform(self:read_op(n))
    if data~=nil or err~='again' then return data,err end
  end
end

function Stream:read_exactly(n)
  assert(type(n)=='number' and n%1==0 and n>=0,
    'read_exactly expects a non-negative integer')
  if self.read_exactly_op then return perform(self:read_exactly_op(n)) end
  local parts,left={},n
  while left>0 do
    local bytes,err=self:read(left)
    if not bytes then return nil,err end
    if bytes=='' then return nil,'eof' end
    parts[#parts+1]=bytes
    left=left-#bytes
  end
  return table.concat(parts)
end

function Stream:write_some(data)
  while true do
    local n,err=perform(self:write_op(data))
    if n~=nil or err~='again' then return n,err end
  end
end

function Stream:write_all(data)
  assert(type(data)=='string','write_all expects a string')
  local at=1
  local slice=self._max_write
  if slice and slice<1 then return nil,'too_large' end
  while at<=#data do
    local payload=slice and data:sub(at,at+slice-1) or data:sub(at)
    local n,err=self:write_some(payload)
    if not n then return nil,err end
    if n==0 then return nil,'write made no progress' end
    at=at+n
  end
  return true
end

-- Explicitly transactional only on streams backed by a managed byte queue.
-- Host-backed streams may offer these as multi-commit conveniences through
-- a buffered wrapper, never as an irreversible hidden read inside an Op.

function Stream.memory_pair_op(scope,options)
  return require('fibers.stream_memory').pair_op(scope,options)
end

function Stream.memory_pair(scope,options)
  if not scope or type(scope.admit_op)~='function' then
    options=scope
    scope=require('fibers').current_scope()
  end
  assert(scope,'memory_pair requires an active or explicit Scope')
  return perform(Stream.memory_pair_op(scope,options))
end

function Stream.buffered_op(scope,raw,options)
  return require('fibers.stream_buffered').wrap_op(scope,raw,options)
end

function Stream.buffered(scope,raw,options)
  return require('fibers.stream_buffered').wrap(scope,raw,options)
end

function Stream:shutdown_op(how)
  assert(how=='read' or how=='write' or how=='both','shutdown_op expects read, write, or both')
  local x,e=handle(self)
  if not x then return Op.always(nil,e) end
  return Op.always(true):wrap(function() return self._host:shutdown(x,how) end)
end

function Stream:shutdown(how) return perform(self:shutdown_op(how)) end

function Stream:close(scope,reason) return scope:retire(self,reason or 'stream close') end
return Stream
