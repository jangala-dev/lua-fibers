local fibers=require('fibers')
local Stream=require('fibers.stream')
local Op=require('fibers.op')
local perform=fibers.perform
local n=0
local function eq(a,b)
  n=n+1
  assert(a==b,tostring(a)..' != '..tostring(b))
end
local function ok(x)
  n=n+1
  assert(x)
end
fibers.run(function(scope)
  local raw,peer=Stream.memory_pair(scope,{capacity=16,max_capacity=1024})
  local buffered=Stream.buffered(scope,raw,{chunk=4,capacity=4,max_capacity=128})
  ok(perform(scope:owns_op(buffered)))
  eq(perform(scope:owns_op(raw)),false)
  eq(peer:write_all('abc\r\ndef\n'),true)
  eq(perform(buffered:read_until_op('\r\n')),'abc')
  eq(perform(buffered:read_line_op()),'def')
  eq(perform(buffered:write_op('pong\n')),5)
  eq(buffered:flush(),true)
  eq(perform(peer:read_exactly_op(5)),'pong\n')
  eq(buffered:write_all('xyz'),true)
  eq(buffered:flush(),true)
  eq(perform(peer:read_exactly_op(3)),'xyz')
  ok(buffered:close(scope))
  ok(perform(scope:owns_op(peer)))
  eq(perform(scope:owns_op(buffered)),false)
end)
-- Losing construction does not transfer the underlying handle or start pumps.
fibers.run(function(scope)
  local raw,peer=Stream.memory_pair(scope,{capacity=8,max_capacity=16})
  eq(perform(Op.always('preferred'):or_else(Stream.buffered_op(scope,raw))),
    'preferred')
  ok(perform(scope:owns_op(raw)))
  eq(perform(raw:write_op('still raw')),9)
  eq(perform(peer:read_exactly_op(9)),'still raw')
end)
print('buffered:',n)

local FFI=require('fibers.host.ffi_linux')
local host=FFI.new()
local path=os.tmpname()..'-fibers-buffer'
os.remove(path)
local success,why=pcall(function()
  fibers.run(function(scope)
    local File=require('fibers.file')
    local plain=assert(File.open(scope,path,'w+'))
    local wrapper=Stream.buffered(scope,plain,{chunk=8,capacity=8,max_capacity=128,
      read=false,write=true})
    eq(wrapper:write_all('one\ntwo\n'),true)
    eq(wrapper:flush(),true)
    ok(wrapper:close(scope))
    local read=assert(File.open(scope,path,'r'))
    local input=Stream.buffered(scope,read,{chunk=3,capacity=4,max_capacity=128,
      read=true,write=false})
    eq(perform(input:read_line_op()),'one')
    eq(perform(input:read_line_op()),'two')
    eq(perform(input:read_op(8)),'')
    ok(input:close(scope))
  end,{host=host})
end)
local closed,close_error=pcall(function() assert(host:close()) end)
os.remove(path)
if not success then error(why,0) end
if not closed then error(close_error,0) end
print('buffered host:',n)

-- A real TCP stream is buffered without losing the Stream or custody laws.
local Socket=require('fibers.socket')
local host2=FFI.new()
local succeeded,problem=pcall(function()
  fibers.run(function(scope)
    local listener,port=perform(Socket.listen_op(scope,0,8))
    ok(listener)
    local server=perform(scope:spawn_op(function(work)
      local plain=assert(listener:accept(work))
      local buffered=Stream.buffered(work,plain,{chunk=3,capacity=4,max_capacity=128})
      eq(perform(buffered:read_line_op()),'request')
      eq(buffered:write_all('response\n'),true)
      ok(buffered:close(work))
    end))
    local client=assert(Socket.connect(scope,port))
    eq(client:write_all('request\n'),true)
    eq(client:shutdown('write'),true)
    local bytes={}
    while true do
      local part=assert(client:read(9))
      if part=='' then break end
      bytes[#bytes+1]=part
    end
    eq(table.concat(bytes),'response\n')
    eq(perform(server:take_outcome_op()),true)
    ok(client:close(scope))
    ok(listener:close(scope))
  end,{host=host2})
end)
local host2_closed,host2_error=pcall(function()assert(host2:close()) end)
if not succeeded then error(problem,0) end
if not host2_closed then error(host2_error,0) end
print('buffered socket:',n)

fibers.run(function(scope)
  local raw,peer=Stream.memory_pair(scope,{capacity=1,max_capacity=1})
  local buffered=Stream.buffered(scope,raw,{chunk=1,capacity=1,max_capacity=32})
  ok(perform(buffered:write_op('a')))
  ok(buffered:abort(scope))
  eq(perform(scope:owns_op(buffered)),false)
  ok(perform(scope:owns_op(peer)))
end)
print('buffered abort:',n)

-- Failure while draining must not masquerade as a successful flush or close.
local completed,fail_reason=pcall(function()
  fibers.run(function(scope)
    local raw,peer=Stream.memory_pair(scope,{capacity=2,max_capacity=2})
    raw.write_op=function() return Op.always(nil,'injected buffered write failure') end
    local buffered=Stream.buffered(scope,raw,{chunk=2,capacity=2,max_capacity=16})
    eq(perform(buffered:write_op('bad')),3)
    local accepted,why=buffered:flush()
    eq(accepted,nil)
    eq(why,'injected buffered write failure')
    eq(perform(scope:owns_op(buffered)),true)
  end)
end)
eq(completed,false)
ok(tostring(fail_reason):find('injected buffered write failure',1,true))
print('buffered failure:',n)

-- Directional buffers preserve the common Stream contract for Process pipes.
local Process=require('fibers.process')
local phost=FFI.new()
local pgood,pwhy=pcall(function()
  fibers.run(function(scope)
    local proc=assert(Process.spawn(scope,{'/bin/cat'},{stdin='pipe',stdout='pipe'}))
    local input=Stream.buffered(scope,proc:stdin(),{
      read=false,write=true,end_write='close',chunk=4,capacity=4,max_capacity=64,
    })
    local output=Stream.buffered(scope,proc:stdout(),{
      read=true,write=false,chunk=4,capacity=4,max_capacity=64,
    })
    local nope,why=perform(input:read_op(1))
    eq(nope,nil);eq(why,'read side unavailable')
    eq(input:write_all('pipe one\npipe two\n'),true)
    ok(input:close(scope))
    eq(output:read_line(),'pipe one')
    eq(output:read_line(),'pipe two')
    eq(output:read(16),'')
    ok(output:close(scope))
    ok(Process.succeeded(proc:wait()))
    ok(proc:close(scope))
  end,{host=phost})
end)
local phost_closed,pclose_error=pcall(function()assert(phost:close())end)
if not pgood then error(pwhy,0) end
if not phost_closed then error(pclose_error,0) end
print('buffered Process:',n)
