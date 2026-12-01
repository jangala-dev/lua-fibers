-- Reformulated: structured Scopes report unhandled Task failures at exit.
-- There is no implicit fail-fast nursery or pre-emptive sibling cancellation.
local run=require('examples.support.run')
local fibers=require('fibers')
local ok,err=pcall(function()
  run(function()
    fibers.spawn(function() error('flood controller failed') end,{label='flood-controller'})
  end)
end)
assert(not ok and tostring(err):find('flood controller failed',1,true))
print('16 structured child failure: reported')
