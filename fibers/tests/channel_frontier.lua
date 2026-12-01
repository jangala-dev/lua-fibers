local W=require('worlds')
local Universe=require('fibers.universe')
local Action=require('fibers.action')
local Op=require('fibers.op')
local Channel=require('fibers.channel')

local assertions=0
local function ok(x,msg) assertions=assertions+1; assert(x,msg) end
local function eq(a,b,msg) assertions=assertions+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function empty_world(label)
  local b=W.builder(); b:membrane(nil,label); return W.boundary(b:finish())
end

-- Unordered puts are retained as one causal frontier. The representation grows
-- linearly with the section; it does not enumerate FIFO linear extensions.
for _,n in ipairs{4,8,16,32} do
  local x={world=empty_world('channel.frontier.'..n),u=Universe.new()}
  local c=Channel.new(n)
  local puts={}
  for i=1,n do puts[i]=c:put_op(i) end
  local hs=Action.outcomes(x,Op.each(puts))
  eq(#hs,1,'unordered puts enumerated linear extensions at width '..n)
  local protocol=Action.compile(c:put_op(0)).root.action.protocol
  local state=assert(hs[1].states[protocol][c])
  eq(#state.frontiers,1,'unordered section created multiple causal frontiers')
  eq(#state.frontiers[1],n,'frontier width changed')

  local r=Action.materialise(x,hs[1]); local k=Action.commit(x,r); x.world=k.world
  local gets=Action.outcomes(x,c:get_op())
  eq(#gets,n,'oldest frontier should expose one observable choice per message')
  local seen={}
  for _,h in ipairs(gets) do seen[h.values[1]]=true end
  for i=1,n do ok(seen[i],'frontier lost message '..i) end
end

print('PASS channel frontier',assertions,'assertions')
