local W=require('worlds')

local M={}

local function add(out,x)
  if x then
    out[#out+1]=x
  end
end

local function known_live_states(world,states)
  local live={}

  for protocol,byresource in pairs(states or {}) do
    if protocol.state_source then
      local out={}

      for resource,state in pairs(byresource) do
        local source=protocol.state_source(state)

        if source and world:owns_strand(source) then
          out[resource]=source
        end
      end

      if next(out) then
        live[protocol]=out
      end
    end
  end

  return live
end

local function compact_materialise(ctx,hit,opts)
  opts=opts or {}
  assert(type(ctx)=='table' and ctx.world and ctx.u,'Action.materialise requires world and universe')
  assert(type(hit)=='table' and type(hit.events)=='table','Action.materialise requires an Action hit')
  local selected=opts.events or hit.events

  if #selected==0 then
    return {
      identity=true,
      values=hit.values,
      post=hit.post,
      participant_posts=hit.participant_posts,
      state_outputs={},
    }
  end

  for _,event in ipairs(selected) do
    assert(not event.geometry,'compact Action materialiser received deferred Geometry')
  end

  local b=W.development_builder()
  local m=b:membrane(nil,'fibers.action')
  local equations,value_points={},{}
  local events,spec_for={},{}

  for i,event in ipairs(selected) do
    local spec={event=event,ins={},outs={}}
    events[i]=spec
    spec_for[event]=spec
  end

  -- Protocol state carriers form their own exact causal chains. A state encoder
  -- supplies only incidence; Action owns matching the initial live occurrence and
  -- wiring staged successor occurrences between transition Faces.
  local state_carrier={}

  local function state_input(protocol,state)
    if not state or state==false then return nil end
    local x=state_carrier[state]

    if x then return x end
    local source=protocol.state_source and protocol.state_source(state)

    if not source then return nil end
    local target=b:strand(m,W.points(source),'action state in')
    equations[#equations+1]={from=source,to=target}
    state_carrier[state]=target
    return target
  end

  local function state_output(state,points)
    assert(state and state~=false,'stateful Action transition omitted successor state')
    local out=b:strand(m,points,'action state out')
    state_carrier[state]=out
    return out
  end

  local function point_for(key,value)
    local p=value_points[key]

    if not p then
      p=ctx.u:value(value)
      value_points[key]=p
    end

    return p
  end

  for _,spec in ipairs(events) do
    local event=spec.event
    local encode=event.protocol.state_points

    if encode then
      add(spec.ins,state_input(event.protocol,event.before))
      assert(event.after and event.after~=false,'stateful Action event omitted prospective state')
      add(spec.outs,state_output(event.after,assert(
        encode(ctx.u,event.resource,event.after,point_for),
        'Action state encoder returned nil'
      )))
    elseif event.state_changed and not event.protocol.state_transient then
      error('Action protocol changed state without state_points',2)
    end
  end

  local barriers={}
  local control_role

  local function control()
    control_role=control_role or ctx.u:role('ACTION_CONTROL')
    return b:strand(m,{control_role},'action causal')
  end

  local function already_linked(a,z)
    for _,x in ipairs(spec_for[a].outs) do
      for _,y in ipairs(spec_for[z].ins) do if x==y then return true end end
    end
    return false
  end

  local function add_link(from,to)
    if #from==1 and #to==1 then
      assert(from[1]~=to[1],'Action transition cannot causally precede itself')
      if not already_linked(from[1],to[1]) then
        local s=control()
        add(spec_for[from[1]].outs,s)
        add(spec_for[to[1]].ins,s)
      end
      return
    end
    local ins,outs={},{}
    for _,event in ipairs(from) do
      local s=control()
      add(spec_for[event].outs,s)
      ins[#ins+1]=s
    end
    for _,event in ipairs(to) do
      local s=control()
      outs[#outs+1]=s
      add(spec_for[event].ins,s)
    end
    barriers[#barriers+1]={ins=ins,outs=outs}
  end

  local keyed={}
  for _,event in ipairs(selected) do
    local key=event.predecessor_key
    if key then
      local bucket=keyed[key]
      if not bucket then bucket={}
        keyed[key]=bucket end
      bucket[#bucket+1]=event
    elseif #event.predecessors>0 then
      local complete=true
      for _,pred in ipairs(event.predecessors) do if not spec_for[pred] then complete=false break end end
      if complete then add_link(event.predecessors,{event}) end
    end
  end
  for predecessors,to in pairs(keyed) do
    local complete=#predecessors>0
    for _,pred in ipairs(predecessors) do if not spec_for[pred] then complete=false break end end
    if complete and #to>0 then add_link(predecessors,to) end
  end

  local participant_edges={}
  for _,event in ipairs(selected) do
    for _,participant in ipairs(event.participants or {}) do
      local edge=participant_edges[participant]
      if not edge then edge={first={},last={}}
        participant_edges[participant]=edge end
      edge.first[event]=true
      edge.last[event]=true
    end
    for participant,predecessors in pairs(event.participant_predecessors or {}) do
      local edge=participant_edges[participant]
      for _,pred in ipairs(predecessors) do
        if spec_for[pred] then edge.first[event]=nil
          edge.last[pred]=nil end
      end
    end
  end
  for _,edge in pairs(participant_edges) do
    local first,last={},{}
    for _,event in ipairs(selected) do
      if edge.first[event] then first[#first+1]=event end
      if edge.last[event] then last[#last+1]=event end
    end
    edge.first,edge.last=first,last
  end

  local external_control,external_controls

  local function attach_external(ctl,frontier,label)
    if not frontier or (#frontier.first==0 and #frontier.last==0) then
      return nil
    end

    local cin=b:strand(m,W.points(ctl),(label or 'action')..' exact control in')
    equations[#equations+1]={from=ctl,to=cin}
    local cout=b:strand(m,W.points(ctl),(label or 'action')..' exact control out')

    if #frontier.first==1 then
      add(spec_for[frontier.first[1]].ins,cin)
    elseif #frontier.first>1 then
      local outs={}

      for _,ei in ipairs(frontier.first) do
        local s=control()
        outs[#outs+1]=s
        add(spec_for[ei].ins,s)
      end

      barriers[#barriers+1]={ins={cin},outs=outs}
    end

    if #frontier.last==1 then
      add(spec_for[frontier.last[1]].outs,cout)
    elseif #frontier.last>1 then
      local ins={}

      for _,ei in ipairs(frontier.last) do
        local s=control()
        ins[#ins+1]=s
        add(spec_for[ei].outs,s)
      end

      barriers[#barriers+1]={ins=ins,outs={cout}}
    end

    return cout
  end

  if opts.controls or ctx.participants then
    external_controls={}
    local controls=opts.controls or {}

    if ctx.participants then
      for i,p in ipairs(ctx.participants) do
        controls[i]=controls[i] or p.control
      end
    end

    for participant,frontier in pairs(participant_edges) do
      local control_in=controls[participant]

      if control_in then
        external_controls[participant]=attach_external(
          control_in,
          frontier,
          'participant '..tostring(participant)
        )
      end
    end
  elseif opts.control then
    external_control=attach_external(opts.control,participant_edges[0],'action')
  end

  local event_faces={}

  for i,spec in ipairs(events) do
    event_faces[i]=b:face(m,spec.ins,spec.outs,'action protocol transition')
  end

  for _,barrier in ipairs(barriers) do
    b:face(m,barrier.ins,barrier.outs,'action causal barrier')
  end

  local development=b:finish()
  local state_outputs={}

  for protocol,byresource in pairs(hit.states or {}) do
    local out={}
    state_outputs[protocol]=out

    for resource,state in pairs(byresource) do
      local carrier=state_carrier[state]

      if carrier then
        out[resource]=carrier
      end
    end
  end

  return {
    development=development,
    equations=equations,
    values=hit.values,
    post=hit.post,
    participant_posts=hit.participant_posts,
    state_outputs=state_outputs,
    event_faces=event_faces,
    control_output=external_control,
    control_outputs=external_controls,
  }
end

function M.materialise(ctx,hit)
  assert(type(ctx)=='table' and ctx.world and ctx.u,'Action.materialise requires world and universe')
  assert(type(hit)=='table' and type(hit.events)=='table','Action.materialise requires an Action hit')

  if #hit.events==0 then
    return {
      identity=true,
      values=hit.values,
      post=hit.post,
      participant_posts=hit.participant_posts,
      state_outputs={},
    }
  end

  local has_geometry=false

  for _,event in ipairs(hit.events) do
    if event.geometry then
      has_geometry=true
      break
    end
  end

  if has_geometry then
    local final=hit.prospective_geometry
    assert(final and final.world,'deferred Geometry Action omitted prospective exact state')
    return {
      prospective_world=final.world,
      prospective_control=final.control,
      prospective_controls=final.controls,
      fiber_starts=final.fiber_starts or {},
      values=hit.values,
      post=hit.post,
      participant_posts=hit.participant_posts,
      state_outputs={},
      live_states=known_live_states(final.world,hit.states),
      geometry_backed=true,
      events=hit.events,
    }
  end

  return compact_materialise(ctx,hit)
end

function M.advance_events(ctx,hit,world,control_or_controls,events)
  local sub={world=world,u=ctx.u,participants=ctx.participants}
  local opts={events=events}

  if ctx.participants then
    opts.controls=control_or_controls
  else
    opts.control=control_or_controls
  end

  local r=compact_materialise(sub,hit,opts)

  if r.identity then
    if ctx.participants then
      return {world=world,controls=control_or_controls,live_states={}}
    end

    return {world=world,control=control_or_controls,live_states={}}
  end

  local next_world,image=W.advance(world,r.development,r.equations)
  local live={}

  for protocol,byresource in pairs(r.state_outputs) do
    local out={}
    live[protocol]=out

    for resource,s in pairs(byresource) do
      out[resource]=assert(image[s],'Action exact-prefix state output disappeared')
    end
  end

  local out={
    world=next_world,
    live_states=live,
    development=r.development,
    equations=r.equations,
    image=image,
  }

  if r.control_outputs then
    out.controls={}

    for i,control in pairs(control_or_controls or {}) do
      out.controls[i]=control
    end

    for i,s in pairs(r.control_outputs) do
      if s then
        out.controls[i]=assert(image[s],'Action exact-prefix participant control disappeared')
      end
    end
  else
    out.control=r.control_output and assert(
      image[r.control_output],
      'Action exact-prefix control disappeared'
    ) or control_or_controls
  end

  return out
end

function M.commit(ctx,x)
  local r

  if x.development or x.identity or x.prospective_world then
    r=x
  else
    r=M.materialise(ctx,x)
  end

  if r.identity then
    r.world=ctx.world
    r.live_states={}
    r.fiber_starts={}
    return r
  end

  if r.prospective_world then
    r.world=r.prospective_world
    r.control=r.prospective_control
    r.controls=r.prospective_controls
    r.live_states=r.live_states or {}
    r.fiber_starts=r.fiber_starts or {}
    return r
  end

  local world,image=W.advance(ctx.world,r.development,r.equations)
  r.world,r.image=world,image
  local live={}

  for protocol,byresource in pairs(r.state_outputs) do
    local out={}
    live[protocol]=out

    for resource,s in pairs(byresource) do
      out[resource]=assert(image[s],'Action state output disappeared at commit')
    end
  end

  r.live_states=live
  r.fiber_starts={}

  if r.control_outputs then
    r.controls={}

    for i,control in pairs(ctx.controls or {}) do
      r.controls[i]=control
    end

    for i,s in pairs(r.control_outputs) do
      if s then
        r.controls[i]=assert(image[s],'Action participant control output disappeared')
      end
    end
  elseif r.control_output then
    r.control=assert(image[r.control_output],'Action control output disappeared at commit')
  end

  return r
end

return M
