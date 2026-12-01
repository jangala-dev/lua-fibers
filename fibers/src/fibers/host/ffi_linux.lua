local ffi=require('ffi')
local bit=bit32 or require('bit')

assert(ffi.os=='Linux','ffi_linux host requires Linux')
assert(ffi.arch=='x64','this minimal epoll ABI slice currently targets Linux x64')

ffi.cdef[[
typedef unsigned int fibers_u32;
typedef unsigned short fibers_u16;
typedef long fibers_ssize;
typedef unsigned long fibers_size;
typedef int fibers_pid_t;
typedef struct { unsigned long __val[16]; } fibers_sigset_t;
struct fibers_sched_param { int sched_priority; };
typedef struct { short __flags; fibers_pid_t __pgrp; fibers_sigset_t __sd; fibers_sigset_t __ss; struct
fibers_sched_param __sp; int __policy; int __cgroup; int __pad[15]; } fibers_spawnattr_t;
typedef struct { int __allocated; int __used; void *__actions; int __pad[16]; } fibers_spawn_file_actions_t;
struct fibers_timespec { long tv_sec; long tv_nsec; };
struct fibers_epoll_event { fibers_u32 events; int fd; fibers_u32 pad; };
struct fibers_sockaddr_in { fibers_u16 sin_family; fibers_u16 sin_port; fibers_u32 sin_addr; unsigned char sin_zero[8];
};
struct fibers_sockaddr_in6 { fibers_u16 sin6_family; fibers_u16 sin6_port; fibers_u32 sin6_flowinfo;
  unsigned char sin6_addr[16]; fibers_u32 sin6_scope_id; };
struct fibers_sockaddr_storage { fibers_u16 ss_family; unsigned char pad[126]; };
int clock_gettime(int clockid, struct fibers_timespec *tp);
int epoll_create1(int flags);
int epoll_ctl(int epfd, int op, int fd, struct fibers_epoll_event *event);
int epoll_wait(int epfd, struct fibers_epoll_event *events, int maxevents, int timeout);
int socket(int domain, int type, int protocol);
int inet_pton(int af, const char *src, void *dst);
const char *inet_ntop(int af, const void *src, char *dst, unsigned int size);
fibers_ssize sendto(int fd, const void *buf, fibers_size len, int flags, const void *dest, unsigned int addrlen);
fibers_ssize recvfrom(int fd, void *buf, fibers_size len, int flags, void *src, unsigned int *addrlen);
int bind(int fd, const void *addr, unsigned int len);
int listen(int fd, int backlog);
int getsockname(int fd, void *addr, unsigned int *len);
int connect(int fd, const void *addr, unsigned int len);
int accept4(int fd, void *addr, unsigned int *len, int flags);
int getsockopt(int fd, int level, int optname, void *value, unsigned int *len);
int setsockopt(int fd, int level, int optname, const void *value, unsigned int len);
fibers_ssize read(int fd, void *buf, fibers_size count);
fibers_ssize write(int fd, const void *buf, fibers_size count);
int close(int fd);
int open(const char *path, int flags, ...);
long lseek(int fd, long offset, int whence);
int fsync(int fd);
fibers_ssize getrandom(void *buf, fibers_size buflen, unsigned int flags);
struct fibers_stat {
  unsigned long st_dev;
  unsigned long st_ino;
  unsigned long st_nlink;
  unsigned int st_mode;
  unsigned int st_uid;
  unsigned int st_gid;
  int pad0;
  unsigned long st_rdev;
  long st_size;
  long st_blksize;
  long st_blocks;
  struct fibers_timespec st_atim;
  struct fibers_timespec st_mtim;
  struct fibers_timespec st_ctim;
  long reserved[3];
};
int fstat(int fd, struct fibers_stat *buf);
int shutdown(int fd, int how);
int pipe2(int pipefd[2], int flags);
int fcntl(int fd, int cmd, ...);
int posix_spawnp(fibers_pid_t *pid, const char *file, const fibers_spawn_file_actions_t *acts, const fibers_spawnattr_t
*attr, char *const argv[], char *const envp[]);
int posix_spawn_file_actions_init(fibers_spawn_file_actions_t *acts);
int posix_spawn_file_actions_destroy(fibers_spawn_file_actions_t *acts);
int posix_spawn_file_actions_adddup2(fibers_spawn_file_actions_t *acts, int fd, int newfd);
int posix_spawn_file_actions_addclose(fibers_spawn_file_actions_t *acts, int fd);
int posix_spawnattr_init(fibers_spawnattr_t *attr);
int posix_spawnattr_destroy(fibers_spawnattr_t *attr);
int posix_spawnattr_setflags(fibers_spawnattr_t *attr, short flags);
int posix_spawnattr_setsigdefault(fibers_spawnattr_t *attr, const fibers_sigset_t *set);
int sigemptyset(fibers_sigset_t *set);
int sigaddset(fibers_sigset_t *set, int signum);
int waitpid(int pid, int *status, int options);
int kill(int pid, int sig);
long syscall(long number, ...);
extern char **environ;
fibers_u16 htons(fibers_u16 x);
fibers_u16 ntohs(fibers_u16 x);
fibers_u32 htonl(fibers_u32 x);
char *strerror(int errnum);
void *signal(int signum, void *handler);
]]

local C=ffi.load('libc.so.6')
local M={}
local H={}
H.__index=H
local CLOCK_MONOTONIC=1
local EPOLL_CLOEXEC=0x80000
local EPOLL_CTL_ADD,EPOLL_CTL_DEL,EPOLL_CTL_MOD=1,2,3
local EPOLLIN,EPOLLOUT,EPOLLERR,EPOLLHUP,EPOLLRDHUP=0x001,0x004,0x008,0x010,0x2000
local AF_INET,AF_INET6,SOCK_STREAM,SOCK_DGRAM,SOCK_NONBLOCK,SOCK_CLOEXEC=2,10,1,2,0x800,0x80000
local MSG_TRUNC=0x20
local SOL_SOCKET,SO_REUSEADDR,SO_ERROR=1,2,4
local EINTR,EAGAIN,EEXIST,ENOENT,EBADF,EINPROGRESS=4,11,17,2,9,115
local SHUT_RD,SHUT_WR,SHUT_RDWR=0,1,2
local SIGPIPE,SIGKILL=13,9
local O_NONBLOCK,O_CLOEXEC=0x800,0x80000
local O_WRONLY,O_RDWR,O_CREAT,O_EXCL,O_TRUNC,O_APPEND=1,2,0x40,0x80,0x200,0x400
local SEEK_SET,SEEK_CUR,SEEK_END=0,1,2
local F_GETFL,F_SETFL=3,4
local POSIX_SPAWN_SETSIGDEF=0x04
local WNOHANG=1
local SYS_pidfd_open=434
local SIG_IGN=ffi.cast('void *',1)
local signal_configured=false

local function errnum() return ffi.errno() end

local function errstr(e) return ffi.string(C.strerror(e)) end

local function fail(name,e) return nil,name..': '..errstr(e or errnum()) end

local function event(fd,mask)
  local e=ffi.new('struct fibers_epoll_event')
  e.events=mask
  e.fd=fd
  e.pad=0
  return e
end

local function ctl(epfd,op,fd,mask)
  local p=mask and event(fd,mask) or nil
  if C.epoll_ctl(epfd,op,fd,p)==0 then return true end
  return nil,errnum()
end

-- Raw descriptors stay captured by closures, so close/reuse cannot alias an old wait.

local function make_handle(fd)
  local live=assert(tonumber(fd))
  return function(close)
    if not close then return live end
    if live==nil then return true end
    local current=live
    if C.close(current)==0 then live=nil
    return true,current end
    local e=errnum()
    -- On Linux the descriptor is released even if close reports a late I/O
    -- error. Never retry a raw fd which the OS could already have reused.
    live=nil
    if e==EINTR or e==EBADF then return true,current end
    return fail('close',e)
  end
end

local function raw(h)
  if type(h)~='function' then return nil,'invalid host handle' end
  local ok,fd=pcall(h)
  if not ok or fd==nil then return nil,'closed' end
  return fd
end

local function close_raw(h) if type(h)~='function' then return nil,'invalid host handle' end
return h(true) end

-- A process is another opaque closure capability.  The pid and pidfd never
-- become Fibers identity; the adapter alone interprets this handle.

local function make_process(pid,pidfd)
  local wait_handle=make_handle(pidfd)
  local reaped,status=false,nil
  return function(op,value)
    if op=='pid' then return pid end
    if op=='wait_handle' then return wait_handle end
    if op=='status' then return reaped,status end
    if op=='reaped' then reaped,status=true,value
    return true end
    if op=='close' then
      if not reaped then return nil,'process is still running' end
      return close_raw(wait_handle)
    end
    error('invalid process-handle operation',2)
  end
end

local function process_wait_handle(p)
  if type(p)~='function' then return nil,'invalid process handle' end
  local ok,h=pcall(p,'wait_handle')
  if not ok or h==nil then return nil,'invalid process handle' end
  return h
end

local function process_pid(p)
  if type(p)~='function' then return nil,'invalid process handle' end
  local ok,pid=pcall(p,'pid')
  if not ok or pid==nil then return nil,'invalid process handle' end
  return tonumber(pid)
end

local function decode_status(st)
  local low=bit.band(st,0x7f)
  if low==0 then local code=bit.rshift(bit.band(st,0xff00),8)
  return {kind='exited',code=code,success=code==0} end
  return {kind='signalled',signal=low,core_dumped=bit.band(st,0x80)~=0,success=false}
end

local function reap_process(p)
  local reaped,status=p('status')
  if reaped then return status end
  local pid=assert(process_pid(p))
  local st=ffi.new('int[1]')
  local got=C.waitpid(pid,st,WNOHANG)
  if got==0 then return nil,'again' end
  if got<0 then return fail('waitpid') end
  status=decode_status(tonumber(st[0]))
  p('reaped',status)
  return status
end

function M.new(opts)
  opts=opts or {}
  if opts.ignore_sigpipe~=false and not signal_configured then
    C.signal(SIGPIPE,SIG_IGN)
    signal_configured=true
  end
  local epfd=C.epoll_create1(EPOLL_CLOEXEC)
  if epfd<0 then error('epoll_create1: '..errstr(errnum()),2) end
  return setmetatable({epfd=epfd,registered={},closed=false},H)
end

function H:now()
  local ts=ffi.new('struct fibers_timespec[1]')
  if C.clock_gettime(CLOCK_MONOTONIC,ts)~=0 then error('clock_gettime: '..errstr(errnum()),2) end
  return tonumber(ts[0].tv_sec)+tonumber(ts[0].tv_nsec)/1e9
end

local function interest_mask(x)
  local mask=0
  if x.read then mask=bit.bor(mask,EPOLLIN,EPOLLRDHUP) end
  if x.write then mask=bit.bor(mask,EPOLLOUT) end
  return bit.bor(mask,EPOLLERR,EPOLLHUP)
end

function H:_sync(interests)
  local desired={}
  for _,x in ipairs(interests) do
    if x.kind=='io' then
      local fd=raw(x.handle)
      if fd then desired[fd]=bit.bor(desired[fd] or 0,interest_mask(x)) end
    elseif x.kind=='process' then
      local wh=process_wait_handle(x.process)
      local fd=wh and raw(wh)
      if fd then desired[fd]=bit.bor(desired[fd] or 0,EPOLLIN,EPOLLERR,EPOLLHUP) end
    end
  end
  for fd in pairs(self.registered) do if not desired[fd] then
    local ok,e=ctl(self.epfd,EPOLL_CTL_DEL,fd)
    if not ok and e~=ENOENT and e~=EBADF then error('epoll_ctl DEL: '..errstr(e),2) end
    self.registered[fd]=nil
  end end
  for fd,mask in pairs(desired) do
    local old=self.registered[fd]
    if old~=mask then
      local op=old and EPOLL_CTL_MOD or EPOLL_CTL_ADD
      local ok,e=ctl(self.epfd,op,fd,mask)
      if not ok and op==EPOLL_CTL_ADD and e==EEXIST then ok,e=ctl(self.epfd,EPOLL_CTL_MOD,fd,mask) end
      if not ok then error('epoll_ctl: '..errstr(e),2) end
      self.registered[fd]=mask
    end
  end
end

function H:wait(interests)
  assert(not self.closed,'host is closed')
  for _,x in ipairs(interests) do
    if x.kind=='now' then return {token=x.token,kind='now',at=self:now()} end
    if x.kind=='io' then
      local fd=raw(x.handle)
      if not fd then return {token=x.token,kind='io',handle=x.handle,closed=true,read=x.read,write=x.write} end
    elseif x.kind=='process' then
      local reaped,status=x.process('status')
      if reaped then return {token=x.token,kind='process',process=x.process,status=status} end
    end
  end
  self:_sync(interests)
  local earliest
  for _,x in ipairs(interests) do if x.kind=='timer' and (not earliest or x.at<earliest) then earliest=x.at end end
  local timeout=-1
  if earliest then
    local delta=earliest-self:now()
    timeout=delta<=0 and 0 or math.ceil(delta*1000)
  end
  local cap=math.max(1,math.min(256,#interests))
  local events=ffi.new('struct fibers_epoll_event[?]',cap)
  local n
  repeat n=C.epoll_wait(self.epfd,events,cap,timeout) until n>=0 or errnum()~=EINTR
  if n<0 then error('epoll_wait: '..errstr(errnum()),2) end
  local ready={}
  for i=0,n-1 do ready[tonumber(events[i].fd)]=tonumber(events[i].events) end
  local now=self:now()
  for _,x in ipairs(interests) do
    if x.kind=='timer' then
      if x.at<=now then return {token=x.token,kind='timer',at=now} end
    elseif x.kind=='io' then
      local fd=raw(x.handle)
      if not fd then return {token=x.token,kind='io',handle=x.handle,closed=true,read=x.read,write=x.write} end
      local flags=ready[fd]
      if flags then
        local terminal=bit.band(flags,bit.bor(EPOLLERR,EPOLLHUP))~=0
        local readable=x.read and (terminal or bit.band(flags,bit.bor(EPOLLIN,EPOLLRDHUP))~=0)
        local writable=x.write and (terminal or bit.band(flags,EPOLLOUT)~=0)
        if readable or writable then return {token=x.token,kind='io',handle=x.handle,read=readable,
          write=writable,events=flags} end
      end
    elseif x.kind=='process' then
      local wh=process_wait_handle(x.process)
      local fd=wh and raw(wh)
      local flags=fd and ready[fd]
      if flags then
        local status,err=reap_process(x.process)
        if status then return {token=x.token,kind='process',process=x.process,status=status} end
        if err~='again' then error(err,2) end
      end
    elseif x.kind~='now' then
      error('ffi_linux host does not understand interest kind '..tostring(x.kind),2)
    end
  end
  return nil
end

local function address_for(value,default_port)
  local endpoint=value
  assert(type(endpoint)=='table','host endpoint must be a numeric endpoint table')
  if endpoint.family=='inet4' then
    local a=ffi.new('struct fibers_sockaddr_in[1]')
    a[0].sin_family=AF_INET
    a[0].sin_port=C.htons(endpoint.port)
    if C.inet_pton(AF_INET,endpoint.address,ffi.cast('char *',a)+4) == 1 then
      -- The address is stored before sin_zero, as declared in sockaddr_in.
      return a,ffi.sizeof(a[0]),AF_INET
    end
    return nil,'invalid IPv4 address'
  end
  local a=ffi.new('struct fibers_sockaddr_in6[1]')
  a[0].sin6_family=AF_INET6
  a[0].sin6_port=C.htons(endpoint.port)
  if C.inet_pton(AF_INET6,endpoint.address,a[0].sin6_addr)~=1 then
    return nil,'invalid IPv6 address'
  end
  return a,ffi.sizeof(a[0]),AF_INET6
end

local function addr(value)
  if type(value)=='number' then value={family='inet4',address='127.0.0.1',port=value} end
  return address_for(value)
end

local function new_socket(domain,socktype)
  local fd=C.socket(domain or AF_INET,bit.bor(socktype or SOCK_STREAM,SOCK_NONBLOCK,SOCK_CLOEXEC),0)
  if fd<0 then return fail('socket') end
  return make_handle(fd)
end

local function from_sockaddr(storage,len)
  local family=tonumber(storage[0].ss_family)
  local a,ip,port
  if family==AF_INET then
    a=ffi.cast('const struct fibers_sockaddr_in *',storage)
    ip=ffi.cast('const char *',a)+4
    port=tonumber(C.ntohs(a.sin_port))
  elseif family==AF_INET6 then
    a=ffi.cast('const struct fibers_sockaddr_in6 *',storage)
    ip=a.sin6_addr
    port=tonumber(C.ntohs(a.sin6_port))
  else return nil,'unsupported source address family' end
  local buffer=ffi.new('char[?]',64)
  if C.inet_ntop(family,ip,buffer,64)==nil then return fail('inet_ntop') end
  return {family=family==AF_INET and 'inet4' or 'inet6',address=ffi.string(buffer),port=port}
end

function H:random_u16()
  local bytes=ffi.new('unsigned char[2]')
  local count=C.getrandom(bytes,2,0)
  if count~=2 then return fail('getrandom') end
  return tonumber(bytes[0])*256+tonumber(bytes[1])
end

function H:udp_open(local_address)
  local a,len,domain=addr(local_address or {family='inet4',address='0.0.0.0',port=0})
  if not a then return nil,len end
  local handle,err=new_socket(domain,SOCK_DGRAM)
  if not handle then return nil,err end
  local fd=assert(raw(handle))
  if C.bind(fd,a,len)~=0 then
    local msg=errstr(errnum())
    close_raw(handle)
    return nil,'udp bind: '..msg
  end
  local storage=ffi.new('struct fibers_sockaddr_storage[1]')
  local actual_len=ffi.new('unsigned int[1]',ffi.sizeof(storage[0]))
  if C.getsockname(fd,storage,actual_len)~=0 then
    local msg=errstr(errnum())
    close_raw(handle)
    return nil,'udp getsockname: '..msg
  end
  return handle,from_sockaddr(storage,actual_len[0])
end

function H:udp_send_to(handle,data,destination)
  local fd,err=raw(handle)
  if not fd then return nil,err end
  local a,len=addr(destination)
  if not a then return nil,len end
  while true do
    local n=C.sendto(fd,data,#data,0,a,len)
    if n>=0 then return tonumber(n) end
    local e=errnum()
    if e~=EINTR then
      if e==EAGAIN then return nil,'again' end
      return fail('sendto',e)
    end
  end
end

function H:udp_receive_from(handle,max_bytes)
  local fd,err=raw(handle)
  if not fd then return nil,err end
  local buffer=ffi.new('unsigned char[?]',max_bytes)
  local src=ffi.new('struct fibers_sockaddr_storage[1]')
  local src_len=ffi.new('unsigned int[1]',ffi.sizeof(src[0]))
  while true do
    local n=C.recvfrom(fd,buffer,max_bytes,MSG_TRUNC,src,src_len)
    if n>=0 then
      local peer,e=from_sockaddr(src,src_len[0])
      if not peer then return nil,e end
      if n>max_bytes then return nil,'truncated',peer end
      return ffi.string(buffer,tonumber(n)),peer
    end
    local e=errnum()
    if e~=EINTR then
      if e==EAGAIN then return nil,'again' end
      return fail('recvfrom',e)
    end
  end
end

function H:tcp_listen(port,backlog)
  local a,len,domain=addr(port or 0)
  if not a then return nil,len end
  local handle,e=new_socket(domain)
  if not handle then return nil,e end
  local fd=assert(raw(handle))
  local one=ffi.new('int[1]',1)
  C.setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,one,ffi.sizeof(one))
  if C.bind(fd,a,len)~=0 then local msg=errstr(errnum())
  close_raw(handle)
  return nil,'bind: '..msg end
  if C.listen(fd,backlog or 16)~=0 then local msg=errstr(errnum())
  close_raw(handle)
  return nil,'listen: '..msg end
  local len=ffi.new('unsigned int[1]',ffi.sizeof(a[0]))
  if C.getsockname(fd,a,len)~=0 then local msg=errstr(errnum())
  close_raw(handle)
  return nil,'getsockname: '..msg end
  local local_port=domain==AF_INET and tonumber(C.ntohs(a[0].sin_port)) or tonumber(C.ntohs(a[0].sin6_port))
  return handle,local_port
end

function H:tcp_connect(port)
  local a,len,domain=addr(assert(port))
  if not a then return nil,len end
  local handle,e=new_socket(domain)
  if not handle then return nil,e end
  local fd=assert(raw(handle))
  if C.connect(fd,a,len)==0 then return handle,true end
  local er=errnum()
  if er==EINPROGRESS then return handle,false end
  local msg=errstr(er)
  close_raw(handle)
  return nil,'connect: '..msg
end

function H:check_connect(handle)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  local value=ffi.new('int[1]')
  local len=ffi.new('unsigned int[1]',ffi.sizeof(value))
  if C.getsockopt(fd,SOL_SOCKET,SO_ERROR,value,len)~=0 then return fail('getsockopt(SO_ERROR)') end
  local er=tonumber(value[0])
  if er==0 then return true end
  return nil,'connect: '..errstr(er)
end

function H:accept(handle)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  while true do
    local c=C.accept4(fd,nil,nil,bit.bor(SOCK_NONBLOCK,SOCK_CLOEXEC))
    if c>=0 then return make_handle(c) end
    local er=errnum()
    if er==EINTR then else if er==EAGAIN then return nil,'again' end
    return fail('accept',er) end
  end
end

function H:read(handle,n)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  local buf=ffi.new('unsigned char[?]',n)
  while true do
    local got=C.read(fd,buf,n)
    if got>=0 then return ffi.string(buf,tonumber(got)) end
    local er=errnum()
    if er==EINTR then else if er==EAGAIN then return nil,'again' end
    return fail('read',er) end
  end
end

function H:write(handle,s)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  while true do
    local n=C.write(fd,s,#s)
    if n>=0 then return tonumber(n) end
    local er=errnum()
    if er==EINTR then else if er==EAGAIN then return nil,'again' end
    return fail('write',er) end
  end
end

-- Regular files use bounded synchronous syscalls. epoll readiness is not used.
-- A handle is the same opaque descriptor capability as a Socket/Stream handle.

function H:open_file(path,spec)
  local flags=O_CLOEXEC
  if spec.read and spec.write then flags=bit.bor(flags,O_RDWR)
  elseif spec.write then flags=bit.bor(flags,O_WRONLY) end
  if spec.create then flags=bit.bor(flags,O_CREAT) end
  if spec.exclusive then flags=bit.bor(flags,O_EXCL) end
  if spec.truncate then flags=bit.bor(flags,O_TRUNC) end
  if spec.append then flags=bit.bor(flags,O_APPEND) end
  local fd=C.open(path,flags,ffi.cast('unsigned int',spec.permissions))
  if fd<0 then return fail('open') end
  return make_handle(fd)
end

function H:file_seek(handle,whence,offset)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  local kind=whence=='set' and SEEK_SET or whence=='cur' and SEEK_CUR or SEEK_END
  local pos=C.lseek(fd,ffi.cast('long',offset),kind)
  if pos<0 then return fail('lseek') end
  local n=tonumber(pos)
  if n>9007199254740991 then return nil,'file position is not exactly representable' end
  return n
end

function H:file_stat(handle)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  local st=ffi.new('struct fibers_stat[1]')
  if C.fstat(fd,st)~=0 then return fail('fstat') end
  local size=tonumber(st[0].st_size)
  if math.abs(size)>9007199254740991 then return nil,'file size is not exactly representable' end
  local mode=tonumber(st[0].st_mode)
  return {size=size,mode=mode,regular=bit.band(mode,0xF000)==0x8000}
end

function H:file_sync(handle)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  if C.fsync(fd)==0 then return true end
  return fail('fsync')
end

function H:pipe()
  local p=ffi.new('int[2]')
  if C.pipe2(p,bit.bor(SOCK_NONBLOCK,SOCK_CLOEXEC))~=0 then return fail('pipe2') end
  return make_handle(p[0]),make_handle(p[1])
end

function H:shutdown(handle,how)
  local fd,e=raw(handle)
  if not fd then return nil,e end
  local v=how=='read' and SHUT_RD or how=='write' and SHUT_WR or SHUT_RDWR
  if C.shutdown(fd,v)==0 then return true end
  return fail('shutdown')
end

function H:close_fd(handle)
  local fd=raw(handle)
  if fd then self.registered[fd]=nil end
  local ok,a,b=close_raw(handle)
  if ok then return true end
  return nil,a or b
end

local function close_fds(list)
  for _,fd in ipairs(list) do if fd and fd>=0 then C.close(fd) end end
end

local function set_nonblock(fd)
  local flags=C.fcntl(fd,F_GETFL,0)
  if flags<0 then return fail('fcntl(F_GETFL)') end
  if C.fcntl(fd,F_SETFL,bit.bor(flags,O_NONBLOCK))<0 then return fail('fcntl(F_SETFL)') end
  return true
end

local function pipe_pair(which)
  local p=ffi.new('int[2]')
  if C.pipe2(p,O_CLOEXEC)~=0 then return fail('pipe2') end
  local parent,child
  if which=='stdin' then child,parent=tonumber(p[0]),tonumber(p[1]) else parent,child=tonumber(p[0]),tonumber(p[1]) end
  local ok,e=set_nonblock(parent)
  if not ok then C.close(parent)
  C.close(child)
  return nil,e end
  return parent,child
end

function H:spawn_process(argv,stdio)
  assert(type(argv)=='table' and #argv>0,'spawn_process expects argv')
  for i=1,#argv do assert(type(argv[i])=='string' and argv[i]~='','argv entries must be non-empty strings') end
  stdio=stdio or {}
  local parents,children,all={},{},{}
  for _,which in ipairs({'stdin','stdout','stderr'}) do
    local mode=stdio[which] or 'inherit'
    if mode=='pipe' then
      local parent,child=pipe_pair(which)
      if not parent then close_fds(all)
      return nil,child end
      parents[which],children[which]=parent,child
      all[#all+1]=parent
      all[#all+1]=child
    elseif mode=='stdout' and which=='stderr' then children.stderr='stdout'
    elseif mode~='inherit' then close_fds(all)
    return nil,'unsupported '..which..' mode '..tostring(mode) end
  end
  local acts=ffi.new('fibers_spawn_file_actions_t[1]')
  local rc=C.posix_spawn_file_actions_init(acts)
  if rc~=0 then close_fds(all)
  return nil,'posix_spawn file actions: '..errstr(rc) end

  local function action(code,name)
    if code~=0 then C.posix_spawn_file_actions_destroy(acts)
    close_fds(all)
    return nil,name..': '..errstr(code) end
    return true
  end
  for _,which in ipairs({'stdin','stdout','stderr'}) do
    local target=which=='stdin' and 0 or which=='stdout' and 1 or 2
    local child=children[which]
    if child=='stdout' then local ok,e=action(C.posix_spawn_file_actions_adddup2(acts,1,2),'spawn dup2')
    if not ok then return nil,e end
    elseif child then local ok,e=action(C.posix_spawn_file_actions_adddup2(acts,child,target),'spawn dup2')
    if not ok then return nil,e end end
  end
  for _,fd in ipairs(all) do local ok,e=action(C.posix_spawn_file_actions_addclose(acts,fd),'spawn close')
  if not ok then return nil,e end end
  local attr=ffi.new('fibers_spawnattr_t[1]')
  rc=C.posix_spawnattr_init(attr)
  if rc~=0 then C.posix_spawn_file_actions_destroy(acts)
  close_fds(all)
  return nil,'posix_spawnattr_init: '..errstr(rc) end
  local defaults=ffi.new('fibers_sigset_t[1]')
  C.sigemptyset(defaults)
  C.sigaddset(defaults,SIGPIPE)
  rc=C.posix_spawnattr_setsigdefault(attr,defaults)
  if rc==0 then rc=C.posix_spawnattr_setflags(attr,POSIX_SPAWN_SETSIGDEF) end
  if rc~=0 then C.posix_spawnattr_destroy(attr)
  C.posix_spawn_file_actions_destroy(acts)
  close_fds(all)
  return nil,'posix_spawnattr: '..errstr(rc) end
  local av=ffi.new('char *[?]',#argv+1)
  for i,v in ipairs(argv) do av[i-1]=ffi.cast('char *',v) end
  av[#argv]=nil
  local pid=ffi.new('fibers_pid_t[1]')
  rc=C.posix_spawnp(pid,argv[1],acts,attr,av,C.environ)
  C.posix_spawnattr_destroy(attr)
  C.posix_spawn_file_actions_destroy(acts)
  for _,fd in pairs(children) do if type(fd)=='number' then C.close(fd) end end
  if rc~=0 then for _,fd in pairs(parents) do C.close(fd) end
  return nil,'posix_spawnp: '..errstr(rc) end
  local child_pid=tonumber(pid[0])
  local pidfd=tonumber(C.syscall(ffi.cast('long',SYS_pidfd_open),ffi.cast('int',child_pid),ffi.cast('unsigned int',0)))
  if pidfd<0 then
    C.kill(child_pid,SIGKILL)
    local st=ffi.new('int[1]')
    C.waitpid(child_pid,st,0)
    for _,fd in pairs(parents) do C.close(fd) end
    return nil,'pidfd_open: '..errstr(errnum())
  end
  local endpoints={}
  for which,fd in pairs(parents) do endpoints[which]=make_handle(fd) end
  return make_process(child_pid,pidfd),endpoints
end

function H:process_pid(process) return process_pid(process) end

function H:signal_process(process,signal)
  local pid,e=process_pid(process)
  if not pid then return nil,e end
  if C.kill(pid,signal)==0 then return true end
  return fail('kill')
end

function H:close_process(process)
  if type(process)~='function' then return nil,'invalid process handle' end
  local wh=process_wait_handle(process)
  local fd=wh and raw(wh)
  if fd then self.registered[fd]=nil end
  local ok,a,b=pcall(process,'close')
  if not ok then return nil,a end
  if a then return true end
  return nil,b
end

function H:close()
  if self.closed then return true end
  self.closed=true
  self.registered={}
  if C.close(self.epfd)==0 then return true end
  return fail('close epoll')
end

M.constants={EPOLLIN=EPOLLIN,EPOLLOUT=EPOLLOUT}
return M
