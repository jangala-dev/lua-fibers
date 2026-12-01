local Op=require('fibers.op')
local Runtime=require('fibers.runtime')
local Stream=require('fibers.stream')
local Direct=require('fibers.internal.direct')

local M={}
local Turn={state_transient=true}
local File={}

function Turn.initial_state() return {} end

function Turn.may_support() return false end

-- A file position or file-content observation is a serial host turn, not a
-- transactionally observable byte value. Multiple unordered turns on one file
-- cannot be admitted together, even if the same Op object is reused.

function Turn.complete_section(_,parent,actions,emit)
  if #actions~=1 then return end
  return emit(parent,{[actions[1]]={n=1,true}},{})
end

local function describe_turn(op)
  return {protocol=Turn,resource=op.file,kind='turn'}
end

File.__index=File
setmetatable(File,{__index=Stream})

local modes={
  r={read=true},
  ['r+']={read=true,write=true},
  w={write=true,create=true,truncate=true},
  ['w+']={read=true,write=true,create=true,truncate=true},
  a={write=true,create=true,append=true},
  ['a+']={read=true,write=true,create=true,append=true},
}

local function specification(path,mode,options)
  assert(type(path)=='string' and path~='' and not path:find('\0',1,true),
    'File path must be a non-empty string without NUL')
  mode=mode or 'r'
  assert(modes[mode],'unsupported File mode')
  options=options or {}
  assert(type(options)=='table','File options must be a table')
  for key in pairs(options) do
    assert(key=='exclusive' or key=='permissions','unknown File option '..tostring(key))
  end
  local spec={}
  for key,value in pairs(modes[mode]) do spec[key]=value end
  if options.exclusive~=nil then
    assert(type(options.exclusive)=='boolean','File exclusive option must be a boolean')
    assert(not options.exclusive or spec.create,'exclusive File open requires a creating mode')
    spec.exclusive=options.exclusive
  end
  local permissions=options.permissions==nil and 438 or options.permissions
  assert(type(permissions)=='number' and permissions%1==0 and permissions>=0 and permissions<=511,
    'File permissions must be an integer in 0..511')
  spec.permissions=permissions
  return spec
end

local function host()
  local rt=Runtime.current()
  local h=rt and rt.opts and rt.opts.host
  assert(h and h.open_file,'File requires a file-capable Fibers host')
  return h
end

local function abandon(scope,file)
  local ok,err=scope:retire(file,'file open failed')
  if not ok then error(err,0) end
end

function M.open_op(scope,path,mode,options)
  local spec=specification(path,mode,options)
  local h=host()
  local file=setmetatable({_host=h,_handle=nil},File)
  return scope:admit_op(file,Stream._cleanup):wrap(function()
    local handle,err=h:open_file(path,spec)
    if not handle then abandon(scope,file)
    return nil,err end
    file._handle=handle
    return file
  end)
end

local function turn(self)
  return Op._protocol(nil,{file=self,action=describe_turn})
end

local function handle(self)
  if self._handle==nil then return nil,'file is not open' end
  return self._handle
end

function File:read_op(n)
  n=n or 65536
  assert(type(n)=='number' and n%1==0 and n>0,
    'File read_op expects a positive byte count')
  n=math.min(n,65536)
  local h,e=handle(self)
  if not h then return Op.always(nil,e) end
  return turn(self):wrap(function() return self._host:read(h,n) end)
end

function File:write_op(data)
  assert(type(data)=='string','File write_op expects a string')
  if #data==0 then return Op.always(0) end
  local h,e=handle(self)
  if not h then return Op.always(nil,e) end
  local payload=data:sub(1,65536)
  return turn(self):wrap(function() return self._host:write(h,payload) end)
end

function File:seek_op(whence,offset)
  whence=whence or 'cur'
  offset=offset or 0
  assert(whence=='set' or whence=='cur' or whence=='end','File seek expects set, cur or end')
  assert(type(offset)=='number' and offset%1==0 and math.abs(offset)<=9007199254740991,
    'File seek offset must be an exact integer')
  local h,e=handle(self)
  if not h then return Op.always(nil,e) end
  return turn(self):wrap(function() return self._host:file_seek(h,whence,offset) end)
end

function File:stat_op()
  local h,e=handle(self)
  if not h then return Op.always(nil,e) end
  return turn(self):wrap(function() return self._host:file_stat(h) end)
end

function File:sync_op()
  local h,e=handle(self)
  if not h then return Op.always(nil,e) end
  return turn(self):wrap(function() return self._host:file_sync(h) end)
end

function File:shutdown_op()
  return Op.always(nil,'file shutdown is not supported')
end

function File:offer_op(owner,target,terms)
  return owner:offer_op(self,target,terms)
end

function File:close(scope,reason)
  return scope:retire(self,reason or 'file close')
end

function File:label(s)
  self.name=s
  return self
end

Direct.install(File,{'seek','stat','sync'})
Direct.install_static(M,{'open'})
M.File=File
return M
