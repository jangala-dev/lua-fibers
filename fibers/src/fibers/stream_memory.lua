-- Accountable full-duplex memory Stream, composed from two transactional ByteFlows.
-- Each endpoint owns its ability to close its incoming and outgoing half.
local Stream=require('fibers.stream')
local ByteFlow=require('fibers.byteflow')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')
local perform=require('fibers.perform')
local Memory={}
Memory.__index=Memory
setmetatable(Memory,{__index=Stream})

local function raw_read(self,n)
  return self._incoming:read_some_op(n):map(function(bytes,err)
    if err=='eof' then return '' end
    return bytes,err
  end)
end

function Memory:read_op(n)
  n=n or 65536
  assert(type(n)=='number' and n%1==0 and n>0,'read_op expects a positive byte count')
  return raw_read(self,n)
end

function Memory:write_op(bytes)
  assert(type(bytes)=='string','write_op expects bytes')
  return self._outgoing:write_op(bytes)
end

function Memory:read_exactly_op(n) return self._incoming:read_exactly_op(n) end

function Memory:read_until_op(sep,opts) return self._incoming:read_until_op(sep,opts) end

function Memory:read_line_op(opts) return self._incoming:read_line_op(opts) end

function Memory:read_all_op(opts) return self._incoming:read_all_op(opts) end

function Memory:peek_exactly_op(n) return self._incoming:peek_exactly_op(n) end

function Memory:shutdown_op(how)
  assert(how=='read' or how=='write' or how=='both','invalid shutdown direction')
  if how=='read' then return self._incoming:shutdown_read_op() end
  if how=='write' then return self._outgoing:shutdown_write_op() end
  return self._incoming:shutdown_read_op():and_then(self._outgoing:shutdown_write_op())
end

function Memory:shutdown_read_op() return self._incoming:shutdown_read_op() end

function Memory:shutdown_write_op() return self._outgoing:shutdown_write_op() end

function Memory:reader() return self end

function Memory:writer() return self end

function Memory:label(s) self.name=s
  return self end

local function cleanup(self)
  perform(self:shutdown_op('both'))
  return true
end
Direct.install(Memory,{'read_line','read_until','read_all','peek_exactly',
  'shutdown_read','shutdown_write'})

local M={Memory=Memory}

function M.pair_op(scope,opts)
  assert(type(scope)=='table' and type(scope.admit_op)=='function','memory_pair_op requires a Scope')
  opts=opts or {}
  assert(type(opts)=='table','memory pair options must be a table')
  for key in pairs(opts) do
    assert(key=='capacity' or key=='max_capacity' or key=='label',
      'unknown memory pair option '..tostring(key))
  end
  local spec={capacity=opts.capacity,max_capacity=opts.max_capacity}
  local ab,ba=ByteFlow.new(spec),ByteFlow.new(spec)
  if opts.label then
    assert(type(opts.label)=='string' and opts.label~='',
      'memory stream label must be non-empty')
    ab:label(opts.label..':a-to-b')
    ba:label(opts.label..':b-to-a')
  end
  local a=setmetatable({_incoming=ba,_outgoing=ab,
    _max_write=math.min(ab._maximum,65536)},Memory)
  local b=setmetatable({_incoming=ab,_outgoing=ba,
    _max_write=math.min(ba._maximum,65536)},Memory)
  return scope:admit_op(a,cleanup):and_then(scope:admit_op(b,cleanup)):map(function()
    return a,b
  end)
end
return M
