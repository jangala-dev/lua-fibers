# Public centre

Fibers V1 keeps the public centre small. The original Fibers V1 remains useful as an API-shape
reference, but this implementation does not restore its Lifetime, Grant, nursery, reaper, Effect,
Machine, Reactor or ownership-store machinery. Worlds remains the semantic authority.

## Root execution and current Scope

```lua
local fibers = require('fibers')

fibers.run(function(scope)
  -- scope is the root responsibility account for this run
end)
```

`fibers.run(fn, options?)` creates a runtime, transactionally creates a root `Scope`, makes it the
current Scope for the root body and calls `fn(scope)`. When the body returns or raises, the root Scope
is sealed, its Task consequences are joined, and its remaining ordinary resources are retired
before settlement. Unhandled Task failures cause the structured boundary to fail rather than
return success. A body error remains primary. See `docs/STRUCTURED.md`.

`fibers.current_scope()` returns the Scope associated mechanically with the currently executing
Fibers participant, or `nil` outside Fibers. The association is execution context only: it does not
determine custody or transactional legality.

`fibers.scope(fn, options?)` and the original-V1-compatible spelling `fibers.scope(options, fn)` create
a fresh structured Scope, run `fn(scope)` with it current, then finalise and settle it.
Supported options are `label` and `recovery_scope` (an already-open Scope to receive failed
cleanup obligations). `Scope.new_op()` remains an explicitly managed custody account.

`fibers.spawn(fn, options?)` is shorthand for performing `fibers.current_scope():spawn_op(...)`.
It requires a current Scope.

## Ops

The semantic Op vocabulary remains:

```text
always / never
choice / or_else
each / together
and_then
guard / map / wrap
```

`Op.named_choice`, `Op.named_each` and `Op.named_together` are presentation helpers. They add no
law. `Op.prefer(a, b, ...)` is right-nested strong `or_else`, so a later branch is eligible only when
the complete earlier branch is established unavailable.

## Direct twins

Where a facility supplies both `foo_op(...)` and `foo(...)`, the direct call is exactly:

```lua
foo(...) == fibers.perform(foo_op(...))
```

The helper introduces no implicit retry, task, lifetime or transaction boundary. Channel, Mailbox,
Cell, Counter, Pulse and Semaphore expose direct twins for their ordinary one-commit operations.
Timer exposes direct `at` and `sleep` twins in addition to `now`.

## Task

A Task is independently accountable execution. `Scope:spawn_op(fn, options?)` is the transactional
form; `Scope:spawn` and `fibers.spawn` are performing conveniences.

The body is called as `fn(work_scope, task)`. Its private work Scope is the current Scope while the
body executes. Body return and complete Task outcome remain distinct: the complete outcome is not
available until the work Scope has settled.

`task:await()` is participant-side convenience over consuming `task:take_outcome_op()`. It returns body values after
complete outcome, preserving multiple values, and re-raises a body error. It is not an Op because the
raise occurs after the outcome observation commits.

Spawn options are deliberately small:

```lua
scope:spawn_op(fn, {
  label = 'worker',
  recovery_scope = optional_open_recovery_scope,
  adopt = {
    { item = socket, from = scope, terms = optional_terms },
  },
})
```

Each `adopt` entry is ordinary negotiated custody transfer into the Task's work Scope. Spawn and all
initial transfers are one complete transaction: a losing larger action starts no coroutine and moves
no responsibility. `from` defaults to the spawning Scope.

## Scope and responsibility

Scope remains a custody endpoint rather than a lexical ownership tree. The core responsibility
operations remain `admit_op`, `offer_op`, `accept_op`, `retire`, `seal_op`, `settle_op` and settlement
observation. `Scope:spawn_op` is built on the same responsibility vocabulary; there is no Task-specific
ownership table.

Task failures add an exact Worlds-backed outstanding obligation at the current custodian.
`scope:failure_op()` observes it; `scope:take_failure_op()` acknowledges it transactionally.
`outcome_op()` does not acknowledge an error. Structured finalisation observes children and
reports unhandled failures; the low-level `Scope.new_op()` account retains manual lifecycle.

Labels and current-Scope association are diagnostic/mechanical metadata only. Worlds `CUSTODY`,
`CUSTODY_OBLIGATION`, resource state and Scope state remain authoritative.

## Information facilities

The V1 information surface now comprises Channel, Mailbox, Cell, Counter, Pulse, Timer and the
derived Semaphore vocabulary. Latch remains deferred unless a workload demonstrates a distinct law
which Task outcome does not already express.

Systems facilities now include accountable File-as-Stream and an accountable
Datagram/DNS stub resolver (see `docs/FILE.md` and `docs/DNS_DATAGRAM.md`).
Step 19 adds `fibers.routine` (stackless multi-commit sequencing without an independent
Task or Scope) and `Socket.dial(scope, resolver, name, port, options?)` (participant-side
Happy Eyeballs with ordinary transactional admission, priority and custody).
See `docs/ROUTINE_DIAL.md`. Host portability and workload validation follow.

`fibers.run` currently accepts only `host`, `query_fuel`, `search_budget` and diagnostic `label`
options. Unknown public options are rejected rather than silently becoming API.
