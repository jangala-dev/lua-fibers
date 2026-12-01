-- Collect an expected worker failure explicitly; do not fail the Scope.
-- A supervisor class is not needed: Task outcomes are composable authority.
local run=require('examples.support.run')
local fibers=require('fibers')
run(function()
  local optional=fibers.spawn(function() error('preview rejected') end)
  local required=fibers.spawn(function() return 'search index healthy' end)
  assert(required:await()=='search index healthy')
  local success,err=fibers.perform(optional:take_outcome_op())
  assert(success==false and tostring(err):find('preview rejected',1,true))
end)
print('17 collecting expected worker failures: ok')
