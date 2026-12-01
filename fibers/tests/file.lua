local fibers=require('fibers')
local Op=require('fibers.op')
local Scope=require('fibers.scope')
local Stream=require('fibers.stream')
local File=require('fibers.file')
local FFI=require('fibers.host.ffi_linux')
local perform=fibers.perform

local n=0
local function ok(value,message) n=n+1
  assert(value,message or 'expected true') end
local function eq(actual,expected,message) n=n+1
  assert(actual==expected,message or (tostring(actual)..' ~= '..tostring(expected))) end

local function with_host(fn)
  local h=FFI.new()
  local pass,err=pcall(fn,h)
  local closed,close_error=pcall(function() assert(h:close()) end)
  if not pass then error(err,0) end
  if not closed then error(close_error,0) end
end

local function settle(scope)
  perform(scope:seal_op())
  ok(perform(scope:settle_op()))
end

local function new_path()
  local path=os.tmpname()..'-fibers-file'
  os.remove(path)
  return path
end

-- Admission is a transaction; the losing branch never touches the filesystem.
with_host(function(h)
  local calls=0
  local open=h.open_file
  h.open_file=function(self,...) calls=calls+1
    return open(self,...) end
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local path=new_path()
    eq(perform(Op.always('won'):or_else(File.open_op(scope,path,'w'))),'won')
    eq(calls,0)
    eq(io.open(path,'rb'),nil)
    settle(scope)
  end,{host=h})
end)

-- A failed host open returns an error and retires the provisional responsibility.
with_host(function(h)
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local file,err=File.open(scope,'/definitely/no/such/fibers/directory/file','r')
    eq(file,nil)
    ok(type(err)=='string' and err:find('open:',1,true))
    settle(scope)
  end,{host=h})
end)

-- A File is a Stream, with bounded unbuffered reads, writes, cursor controls and EOF.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local file=assert(File.open(scope,path,'w+'))
    ok(getmetatable(file)==File.File)
    ok(perform(scope:owns_op(file)))
    local bytes=string.rep('z',65536)..'q'
    ok(file:write_all(bytes))
    eq(file:stat().size,#bytes)
    eq(file:seek('set',0),0)
    local function read_from(stream) return stream:read(70000) end
    eq(read_from(file),string.rep('z',65536))
    eq(file:read(1),'q')
    eq(file:read(1),'')
    eq(file:seek('cur',-1),65536)
    eq(file:read(1),'q')
    ok(file:sync())
    ok(file:close(scope))
    eq(file:read(1),nil)
    eq(perform(scope:owns_op(file)),false)
    settle(scope)
  end,{host=h})
  os.remove(path)
end)

-- Same-cursor unordered operations must not acquire an order from lane enumeration.
with_host(function(h)
  local path=new_path()
  local writes=0
  local raw=h.write
  h.write=function(self,...)
    writes=writes+1
    return raw(self,...)
  end
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local file=assert(File.open(scope,path,'w+'))
    local chosen=perform(Op.together({file:write_op('a'),file:write_op('b')}):or_else(Op.always('blocked')))
    eq(chosen,'blocked')
    local reused=file:write_op('x')
    eq(perform(Op.together({reused,reused}):or_else(Op.always('blocked'))),'blocked')
    eq(writes,0)
    ok(file:write_all('ab'))
    eq(file:seek('set',0),0)
    eq(file:read(2),'ab')
    ok(file:close(scope))
    settle(scope)
  end,{host=h})
  os.remove(path)
end)

-- Distinct File objects can be used in one joint transaction.
with_host(function(h)
  local a,b=new_path(),new_path()
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local first=assert(File.open(scope,a,'w+'))
    local second=assert(File.open(scope,b,'w+'))
    local rows=perform(Op.together({first:write_op('one'),second:write_op('two')}))
    eq(rows[1][1],3)
    eq(rows[2][1],3)
    eq(first:seek('set',0),0)
    eq(second:seek('set',0),0)
    eq(first:read(3),'one')
    eq(second:read(3),'two')
    assert(first:close(scope))
    assert(second:close(scope))
    settle(scope)
  end,{host=h})
  os.remove(a)
  os.remove(b)
end)

-- Losing a read candidate neither advances the offset nor makes a host call.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local file=assert(File.open(scope,path,'w+'))
    ok(file:write_all('remaining'))
    eq(file:seek('set',0),0)
    local calls=0
    local raw=h.read
    h.read=function(self,...)
      calls=calls+1
      return raw(self,...)
    end
    eq(perform(Op.always('won'):or_else(file:read_op(1))),'won')
    eq(calls,0)
    eq(file:read(9),'remaining')
    assert(file:close(scope))
    settle(scope)
  end,{host=h})
  os.remove(path)
end)

-- Separate Tasks may share a File's Stream behaviour without a per-read Task or driver.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local root=perform(Scope.new_op())
    local file=assert(File.open(root,path,'w+'))
    ok(file:write_all('AB'))
    eq(file:seek('set',0),0)
    local left=perform(root:spawn_op(function() return file:read(1) end))
    local right=perform(root:spawn_op(function() return file:read(1) end))
    local lok,lval=perform(left:take_outcome_op())
    local rok,rval=perform(right:take_outcome_op())
    ok(lok)
    ok(rok)
    ok((lval=='A' and rval=='B') or (lval=='B' and rval=='A'))
    assert(file:close(root))
    settle(root)
  end,{host=h})
  os.remove(path)
end)

-- Host errors are reported by the bounded attempt that caused them.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local file=assert(File.open(scope,path,'w+'))
    local raw=h.write
    h.write=function() return nil,'injected write failure' end
    local result,err=file:write_some('x')
    eq(result,nil)
    eq(err,'injected write failure')
    h.write=raw
    ok(file:write_all('ok'))
    assert(file:close(scope))
    settle(scope)
  end,{host=h})
  os.remove(path)
end)

-- Close failure preserves ownership, permitting negotiated recovery handover.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local original=perform(Scope.new_op())
    local recovery=perform(Scope.new_op())
    local file=assert(File.open(original,path,'w'))
    local raw=h.close_fd
    local fail_once=true
    h.close_fd=function(self,handle)
      if fail_once then fail_once=false
        return nil,'injected close failure' end
      return raw(self,handle)
    end
    local closed,err=file:close(original)
    eq(closed,nil)
    ok(err:find('injected close failure',1,true))
    ok(perform(original:owns_op(file)))
    local rows=perform(Op.together({
      original:offer_op(file,recovery,{purpose='cleanup'}),
      recovery:accept_op(function(x) return x.item==file end),
    }))
    ok(rows[1][1])
    eq(rows[2][1].item,file)
    eq(perform(original:owns_op(file)),false)
    ok(perform(recovery:owns_op(file)))
    ok(file:close(recovery))
    settle(original)
    settle(recovery)
  end,{host=h})
  os.remove(path)
end)

-- Body completion and complete outcome remain distinct while File custody persists.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local root=perform(Scope.new_op())
    local work,file
    local task=perform(root:spawn_op(function(w)
      work=w
      file=assert(File.open(w,path,'w'))
      return 'body finished'
    end))
    local body,value=perform(task:body_result_op())
    ok(body)
    eq(value,'body finished')
    eq(perform(task:outcome_op():map(function() return 'done' end):or_else(Op.always('pending'))),'pending')
    ok(perform(work:owns_op(file)))
    ok(file:close(work))
    local done,result=perform(task:take_outcome_op())
    ok(done)
    eq(result,'body finished')
    settle(root)
  end,{host=h})
  os.remove(path)
end)

-- Open mode and options remain host-neutral, and append does not erase data.
with_host(function(h)
  local path=new_path()
  fibers.run(function()
    local scope=perform(Scope.new_op())
    local a=assert(File.open(scope,path,'w',{exclusive=true,permissions=384}))
    ok(a:write_all('a'))
    assert(a:close(scope))
    local existing,err=File.open(scope,path,'w',{exclusive=true})
    eq(existing,nil)
    ok(err:find('open:',1,true))
    local b=assert(File.open(scope,path,'a+'))
    ok(b:write_all('b'))
    eq(b:seek('set',0),0)
    eq(b:read(2),'ab')
    assert(b:close(scope))
    settle(scope)
  end,{host=h})
  os.remove(path)
end)

print('PASS file',n,'assertions')
