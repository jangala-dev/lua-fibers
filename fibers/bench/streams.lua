-- Diagnostic CPU and allocation samples. No wall-clock release thresholds.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Flow=require('fibers.byteflow')
local Stream=require('fibers.stream')
local perform=fibers.perform
local iterations=tonumber(arg[1]) or 50
assert(iterations>=1 and iterations%1==0 and iterations<=10000)
local payload=string.rep('x',128)
local function sample(name,fn)
  collectgarbage('collect')
  local before=collectgarbage('count')
  local start=os.clock()
  fn()
  local elapsed=os.clock()-start
  collectgarbage('collect')
  local after=collectgarbage('count')
  print(name,iterations*#payload,'bytes',string.format('%.5f',elapsed),
    'cpu seconds',string.format('%.1f',after-before),'KiB retained delta')
end
sample('ByteFlow',function()
  fibers.run(function()
    local flow=Flow.new({capacity=256,max_capacity=256})
    for _=1,iterations do
      assert(perform(flow:write_op(payload))==#payload)
      assert(perform(flow:read_exactly_op(#payload))==payload)
    end
  end)
end)
sample('Memory Stream',function()
  fibers.run(function(scope)
    local a,b=Stream.memory_pair(scope,{capacity=256,max_capacity=256})
    for _=1,iterations do
      assert(perform(a:write_op(payload))==#payload)
      assert(perform(b:read_exactly_op(#payload))==payload)
    end
  end)
end)
sample('Buffered Stream',function()
  fibers.run(function(scope)
    local a,b=Stream.memory_pair(scope,{capacity=8192,max_capacity=8192})
    local buffered=Stream.buffered(scope,a,{chunk=128,capacity=256,max_capacity=8192,
      read=false,write=true,end_write='none'})
    local reader=perform(scope:spawn_op(function()
      for _=1,iterations do assert(b:read_exactly(#payload)==payload) end
    end))
    for _=1,iterations do assert(buffered:write_all(payload)) end
    assert(buffered:flush())
    reader:await()
    assert(buffered:close(scope))
  end)
end)
