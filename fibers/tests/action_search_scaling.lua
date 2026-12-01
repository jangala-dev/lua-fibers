-- Independent waiters must not cause combinatorial false-positive recruitment.
package.path='./src/?.lua;./src/?/init.lua;'..package.path
local fibers=require('fibers')
local Stream=require('fibers.stream')
local Action=require('fibers.action')
local Op=require('fibers.op')
local perform=fibers.perform
local assertions=0
local function check(x,msg) assertions=assertions+1;assert(x,msg) end

fibers.run(function(scope)
  local jobs={}
  for i=1,6 do
    local consumer,producer=Stream.memory_pair(scope,{capacity=32,max_capacity=32})
    local job={consumer=consumer,producer=producer}
    job.task=perform(scope:spawn_op(function(_,task)
      job.result=perform(task:cancel_requested_op():wrap(function() return 'cancel' end)
        :or_else(consumer:read_op(1)))
    end))
    jobs[i]=job
  end
  for i,job in ipairs(jobs) do
    if i%2==1 then
      local row=perform(Op.together({job.task:request_cancel_op('test'),job.producer:write_op('x')}))
      check(row[1][1] and row[2][1]==1,'joint cancellation and write')
    else
      check(perform(job.producer:write_op('d'))==1,'independent write')
    end
  end
  for i,job in ipairs(jobs) do
    check(perform(job.task:outcome_op()),'task outcome')
    check(job.result==(i%2==1 and 'cancel' or 'd'),'strong cancellation priority')
    check(job.consumer:close(scope),'consumer cleanup')
    check(job.producer:close(scope),'producer cleanup')
  end
end)

local recruitments=0
local original=Action.waiting_question
Action.waiting_question=function(ctx,participants)
  local previous=ctx.note_work
  ctx.note_work=function(kind,n)
    if kind=='recruitments' then recruitments=recruitments+(n or 1) end
    if previous then previous(kind,n) end
  end
  return original(ctx,participants)
end
local success,reason=pcall(function()
  fibers.run(function(scope)
    local wrappers={}
    for i=1,4 do
      local raw,peer=Stream.memory_pair(scope,{capacity=128,max_capacity=128})
      wrappers[i]={wrapped=Stream.buffered(scope,raw,{chunk=128,capacity=128,
        max_capacity=512,end_write='none'}),peer=peer}
    end
    for _,v in ipairs(wrappers) do check(v.wrapped:close(scope),'buffered close') end
    for _,v in ipairs(wrappers) do check(v.peer:close(scope),'peer close') end
  end)
end)
Action.waiting_question=original
check(success,reason)
check(recruitments<500,'independent pending pumps recruited too many coalitions: '..recruitments)
print('PASS independent cancellation/search',assertions,'assertions, recruitments',recruitments)
