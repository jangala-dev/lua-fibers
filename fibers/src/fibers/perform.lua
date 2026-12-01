local Op=require('fibers.op')
local Execution=require('fibers.execution')
local unpack=table.unpack or unpack

-- The single Fibers execution boundary.  Root and Task fibres use exactly the
-- same yield/resume protocol; Runtime only decides which complete action commits.
return function(op)
  local runtime=Execution.current()
  if not runtime then error('fibers.perform must be called from a running fiber',2) end
  if not Op.is_op(op) then error('fibers.perform expects an Op',2) end

  local packet=coroutine.yield(Execution.PERFORM,op)
  assert(packet and packet.tag=='commit','invalid scheduler resume')
  local values=packet.post and packet.post() or packet.values
  return unpack(values,1,values.n)
end
