-- Whole-frame parsing is one rollback-safe action over a memory Stream.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Stream=require('fibers.stream')
local Op=require('fibers.op')
local perform=fibers.perform
fibers.run(function(scope)
  local writer,reader=Stream.memory_pair(scope,{capacity=4,max_capacity=64})
  local frame=reader:read_exactly_op(1):and_then(Op.guard(function(n)
    return reader:read_exactly_op(n:byte())
  end))
  perform(writer:write_op(string.char(3)..'ab'))
  assert(perform(frame:or_else(Op.always('incomplete')))=='incomplete')
  perform(writer:write_op('c'))
  assert(perform(frame)=='abc')
end)
print('PASS transactional memory frame')
