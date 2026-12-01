-- Stackless, multi-commit sequencing over ordinary Ops. A Routine is neither
-- a scheduler participant nor a responsibility account. Only its driver runs.
local Op=require('fibers.op')
local perform=require('fibers.perform')
local unpack=table.unpack or unpack
local M={}
local Routine={}
Routine.__index=Routine

local function is(value) return getmetatable(value)==Routine end

function M.done(...)
  return setmetatable({kind='done',values={n=select('#',...),...}},Routine)
end

function M.await(op,continuation)
  assert(Op.is_op(op),'Routine.await expects an Op')
  assert(type(continuation)=='function','Routine.await expects a continuation')
  return setmetatable({kind='await',op=op,continuation=continuation},Routine)
end

function Routine:step_op()
  if self.kind=='done' then return Op.always(self) end
  return self.op:wrap(function(...)
    local next_routine=self.continuation(...)
    assert(is(next_routine),'Routine continuation must return a Routine')
    return next_routine
  end)
end

function M.run(routine)
  assert(is(routine),'Routine.run expects a Routine')
  while routine.kind~='done' do routine=perform(routine:step_op()) end
  return unpack(routine.values,1,routine.values.n)
end

function Routine:run() return M.run(self) end
M.is_routine=is
M.Routine=Routine
return M
