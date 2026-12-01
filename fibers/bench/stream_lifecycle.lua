-- Diagnostic CPU/GC and Action-cost profile. Samples are not release thresholds.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Stream=require('fibers.stream')
local Action=require('fibers.action')
local Scope=require('fibers.scope')
local perform=fibers.perform
local wrappers=tonumber(arg[1]) or 4
assert(wrappers>0 and wrappers<=128 and wrappers%1==0)
local profile=arg[2]=='profile'
local mode=arg[3] or 'duplex'
assert(mode=='duplex' or mode=='read' or mode=='write')
local calls={}
local function pack(...) return {n=select('#',...),...} end
local function timed(tag,fn)
  return function(...)
    local t=os.clock()
    local res=pack(fn(...))
    local row=calls[tag] or {n=0,cpu=0}
    row.n=row.n+1
    row.cpu=row.cpu+(os.clock()-t)
    calls[tag]=row
    return (table.unpack or unpack)(res,1,res.n)
  end
end
if profile then
  local make=Action.waiting_question
  Action.waiting_question=function(...)
    local t=os.clock()
    local q=make(...)
    local row=calls.question or {n=0,cpu=0}
    row.n=row.n+1;row.cpu=row.cpu+os.clock()-t;calls.question=row
    q.step=timed('search_step',q.step)
    return q
  end
  Action.commit=timed('commit',Action.commit)
  Scope._finish=timed('finish_inclusive',Scope._finish)
end
collectgarbage('collect')
local memory_before=collectgarbage('count')
local start=os.clock()
local times={}
fibers.run(function(scope)
  local arr={}
  local t=os.clock()
  for i=1,wrappers do
    local raw,peer=Stream.memory_pair(scope,{capacity=128,max_capacity=128})
    arr[i]={buffered=Stream.buffered(scope,raw,{
      chunk=128,capacity=128,max_capacity=512,end_write='none',
      read=mode~='write',write=mode~='read',
    }),peer=peer}
  end
  times.construct=os.clock()-t
  t=os.clock()
  for i=1,wrappers do
    local first=os.clock()
    assert(arr[i].buffered:close(scope))
    times['close_'..i]=os.clock()-first
  end
  times.closes=os.clock()-t
  t=os.clock()
  for i=1,wrappers do assert(arr[i].peer:close(scope)) end
  times.peers=os.clock()-t
end)
times.total=os.clock()-start
collectgarbage('collect')
times.retained_kib=collectgarbage('count')-memory_before
io.write('wrappers=',wrappers,' mode=',mode,' profile=',tostring(profile))
for _,key in ipairs({'construct','closes','peers','total','retained_kib'}) do
  io.write(' ',key,'=',string.format('%.4f',times[key]))
end
io.write('\n')
if profile then
  for name,row in pairs(calls) do
    print(name,'calls='..row.n,'cpu='..string.format('%.4f',row.cpu))
  end
end
