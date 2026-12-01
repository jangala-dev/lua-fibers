-- Exact-Geometry leaves use Action, not a second evaluator or scheduler.
-- Peer-port connectivity is only a recruitment hint, never semantic authority.
local W=require('worlds')
local Q=require('worlds.query')
local C=require('worlds.construction')

local M={}
local RESOURCE={}
local Protocol={exact_barrier=true}

local function add(out,xs) for _,x in ipairs(xs or {}) do out[#out+1]=x end end

local function is_ingress(g,s) return g:owns_strand(s) and g:producer(s)==nil end

local function is_egress(g,s) return g:owns_strand(s) and g:consumer(s)==nil end

local function actor(ctx,a)
  if a.participant then
    return assert(ctx.participants and ctx.participants[a.participant],'missing Action participant context')
  end
  return ctx
end

local function owner_for(ctx,a)
  local owner=assert(actor(ctx,a).owner,'deferred Action requires an owner')
  local lanes={}
  local p=a.occurrence and a.occurrence.product_context
  while p do
    if p.frame.mode~='coalition' then table.insert(lanes,1,p.lane) end
    p=p.parent
  end
  for _,lane in ipairs(lanes) do owner=ctx.u:lane(owner,lane) end
  return owner
end

local function pkey(a) return a.participant or 0 end

local function solve_all(ctx,question,visit)
  local search=Q.solve(question)
  while true do
    if ctx.note_work then ctx.note_work('worlds_question_steps',1) end
    local tag,value=search:step(math.huge)
    if tag=='yes' then
      if visit(value)==false then return false end
    elseif tag=='done' or tag=='no' then
      return true
    elseif tag~='more' then
      error('unexpected Worlds Question outcome '..tostring(tag),2)
    end
  end
end

function Protocol.initial_state(ctx)
  local controls={}
  if ctx.participants then
    for i,p in ipairs(ctx.participants) do controls[i]=assert(p.control) end
    return {world=ctx.world,controls=controls,fiber_starts={}}
  end
  controls[0]=assert(ctx.control)
  return {world=ctx.world,control=ctx.control,controls=controls,fiber_starts={}}
end

local function build_group(ctx,actions,parent)
  if not parent or parent==false then return nil end
  local b=W.development_builder()
  local m=b:membrane(nil,'fibers.action.geometry')
  local lanes={}
  for _,a in ipairs(actions) do
    local k=pkey(a)
    local xs=lanes[k]
    if not xs then
      xs={}
      lanes[k]=xs
    end
    xs[#xs+1]=a
  end

  local items,control_in,control_out={},{},{}
  for k,xs in pairs(lanes) do
    local pc=ctx.participants and assert(parent.controls[k],'missing prospective participant control') or
      assert(parent.control,'missing prospective action control')
    local cin=b:strand(m,W.points(pc),'deferred control in')
    control_in[k]=cin

    if #xs==1 then
      local a=xs[1]
      local results,sources,targets,d,r,ps,pt,host,pending=a.request.build(
        a.request,b,m,ctx.u,owner_for(ctx,a),parent.world)
      if results==nil then return nil end
      assert(pending==nil,'deferred Geometry Action does not accept legacy completion descriptors')
      sources=sources or {}
      targets=targets or {}
      local cout=b:strand(m,W.points(pc),'deferred control out')
      control_out[k]=cout
      local ins={cin}
      add(ins,targets)
      local outs={cout}
      add(outs,sources)
      b:face(m,ins,outs,a.request.name or 'action deferred geometry')
      items[#items+1]={action=a,results=results,sources=sources,targets=targets,
        required_sources=d or {},required_targets=r or {},peer_sources=ps or {},peer_targets=pt or {},host=host}
      if host and ctx.note_interest then ctx.note_interest(host) end
    else
      local starts,ends={},{}
      local role=ctx.u:role('ACTION_GEOMETRY_CONTROL')
      for i=1,#xs do
        starts[i]=b:strand(m,{role},'deferred lane start')
        ends[i]=b:strand(m,{role},'deferred lane end')
      end
      b:face(m,{cin},starts,'deferred action fork')
      for i,a in ipairs(xs) do
        local results,sources,targets,d,r,ps,pt,host,pending=a.request.build(
          a.request,b,m,ctx.u,owner_for(ctx,a),parent.world)
        if results==nil then return nil end
        assert(pending==nil,'deferred Geometry Action does not accept legacy completion descriptors')
        sources=sources or {}
      targets=targets or {}
        local ins={starts[i]}
        add(ins,targets)
        local outs={ends[i]}
        add(outs,sources)
        b:face(m,ins,outs,a.request.name or 'action deferred geometry')
        items[#items+1]={action=a,results=results,sources=sources,targets=targets,
          required_sources=d or {},required_targets=r or {},peer_sources=ps or {},peer_targets=pt or {},host=host}
        if host and ctx.note_interest then ctx.note_interest(host) end
      end
      local cout=b:strand(m,W.points(pc),'deferred control out')
      control_out[k]=cout
      b:face(m,ends,{cout},'deferred action join')
    end
  end

  return {g=b:finish(),items=items,control_in=control_in,control_out=control_out}
end

local function close_inputs(ctx,built)
  local g,items=built.g,built.items
  local sources,targets,required_sources,required_targets,admissible={},{},{},{},{}
  for _,f in ipairs(items) do
    add(sources,f.sources)
    add(targets,f.targets)
    add(required_sources,f.required_sources)
    add(required_targets,f.required_targets)
  end
  for i,a in ipairs(items) do
    for j,b in ipairs(items) do
      if i~=j and ctx.can_support(a.action,b.action) then
        for _,s in ipairs(a.peer_sources) do
          for _,t in ipairs(b.peer_targets) do admissible[#admissible+1]={from=s,to=t} end
        end
      end
    end
  end
  return sources,targets,required_sources,required_targets,admissible
end

local function map_closed(built,es)
  local g,items=built.g,built.items
  local result,map
  if not es or #es==0 then
    result=g
    map=function(x) return x end
  else
    local c=C.join({g},es)
    result=c:result()
    map=function(x) return c:image(x) end
  end
  local mapped={}
  for i,f in ipairs(items) do
    local x={action=f.action,host=f.host,result_points={}}

    local function open_list(xs,open)
      local r={}
      for _,s in ipairs(xs) do
        local y=map(s)
        if y and open(result,y) then r[#r+1]=y end
      end
      return r
    end
    x.targets=open_list(f.targets,is_ingress)
    x.sources=open_list(f.sources,is_egress)
    for j,p in ipairs(f.results) do
      x.result_points[j]=g:owns_point(p) and assert(
        map(p),'deferred Geometry result Point disappeared during closure'
      ) or p
    end
    mapped[i]=x
  end
  local ci,co={},{}
  for k,s in pairs(built.control_in) do ci[k]=assert(map(s)) end
  for k,s in pairs(built.control_out) do co[k]=assert(map(s)) end
  return {g=result,items=mapped,control_in=ci,control_out=co}
end

local function match_question(parent,closed)
  local targets,seeds={},{ }
  for k,t in pairs(closed.control_in) do
    local from=parent.controls and assert(parent.controls[k]) or assert(parent.control)
    targets[#targets+1]=t
    seeds[#seeds+1]={from=from,to=t}
  end
  for _,f in ipairs(closed.items) do add(targets,f.targets) end
  return Q.match(parent.world,closed.g,{targets=targets,required_targets=targets,seeds=seeds})
end

local function matched_candidate(ctx,parent,closed,es)
  local world,image=W.advance(parent.world,closed.g,es)
  local controls={}
  if ctx.participants then
    for k,s in pairs(parent.controls or {}) do controls[k]=s end
  else
    controls[0]=assert(parent.control)
  end
  for k,s in pairs(closed.control_out) do controls[k]=assert(image[s],'deferred control output disappeared') end

  local starts={}
  for i,s in ipairs(parent.fiber_starts or {}) do starts[i]=s end
  local control_outputs={}
  for _,s in pairs(closed.control_out) do control_outputs[s]=true end
  local start_role=ctx.u:role('FIBER_START')
  for _,s in ipairs(closed.g:egress()) do
    if not control_outputs[s] then
      local ps=W.points(s)
      if ps[1]==start_role then starts[#starts+1]=assert(image[s],'new fibre start output disappeared') end
    end
  end

  local results={}
  for _,f in ipairs(closed.items) do
    local r={n=#f.result_points}
    for i,p in ipairs(f.result_points) do
      local q=closed.g:owns_point(p) and image[p] or p
      r[i]=ctx.u:decode(assert(q,'deferred Geometry result Point disappeared'))
    end
    results[f.action]=r
  end

  local state={world=world,controls=controls,fiber_starts=starts}
  if not ctx.participants then state.control=controls[0] end
  return {state=state,results=results,supports={}}
end

function Protocol.open_section(ctx,parent,actions)
  local built=build_group(ctx,actions,parent)
  if not built then return {step=function() return 'Exhausted' end} end
  local sources,targets,required_sources,required_targets,admissible=close_inputs(ctx,built)
  local direct=(#required_sources==0 and #required_targets==0 and #admissible==0)
  local impossible=(not direct and #admissible==0)
  local close_search
  if not direct and not impossible then
    close_search=Q.solve(Q.close({built.g},{sources=sources,targets=targets,required_sources=required_sources,
      required_targets=required_targets,admissible=admissible}))
  end
  local direct_used=false
  local closed=false
  local match_search=false

  local function step_question(search,fuel)
    if ctx.note_work then ctx.note_work('worlds_question_steps',1) end
    return search:step(fuel)
  end

  return {step=function(_,fuel)
    fuel=fuel==nil and 1000 or math.max(0,fuel)
    if fuel<=0 then return 'Pending' end
    local unlimited=fuel==math.huge
    while true do
      if match_search then
        local tag,value=step_question(match_search,fuel)
        if tag=='yes' then return 'Candidate',matched_candidate(ctx,parent,closed,value) end
        if tag=='more' then return 'Pending' end
        if tag=='no' or tag=='done' then
          match_search=false
          closed=false
          if not unlimited then return 'Pending' end
        else
          error('unexpected Worlds match outcome '..tostring(tag),2)
        end
      else
        local spent_query=false
        if direct and not direct_used then
          direct_used=true
          closed=map_closed(built,nil)
        elseif impossible then
          return 'Exhausted'
        elseif close_search then
          local tag,value=step_question(close_search,fuel)
          spent_query=true
          if tag=='yes' then
            closed=map_closed(built,value)
          elseif tag=='more' then
            return 'Pending'
          elseif tag=='no' or tag=='done' then
            return 'Exhausted'
          else
            error('unexpected Worlds close outcome '..tostring(tag),2)
          end
        else
          return 'Exhausted'
        end
        match_search=Q.solve(match_question(parent,closed))
        if not unlimited and spent_query then return 'Pending' end
      end
    end
  end}
end

function Protocol.complete_section(ctx,parent,actions,visit)
  local cursor=Protocol.open_section(ctx,parent,actions)
  while true do
    local kind,x=cursor:step(math.huge)
    if kind=='Candidate' then
      if visit(x.state,x.results,x.supports)==false then return false end
    elseif kind=='Exhausted' then
      return true
    else
      assert(kind~='Pending','unbounded exact section unexpectedly suspended')
    end
  end
end


function M.may_connect(ctx,a,b)
  -- A certified peerless action cannot establish inter-participant matching.
  if a.request.no_peers or b.request.no_peers then return false end

  local function peers(x)
    local build=x.request.build
    local bb=W.development_builder()
    local mm=bb:membrane(nil,'fibers.action.connectivity')
    local results,_,_,_,_,ps,pt=build(x.request,bb,mm,ctx.u,owner_for(ctx,x),ctx.world)
    if results==nil then return nil end
    return #(ps or {}),#(pt or {})
  end

  local aps,apt=peers(a)
  if aps==nil then return true end
  local bps,bpt=peers(b)
  if bps==nil then return true end
  return (aps>0 and bpt>0) or (bps>0 and apt>0)
end

function M.describe(op)
  assert(type(op)=='table' and type(op.build)=='function','deferred Geometry descriptor requires a protocol builder')
  return {protocol=Protocol,resource=RESOURCE,request=op}
end

M.protocol=Protocol
M.resource=RESOURCE
return M
