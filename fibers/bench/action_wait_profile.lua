-- Investigative instrumentation for many waiting participants. No production source changes.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Stream=require('fibers.stream')
local Action=require('fibers.action')
local perform=fibers.perform
local n=assert(tonumber(arg[1] or '4'))
local mode=arg[2] or 'duplex'
assert(mode=='duplex' or mode=='read' or mode=='write')
local hist,counts={},{}
local total={question=0,step=0,cpu=0,max_participants=0}
local function inc(t,k,by) t[k]=(t[k] or 0)+(by or 1) end
local make=Action.waiting_question
Action.waiting_question=function(ctx,participants)
  local m=#participants
  total.question=total.question+1
  if m>total.max_participants then total.max_participants=m end
  local row=hist[m] or {n=0,steps=0,cpu=0,work={}}
  hist[m]=row;row.n=row.n+1
  local old=ctx.note_work
  ctx.note_work=function(kind,amount)
    inc(row.work,kind,amount)
    inc(counts,kind,amount)
    if old then old(kind,amount) end
  end
  local q=make(ctx,participants)
  local step=q.step
  q.step=function(self,...)
    local before=os.clock()
    local a,b,c=step(self,...)
    local cpu=os.clock()-before
    total.step=total.step+1;total.cpu=total.cpu+cpu
    row.steps=row.steps+1;row.cpu=row.cpu+cpu
    inc(row,a)
    return a,b,c
  end
  return q
end
local elapsed=os.clock()
fibers.run(function(scope)
  local arr={}
  for i=1,n do
    local raw,peer=Stream.memory_pair(scope,{capacity=128,max_capacity=128})
    arr[i]={buffered=Stream.buffered(scope,raw,{chunk=128,capacity=128,max_capacity=512,end_write='none',read=mode~='write',write=mode~='read'}),peer=peer}
  end
  for i=1,n do assert(arr[i].buffered:close(scope)) end
  for i=1,n do assert(arr[i].peer:close(scope)) end
end)
elapsed=os.clock()-elapsed
print(('n=%d mode=%s total=%.4f question=%d step=%d step_cpu=%.4f maxparticipants=%d'):format(n,mode,elapsed,total.question,total.step,total.cpu,total.max_participants))
for k,v in pairs(counts) do print('work',k,v) end
local keys={}
for k in pairs(hist) do keys[#keys+1]=k end
table.sort(keys)
for _,k in ipairs(keys) do local row=hist[k]
  print(('participants=%d questions=%d steps=%d CPU=%.4f Hits=%d Refuted=%d Unknown=%d coalition=%d recruitment=%d pref_rounds=%d'):format(k,row.n,row.steps,row.cpu,row.Hit or 0,row.Refuted or 0,row.Unknown or 0,row.work.coalitions or 0,row.work.recruitments or 0,row.work.preference_rounds or 0))
end
