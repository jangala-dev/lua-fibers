-- Behavioural port of the pre-Worlds common Stream/file/socket I/O contract.
-- A byte-copying consumer works unchanged for File and Socket.  Old File
-- Flow/driver and socket reactor tests are not implementation targets.
package.path='./src/?.lua;./src/?/init.lua;'..package.path
local fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local File=require('fibers.file')
local Socket=require('fibers.socket')
local FFI=require('fibers.host.ffi_linux')
local perform=fibers.perform
local n=0
local function eq(a,b,msg) n=n+1; assert(a==b,msg or (tostring(a)..' ~= '..tostring(b))) end
local function ok(v,msg) n=n+1; assert(v,msg or 'expected truthy') end
local function copy_stream(source,target,chunk_size)
  local total=0
  while true do
    local data,err=source:read(chunk_size)
    if data==nil then return nil,err end
    if data=='' then return total end
    local yes,why=target:write_all(data)
    if not yes then return nil,why end
    total=total+#data
  end
end
local from_path=os.tmpname()..'-fibers-source'
local to_path=os.tmpname()..'-fibers-sink'
os.remove(from_path);os.remove(to_path)
local host=FFI.new()
local success,err=pcall(function()
  fibers.run(function()
    local owner=perform(Scope.new_op())
    local source=assert(File.open(owner,from_path,'w+'))
    local sink=assert(File.open(owner,to_path,'w+'))
    local payload=string.rep('ab12\000cd\255',401)..'end'
    eq(source:write_all(payload),true)
    eq(source:seek('set',0),0)
    local listener,port=perform(Socket.listen_op(owner,0,8)); ok(listener); ok(port>0)
    local service=perform(owner:spawn_op(function(work)
      local peer,e=listener:accept(work);assert(peer,e)
      local sent,why=copy_stream(source,peer,257)
      assert(sent,why)
      assert(peer:shutdown('write'))
      assert(peer:close(work))
      return sent
    end))
    local client=assert(Socket.connect(owner,port))
    local received,why=copy_stream(client,sink,113)
    assert(received,why)
    eq(received,#payload)
    local done,sent=perform(service:take_outcome_op())
    ok(done);eq(sent,#payload)
    eq(sink:stat().size,#payload)
    eq(sink:seek('set',0),0)
    local reconstructed={}
    while true do
      local bytes=assert(sink:read(521))
      if bytes=='' then break end
      reconstructed[#reconstructed+1]=bytes
    end
    eq(table.concat(reconstructed),payload)
    assert(client:close(owner))
    assert(source:close(owner))
    assert(sink:close(owner))
    assert(listener:close(owner))
    ok(perform(owner:seal_op())); ok(perform(owner:settle_op()))
  end,{host=host})
end)
local closed,close_err=pcall(function()assert(host:close())end)
os.remove(from_path);os.remove(to_path)
if not success then error(err,0) end
if not closed then error(close_err,0) end
print('PASS historical Stream workload',n,'assertions')
