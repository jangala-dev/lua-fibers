local W=require('worlds')

local M={}

function M.new()
  local b=W.development_builder()
  local root=b:membrane(nil,'fibers.universe')
  b:finish()
  local mint=W.minter(root)
  local u={roles={},objects=setmetatable({}, {__mode='k'}),host=setmetatable({}, {__mode='k'}),lanes={}}

  function u:role(name)
    local p=self.roles[name]
    if not p then p=mint('fibers.'..name)
    self.roles[name]=p end
    return p
  end

  function u:object(x,name)
    local p=self.objects[x]
    if not p then p=mint(name or 'fibers.object')
    self.objects[x]=p
    self.host[p]={x} end
    return p
  end

  function u:lane(o,i)
    local x=self.lanes[o] or {}
    self.lanes[o]=x
    x[i]=x[i] or mint('fibers.lane')
    return x[i]
  end

  function u:value(x) local p=mint('fibers.value')
  self.host[p]={x}
  return p end

  function u:bind_value(p,x) assert(not self.host[p])
  self.host[p]={x} end

  function u:decode(p) local x=self.host[p]
  return x and x[1] end
  return u
end

return M
