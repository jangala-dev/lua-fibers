-- A losing spawn does not start a coroutine or create custody.
local run = require('examples.support.run')
local fibers = require('fibers')
local Op = require('fibers.op')
local starts=0
run(function(scope)
  local winner=scope:spawn_op(function()
    starts=starts+1
    return 'workspace index ready'
  end)
  local task=fibers.perform(winner)
  assert(task:await()=='workspace index ready')
  local abandoned=scope:spawn_op(function() starts=starts+1 end)
    :and_then(Op.never())
    :or_else(Op.always('keep cache'))
  assert(fibers.perform(abandoned)=='keep cache')
end)
assert(starts==1)
print('05 transactional spawn: ok')
