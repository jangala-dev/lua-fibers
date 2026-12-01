-- File remains an ordinary Stream; byte buffering adds transactional line reads.
package.path='src/?.lua;src/?/init.lua;'..package.path
local fibers=require('fibers')
local Stream=require('fibers.stream')
local File=require('fibers.file')
local FFI=require('fibers.host.ffi_linux')
local host=FFI.new()
local path=os.tmpname()..'-fibers-buffered-example'
os.remove(path)
local ok,err=pcall(function()
  fibers.run(function(scope)
    local raw=assert(File.open(scope,path,'w'))
    local output=Stream.buffered(scope,raw,{read=false,write=true,
      end_write='none',chunk=16,capacity=16,max_capacity=256})
    assert(output:write_all('first\nsecond\n'))
    assert(output:close(scope))
    local source=assert(File.open(scope,path,'r'))
    local input=Stream.buffered(scope,source,{read=true,write=false,
      chunk=5,capacity=8,max_capacity=256})
    assert(input:read_line()=='first')
    assert(input:read_line()=='second')
    assert(input:read()=='' )
    assert(input:close(scope))
  end,{host=host})
end)
local closed,cerr=pcall(function()assert(host:close())end)
os.remove(path)
if not ok then error(err,0) end
if not closed then error(cerr,0) end
print('PASS buffered File')
