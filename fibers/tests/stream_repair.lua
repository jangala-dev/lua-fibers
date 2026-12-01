-- Adversarial regressions for ByteFlow sections and buffered Stream adapters.
local fibers=require('fibers')
local Op=require('fibers.op')
local Flow=require('fibers.byteflow')
local Stream=require('fibers.stream')
local perform=fibers.perform
local n=0
local function eq(actual,wanted)
  n=n+1
  assert(actual==wanted,tostring(actual)..' ~= '..tostring(wanted))
end
local function unavailable(op)
  return perform(op:or_else(Op.always('unavailable')))
end

fibers.run(function()
  local f=Flow.new({capacity=2,max_capacity=16})
  eq(perform(f:write_op('abcdef')),6)
  local observations=perform(Op.each({
    f:peek_exactly_op(2),f:peek_exactly_op(4),f:stats_op(),
  }))
  eq(observations[1][1],'ab')
  eq(observations[2][1],'abcd')
  eq(observations[3][1],6)
  local joint=perform(Op.together({
    f:peek_exactly_op(3),f:read_exactly_op(2),f:peek_exactly_op(6),
  }))
  eq(joint[1][1],'abc')
  eq(joint[2][1],'ab')
  eq(joint[3][1],'abcdef')
  eq(perform(f:read_exactly_op(4)),'cdef')
  local empty=perform(Op.each({f:empty_op(),f:stats_op()}))
  eq(empty[1][1],true)
  eq(empty[2][1],0)
  local jointwrite=perform(Op.together({
    f:write_op('xyz'),f:peek_exactly_op(2),f:peek_exactly_op(3),
  }))
  eq(jointwrite[1][1],3)
  eq(jointwrite[2][1],'xy')
  eq(jointwrite[3][1],'xyz')
  eq(perform(f:read_exactly_op(3)),'xyz')
  eq(unavailable(Op.each({f:write_op('a'),f:peek_exactly_op(1)})),'unavailable')
  eq(perform(f:write_op('ABC')),3)
  local same=f:peek_exactly_op(1)
  local repeated=perform(Op.together({same,same}))
  eq(repeated[1][1],'A')
  eq(repeated[2][1],'A')
  eq(unavailable(Op.together({f:read_some_op(1),f:read_some_op(1)})),'unavailable')
  eq(perform(f:read_exactly_op(3)),'ABC')
  local failed=perform(Op.together({f:peek_exactly_op(1),f:peek_exactly_op(2)}):or_else(Op.always('insufficient')))
  eq(failed,'insufficient')
  local closed=Flow.new({capacity=2,max_capacity=2})
  local closing=perform(Op.together({
    closed:shutdown_write_op(),closed:peek_exactly_op(1),
    closed:read_until_op('\n',{max=2}),
  }))
  eq(closing[1][1],true)
  eq(closing[2][1],nil)
  eq(closing[2][2],'eof')
  eq(closing[3][1],nil)
  eq(closing[3][2],'eof')
end)

-- TX pump must split the written chunk to the underlying Stream's bound.
fibers.run(function(scope)
  local raw,peer=Stream.memory_pair(scope,{capacity=2,max_capacity=2})
  local wrapper=Stream.buffered(scope,raw,{
    chunk=4,capacity=4,max_capacity=16,read=false,write=true,end_write='none',
  })
  local reader=perform(scope:spawn_op(function()
    eq(peer:read_exactly(2),'ab')
    eq(peer:read_exactly(2),'cd')
    eq(peer:read_exactly(2),'ef')
  end))
  eq(perform(wrapper:write_op('abcdef')),6)
  eq(wrapper:flush(),true)
  reader:await()
  eq(wrapper:close(scope),true)
end)

-- A raw Stream may write fewer bytes than it was offered.
fibers.run(function(scope)
  local raw,peer=Stream.memory_pair(scope,{capacity=2,max_capacity=2})
  local original=raw.write_op
  raw.write_op=function(self,bytes)
    return original(self,bytes:sub(1,1))
  end
  local wrapper=Stream.buffered(scope,raw,{
    chunk=4,capacity=4,max_capacity=16,read=false,write=true,end_write='none',
  })
  local reader=perform(scope:spawn_op(function()
    local parts={}
    for i=1,4 do parts[i]=peer:read_exactly(1) end
    eq(table.concat(parts),'wxyz')
  end))
  eq(wrapper:write_all('wxyz'),true)
  eq(wrapper:flush(),true)
  reader:await()
  eq(wrapper:close(scope),true)
end)

-- Buffered Files may only be directional until shared cursor coordination exists.
local File=require('fibers.file')
local FFI=require('fibers.host.ffi_linux')
local host=FFI.new()
local path=os.tmpname()..'-stream-repair'
os.remove(path)
local ok,reason=pcall(function()
  fibers.run(function(scope)
    local file=assert(File.open(scope,path,'w+'))
    local allowed,error_message=pcall(function()
      Stream.buffered_op(scope,file,{chunk=4})
    end)
    eq(allowed,false)
    assert(tostring(error_message):find('duplex File',1,true))
    eq(perform(scope:owns_op(file)),true)
    local bad_end=pcall(function()
      Stream.buffered_op(scope,file,{read=false,write=true,end_write='shutdown'})
    end)
    eq(bad_end,false)
    local output=Stream.buffered(scope,file,{
      chunk=4,capacity=4,max_capacity=16,read=false,write=true,
    })
    eq(output:write_all('abcd'),true)
    eq(output:flush(),true)
    eq(output:close(scope),true)
  end,{host=host})
end)
local host_closed,host_error=pcall(function() assert(host:close()) end)
os.remove(path)
if not ok then error(reason,0) end
if not host_closed then error(host_error,0) end
print('stream repair:',n,'assertions')
