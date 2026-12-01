-- Shared Linux reference-host fixture for standalone Fibers–Worlds examples.
-- Run from the fibers/ directory with tools/run-lua.
local Fibers = require('fibers')
local FFI = require('fibers.host.ffi_linux')

return function(fn)
  local host = FFI.new()
  local ok, err = pcall(function() Fibers.run(fn, {host = host}) end)
  local closed, close_err = pcall(function() assert(host:close()) end)
  if not ok then error(err, 0) end
  if not closed then error(close_err, 0) end
end
