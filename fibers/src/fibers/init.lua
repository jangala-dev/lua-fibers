local R=require('fibers.runtime')
local Scope=require('fibers.scope')
local Execution=require('fibers.execution')
local perform=require('fibers.perform')
local Timer=require('fibers.timer')
local unpack=table.unpack or unpack

local M={perform=perform,Scope=Scope,Host=require('fibers.host'),Timer=Timer}

local function pack(...) return {n=select('#',...),...} end

local function scope_args(a,b)
  local fn,opts
  if type(a)=='function' then fn,opts=a,b else opts,fn=a,b end
  if type(fn)~='function' then error('fibers.scope expects a function',3) end
  if opts==nil then opts={} end
  if type(opts)~='table' then error('fibers.scope options must be a table or nil',3) end
  for key in pairs(opts) do
    if key~='label' and key~='recovery_scope' then error('unknown fibers.scope option '..tostring(key),3) end
  end
  if opts.label~=nil and (type(opts.label)~='string' or opts.label=='') then
    error('fibers.scope label must be a non-empty string',3)
  end
  if opts.recovery_scope~=nil and not Scope.is(opts.recovery_scope) then
    error('fibers.scope recovery_scope must be a Scope',3)
  end
  return fn,opts
end

local function run_scope(fn,opts)
  local scope=perform(Scope.new_op())
  if opts.label then scope:label(opts.label) end
  local previous=Execution.set_scope(scope)
  local values=pack(pcall(fn,scope))
  local finished=pack(pcall(function()
    perform(scope:seal_op())
    return Scope._finish(scope,not values[1],opts.recovery_scope,false)
  end))
  Execution.set_scope(previous)
  if not finished[1] then error(finished[2],0) end
  if not values[1] then
    local reason=tostring(values[2])
    if #finished[2]>0 then reason=reason..'; '..table.concat(finished[2],'; ') end
    error(reason,0)
  end
  if #finished[2]>0 then error(table.concat(finished[2],'; '),0) end
  return unpack(values,2,values.n)
end

function M.current_runtime() return R.current() end

function M.current_scope() return Execution.current_scope() end

function M.scope(a,b)
  local fn,opts=scope_args(a,b)
  if not R.current() then error('fibers.scope must be called from a running fiber',2) end
  return run_scope(fn,opts)
end

function M.spawn(fn,options)
  local scope=M.current_scope()
  if not scope then error('fibers.spawn requires a current scope',2) end
  return perform(scope:spawn_op(fn,options))
end

function M.run(fn,opt)
  if type(fn)~='function' then error('fibers.run expects a function',2) end
  opt=opt or {}
  if type(opt)~='table' then error('fibers.run options must be a table or nil',2) end
  for key in pairs(opt) do
    if key~='host' and key~='query_fuel' and key~='search_budget' and key~='label' then
      error('unknown fibers.run option '..tostring(key),2)
    end
  end
  if opt.label~=nil and (type(opt.label)~='string' or opt.label=='') then
    error('fibers.run label must be a non-empty string',2)
  end
  local rt=R.new(opt)
  local o=rt.opts
  assert((o.query_fuel or 1000)>0 and (o.search_budget or 1000)>0,'fibers.run requires positive search budgets')
  local root=rt:spawn_raw(function()
    return run_scope(fn,{label=opt.label or 'root'})
  end)
  while not root.returned do
    local st=rt:run()
    if root.returned then break end
    if st.tag~='found' and st.tag~='pending' and st.tag~='host' then
      local message='Fibers runtime became '..st.tag
      if st.tag=='quiescent' and rt.cleanup_blockers then
        for _,blocker in ipairs(rt.cleanup_blockers) do
          message=message..'; cleanup failed: '..blocker.reason
            ..' (custody unsettled in '..tostring(blocker.scope.name or blocker.scope)..')'
        end
      end
      error(message,2)
    end
  end
  return unpack(root.returned,1,root.returned.n)
end

return M
