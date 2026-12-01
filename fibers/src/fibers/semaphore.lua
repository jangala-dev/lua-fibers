local Counter=require('fibers.counter')
local Direct=require('fibers.internal.direct')

local Semaphore={}
Semaphore.__index=Semaphore

function Semaphore.new(permits)
  return setmetatable({_counter=Counter.bounded(permits)},Semaphore)
end

function Semaphore:acquire_op(amount)
  return self._counter:take_op(amount)
end

function Semaphore:release_op(amount)
  return self._counter:give_op(amount)
end

function Semaphore:available_op()
  return self._counter:read_op()
end

function Semaphore:label(s)
  self.name=s
  self._counter:label(s)
  return self
end

Direct.install(Semaphore,{'acquire','release','available'})
return Semaphore
