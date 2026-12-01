-- One ordinary Action proof for algebra, compact protocols,
-- strong preference, post-commit wrap and exact Geometry-backed leaves. No
-- Source, search coroutine, cardinality executor or protocol-specific scheduler
-- path exists here.
local Op=require('fibers.op')
local Realisation=require('fibers.action_realisation')
local Geometry=require('fibers.geometry_protocol')

local M={}
local CACHE=setmetatable({}, {__mode='k'})
local PURE_CACHE=setmetatable({}, {__mode='k'})
local unpack=table.unpack or unpack

local function pack(...) return {n=select('#',...),...} end

local function note_work(ctx,kind,n)
  local f=ctx and ctx.note_work
  if f then f(kind,n or 1) end
end

local function copy(xs) local out={} for i,x in ipairs(xs or {}) do out[i]=x end return out end

local function series_ops(op,out)
  if op.kind=='and_then' then series_ops(op.p,out)
 series_ops(op.q,out)
  else out[#out+1]=op end
end

local compile_node

-- Pure Action syntax has no authority, alternatives, dynamic expansion or
-- post-commit phase. Collapse it to one evaluator, but execute that evaluator
-- per Question rather than while compiling/caching the Op.

local function pure_plan(op)
  local cached=PURE_CACHE[op]
  if cached~=nil then return cached~=false and cached or nil end
  local kind=op.kind
  local plan
  if kind=='always' then
    local values=op.values
    plan=function() return values end
  elseif kind=='map' then
    local child=pure_plan(op.p)
    if child then
      local fn=op.fn
      plan=function()
        local values=child()
        return pack(fn(unpack(values,1,values.n)))
      end
    end
  elseif kind=='product' then
    local children={}
    for i,x in ipairs(op.items) do
      local child=pure_plan(x)
      if not child then children=false break end
      children[i]=child
    end
    if children then
      plan=function()
        local rows={}
        for i,child in ipairs(children) do rows[i]=child() end
        return {n=1,rows}
      end
    end
  elseif kind=='and_then' then
    local raw={}
    series_ops(op,raw)
    local children={}
    for i,x in ipairs(raw) do
      local child=pure_plan(x)
      if not child then children=false break end
      children[i]=child
    end
    if children then
      plan=function()
        local values={n=0}
        for _,child in ipairs(children) do values=child() end
        return values
      end
    end
  end
  PURE_CACHE[op]=plan or false
  return plan
end

local function new_root_section() return {kind='section',parent=false,frame=false,index=0} end

local function compile_context() return {leaves={},root_section=new_root_section()} end
compile_node=function(op,ctx,parent,product_context,section,participant)
  local kind=op.kind
  local pure=pure_plan(op)
  local node={kind=pure and 'pure' or kind,parent=parent or false,product_context=product_context or false,
    section=assert(section,'Action occurrence omitted causal section'),participant=participant or false}

  if pure then node.eval=pure
 return node end
  if kind=='always' then node.values=op.values
 ctx.leaves[#ctx.leaves+1]=node
 return node end
  if kind=='protocol' then
    local a=op.action and op.action(op) or Geometry.describe(op)
    assert(a and a.protocol and a.resource,'protocol Op omitted its Action descriptor')
    local action={}
    for k,v in pairs(a) do action[k]=v end
    action.occurrence=node
 action.participant=participant or false
    node.action=action
 ctx.leaves[#ctx.leaves+1]=node
    return node
  end
  if kind=='map' or kind=='wrap' then node.fn=op.fn
 node.p=compile_node(op.p,ctx,node,product_context,section,participant)
 return node end
  if kind=='guard' then node.fn=op.fn
 ctx.leaves[#ctx.leaves+1]=node
 return node end
  if kind=='choice' then
    node.items={}
    for i,x in ipairs(op.items) do node.items[i]=compile_node(x,ctx,node,product_context,section,participant) end
    return node
  end
  if kind=='or_else' then
    node.p=compile_node(op.p,ctx,node,product_context,section,participant)
    node.q=compile_node(op.q,ctx,node,product_context,section,participant)
    node.preference_key=op
    return node
  end
  if kind=='and_then' then
    node.kind='series'
 node.items={}
    local raw={}
 series_ops(op,raw)
    local frame={kind='series',section=section}
 node.frame=frame
    for i,x in ipairs(raw) do
      local child_section={kind='section',frame=frame,index=i,parent=section}
      node.items[i]=compile_node(x,ctx,node,product_context,child_section,participant)
      if node.items[i].kind=='guard' then node.items[i].input=i>1 and node.items[i-1] or false end
    end
    return node
  end
  if kind=='product' then
    node.mode=op.mode
 node.items={}
    local frame={kind='product',mode=op.mode,parent=product_context or false}
 node.frame=frame
    for i,x in ipairs(op.items) do
      local context={frame=frame,lane=i,parent=product_context or false}
      node.items[i]=compile_node(x,ctx,node,context,section,participant)
    end
    return node
  end
  error('Action does not support Op '..tostring(kind),3)
end

local function compile_op(op,participant)
  local ctx=compile_context()
  return {root=compile_node(op,ctx,false,false,ctx.root_section,participant),leaves=ctx.leaves,actions=ctx.leaves}
end

function M.compile(op)
  assert(Op.is_op(op),'Action expects an Op')
  local c=CACHE[op]
 if c then return c end
  c=compile_op(op,false)
 CACHE[op]=c
 return c
end

local function compile_coalition(participants)
  local ctx=compile_context()
  local roots={}
  for i,p in ipairs(participants) do
    roots[i]=compile_node(p.op,ctx,false,false,ctx.root_section,i)
  end
  return {root=false,leaves=ctx.leaves,actions=ctx.leaves,participant_roots=roots}
end
M.compile_coalition=function(ops)
  local ps={}
 for i,op in ipairs(ops) do ps[i]={op=op} end
  return compile_coalition(ps)
end

local function structural_support(a,b)
  if a.participant and b.participant and a.participant~=b.participant then return true end
  local pa=a.product_context
  while pa do
    if pa.frame.mode=='together' then
      local pb=b.product_context
      while pb do
        if pb.frame==pa.frame then return pb.lane~=pa.lane end
        pb=pb.parent
      end
    end
    pa=pa.parent
  end
  return false
end

local function causal_precedes(a,b)
  local pa=a.section
  while pa do
    if pa.frame then
      local pb=b.section
      while pb do
        if pb.frame==pa.frame then return pa.index<pb.index end
        pb=pb.parent
      end
    end
    pa=pa.parent
  end
  return false
end

local function support_grounded(ctx,actions,supports)
  supports=supports or {}
  local current={}
  for _,a in ipairs(actions) do current[a]=true end
  local deps={}
  for _,edge in ipairs(supports) do
    local from,to=edge.from,edge.to
    assert(current[from] and current[to],'compact support edge escaped its causal section')
    if not (causal_precedes(from.occurrence,to.occurrence) or structural_support(from.occurrence,to.occurrence)) then
      return false
    end
    local advertise=from.protocol and from.protocol.may_support
    assert(advertise and advertise(from,to),'compact support edge was not advertised by may_support')
    local xs=deps[to]
    if not xs then
      xs={}
      deps[to]=xs
    end
    xs[#xs+1]=from
    note_work(ctx,'support_edges')
  end
  local grounded={}
  local left=#actions
  local progressed=true
  while left>0 and progressed do
    progressed=false
    note_work(ctx,'support_rounds')
    for _,a in ipairs(actions) do
      if not grounded[a] then
        local ready=true
        for _,d in ipairs(deps[a] or {}) do
        if not grounded[d] then
          ready=false
          break
        end
      end
        if ready then
        grounded[a]=true
        left=left-1
        progressed=true
      end
      end
    end
  end
  return left==0
end

local function clone_map(x) local r={} for k,v in pairs(x or {}) do r[k]=v end return r end

local function clone_nested(x)
  local r={}
  for k,v in pairs(x or {}) do r[k]=clone_map(v) end
  return r
end

local function clone_groups(x)
  local r={}
  for g,members in pairs(x or {}) do r[g]=copy(members) end
  return r
end

local function clone_state(s)
  return {
    completed=clone_map(s.completed),entry=clone_map(s.entry),ready=clone_groups(s.ready),
    branches=s.branches and copy(s.branches) or false,guards=s.guards and copy(s.guards) or false,
    protocol_states=clone_nested(s.protocol_states),events=copy(s.events),
    preferences=s.preferences and clone_map(s.preferences) or false,exact=s.exact,
    absorbed=s.absorbed and clone_map(s.absorbed) or false,
    preference_scopes=s.preference_scopes and copy(s.preference_scopes) or false,
  }
end

local function group_for(s,a)
  local p=s._groups[a.protocol]
  if not p then p=setmetatable({}, {__mode='k'})
 s._groups[a.protocol]=p end
  local g=p[a.resource]
  if not g then g={protocol=a.protocol,resource=a.resource}
 p[a.resource]=g end
  return g
end

local function state_bucket(states,protocol)
  local b=states[protocol]
 if not b then b=setmetatable({}, {__mode='k'})
 states[protocol]=b end
  return b
end

local function initial_state(ctx,s,a)
  local p,r=a.protocol,a.resource
  local b=state_bucket(s.protocol_states,p)
  local x=b[r]
  if x==nil then x=p.initial_state and p.initial_state(ctx,r,a) or false
 b[r]=x end
  return x
end

local function rebase_live_states(s,live_states)
  for protocol,byresource in pairs(live_states or {}) do
    local states=s.protocol_states[protocol]
    if states and protocol.rebase_state then
      for resource,live in pairs(byresource) do
        local state=states[resource]
        if state~=nil then states[resource]=protocol.rebase_state(state,live) end
      end
    end
  end
end

local function exact_controls(ctx,exact)
  if ctx.participants then return exact.controls end
  return exact.control
end

local function compact_absorbable(event,exact)
  if event.before and event.before~=false and event.protocol.state_source then
    local source=event.protocol.state_source(event.before)
    if source and not exact.world:owns_strand(source) then return false end
  end
  return true
end

local function advance_compact_events(ctx,s,events)
  if #events==0 then return true end
  local exact=assert(s.exact,'exact Action state is missing')
  assert(exact.world,'exact Action state omitted its prospective world')
  for _,event in ipairs(events) do if not compact_absorbable(event,exact) then return false end end
  local partial={events=events,states=s.protocol_states,values=pack()}
  assert(ctx.world and ctx.u and exact.world,'exactification context incomplete')
  local r=Realisation.advance_events(ctx,partial,exact.world,exact_controls(ctx,exact),events)
  if not s.absorbed then s.absorbed={} end
  for _,event in ipairs(events) do s.absorbed[event]=true end
  rebase_live_states(s,r.live_states)
  local next_exact={world=r.world,fiber_starts=exact.fiber_starts or {}}
  if ctx.participants then
    next_exact.controls=r.controls
  else
    next_exact.control=r.control
    next_exact.controls={[0]=r.control}
  end
  s.exact=next_exact
  return true
end

local function causal_compact_ancestors(s,nodes)
  local needed={}

  local function visit(event)
    if needed[event] then return end
    needed[event]=true
    for _,pred in ipairs(event.predecessors or {}) do visit(pred) end
  end
  for _,node in ipairs(nodes) do for _,event in ipairs(s.entry[node] or {}) do visit(event) end end
  local out={}
  for _,event in ipairs(s.events) do
    if needed[event] and not event.geometry and not (s.absorbed and s.absorbed[event]) then out[#out+1]=event end
  end
  return out
end

local function ensure_exact(ctx,s,nodes)
  if not s.exact then s.exact=Geometry.protocol.initial_state(ctx) end
  return advance_compact_events(ctx,s,causal_compact_ancestors(s,nodes))
end

local function absorb_pending_compact(ctx,s)
  if not s.exact then return true end
  local pending={}
  for _,event in ipairs(s.events) do
    if not event.geometry and not (s.absorbed and s.absorbed[event]) then pending[#pending+1]=event end
  end
  return advance_compact_events(ctx,s,pending)
end

local function frontier_union(...)
  local out,seen={},{}
  for i=1,select('#',...) do
    for _,x in ipairs(select(i,...) or {}) do if not seen[x] then seen[x]=true
 out[#out+1]=x end end
  end
  return out
end

local function node_exit(s,node)
  local result=s.completed[node]
  return result and result.exit or s.entry[node] or {}
end

local activate,complete

local PHASE_ERROR_MT={__tostring=function(e) return e.message end}

local function phase_error(action)
  error(setmetatable({
    kind='phase_error',action=action,phase='search',
    message=action..' cannot be applied after wrap: wrap is a post-commit boundary',
  },PHASE_ERROR_MT),0)
end

local function remove_value(xs,value)
  for i,x in ipairs(xs) do if x==value then table.remove(xs,i)
 return end end
end

activate=function(ctx,s,node,frontier)
  note_work(ctx,'node_activations')
  if s.completed[node] or s.entry[node] then return end
  s.entry[node]=frontier or {}
  local k=node.kind
  if k=='pure' then note_work(ctx,'pure_evaluations')
 return complete(ctx,s,node,node.eval(),s.entry[node]) end
  if k=='always' then return complete(ctx,s,node,node.values,s.entry[node]) end
  if k=='protocol' then
    local g=group_for(s,node.action)
 local members=s.ready[g]
    if not members then members={}
 s.ready[g]=members end
    members[#members+1]=node
    return
  end
  if k=='map' or k=='wrap' then return activate(ctx,s,node.p,frontier) end
  if k=='guard' then
    if not s.guards then s.guards={} end
    s.guards[#s.guards+1]=node
    return
  end
  if k=='choice' or k=='or_else' then
    if not s.branches then s.branches={} end
    s.branches[#s.branches+1]=node
    return
  end
  if k=='series' then
    if #node.items==0 then return complete(ctx,s,node,pack(),s.entry[node]) end
    return activate(ctx,s,node.items[1],frontier)
  end
  if k=='product' then
    if #node.items==0 then return complete(ctx,s,node,{n=1,{}},s.entry[node]) end
    for _,child in ipairs(node.items) do activate(ctx,s,child,frontier) end
    return
  end
  error('invalid Action node '..tostring(k),2)
end

complete=function(ctx,s,node,values,exit,post)
  assert(not s.completed[node],'Action occurrence completed twice')
  local result={values=values,exit=exit or s.entry[node] or {},post=post or false}
  s.completed[node]=result
  local parent=node.parent
 if not parent then return end
  local k=parent.kind
  if k=='map' then
    if post then phase_error('map') end
    local mapped=pack(parent.fn(unpack(values,1,values.n)))
    return complete(ctx,s,parent,mapped,result.exit)
  end
  if k=='wrap' then
    local child_post=post
    local raw=values
    local fn=parent.fn
    local wrapped=function()
      local x=child_post and child_post() or raw
      return pack(fn(unpack(x,1,x.n)))
    end
    return complete(ctx,s,parent,values,result.exit,wrapped)
  end
  if k=='guard' then return complete(ctx,s,parent,values,result.exit,post) end
  if k=='choice' or k=='or_else' then
    return complete(ctx,s,parent,values,result.exit,post)
  end
  if k=='series' then
    local at
    for i,x in ipairs(parent.items) do if x==node then at=i
 break end end
    assert(at,'series child not found')
    if at<#parent.items then
      if post then phase_error('and_then') end
      return activate(ctx,s,parent.items[at+1],result.exit)
    end
    return complete(ctx,s,parent,values,result.exit,post)
  end
  if k=='product' then
    for _,x in ipairs(parent.items) do if not s.completed[x] then return end end
    local rows,posts,exits={},{},{}
    local has_post=false
    for i,x in ipairs(parent.items) do
      local child=assert(s.completed[x])
      rows[i]=child.values
      posts[i]=child.post
      exits[i]=child.exit
      if child.post then has_post=true end
    end
    local product_post=false
    if has_post then
      product_post=function()
        local out={}
        for i,x in ipairs(rows) do out[i]=posts[i] and posts[i]() or x end
        return pack(out)
      end
    end
    return complete(ctx,s,parent,{n=1,rows},frontier_union(unpack(exits,1,#exits)),product_post)
  end
  error('invalid Action parent '..tostring(k),2)
end

local function states_valid(states)
  for protocol,byresource in pairs(states) do
    if protocol.state_valid then
      for resource,state in pairs(byresource) do
        if not protocol.state_valid(state) then return false,protocol,resource end
      end
    end
  end
  return true
end

local function pref_better(a,b)
  local strict=false
  for key,x in pairs(a) do
    local y=b[key]
    if y~=nil then if x>y then return false elseif x<y then strict=true end end
  end
  return strict
end

local function nondominated(hits)
  local out={}
  for i,h in ipairs(hits) do
    local dominated=false
    for j,o in ipairs(hits) do if i~=j and pref_better(o.preferences or {},h.preferences or {}) then dominated=true
 break end end
    if not dominated then out[#out+1]=h end
  end
  return out
end

local function action_complete(compiled,s)
  if compiled.root then return s.completed[compiled.root] end
  for _,root in ipairs(compiled.participant_roots) do if not s.completed[root] then return false end end
  return true
end

local function final_hit(compiled,s)
  local root=compiled.root and s.completed[compiled.root]
  if not action_complete(compiled,s) then return nil end
  if s.exact then
    for _,event in ipairs(s.events) do
      if not event.geometry and not (s.absorbed and s.absorbed[event]) then return nil end
    end
  end
  local hit={
    values=root and root.values or false,
    events=s.events,
    states=s.protocol_states,
    preferences=s.preferences or {},
    post=root and root.post or false,
    prospective_geometry=s.exact or false,
  }
  if compiled.participant_roots then
    hit.participant_values={}
    hit.participant_posts={}
    local rows={}
    for i,participant_root in ipairs(compiled.participant_roots) do
      local participant_result=assert(s.completed[participant_root])
      hit.participant_values[i]=participant_result.values
      rows[i]=participant_result.values
      if participant_result.post then hit.participant_posts[i]=participant_result.post end
    end
    hit.values={n=1,rows}
    if s.preferences then
      hit.participant_preferences={}
      for i=1,#compiled.participant_roots do hit.participant_preferences[i]={} end
      for node,rank in pairs(s.preferences) do
        local participant=node.participant or 1
        hit.participant_preferences[participant][node]=rank
      end
    end
  end
  return hit
end

local function record_blocked_group(blocked_groups,actions)
  if not blocked_groups or not actions or #actions==0 then return end
  local copy_actions={}
  for i,a in ipairs(actions) do copy_actions[i]=a end
  blocked_groups[#blocked_groups+1]=copy_actions
end

local function invalid_state_frontier(s,protocol,resource)
  for i=#s.events,1,-1 do
    local event=s.events[i]
    if event.protocol==protocol and event.resource==resource then return event.actions end
  end
end

local Search={}
Search.__index=Search

local function initial_search_state(ctx,compiled)
  local s={completed={},entry={},ready={},branches=false,guards=false,protocol_states={},events={},
    preferences=false,exact=false,absorbed=false,preference_scopes=false,_groups={}}
  if compiled.participant_roots then
    for _,root in ipairs(compiled.participant_roots) do activate(ctx,s,root,{}) end
  else
    activate(ctx,s,compiled.root,{})
  end
  return s
end

local function mark_preferred_hit(s)
  for _,scope in ipairs(s.preference_scopes or {}) do scope.hit=true end
end

local function push_state(search,s)
  search.agenda[#search.agenda+1]={kind='state',state=s}
end

local function push_states(search,states)
  for i=#states,1,-1 do push_state(search,states[i]) end
end

local function event_for_group(members,actions,group,t,before,after,geometry)
  local predecessors={}
  local participants,seenp={},{}
  for i,node in ipairs(members) do
    predecessors[i]=t.entry[node] or {}
    local p=node.participant or 0
    if not seenp[p] then seenp[p]=true
      participants[#participants+1]=p end
  end
  local event={protocol=group.protocol,resource=group.resource,actions=actions,
    predecessors=frontier_union(unpack(predecessors,1,#predecessors)),participants=participants,
    participant_set=seenp,participant_predecessors={},
    state_changed=true,before=before,after=after,geometry=geometry or false}
  for _,p in ipairs(participants) do
    local xs={}
    for _,pred in ipairs(event.predecessors) do
      if pred.participant_set and pred.participant_set[p] then xs[#xs+1]=pred end
    end
    event.participant_predecessors[p]=xs
  end
  local same=predecessors[1]
  for i=2,#predecessors do if predecessors[i]~=same then same=false break end end
  event.predecessor_key=same
  return event
end

local function protocol_context(ctx)
  return setmetatable({
    can_support=function(a,b)
      return causal_precedes(a.occurrence,b.occurrence) or structural_support(a.occurrence,b.occurrence)
    end,
  },{__index=ctx})
end

local function compact_successors(search,s,group,members,actions)
  local first=members[1]
  local state_ctx=search.ctx
  if s.exact then state_ctx=setmetatable({world=s.exact.world},{__index=search.ctx}) end
  local parent=initial_state(state_ctx,s,first.action)
  local pctx=protocol_context(search.ctx)
  pctx.parent=parent
  note_work(search.ctx,'compact_groups')
  note_work(search.ctx,'section_actions',#actions)
  local complete_section=assert(group.protocol.complete_section,'compact protocol omitted complete_section')
  local accepted=false
  local successors={}
  complete_section(pctx,parent,actions,function(state,results,supports)
    if not support_grounded(search.ctx,actions,supports) then return end
    accepted=true
    note_work(search.ctx,'compact_completions')
    local t=clone_state(s)
    t._groups=s._groups
    t.ready[group]=nil
    state_bucket(t.protocol_states,group.protocol)[group.resource]=state
    local event=event_for_group(members,actions,group,t,parent,state,false)
    t.events[#t.events+1]=event
    for _,node in ipairs(members) do
      local result=assert(results[node.action],'protocol completion omitted result')
      complete(search.ctx,t,node,result,{event})
    end
    if not t.exact or advance_compact_events(pctx,t,{event}) then successors[#successors+1]=t end
  end)
  if not accepted then record_blocked_group(search.blocked_groups,actions) end
  return successors
end

local function open_exact_task(search,s,group,members,actions)
  local seed=clone_state(s)
  seed._groups=s._groups
  seed.ready[group]=nil
  local pctx=protocol_context(search.ctx)
  if not ensure_exact(pctx,seed,members) then return nil end
  local parent=assert(seed.exact)
  local open=group.protocol.open_section
  if not open then return nil,'exact protocol omitted open_section' end
  return {
    kind='protocol',seed=seed,group=group,members=members,actions=actions,pctx=pctx,parent=parent,
    cursor=open(pctx,parent,actions),accepted=false,
  }
end

function Search.new(ctx,compiled,blocked,blocked_groups)
  local self=setmetatable({ctx=ctx,compiled=compiled,blocked=blocked,blocked_groups=blocked_groups,
    agenda={},deferred_fallbacks={},held_hit=false,held_refuted=false,done=false},Search)
  push_state(self,initial_search_state(ctx,compiled))
  return self
end

local function expand_state(search,s)
  local compiled,ctx=search.compiled,search.ctx
  if action_complete(compiled,s) then
    local valid,protocol,resource=states_valid(s.protocol_states)
    if not valid then
      record_blocked_group(search.blocked_groups,invalid_state_frontier(s,protocol,resource))
      return
    end
  end

  local h=final_hit(compiled,s)
  if h then
    mark_preferred_hit(s)
    note_work(ctx,'hits')
    return 'Hit',h
  end

  local branch=s.branches and s.branches[1]
  if branch then
    if branch.kind=='choice' then
      local states={}
      for _,child in ipairs(branch.items) do
        local t=clone_state(s)
        t._groups=s._groups
        remove_value(t.branches,branch)
        activate(ctx,t,child,t.entry[branch])
        states[#states+1]=t
      end
      push_states(search,states)
      return
    end

    local scope={hit=false}
    local t=clone_state(s)
    t._groups=s._groups
    remove_value(t.branches,branch)
    if not t.preferences then t.preferences={} end
    t.preferences[branch.preference_key]=0
    if not t.preference_scopes then t.preference_scopes={} end
    t.preference_scopes[#t.preference_scopes+1]=scope
    activate(ctx,t,branch.p,t.entry[branch])
    search.agenda[#search.agenda+1]={kind='fallback',base=s,branch=branch,scope=scope}
    push_state(search,t)
    return
  end

  local guard=s.guards and s.guards[1]
  if guard then
    local t=clone_state(s)
    t._groups=s._groups
    remove_value(t.guards,guard)
    local input=guard.input and assert(t.completed[guard.input]).values or {n=0}
    local op=guard.fn(unpack(input,1,input.n))
    assert(Op.is_op(op),'guard must return an Op')
    local dctx=compile_context()
    local child=compile_node(op,dctx,guard,guard.product_context,guard.section,guard.participant)
    activate(ctx,t,child,t.entry[guard])
    push_state(search,t)
    return
  end

  local group,members=next(s.ready)
  if group then
    local actions={}
    for i,node in ipairs(members) do actions[i]=node.action end
    if group.protocol.exact_barrier then
      local task,err=open_exact_task(search,s,group,members,actions)
      assert(task,err)
      search.agenda[#search.agenda+1]=task
    else
      push_states(search,compact_successors(search,s,group,members,actions))
    end
    return
  end
  -- No exposed branch/guard/protocol and root is incomplete: this proof is blocked.
end

local function process_fallback(search,task)
  if task.scope.hit then return end
  local branch=task.branch
  local allowed=not search.ctx.allow_fallback or search.ctx.allow_fallback(branch.preference_key)
  if not allowed then
    if search.blocked then search.blocked[branch.preference_key]=true end
    search.deferred_fallbacks[#search.deferred_fallbacks+1]=task
    return
  end
  local t=clone_state(task.base)
  t._groups=task.base._groups
  remove_value(t.branches,branch)
  if not t.preferences then t.preferences={} end
  t.preferences[branch.preference_key]=1
  activate(search.ctx,t,branch.q,t.entry[branch])
  push_state(search,t)
end

local function process_protocol(search,task,query_fuel)
  if query_fuel<=0 then
    search.agenda[#search.agenda+1]=task
    return 'Unknown',false
  end
  local kind,x=task.cursor:step(query_fuel)
  if kind=='Pending' then
    search.agenda[#search.agenda+1]=task
    return 'Unknown',true
  end
  if kind=='Exhausted' then
    if not task.accepted then record_blocked_group(search.blocked_groups,task.actions) end
    return nil,true
  end
  assert(kind=='Candidate','exact section question returned '..tostring(kind))
  local state,results,supports=x.state,x.results,x.supports
  if support_grounded(search.ctx,task.actions,supports) then
    task.accepted=true
    local t=clone_state(task.seed)
    t._groups=task.seed._groups
    local event=event_for_group(task.members,task.actions,task.group,t,task.parent,state,true)
    t.events[#t.events+1]=event
    t.exact=state
    for _,node in ipairs(task.members) do
      local result=assert(results[node.action],'exact protocol completion omitted result')
      complete(search.ctx,t,node,result,{event})
    end
    search.agenda[#search.agenda+1]=task
    if absorb_pending_compact(task.pctx,t) then push_state(search,t) end
  else
    search.agenda[#search.agenda+1]=task
  end
  return nil,true
end


function Search:admit_fallbacks()
  local kept={}
  local admitted=false
  for _,task in ipairs(self.deferred_fallbacks) do
    local key=task.branch.preference_key
    local allowed=not self.ctx.allow_fallback or self.ctx.allow_fallback(key)
    if allowed then
      self.agenda[#self.agenda+1]=task
      admitted=true
    else
      kept[#kept+1]=task
    end
  end
  self.deferred_fallbacks=kept
  if admitted then
    self.done=false
    self.held_refuted=false
  end
  return admitted
end

function Search:step(search_fuel,query_fuel)
  if self.done then return 'Refuted' end
  search_fuel=search_fuel==nil and 1000 or math.max(0,search_fuel)
  query_fuel=query_fuel==nil and search_fuel or math.max(0,query_fuel)

  if self.held_hit then
    if query_fuel<=0 then return 'Unknown' end
    local h=self.held_hit
    self.held_hit=false
    return 'Hit',h,0
  end
  if self.held_refuted then
    if query_fuel<=0 then return 'Unknown' end
    self.held_refuted=false
    self.done=true
    return 'Refuted',nil,0
  end

  local used=0
  local query_progress=false
  while #self.agenda>0 do
    if search_fuel<=0 then return 'Unknown',nil,used end
    local task=self.agenda[#self.agenda]
    self.agenda[#self.agenda]=nil
    search_fuel=search_fuel-1
    used=used+1
    if task.kind=='fallback' then
      process_fallback(self,task)
    elseif task.kind=='protocol' then
      local kind,spent=process_protocol(self,task,query_fuel)
      if spent then
        query_fuel=0
        query_progress=true
      end
      if kind=='Unknown' then return kind,nil,used end
    else
      local kind,x=expand_state(self,task.state)
      if kind=='Hit' then
        if query_fuel<=0 and not query_progress then
          self.held_hit=x
          return 'Unknown',nil,used
        end
        return 'Hit',x,used
      end
    end
  end
  if query_fuel<=0 and not query_progress then
    self.held_refuted=true
    return 'Unknown',nil,used
  end
  self.done=true
  return 'Refuted',nil,used
end

local function generator_compiled(ctx,compiled,blocked,blocked_groups)
  return Search.new(ctx,compiled,blocked,blocked_groups)
end

local function outcomes_compiled(ctx,compiled,blocked,blocked_groups)
  local search=generator_compiled(ctx,compiled,blocked,blocked_groups)
  local hits={}
  while true do
    local kind,x=search:step(math.huge,math.huge)
    if kind=='Hit' then
      hits[#hits+1]=x
    elseif kind=='Refuted' then
      return nondominated(hits)
    else
      assert(kind~='Unknown','unbounded Action outcomes unexpectedly suspended')
    end
  end
end

function M.outcomes(ctx,op) return outcomes_compiled(ctx,M.compile(op)) end

local function question_compiled(ctx,compiled,blocked,blocked_groups)
  local interests={}
  local seen={}
  local qctx=setmetatable({note_interest=function(x)
    local key=x and (x.token or x)
    if not seen[key] then
      seen[key]=true
      interests[#interests+1]=x
    end
  end},{__index=ctx})
  local search=generator_compiled(qctx,compiled,blocked,blocked_groups)
  local terminal_kind,terminal_value
  return {step=function(_,search_fuel,query_fuel)
    if terminal_kind then return terminal_kind,terminal_value end
    local kind,x,used=search:step(search_fuel,query_fuel)
    if kind=='Hit' then
      terminal_kind,terminal_value='Hit',x
    elseif kind=='Refuted' then
      terminal_kind,terminal_value='Refuted',interests
    end
    return terminal_kind or kind,terminal_value or x,used
  end}
end

function M.question(ctx,op)
  return question_compiled(ctx,M.compile(op))
end

local function global_preferences(selection,hit)
  local out={}
  for i,p in ipairs(selection) do out[p]=hit.participant_preferences and hit.participant_preferences[i] or {} end
  return out
end

local function hit_uses_fallback(hit)
  for _,preferences in pairs(hit.participant_preferences or {}) do
    for _,rank in pairs(preferences) do if rank>0 then return true end end
  end
  return false
end

local function participant_pref_better(a,b)
  local strict=false
  for participant,av in pairs(a) do
    local bv=b[participant]
    if bv then
      for key,x in pairs(av) do
        local y=bv[key]
        if y~=nil then
          if x>y then return false end
          if x<y then strict=true end
        end
      end
    end
  end
  return strict
end

-- A direct/static protocol may advertise dependencies which are unavoidable
-- before any protocol state is inspected. Complex algebra deliberately falls
-- back to the ordinary blocked-frontier recruitment path.

local function static_dependency(op)
  while op.kind=='map' or op.kind=='wrap' do op=op.p end
  local describe=op.kind=='protocol' and op.dependencies
  return describe and describe(op) or nil
end

local function build_offer_index(participants,dependencies)
  local by_protocol={}
  for _,participant in ipairs(participants) do
    local dependency=dependencies[participant]
    if dependency then
      local resources=by_protocol[dependency.protocol]
      if not resources then
        resources=setmetatable({}, {__mode='k'})
        by_protocol[dependency.protocol]=resources
      end
      local labels=resources[dependency.resource]
      if not labels then labels={}
        resources[dependency.resource]=labels end
      for _,label in ipairs(dependency.profile.offers or {}) do
        local list=labels[label]
        if not list then list={}
          labels[label]=list end
        list[#list+1]=participant
      end
    end
  end
  return by_protocol
end

local function required_candidates(participant,dependency,offers)
  local out,seen={},{}
  if not dependency then return out end
  local resources=offers[dependency.protocol]
  local labels=resources and resources[dependency.resource] or nil
  for _,label in ipairs(dependency.profile.requires or {}) do
    for _,candidate in ipairs(labels and labels[label] or {}) do
      if candidate~=participant and not seen[candidate] then
        seen[candidate]=true
        out[#out+1]=candidate
      end
    end
  end
  return out
end

local function participant_descriptor(participant)
  local compiled=M.compile(participant.op)
  local actions={}
  local opaque=false
  for _,leaf in ipairs(compiled.leaves) do
    if leaf.kind=='protocol' then actions[#actions+1]=leaf.action
    elseif leaf.kind=='guard' then opaque=true end
  end
  return {actions=actions,opaque=opaque}
end

local function build_support_index(participants,descriptors)
  local by_protocol={}
  local opaque={}
  for _,participant in ipairs(participants) do
    local descriptor=descriptors[participant]
    if descriptor.opaque then opaque[#opaque+1]=participant end
    local seen={}
    for _,action in ipairs(descriptor.actions) do
      local key=action.protocol
      local resources=by_protocol[key]
      if not resources then
        resources=setmetatable({}, {__mode='k'})
        by_protocol[key]=resources
      end
      local list=resources[action.resource]
      if not list then
        list={}
        resources[action.resource]=list
      end
      local bucket=seen[list]
      if not bucket then
        list[#list+1]=participant
        seen[list]=true
      end
    end
  end
  return {by_protocol=by_protocol,opaque=opaque}
end

local function recruitment_candidates(group,support_index)
  local out,seen={},{}

  local function add(participant)
    if not seen[participant] then
      seen[participant]=true
      out[#out+1]=participant
    end
  end
  for _,blocked in ipairs(group.blocked_groups) do
    for _,action in ipairs(blocked) do
      local resources=support_index.by_protocol[action.protocol]
      local list=resources and resources[action.resource] or nil
      for _,participant in ipairs(list or {}) do add(participant) end
    end
  end
  for _,participant in ipairs(support_index.opaque) do add(participant) end
  return out
end

local function copy_action(a,participant)
  local out={}
  for k,v in pairs(a) do out[k]=v end
  out.participant=participant
  return out
end

local function actions_may_connect(ctx,source_participant,x,candidate,y)
  if x.protocol==y.protocol and x.resource==y.resource then
    local f=x.protocol.may_support
    if f and (f(x,y) or f(y,x)) then return true end
  end
  if x.protocol~=Geometry.protocol or y.protocol~=Geometry.protocol then return false end
  local qctx=setmetatable({participants={source_participant,candidate}},{__index=ctx})
  return Geometry.may_connect(qctx,copy_action(x,1),copy_action(y,2))
end

local function group_key(ps,index)
  local ids={}
  for i,p in ipairs(ps) do ids[i]=assert(index[p]) end
  table.sort(ids)
  return table.concat(ids,',')
end

local function group_members(ps,index)
  local out={}
  for _,p in ipairs(ps) do out[index[p]]=true end
  return out
end

local function group_can_recruit(ctx,group,candidate,descriptor)
  if #group.blocked_groups==0 then return false end
  if descriptor.opaque then return true end
  for _,blocked in ipairs(group.blocked_groups) do
    for _,x in ipairs(blocked) do
      local source=group.participants[x.participant or 1]
      if not source then return true end
      for _,y in ipairs(descriptor.actions) do
        if actions_may_connect(ctx,source,x,candidate,y) then return true end
      end
    end
  end
  return false
end

function M.waiting_question(ctx,participants)
  assert(type(participants)=='table' and #participants>0,'Action.waiting_question requires participants')
  local terminal_kind,terminal_value
  local interests,seen_interests={},{}
  local index={}
  for i,p in ipairs(participants) do index[p]=i end
  local descriptors,support_index=false,false
  local dependencies={}
  for _,p in ipairs(participants) do dependencies[p]=static_dependency(p.op) end
  local offer_index=build_offer_index(participants,dependencies)
  local allowed={}

  local function ensure_support_index()
    if support_index then return end
    descriptors={}
    for _,p in ipairs(participants) do descriptors[p]=participant_descriptor(p) end
    support_index=build_support_index(participants,descriptors)
  end
  local round=false

  local function note_interest(x)
    local key=x and (x.token or x)
    if not seen_interests[key] then
      seen_interests[key]=true
      interests[#interests+1]=x
    end
  end

  local function add_group(r,ps)
    table.sort(ps,function(a,b) return index[a]<index[b] end)
    local key=group_key(ps,index)
    if r.seen[key] then return false end
    local g={participants=ps,members=group_members(ps,index),blocked_groups={},finished=false}
    r.seen[key]=g
    r.groups[#r.groups+1]=g
    return true
  end

  local function start_round()
    local r={groups={},seen={},head=1,candidates={},blocked_preferences={}}
    for _,p in ipairs(participants) do
      local dependency=dependencies[p]
      local candidates=required_candidates(p,dependency,offer_index)
      if dependency and #(dependency.profile.requires or {})>0 then
        for _,candidate in ipairs(candidates) do
          if add_group(r,{p,candidate}) then note_work(ctx,'dependency_prerecruits') end
        end
      else
        add_group(r,{p})
      end
    end
    round=r
    note_work(ctx,'preference_rounds')
  end

  local function open_group(group)
    if group.search then return end
    local qctx=setmetatable({
      participants=group.participants,
      note_interest=note_interest,
      allow_fallback=function(key) return not not allowed[key] end,
    },{__index=ctx})
    group.search=generator_compiled(
      qctx,compile_coalition(group.participants),round.blocked_preferences,group.blocked_groups
    )
    note_work(ctx,'coalitions')
  end

  local function finish_group(group)
    if #group.blocked_groups>0 and #group.participants<#participants then
      ensure_support_index()
      for _,candidate in ipairs(recruitment_candidates(group,support_index)) do
        local i=index[candidate]
        if not group.members[i] then
          note_work(ctx,'recruitment_checks')
          if group_can_recruit(ctx,group,candidate,descriptors[candidate]) then
            local ps={}
            for _,p in ipairs(group.participants) do ps[#ps+1]=p end
            ps[#ps+1]=candidate
            if add_group(round,ps) then note_work(ctx,'recruitments') end
          end
        end
      end
    end
    group.finished=true
    round.head=round.head+1
  end

  local function finish_round()
    if #round.candidates>0 then
      local survivors={}
      for i,x in ipairs(round.candidates) do
        local dominated=false
        for j,y in ipairs(round.candidates) do
          if i~=j and participant_pref_better(y.pref,x.pref) then dominated=true break end
        end
        if not dominated then survivors[#survivors+1]=x end
      end
      terminal_kind,terminal_value='Hit',survivors[1]
      return terminal_kind,terminal_value
    end

    local changed=false
    for key in pairs(round.blocked_preferences) do
      if not allowed[key] then
        allowed[key]=true
        changed=true
        note_work(ctx,'fallback_admissions')
      end
    end
    if not changed then
      terminal_kind,terminal_value='Refuted',interests
      return terminal_kind,terminal_value
    end

    local revived=false
    for key in pairs(round.blocked_preferences) do
      if allowed[key] then round.blocked_preferences[key]=nil end
    end
    for _,group in ipairs(round.groups) do
      if group.search and group.search:admit_fallbacks() then
        group.finished=false
        revived=true
      end
    end
    assert(revived,'admitted fallback had no retained continuation')
    round.candidates={}
    round.head=1
    note_work(ctx,'preference_rounds')
  end

  return {step=function(_,search_budget,query_fuel)
    if terminal_kind then return terminal_kind,terminal_value end
    search_budget=search_budget==nil and 1000 or math.max(0,search_budget)
    query_fuel=query_fuel==nil and search_budget or math.max(0,query_fuel)
    if not round then start_round() end

    while search_budget>0 do
      local group=round.groups[round.head]
      while group and group.finished do
        round.head=round.head+1
        group=round.groups[round.head]
      end
      if not group then
        local kind,x=finish_round()
        if kind then return kind,x end
        group=round.groups[round.head]
        while group and group.finished do
          round.head=round.head+1
          group=round.groups[round.head]
        end
      end

      open_group(group)
      local kind,x,used=group.search:step(search_budget,query_fuel)
      used=used or 0
      search_budget=math.max(0,search_budget-used)
      if kind=='Unknown' then return 'Unknown' end
      if kind=='Hit' then
        round.candidates[#round.candidates+1]={participants=group.participants,hit=x,
          pref=global_preferences(group.participants,x)}
        if not hit_uses_fallback(x) then
          group.finished=true
          round.head=round.head+1
        end
        if used==0 and search_budget<=0 then return 'Unknown' end
      else
        assert(kind=='Refuted','waiting Action search returned '..tostring(kind))
        finish_group(group)
      end
    end
    return 'Unknown'
  end}
end

function M.coalition_question(ctx,participants)
  assert(type(participants)=='table' and #participants>0,'Action coalition requires participants')
  local qctx=setmetatable({participants=participants},{__index=ctx})
  return question_compiled(qctx,compile_coalition(participants))
end


function M.post_values(h)
  if h.post then return h.post() end
  if h.participant_values then
    local out={}
    for i,v in ipairs(h.participant_values) do
      local p=h.participant_posts and h.participant_posts[i]
      out[i]=p and p() or v
    end
    return pack(out)
  end
  return assert(h.values)
end

function M.post_participant_value(h,index)
  local posts=h.participant_posts or {}
  local p=posts[index]
  return p and p() or assert(assert(h.participant_values)[index])
end

function M.participant_preferences(h) return h.participant_preferences or {} end

function M.materialise(ctx,h) return Realisation.materialise(ctx,h) end

function M.commit(ctx,h) return Realisation.commit(ctx,h) end

function M.unpack_values(h) local v=assert(h.values)
 return unpack(v,1,v.n) end
return M
