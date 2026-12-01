-- Small native-0.6 test helpers for algebra-law cases. This is not a Worlds
-- implementation or compatibility facade: every judgement delegates directly
-- to the public 0.6 API.
local W=require('worlds')
local A={}

local function equations(links)
  local out={}
  for _,e in ipairs(links or {}) do
    out[#out+1]={from=e.from or e.left or e[1],to=e.to or e.right or e[2]}
  end
  return out
end

local function part_images(parts,flat)
  local imgs={}
  for i,g in ipairs(parts) do
    local x={membranes={},points={},strands={},faces={}}
    imgs[i]=x
    for _,m in ipairs(g:membranes()) do x.membranes[m]=flat[m] end
    for _,p in ipairs(g:points()) do x.points[p]=flat[p] end
    for _,s in ipairs(g:strands()) do x.strands[s]=flat[s] end
    for _,f in ipairs(g:faces()) do x.faces[f]=flat[f] end
  end
  return imgs
end

function A.close(parts,links)
  local g,flat,meta=W.join(parts,equations(links))
  return g,part_images(parts,flat),meta
end

function A.tensor(parts)
  local g,flat,meta=W.join(parts,{})
  return g,part_images(parts,flat),meta
end

function A.cut(left,right,links)
  local g,img,meta=A.close({left,right},links)
  return g,{left=img[1],right=img[2]},meta
end

local B={}; B.__index=B
function A.boundary(g) return setmetatable({geom=g},B) end
function B:contains(s) return self.geom:owns_strand(s) and self.geom:is_terminal(s) end
function B:size() return #self.geom:egress() end
function B:offers() return self.geom:egress() end

local function seeds(ctx)
  local out={}
  for p,w in pairs((ctx and ctx.strands) or {}) do out[#out+1]={from=w,to=p} end
  return out
end

function A.one(boundary,pattern,ctx,budget)
  local q=W.solve(boundary.geom,pattern,seeds(ctx))
  while true do
    local k,x=q:step(budget or math.huge)
    if k=='yes' then return {boundary=boundary,pattern=pattern,eqs=x}
    elseif k=='done' or k=='no' then return nil
    elseif k~='more' then error('unexpected solve result '..tostring(k),2) end
  end
end

function A.commit(w)
  local parts={w.boundary.geom,w.pattern}
  local g,flat=W.join(parts,w.eqs)
  w.boundary.geom=g
  local img=part_images(parts,flat)[2]
  local out={membranes=img.membranes,points=img.points,strands={},faces=img.faces}
  for _,s in ipairs(w.pattern:egress()) do
    if w.pattern:producer(s) then out.strands[s]=img.strands[s] end
  end
  return w.boundary,out
end

function A.is_point(x) return W.kind(x)=='point' end
return A
