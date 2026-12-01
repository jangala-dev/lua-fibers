local function measure(name)
  local f=assert(io.open(name,'rb')); local text=f:read('*a'); f:close()
  local _,n=text:gsub('function%s+[%w_%.:]+','')
  return #text,#(text:gsub('%s+','')),n
end
local function totals(files)
  local bytes,nonws,functions=0,0,0
  for _,name in ipairs(files) do
    local b,n,f=measure(name); bytes=bytes+b; nonws=nonws+n; functions=functions+f
  end
  return bytes,nonws,functions
end

-- Final unified execution centre.  This is one budget: splitting machinery into
-- additional files must not hide growth.  Core and Plan no longer participate
-- in execution; this budget covers the complete execution centre.
local centre_files={
  'src/fibers.lua','src/fibers/init.lua','src/fibers/op.lua','src/fibers/perform.lua',
  'src/fibers/execution.lua','src/fibers/runtime.lua','src/fibers/universe.lua',
  'src/fibers/action.lua','src/fibers/action_realisation.lua','src/fibers/geometry_protocol.lua',
}
local centre_bytes,centre_nonws,centre_functions=totals(centre_files)
-- Dynamically elaborated algebra may add
-- choice/or_else, its preference evidence must survive coalition search, and a
-- wrap revealed by a guard must enforce the same phase boundary as a static
-- wrap.  Re-budget that reviewed semantic closure here rather than hiding it in
-- facility code or another evaluator.
-- Raw bytes deliberately remain diagnostic only: the source-style gate requires readable
-- line breaks, so concision is measured by non-whitespace programme size.
-- Static dependency indexing is part of the generic search path.
-- Keep the increase explicit and tight rather than hiding it in facility code.
-- Step 16 deliberately adds only public-centre presentation here: root/current
-- Scope context and named/prefer Op sugar. The semantic Action/Runtime machinery
-- is unchanged. Re-budget the reviewed public surface explicitly rather than
-- moving it to a helper outside this unified centre.
assert(centre_nonws<=71500,
  'clean execution centre became bulky: '..centre_nonws..' non-whitespace bytes')
assert(centre_functions<=185,
  'clean execution centre acquired too many named functions: '..centre_functions)

-- Section-completion restructure: protocol law now lives with the facility rather
-- than in a generic permutation engine in Action. Keep tight facility and combined
-- budgets so moving the law outward cannot hide overall growth.
local channel_bytes,channel_nonws,channel_functions=measure('src/fibers/channel.lua')
local mailbox_bytes,mailbox_nonws,mailbox_functions=measure('src/fibers/mailbox.lua')
-- Channel uses an explicit causal-frontier
-- state representation. The measured representation cost is under 0.7 KB non-whitespace.
assert(channel_nonws<=7900,
  'Channel section law became bulky: '..channel_nonws..' non-whitespace bytes')
assert(mailbox_nonws<=8800,
  'Mailbox section law became bulky: '..mailbox_nonws..' non-whitespace bytes')
assert(channel_nonws+mailbox_nonws<=16600,
  'Channel/Mailbox section family exceeded budget: '..(channel_nonws+mailbox_nonws)..' non-whitespace bytes')
assert(channel_functions+mailbox_functions<=85,
  'Channel/Mailbox acquired too many named functions: '..(channel_functions+mailbox_functions))
local compact_total_bytes,compact_total_nonws,compact_total_functions=centre_bytes+channel_bytes+mailbox_bytes,centre_nonws+channel_nonws+mailbox_nonws,centre_functions+channel_functions+mailbox_functions
-- Sibling support evidence is explicit and grounding lives in the shared Action seam.
-- Keep the combined family budget tight, including the executable may_support contract.
assert(compact_total_nonws<=87500,
  'clean centre+compact protocols exceeded reviewed budget: '..compact_total_nonws..' non-whitespace bytes')
assert(compact_total_functions<=270,'clean section-completion family acquired too many functions: '..compact_total_functions)

-- Step-15 transactional protocol family. These are facility-local section laws,
-- not additions to the unified execution centre. Keep each family small enough
-- that a generic resource framework cannot hide here by accretion.
local cell_bytes,cell_nonws,cell_functions=measure('src/fibers/cell.lua')
local counter_bytes,counter_nonws,counter_functions=measure('src/fibers/counter.lua')
local pulse_bytes,pulse_nonws,pulse_functions=measure('src/fibers/pulse.lua')
local semaphore_bytes,semaphore_nonws,semaphore_functions=measure('src/fibers/semaphore.lua')
local protocol_nonws=cell_nonws+counter_nonws+pulse_nonws+semaphore_nonws
local protocol_functions=cell_functions+counter_functions+pulse_functions+semaphore_functions
assert(cell_nonws<=5000,'Cell section law became bulky: '..cell_nonws..' non-whitespace bytes')
assert(counter_nonws<=6250,'Counter section law became bulky: '..counter_nonws..' non-whitespace bytes')
assert(pulse_nonws<=5050,'Pulse section law became bulky: '..pulse_nonws..' non-whitespace bytes')
assert(semaphore_nonws<=650,'Semaphore ceased to be thin derived vocabulary: '..semaphore_nonws..' non-whitespace bytes')
assert(protocol_nonws<=16900,'Cell/Counter/Pulse/Semaphore family exceeded budget: '..protocol_nonws)
assert(protocol_functions<=85,'Step-15 protocol family acquired too many named functions: '..protocol_functions)

-- Custody cleanup authority moved into Worlds rather than speculative Lua state.
local scope_bytes,scope_nonws=measure('src/fibers/scope.lua')
-- Structured finalisation and unhandled failures add Worlds-backed laws,
-- not another ownership engine; these increases are separately reviewed.
assert(scope_nonws<=13450,'Scope/custody implementation exceeded reviewed budget: '..scope_nonws)

-- Step 16 adds transactional initial adoption and participant conveniences to
-- Task, plus the exact direct-twin installer copied from the useful original-V1
-- public pattern. Keep both separately visible rather than charging them to
-- facility or scheduler budgets.
local task_bytes,task_nonws,task_functions=measure('src/fibers/task.lua')
local direct_bytes,direct_nonws,direct_functions=measure('src/fibers/internal/direct.lua')
-- Custody-authorised failure consumption is a new V1 safety check.
-- Retain the 200-byte allowance explicitly; no new Task scheduler path exists.
assert(task_nonws<=9250,'Task/public-centre implementation exceeded reviewed budget: '..task_nonws)
assert(task_functions<=30,'Task/public-centre acquired too many named functions: '..task_functions)
assert(direct_nonws<=550 and direct_functions<=2,
  'direct-twin helper ceased to be mechanical: '..direct_nonws..' bytes/'..direct_functions..' functions')

-- Host and accountable-I/O budgets remain the Step-14 gates.
local host_files={'src/fibers/host.lua','src/fibers/timer.lua','src/fibers/host/fake.lua','src/fibers/host/ffi_linux.lua'}
local host_bytes,host_nonws=totals(host_files)
local pre_process_host={bytes=13947,nonws=12024}
local step16_host_nonws=19601
assert(step16_host_nonws-pre_process_host.nonws<=8000,
  'Step16 Process host extension exceeded its reviewed budget')
-- Step 18 adds numeric IPv4/IPv6, datagrams and cryptographic ID seeding.
-- The exact Step-17 reference snapshot remains the baseline for these additions.
local step17_host_nonws=21726
assert(step17_host_nonws-pre_process_host.nonws<=10250,
  'Step14-to-Step17 host extensions exceeded their reviewed budget')
assert(step17_host_nonws-step16_host_nonws<=2250,
  'Step17 File host extension exceeded its reviewed budget')
assert(host_nonws-step17_host_nonws<=4300,
  'Step18 numeric/datagram host growth exceeded reviewed budget: '..(host_nonws-step17_host_nonws))

local io_bytes,io_nonws=totals({'src/fibers/stream.lua','src/fibers/socket.lua'})
-- The raw Stream now supplies general memory/buffered constructors and a
-- multi-commit exact-read convenience. This reviewed increase does not enter
-- Action, Runtime, Socket or the host seam.
assert(io_nonws<=7350,'Stream/Socket common interface exceeded reviewed budget: '..io_nonws)
local byteflow_nonws=select(2,measure('src/fibers/byteflow.lua'))
local rope_nonws=select(2,measure('src/fibers/byteflow/rope.lua'))
local memory_nonws=select(2,measure('src/fibers/stream_memory.lua'))
local buffered_nonws=select(2,measure('src/fibers/stream_buffered.lua'))
local pump_nonws=select(2,measure('src/fibers/stream_pump.lua'))
-- Section completion now validates and returns every sibling observer,
-- including mixed consuming/observing sections (historical defect repair).
assert(byteflow_nonws<=10700,'ByteFlow whole-section law became bulky: '..byteflow_nonws)
assert(rope_nonws<=5200,'persistent Rope became bulky: '..rope_nonws)
assert(memory_nonws<=3300,'memory Stream facade became bulky: '..memory_nonws)
assert(buffered_nonws<=9000,'buffered Stream wrapper became bulky: '..buffered_nonws)
-- A single shared pump replaces two Tasks per wrapper, without a resource-specific
-- runtime branch. Review its size separately from transactional byte semantics.
assert(pump_nonws<=9000,'shared Stream pump exceeded reviewed budget: '..pump_nonws)
assert(byteflow_nonws+rope_nonws+memory_nonws+buffered_nonws+pump_nonws<=35500,
  'combined Stream facilities plus shared pump exceeded reviewed budget')
assert(byteflow_nonws+rope_nonws+memory_nonws+buffered_nonws<=27400,
  'combined transactional Stream facilities exceeded reviewed budget')
print('PASS Stream facilities',byteflow_nonws,rope_nonws,memory_nonws,
  buffered_nonws,pump_nonws,'ByteFlow/Rope/Memory/Buffered/Pump nonws')
local file_bytes,file_nonws,file_functions=measure('src/fibers/file.lua')
assert(file_nonws<=4800,'File/Stream facade exceeded 4.8 KB non-whitespace: '..file_nonws)
assert(file_functions<=20,'File facility exceeded 20 named functions: '..file_functions)
local process_bytes,process_nonws=measure('src/fibers/process.lua')
assert(process_nonws<=4500,'Process facility non-whitespace budget exceeded: '..process_nonws)

print('PASS size',centre_bytes,'unified-centre bytes',centre_functions,'unified-centre functions',
  string.format('centre %d/%d; Channel %d/%d; Mailbox %d/%d; Step15 %d/%d; Scope %d/%d; host %d/%d; Stream/Socket %d/%d; Process %d/%d',
    centre_bytes,centre_nonws,channel_bytes,channel_nonws,mailbox_bytes,mailbox_nonws,
    cell_bytes+counter_bytes+pulse_bytes+semaphore_bytes,protocol_nonws,scope_bytes,scope_nonws,
    host_bytes,host_nonws,io_bytes,io_nonws,process_bytes,process_nonws))
print('PASS Step16 budgets',task_bytes,task_nonws,'Task bytes/nonws',direct_bytes,direct_nonws,
  'direct bytes/nonws')

print('PASS Step17 budgets',file_bytes,file_nonws,'File bytes/nonws',step17_host_nonws-step16_host_nonws,
  'File Linux host extension nonws')
local datagram_nonws=select(2,measure('src/fibers/datagram.lua'))
local address_nonws=select(2,measure('src/fibers/net/address.lua'))
local codec_nonws=select(2,measure('src/fibers/dns/codec.lua'))
local config_nonws=select(2,measure('src/fibers/dns/config.lua'))
local resolver_nonws=select(2,measure('src/fibers/dns/resolver.lua'))
assert(datagram_nonws<=3100,'Datagram facade grew beyond 3.1 KB non-whitespace')
assert(address_nonws<=2750,'numeric endpoint description grew beyond 2.75 KB non-whitespace')
assert(codec_nonws<=17500,'DNS codec grew beyond retained old protocol code')
assert(config_nonws<=3800,'DNS configuration grew beyond 3.8 KB non-whitespace')
-- The shared DNS engine holds bounded inflight admission, one deadline heap,
-- one-task TCP fallback and accountable cleanup. This is protocol code, not
-- a change to the unified semantic centre.
assert(resolver_nonws<=19000,'DNS shared engine grew beyond 19 KB non-whitespace')
print('PASS Step18 budgets',datagram_nonws,address_nonws,codec_nonws,config_nonws,resolver_nonws,
  'Datagram/Address/Codec/Config/Resolver nonws')

-- Step 19: a stackless participant sequencer and a bounded HE race. Neither
-- is permitted to grow into a scheduler, resource machine or transaction DSL.
local routine_nonws=select(2,measure('src/fibers/routine.lua'))
local dial_nonws=select(2,measure('src/fibers/socket/dial.lua'))
assert(routine_nonws<=1250,'Routine ceased to be a small derived sequencer: '..routine_nonws)
assert(dial_nonws<=8300,'named dial race became bulky: '..dial_nonws)
print('PASS Step19 budgets',routine_nonws,dial_nonws,'Routine/HE nonws')
