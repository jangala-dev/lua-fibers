-- Buffered Stream: transactional byte queues, multiplexed by one pump Task per
-- active runtime group. There is no Task per Stream or per pending I/O operation.
-- The pump is a mechanical participant: all eligibility is expressed as Ops.
local Scope=require('fibers.scope')
local Stream=require('fibers.stream')
local Flow=require('fibers.byteflow')
local Counter=require('fibers.counter')
local Cell=require('fibers.cell')
local Direct=require('fibers.internal.direct')
local Op=require('fibers.op')
local perform=require('fibers.perform')

local Pump=require('fibers.stream_pump')

local Buffered={}
Buffered.__index=Buffered
setmetatable(Buffered,{__index=Stream})
local M={Buffered=Buffered}

function Buffered:read_op(n)
  if not self._read_enabled then return Op.always(nil,'read side unavailable') end
  n=n or 65536
  assert(type(n)=='number' and n%1==0 and n>0,'read_op requires a positive integer')
  return self._rx:read_some_op(n):map(function(data,err)
    if err=='eof' then return '' end
    return data,err
  end)
end

function Buffered:write_op(bytes)
  if not self._write_enabled then return Op.always(nil,'write side unavailable') end
  return self._tx:write_op(bytes)
end

function Buffered:read_exactly_op(n)
  if not self._read_enabled then return Op.always(nil,'read side unavailable') end
  return self._rx:read_exactly_op(n)
end

function Buffered:peek_exactly_op(n)
  if not self._read_enabled then return Op.always(nil,'read side unavailable') end
  return self._rx:peek_exactly_op(n)
end

function Buffered:read_line_op(opts)
  if not self._read_enabled then return Op.always(nil,'read side unavailable') end
  return self._rx:read_line_op(opts)
end

function Buffered:read_until_op(sep,opts)
  if not self._read_enabled then return Op.always(nil,'read side unavailable') end
  return self._rx:read_until_op(sep,opts)
end

function Buffered:read_all_op(opts)
  if not self._read_enabled then return Op.always(nil,'read side unavailable') end
  return self._rx:read_all_op(opts)
end

function Buffered:flush_op()
  if not self._write_enabled then return Op.always(true) end
  local fail=self._status:match_op(function(err)
    if err then return true,nil,err end
    return false
  end)
  local empty=Op.each({self._tx:empty_op(),self._pending:zero_op()}):map(function()
    return true
  end)
  return fail:or_else(empty)
end

function Buffered:flush() return perform(self:flush_op()) end

function Buffered:shutdown_op(how)
  assert(how=='read' or how=='write' or how=='both','invalid shutdown direction')
  if how=='read' then return self:shutdown_read_op() end
  if how=='write' then return self:shutdown_write_op() end
  return self:shutdown_read_op():and_then(self:shutdown_write_op())
end

function Buffered:shutdown_read_op()
  if not self._read_enabled then return Op.always(true) end
  return self._rx:shutdown_read_op()
end

function Buffered:shutdown_write_op()
  if not self._write_enabled then return Op.always(true) end
  return self._tx:shutdown_write_op()
end

function Buffered:label(name) self.name=name return self end

local function cleanup(self,reason)
  local abort=reason=='buffered abort'
  if abort then
    self._aborting=true
    perform(self._tx:shutdown_read_op('aborted'):or_else(Op.always(true)))
    local ok,err=Pump.unregister(self,'abort')
    if not ok then return nil,err end
  elseif not self._unregistered then
    -- The shared pump keeps progressing other Streams while this participant
    -- waits for its own output to drain and its read side to stop.
    Pump.stop_read(self)
    if self._write_enabled then
      perform(self._tx:shutdown_write_op():or_else(Op.always(true)))
      local ok,err=self:flush()
      if not ok then return nil,err end
    end
    perform(self._tx_done:wait_until_op(function(done) return done end))
    perform(self._rx_done:wait_until_op(function(done) return done end))
    local ok,err=Pump.unregister(self,'remove')
    if not ok then return nil,err end
  end
  if not self._raw_closed then
    local closed,err=self._private:retire(self._raw,'buffered Stream close')
    if not closed then return nil,err end
    self._raw_closed=true
  end
  perform(self._private:seal_op())
  local errors=Scope._finish(self._private,false,nil,false)
  if #errors>0 and not self._aborting then return nil,table.concat(errors,'; ') end
  self._abort_errors=errors
  return true
end

function Buffered:abort(scope)
  local ok,err=scope:retire(self,'buffered abort')
  if not ok then return nil,err end
  return true,self._abort_errors or {}
end
Direct.install(Buffered,{'read_line','read_until','read_all','peek_exactly',
  'shutdown_read','shutdown_write'})

function M.wrap_op(owner,raw,opts)
  assert(Scope.is(owner),'buffered wrap needs an owning Scope')
  assert(type(raw)=='table' and type(raw.read_op)=='function' and
    type(raw.write_op)=='function','buffered wrap needs a Stream')
  opts=opts or {}
  assert(type(opts)=='table','buffered Stream options must be a table')
  for key in pairs(opts) do
    assert(key=='chunk' or key=='capacity' or key=='max_capacity' or
      key=='read' or key=='write' or key=='end_write',
      'unknown buffered stream option '..tostring(key))
  end
  assert(opts.read==nil or type(opts.read)=='boolean','read option must be boolean')
  assert(opts.write==nil or type(opts.write)=='boolean','write option must be boolean')
  local read_enabled=opts.read~=false
  local write_enabled=opts.write~=false
  assert(read_enabled or write_enabled,'buffer must have a read or write side')
  local is_file=getmetatable(raw)==require('fibers.file').File
  assert(not (is_file and read_enabled and write_enabled),
    'buffered duplex File requires shared cursor coordination; use a directional wrapper')
  local end_write=opts.end_write or (is_file and 'none' or 'shutdown')
  assert(end_write=='shutdown' or end_write=='close' or end_write=='none',
    'end_write must be shutdown, close or none')
  assert(not (is_file and write_enabled and end_write=='shutdown'),
    'File has no write-half shutdown; use end_write=none or close')
  assert(end_write~='close' or not read_enabled,
    'closing the raw stream at output EOF requires a write-only wrapper')
  local chunk=opts.chunk or 4096
  assert(type(chunk)=='number' and chunk%1==0 and chunk>0 and chunk<=65536,
    'buffer chunk must be an integer in 1..65536')
  local capacity=opts.capacity or math.max(chunk,4096)
  local max_capacity=opts.max_capacity or math.max(capacity,65536)
  assert(max_capacity>=chunk,'maximum capacity must accommodate a host read')
  local m=Pump.for_runtime()
  local spec={capacity=capacity,max_capacity=max_capacity}
  return Scope.new_op():and_then(Op.guard(function(private)
    local stream=setmetatable({_raw=raw,_private=private,_rx=Flow.new(spec),
      _tx=Flow.new(spec),_pending=Counter.new(),_status=Cell.new(nil),
      _rx_done=Cell.new(false),_tx_done=Cell.new(false),_gone=Cell.new(false),
      _chunk=chunk,_manager=m,_read_enabled=read_enabled,
      _write_enabled=write_enabled,_end_write=end_write},Buffered)
    local handover=Op.together({owner:offer_op(raw,private),
      private:accept_op(function(offer)
        return offer.item==raw and offer.from==owner
      end)})
    return handover:and_then(owner:admit_op(stream,cleanup))
      :and_then(Pump.register_op(m,stream))
  end))
end

function M.wrap(owner,raw,opts) return perform(M.wrap_op(owner,raw,opts)) end
return M
