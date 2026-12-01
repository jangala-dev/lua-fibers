-- Mechanical direct twins for one-commit _op methods.
-- Direct calls add no law: x:foo(...) is exactly perform(x:foo_op(...)).
local perform=require('fibers.perform')
local M={}

function M.install(class,names)
  for _,name in ipairs(names) do
    local op_name=name..'_op'
    class[name]=function(self,...)
      return perform(self[op_name](self,...))
    end
  end
  return class
end

function M.install_static(target,names)
  for _,name in ipairs(names) do
    local op_name=name..'_op'
    target[name]=function(...)
      return perform(target[op_name](...))
    end
  end
  return target
end

return M
