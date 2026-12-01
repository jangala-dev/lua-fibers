-- Short, reproducible Task-churn and breadth benchmark. No wall-clock gate:
-- compare interpreter, workload, and host on identical machines.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local perform=fibers.perform
local n=tonumber(arg[1]) or 8
local kind=arg[2] or 'sequential'
assert(kind=='sequential' or kind=='burst')
collectgarbage('collect')
local before=collectgarbage('count')
local t=os.clock()
local result=fibers.run(function()
  if kind=='sequential' then
    for i=1,n do
      local child=fibers.spawn(function() return i end)
      local yes,value=perform(child:take_outcome_op())
      assert(yes and value==i)
    end
  else
    local children={}
    for i=1,n do children[i]=fibers.spawn(function() return i end) end
    for i=1,n do
      local yes,value=perform(children[i]:take_outcome_op())
      assert(yes and value==i)
    end
  end
  return 'complete'
end)
assert(result=='complete')
local elapsed=os.clock()-t
collectgarbage('collect')
print(string.format('task_churn %s %d CPU_seconds %.4f heap_delta_kb %.1f',
  kind,n,elapsed,collectgarbage('count')-before))
