local W=require('worlds')
local Op=require('fibers.op')
local Direct=require('fibers.internal.direct')

local Cell={}
Cell.__index=Cell
local Protocol={}

local function pack(...)
  return {n=select('#',...),...}
end

local function value_error(label,path,detail,level)
  error((label or 'Cell value')..' '..detail..' at '..path,level or 3)
end

local function capture_tree(value,label,path,seen,active,level)
  local kind=type(value)
  if kind=='nil' or kind=='boolean' or kind=='number' or kind=='string' then return value end
  if kind~='table' then value_error(label,path,'contains a '..kind,level) end
  if getmetatable(value)~=nil then value_error(label,path,'contains a table with a metatable',level) end
  if seen[value] then
    value_error(label,path,active[value] and 'contains a cycle' or 'contains a shared table reference',level)
  end
  seen[value],active[value]=true,true
  local out={}
  for key,item in pairs(value) do
    local key_kind=type(key)
    if key_kind~='string' and key_kind~='boolean' and key_kind~='number' then
      value_error(label,path,'contains a '..key_kind..' key',level)
    end
    if key_kind=='number' and key~=key then value_error(label,path,'contains a NaN key',level) end
    out[key]=capture_tree(item,label,path..'['..tostring(key)..']',seen,active,level)
  end
  active[value]=nil
  return out
end

local function capture(value,label,level)
  return capture_tree(value,label,'$',{},{},level)
end

local function expose(value)
  if type(value)~='table' then return value end
  local out={}
  for key,item in pairs(value) do out[key]=expose(item) end
  return out
end

local function equal(left,right)
  if left==right then return true end
  if type(left)=='number' and type(right)=='number' and left~=left and right~=right then return true end
  if type(left)~='table' or type(right)~='table' then return false end
  local left_count,right_count=0,0
  for key,value in pairs(left) do
    left_count=left_count+1
    local other=right[key]
    if other==nil or not equal(value,other) then return false end
  end
  for _ in pairs(right) do right_count=right_count+1 end
  return left_count==right_count
end

local function live_state(world,u,cell)
  local role,object=u:role('CELL_STATE'),u:object(cell,'fibers.cell')
  local found
  for _,strand in ipairs(world:egress()) do
    local ps=W.points(strand)
    if #ps==3 and ps[1]==role and ps[2]==object then
      assert(found==nil,'Cell has more than one live state')
      found=strand
    end
  end
  if not found then return {live=nil,value=cell._initial} end
  return {live=found,value=u:decode(W.points(found)[3])}
end

local function initial_state(ctx,cell)
  if ctx.state_index then
    local by=ctx.state_index[Protocol]
    local live=by and by[cell]
    if not live then return {live=nil,value=cell._initial} end
    return {live=live,value=ctx.u:decode(W.points(live)[3])}
  end
  return live_state(ctx.world,ctx.u,cell)
end

local function describe(op)
  return {protocol=Protocol,resource=op.cell,kind=op.cell_kind,value=op.value,
    predicate=op.predicate,matcher=op.matcher}
end

local function cell_op(cell,kind,t)
  t=t or {}
  t.cell=cell
  t.cell_kind=kind
  t.action=describe
  return Op._protocol(nil,t)
end

local function tail(values)
  local out={n=values.n-1}
  for i=2,values.n do out[i-1]=values[i] end
  return out
end

function Protocol.initial_state(ctx,cell)
  return initial_state(ctx,cell)
end

function Protocol.may_support()
  return false
end

function Protocol.state_source(state)
  return state.live
end

function Protocol.rebase_state(state,live)
  return {live=live,value=state.value}
end

function Protocol.state_points(u,cell,state,point_for)
  return {u:role('CELL_STATE'),u:object(cell,'fibers.cell'),point_for(state,state.value)}
end

function Protocol.complete_section(_,parent,actions,emit)
  local base=parent.value
  local next_value=base
  local has_write=false
  local results={}

  for _,a in ipairs(actions) do
    if a.kind=='write' then
      if has_write and not equal(next_value,a.value) then return end
      has_write=true
      next_value=a.value
    elseif a.kind=='read' then
      results[a]=pack(expose(base))
    elseif a.kind=='expect' then
      if not equal(base,a.value) then return end
      results[a]=pack(true)
    elseif a.kind=='wait' then
      if not a.predicate(expose(base)) then return end
      results[a]=pack(expose(base))
    elseif a.kind=='match' then
      local matched=pack(a.matcher(expose(base)))
      if not matched[1] then return end
      results[a]=tail(matched)
    else
      error('unknown Cell action '..tostring(a.kind),2)
    end
  end

  for _,a in ipairs(actions) do
    if a.kind=='write' then results[a]=pack(true) end
  end
  return emit({live=parent.live,value=next_value},results,{})
end

function Cell.new(value)
  return setmetatable({_initial=capture(value,'Cell.new() value',2)},Cell)
end

function Cell:read_op()
  if not self._read_op then self._read_op=cell_op(self,'read') end
  return self._read_op
end

function Cell:expect_op(value)
  return cell_op(self,'expect',{value=capture(value,'Cell:expect_op() value',2)})
end

function Cell:write_op(value)
  return cell_op(self,'write',{value=capture(value,'Cell:write_op() value',2)})
end

function Cell:wait_until_op(predicate)
  assert(type(predicate)=='function','Cell:wait_until_op() expects a function')
  return cell_op(self,'wait',{predicate=predicate})
end

function Cell:match_op(matcher)
  assert(type(matcher)=='function','Cell:match_op() expects a function')
  return cell_op(self,'match',{matcher=matcher})
end

function Cell:label(s)
  self.name=s
  return self
end

Direct.install(Cell,{'read','expect','write','wait_until','match'})
return Cell
