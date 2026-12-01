-- Live-task regression for strong cancellation preference among independent peers.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Stream=require('fibers.stream')
local Op=require('fibers.op')
local perform=fibers.perform
local n=tonumber(arg[1]) or 6
local start=os.clock()
fibers.run(function(scope)
  local jobs={}
  for i=1,n do
    local consumer,producer=Stream.memory_pair(scope,{capacity=32,max_capacity=32})
    local job={consumer=consumer,producer=producer}
    job.task=perform(scope:spawn_op(function(_,task)
      job.result=perform(task:cancel_requested_op():wrap(function() return 'cancel' end)
        :or_else(consumer:read_op(1)))
    end))
    jobs[i]=job
  end
  -- Both alternatives are admissible for odd tasks. Cancellation must win.
  -- Even tasks remain pending until their own, unrelated data is supplied.
  for i,job in ipairs(jobs) do
    if i%2==1 then
      local row=perform(Op.together({job.task:request_cancel_op('test'),job.producer:write_op('x')}))
      assert(row[1][1]==true and row[2][1]==1)
    else
      assert(perform(job.producer:write_op('d'))==1)
    end
  end
  for i,job in ipairs(jobs) do
    assert(perform(job.task:outcome_op()))
    assert(job.result==(i%2==1 and 'cancel' or 'd'),'cancellation preference changed at '..i..': '..tostring(job.result))
    assert(job.consumer:close(scope)); assert(job.producer:close(scope))
  end
end)
print(('independent cancellation n=%d CPU=%.5f passed'):format(n,os.clock()-start))
