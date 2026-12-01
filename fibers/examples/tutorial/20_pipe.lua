-- A child process's stdout is an independently accountable Stream/pipe.
-- Unlike old Fibers, File does not itself construct pipes.
local run=require('examples.support.run')
local Process=require('fibers.process')
local Bytes=require('examples.support.bytes')
run(function(scope)
  local process=assert(Process.spawn(scope,{'/bin/sh','-c','printf "pipe bytes"'},
    {stdout='pipe'}))
  local stdout=assert(process:stdout())
  assert(Bytes.to_eof(stdout)=='pipe bytes')
  assert(Process.succeeded(process:wait()))
  assert(stdout:close(scope))
  assert(process:close(scope))
end)
print('20 accountable process pipe: ok')
