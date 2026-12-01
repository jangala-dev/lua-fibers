-- Private execution context shared by the one perform boundary and Runtime.
-- A Fibers execution may yield only the PERFORM token plus one Op.
local M={}

local CURRENT_RUNTIME
local CURRENT_FIBER
local PERFORM={}

M.PERFORM=PERFORM

M.current=function()
  return CURRENT_RUNTIME,CURRENT_FIBER
end

M.current_scope=function()
  return CURRENT_FIBER and CURRENT_FIBER.scope or nil
end

M.set_scope=function(scope)
  assert(CURRENT_FIBER,'scope context requires a running fiber')
  local previous=CURRENT_FIBER.scope
  CURRENT_FIBER.scope=scope
  return previous
end

M.enter=function(runtime,fiber)
  local previous_runtime,previous_fiber=CURRENT_RUNTIME,CURRENT_FIBER
  CURRENT_RUNTIME,CURRENT_FIBER=runtime,fiber
  return previous_runtime,previous_fiber
end

M.leave=function(runtime,fiber)
  CURRENT_RUNTIME,CURRENT_FIBER=runtime,fiber
end

return M
