local perform=require('fibers.perform')
local function read(path) local f=assert(io.open(path,'rb')); local s=f:read('*a'); f:close(); return s end
local action=read('src/fibers/action.lua'); local real=read('src/fibers/action_realisation.lua'); local geometry=read('src/fibers/geometry_protocol.lua'); local runtime=read('src/fibers/runtime.lua')
local scope=read('src/fibers/scope.lua'); local task=read('src/fibers/task.lua'); local channel=read('src/fibers/channel.lua'); local mailbox=read('src/fibers/mailbox.lua')
local cell=read('src/fibers/cell.lua'); local counter=read('src/fibers/counter.lua'); local pulse=read('src/fibers/pulse.lua'); local semaphore=read('src/fibers/semaphore.lua')
local init=read('src/fibers/init.lua'); local execution=read('src/fibers/execution.lua'); local direct=read('src/fibers/internal/direct.lua')
local all=action..real..geometry..runtime..scope..task
for _,word in ipairs({'Formation','VariantState','FrontierState','Interpretation','Admissibility','CandidateSearch','transaction journal','ownership database','Prequotient','CompletionCursor','ProductState'}) do assert(not all:find(word,1,true),'forbidden historical machinery reappeared: '..word) end
assert(not action:find("fibers.plan",1,true) and not action:find("fibers.core",1,true),'Action depends on an obsolete executor')
assert(not runtime:find("fibers.plan",1,true) and not runtime:find("fibers.core",1,true),'runtime depends on an obsolete executor')
assert(action:find("return 'Unknown'",1,true),'Action Questions must expose retained finite uncertainty')

for _,word in ipairs({'variant_source','preferred_variant_source','direct_question','compact_first','participant_source'}) do
  assert(not action:find(word,1,true),'deleted Action search layer reappeared: '..word)
end
assert(not action:find('adjacency',1,true),'waiting-set search rebuilt a coalition adjacency graph')
assert(runtime:find('state_index',1,true),'runtime must provide the generic exact-state locator')
assert(channel:find('ctx.state_index',1,true) and mailbox:find('ctx.state_index',1,true) and
  cell:find('ctx.state_index',1,true) and counter:find('ctx.state_index',1,true) and pulse:find('ctx.state_index',1,true),
  'compact facilities must consume the generic locator when available')
assert(real:find('W.development_builder()',1,true) and real:find('W.advance(',1,true),'Action Realisation must build one exact Development and advance it')
assert(geometry:find('Q.close(',1,true) and geometry:find('Q.match(',1,true),'exact bridge must use Worlds Questions')
assert(geometry:find('u:lane(owner,lane)',1,true),'concurrent lane identity must derive structurally from the Op tree')
assert(action:find('rebase_state',1,true) and channel:find('rebase_state',1,true) and mailbox:find('rebase_state',1,true),'compact state must rebase generically across exact barriers')
assert(not runtime:lower():find('channel',1,true) and not runtime:lower():find('mailbox',1,true) and
  not runtime:lower():find('cell',1,true) and not runtime:lower():find('counter',1,true) and
  not runtime:lower():find('pulse',1,true),'scheduler acquired compact-facility vocabulary')
for _,s in ipairs({channel,mailbox,cell,counter,pulse,semaphore}) do
  assert(not s:find('W.advance',1,true) and not s:find('W.join',1,true) and not s:find('W.solve',1,true),
    'Step-15 facility acquired independent Worlds judgement')
end
for _,s in ipairs({channel,mailbox,cell,counter,pulse}) do
  assert(s:find('complete_section',1,true),'compact protocol lacks whole-section completion law')
  assert(not s:find('action_step',1,true),'compact protocol retained operation-order stepping')
  assert(not s:find('coroutine.',1,true) and not s:find('complete_action',1,true),'protocol owns search machinery')
end
assert(not action:find('action_step',1,true),'Action must not own compact operation permutation')

assert(not action:find('exact_applied',1,true),'one-way exact mode regained per-event exactification flags')
assert(not real:find('hit.compiled',1,true) and not real:find('dynamic_children',1,true),
  'Action Realisation resumed replaying the selected Op tree')
assert(not action:find('value_cache=',1,true),'successful Action proofs retained the speculative value cache')
assert(action:find('predecessors=frontier_union',1,true),
  'Action Events must carry causal predecessor evidence directly')
assert(channel:find("u:role('CHANNEL_STATE')",1,true) and mailbox:find("u:role('MAILBOX_STATE')",1,true) and
  cell:find("u:role('CELL_STATE')",1,true) and counter:find("u:role('COUNTER_STATE')",1,true) and
  pulse:find("u:role('PULSE_STATE')",1,true),'persistent compact state must remain explicit Worlds authority')
assert(not counter:find("require('fibers.cell')",1,true),'Counter must not be disguised Cell-of-integer')
assert(not pulse:find("require('fibers.counter')",1,true) and not pulse:find("require('fibers.cell')",1,true),
  'Pulse must retain its own coalescing section law')
assert(semaphore:find("require('fibers.counter')",1,true) and not semaphore:find('complete_section',1,true),
  'Semaphore must remain derived Counter vocabulary')
assert(scope:find("u:role('RESOURCE_CLEANUP')",1,true) and not scope:find('local cleanups=',1,true),
  'cleanup registration must remain committed authority')
for _,word in ipairs({'child_count','children=','current_owner','owner_by','custody_by','task_owner'}) do assert(not (scope..task):find(word,1,true),'Task/Scope acquired structural ownership bookkeeping: '..word) end
local body=assert(task:find('perform(Op._protocol(body_done',1,true)); local settle=assert(task:find('Scope._finish(work,',1,true)); local final=assert(task:find('perform(Op._protocol(finalize',1,true)); assert(body<settle and settle<final,'Task lifecycle order changed')
assert(scope:find('perform(managed and Scope._settle_managed_op(scope)',1,true),
  'structured settlement must still use the Worlds emptiness law')
assert(task:find("Scope._new_handle({managed_lifecycle=true})",1,true),'Task work Scope must remain managed')
assert(init:find('function M.current_scope()',1,true) and init:find('function M.spawn(',1,true)
  and init:find('function M.scope(',1,true),'Step-16 compact public centre is incomplete')
assert(execution:find('CURRENT_FIBER.scope',1,true) and task:find('Execution.set_scope(work)',1,true),
  'Task bodies must receive current-Scope context without a second ownership model')
assert(task:find('op=op:and_then(adoption(',1,true),
  'initial adoption must remain inside complete transactional spawn')
assert(direct:find('perform(self[op_name](self,...))',1,true),
  'direct instance methods must remain exact performing twins')
assert(not direct:find('world',1,true) and not direct:find('runtime',1,true),
  'direct helper acquired semantic machinery')
do
  local stream=read('src/fibers/stream.lua'); local socket=read('src/fibers/socket.lua')
  local process=read('src/fibers/process.lua'); local file=read('src/fibers/file.lua')
  local ffi=read('src/fibers/host/ffi_linux.lua')
  assert(not runtime:lower():find('stream',1,true) and not runtime:lower():find('listener',1,true) and not runtime:lower():find('process',1,true) and not runtime:lower():find('file',1,true),
    'runtime acquired systems-facility vocabulary')
  assert(stream:find('Host.readable_op',1,true) and stream:find('Host.writable_op',1,true),'Stream must cross generic readiness seam')
  assert(socket:find(':admit_op(',1,true) and process:find(':admit_op(',1,true),'accountable systems facilities must use Scope admission')
  assert(ffi:find('epoll_wait',1,true) and ffi:find('posix_spawnp',1,true),'Linux host must own OS mechanics')
  assert(file:find('setmetatable(File,{__index=Stream})',1,true) and
    file:find('scope:admit_op(file,Stream._cleanup)',1,true),
    'File must reuse Stream semantics and Scope cleanup authority')
  assert(file:find('state_transient=true',1,true) and file:find('complete_section',1,true),
    'File must disallow unordered same-handle turns without persistent state')
  assert(not file:find("require('fibers.cell')",1,true) and not file:find('Host.readable_op',1,true),
    'File must not model cursor ordering as a persistent Cell or fake readiness')
  for _,name in ipairs({'open_file','file_seek','file_stat','file_sync'}) do
    assert(ffi:find('function H:'..name,1,true),'Linux host is missing mechanical File support: '..name)
  end
end
print('PASS shape')
