local function read(path) local f=assert(io.open(path,'rb')); local s=f:read('*a'); f:close(); return s end
local function count(s,n) local k,p=0,1; while true do local i=s:find(n,p,true); if not i then return k end; k=k+1; p=i+#n end end
local action=read('src/fibers/action.lua'); local real=read('src/fibers/action_realisation.lua'); local geometry=read('src/fibers/geometry_protocol.lua')
local runtime=read('src/fibers/runtime.lua'); local op=read('src/fibers/op.lua')
local perform=read('src/fibers/perform.lua'); local execution=read('src/fibers/execution.lua')
local scope=read('src/fibers/scope.lua'); local task=read('src/fibers/task.lua')
local init=read('src/fibers/init.lua'); local direct=read('src/fibers/internal/direct.lua')
local unified=(action..real..geometry..runtime..op):lower()
assert(not action:find('W.advance(',1,true),'Action search must not publish Worlds state directly')
assert(real:find('W.advance(',1,true) and geometry:find('W.advance(',1,true),'exact Action materialisation/prospective barriers must use Worlds advance')
assert(not real:find('W.solve(',1,true) and not real:find('W.join(',1,true),'final Action commit must not introduce a second judgement path')
assert(geometry:find('Q.close(',1,true) and geometry:find('Q.match(',1,true),'deferred exact protocols must delegate closure/matching to Worlds Questions')
assert(not geometry:find('W.join(',1,true) and not geometry:find('w:egress()',1,true),'exact bridge must not reimplement join or scan the live frontier')

-- One execution boundary: executing Fibers code yields Ops only through
-- fibers.perform. Runtime recognises that private token but owns no second
-- perform/yield protocol; root and Tasks therefore share the same boundary.
assert(count(perform,'coroutine.yield')==1,'fibers.perform must own exactly one fibre yield')
assert(perform:find('Execution.PERFORM',1,true),'fibers.perform must yield the private perform token')
assert(not runtime:find('coroutine.yield',1,true),'runtime acquired a second fibre-yield boundary')
assert(runtime:find('kind==Execution.PERFORM',1,true),'runtime must recognise the one perform token')
assert(execution:find('local PERFORM={}',1,true),'perform token must remain private execution machinery')
assert(runtime:find("require('fibers.action')",1,true),'runtime must schedule through the clean Action')
assert(not runtime:find('_action',1,true),'runtime must not support alternate Action injection')
-- Semantic publication only enqueues continuations;
-- the outer scheduler is the sole place which resumes ready fibres.
assert(runtime:find('ready={}',1,true) and runtime:find('local function drain_ready',1,true),
  'runtime must own an explicit ready queue')
local publish_at=assert(runtime:find('local function publish',1,true))
local after_publish=assert(runtime:find('local function undelivered_interests',publish_at,true))
local publish_body=runtime:sub(publish_at,after_publish-1)
assert(not publish_body:find('resume_fiber(',1,true),'publication must not recursively resume fibres')
assert(count(runtime,'resume_fiber(self,f,packet)')==2,
  'fibres must resume only through the ready-queue drain')
assert(not runtime:find("require('fibers.core')",1,true) and not runtime:find("require('fibers.plan')",1,true),'runtime retained an obsolete executor')
assert(not runtime:find('op.kind',1,true),'scheduler must not inspect Op/resource kinds')
for _,word in ipairs({'channel','mailbox','cell','counter','pulse','semaphore','lifetime','custody','ownership','scope','cancel','socket','file','process','timer','TASK_','SCOPE_','CUSTODY'}) do
  assert(not runtime:lower():find(word:lower(),1,true),'runtime acquired facility-specific concept: '..word)
end
for _,word in ipairs({'CHANNEL_','MAILBOX_','CELL_','COUNTER_','PULSE_','CUSTODY','SCOPE_','TASK_'}) do assert(not (action..real..geometry):find(word,1,true),'unified Action centre acquired facility vocabulary: '..word) end
for _,phrase in ipairs({'journal','ownership database','candidate_state','version frontier','managed location'}) do assert(not unified:find(phrase,1,true),'alternate semantic state appeared: '..phrase) end
for _,name in ipairs({'channel','mailbox','cell','counter','pulse','semaphore','scope','task','stream','socket','process','file','timer','datagram','dns/resolver','dns/config','dns/codec','net/address',
  'byteflow','byteflow/rope','stream_memory','stream_buffered'}) do
  local s=read('src/fibers/'..name..'.lua'); assert(not s:find('W.advance(',1,true) and not s:find('W.join(',1,true) and not s:find('W.solve(',1,true),name..' facility acquired independent commit/judgement')
end
for _,name in ipairs({'channel','mailbox','cell','counter','pulse'}) do
  local s=read('src/fibers/'..name..'.lua')
  assert(s:find('complete_section',1,true),name..' must expose one whole-section compact law')
  assert(not s:find('action_step',1,true),name..' retained operation-order stepping')
  for _,bad in ipairs({'coroutine.','complete_action','complete_simple',"'Candidate'","'Pending'","'Exhausted'"}) do
    assert(not s:find(bad,1,true),name..' facility acquired compact search machinery: '..bad)
  end
end
local byteflow=read('src/fibers/byteflow.lua')
local buffered_stream=read('src/fibers/stream_buffered.lua')
assert(byteflow:find('complete_section',1,true) and
  byteflow:find('ctx.can_support',1,true),
  'ByteFlow must express sibling support in its whole-section law')
assert(not buffered_stream:find('W.advance(',1,true) and
  not buffered_stream:find('coroutine.yield',1,true),
  'buffered Stream must not create its own transaction engine or scheduler')
assert(not action:find('action_step',1,true),'Action must not discover compact laws by operation permutation')
assert(task:find("Scope._new_handle({managed_lifecycle=true})",1,true),'Task work scopes must remain owner-managed')
assert(task:find("u:role('TASK_CANCEL_CLEAR')",1,true) and task:find("u:role('TASK_CANCEL_REQUESTED')",1,true),'Task cancellation must remain explicit Worlds state')
assert(not task:find('cancel_requested=',1,true) and not task:find('cancel_reason=',1,true),'Task cancellation acquired mutable host flags')
assert(task:find("u:role('CUSTODY')",1,true) and task:find("u:role('CUSTODY_OBLIGATION')",1,true),'Task finalisation must use common custody vocabulary')
assert(scope:find("public_lifecycle(self,'scope sealing')",1,true) and scope:find("public_lifecycle(self,'scope settlement')",1,true),'managed scopes must reject body-controlled lifecycle changes')
assert(scope:find("u:role('RESOURCE_CLEANUP')",1,true) and not scope:find('local cleanups=',1,true),
  'cleanup authority must remain committed Worlds state rather than a speculative Lua registry')
-- Step-16 public-centre conveniences remain mechanical. Current Scope is stored only
-- on the active scheduler record, while custody stays in Worlds. Direct twins are
-- literally perform(_op), and initial Task adoption composes the ordinary custody
-- negotiation rather than creating a Task ownership shortcut.
assert(execution:find('CURRENT_FIBER.scope',1,true) and execution:find('M.set_scope',1,true),
  'current Scope must remain mechanical participant execution context')
assert(not runtime:find('current_scope',1,true) and not runtime:find('.scope=',1,true),
  'Runtime must not acquire a semantic current-Scope/owner field')
assert(not init:find("require('worlds",1,true),'public conveniences must not bypass the Op/Scope seam')
assert(direct:find("require('fibers.perform')",1,true) and not direct:find("require('worlds",1,true)
  and not direct:find("require('fibers.action",1,true) and not direct:find("require('fibers.runtime",1,true),
  'direct twins must remain mechanical perform wrappers')
assert(task:find(':offer_op(',1,true) and task:find(':accept_op(',1,true),
  'Task initial adoption must compose negotiated custody transfer')
for _,word in ipairs({'adopted_by','adoption_owner','work_owner','owner_cache'}) do
  assert(not task:find(word,1,true),'Task adoption acquired private ownership truth: '..word)
end
do
  local host=read('src/fibers/host.lua'); local timer=read('src/fibers/timer.lua'); local ffi=read('src/fibers/host/ffi_linux.lua')
  assert(runtime:find("u:role('HOST_EVENT')",1,true) and runtime:find("u:role('HOST_PORT')",1,true),'runtime host crossing must use generic host authority')
  assert(not host:find("require('worlds",1,true) and not timer:find("require('worlds",1,true),'host/timer facilities must use the ordinary Op seam')
  assert(not ffi:find("require('fibers",1,true) and not ffi:find("require('worlds",1,true),'host adapter must remain below Fibers/Worlds semantics')
end
-- Waiting-set composition and preference belong to Action.  Runtime may keep
-- waiting-fibre mechanics, but it must not interpret coalition or fallback laws.
assert(runtime:find('Action.waiting_question',1,true),'runtime must delegate waiting-set judgement to Action')
for _,word in ipairs({'coalition','Fallback','participant_preferences','pref_signature'}) do
  assert(not runtime:find(word,1,true),'runtime retained Action selection law: '..word)
end
assert(action:find('waiting_question',1,true),'Action must own waiting-set judgement')

-- Action execution identity is structural occurrence/frame identity.  Numeric
-- compiler graph identities must not return as a second representation of Ops.
for _,word in ipairs({
  'node_id', 'leaf_id', 'branch_slot', 'pref_id',
  'series_id', 'product_id', 'group_id',
}) do
  assert(not (action..real..geometry):find(word,1,true),
    'numbered Action graph identity returned: '..word)
end

print('PASS constitution')
