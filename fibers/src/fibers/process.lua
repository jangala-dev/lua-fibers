local Op=require('fibers.op')
local Host=require('fibers.host')
local Runtime=require('fibers.runtime')
local Stream=require('fibers.stream')
local perform=require('fibers.perform')

local M={}
local Process={}
Process.__index=Process
local SIGNALS={hup=1,int=2,quit=3,kill=9,usr1=10,usr2=12,pipe=13,alrm=14,term=15,cont=18,stop=19}

local function signal_number(x)
  if type(x)=='number' and x>0 and x%1==0 then return x end
  if type(x)=='string' then local n=SIGNALS[x:lower():gsub('^sig','')]
  if n then return n end end
  error('invalid process signal '..tostring(x),3)
end

local function cleanup(self)
  local handle=self._handle
  if handle==nil then return true end
  local ok,err=self._host:close_process(handle)
  if not ok then error(err,0) end
  self._handle=nil
  return true
end

local function streams(proc)
  local out,seen={},{}

  local function add(stream) if stream and not seen[stream] then seen[stream]=true
  out[#out+1]=stream end end
  add(proc._stdin)
  add(proc._stdout)
  add(proc._stderr)
  return out
end

local function abandon(scope,proc,why)
  for _,stream in ipairs(streams(proc)) do local ok,err=scope:retire(stream,why)
  if not ok then error(err,0) end end
  local ok,err=scope:retire(proc,why)
  if not ok then error(err,0) end
end

local function admission(scope,proc)
  local op=scope:admit_op(proc,cleanup)
  for _,stream in ipairs(streams(proc)) do op=op:and_then(scope:admit_op(stream,Stream._cleanup)) end
  return op
end

local function spec(argv,opt)
  assert(type(argv)=='table' and #argv>0,'spawn_op expects a non-empty argv array')
  local copy={}
  for i=1,#argv do assert(type(argv[i])=='string' and argv[i]~='','argv entries must be non-empty strings')
  copy[i]=argv[i] end
  opt=opt or {}
  local io={}
  for _,which in ipairs({'stdin','stdout','stderr'}) do
    local mode=opt[which] or 'inherit'
    assert(mode=='inherit' or mode=='pipe' or (which=='stderr' and mode=='stdout'),'unsupported '..which..' mode')
    io[which]=mode
  end
  return copy,io
end

function M.spawn_op(scope,argv,opt)
  local args,stdio=spec(argv,opt)
  local proc=setmetatable({_host=nil,_handle=nil},Process)
  if stdio.stdin=='pipe' then proc._stdin=Stream._new(nil,nil) end
  if stdio.stdout=='pipe' then proc._stdout=Stream._new(nil,nil) end
  if stdio.stderr=='pipe' then proc._stderr=Stream._new(nil,nil) elseif stdio.stderr=='stdout' then
    proc._stderr=proc._stdout end
  return admission(scope,proc):wrap(function()
    local rt=Runtime.current()
    local h=rt and rt.opts and rt.opts.host
    assert(h and h.spawn_process,'process spawn requires a process-capable host')
    local handle,endpoints=h:spawn_process(args,stdio)
    if not handle then abandon(scope,proc,'process spawn failed')
    return nil,endpoints end
    proc._host,proc._handle=h,handle
    if proc._stdin then proc._stdin._host=h
    proc._stdin:_set_handle(assert(endpoints.stdin)) end
    if proc._stdout then proc._stdout._host=h
    proc._stdout:_set_handle(assert(endpoints.stdout)) end
    if stdio.stderr=='pipe' then proc._stderr._host=h
    proc._stderr:_set_handle(assert(endpoints.stderr)) end
    return proc
  end)
end

function M.spawn(scope,argv,opt) return perform(M.spawn_op(scope,argv,opt)) end

function Process:pid() return self._handle and self._host:process_pid(self._handle) or nil end

function Process:stdin() return self._stdin end

function Process:stdout() return self._stdout end

function Process:stderr() return self._stderr end

function Process:exit_op()
  local handle=self._handle
  if not handle then return Op.always(nil,'process is closed') end
  return Host.await_op({kind='process',process=handle},handle,'exit'):map(function(observation) return
    observation.status end)
end

function Process:wait() return perform(self:exit_op()) end

function Process:signal_op(signal)
  local n=signal_number(signal)
  local host,handle=self._host,self._handle
  if not host or not handle then return Op.always(nil,'process is closed') end
  return Op.always(true):wrap(function() return host:signal_process(handle,n) end)
end

function Process:signal(signal) return perform(self:signal_op(signal)) end

function Process:terminate_op() return self:signal_op('term') end

function Process:kill_op() return self:signal_op('kill') end

function Process:close(scope,reason) return scope:retire(self,reason or 'process close') end

function Process:offer_op(owner,target,terms) return owner:offer_op(self,target,terms) end

function Process:label(s) self.name=s
return self end

function M.succeeded(status) return status and status.kind=='exited' and status.code==0 end
M.Process=Process
return M
