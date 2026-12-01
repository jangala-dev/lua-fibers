# Fibers on Worlds

Fibers is a transactional concurrency library over Worlds. `Op` describes complete actions; `fibers.action` proves them; Worlds remains the semantic authority; Runtime publishes one admitted successor.

There is one Action evaluator, one fibre execution boundary (`fibers.perform`), and no reference executor/accelerator pair or second transaction engine.

## Action algebra

```text
always / never
choice / or_else
each / together
and_then
guard / map / wrap
```

The core laws are:

- `choice`: one admissible alternative commits;
- `each`: siblings must be independently supported from their common parent;
- `together`: protocols may explicitly allow positive sibling support;
- `and_then`: later work observes the staged consequences of earlier work in the same transaction;
- `or_else`: fallback requires negative evidence that the preferred complete action is unavailable;
- `guard` and `map`: speculative/replayable construction;
- `wrap`: participant-local post-commit work.

Scheduler coalitions allow separately waiting fibres to support one another without manufacturing user-level `together` or causal order.

## Protocol state

Persistent protocol state is exact Worlds authority. Channel, Mailbox, Cell, Counter and Pulse expose whole-causal-section completion laws; Action owns composition, preference, retained search and exact materialisation. Semaphore is thin derived Counter vocabulary.

Positive-capacity Channel represents causally ordered FIFO positions as successive frontiers. Unordered simultaneous sends share one frontier, so their order is not invented until a later observation distinguishes a message.

See `docs/PROTOCOLS.md`.

## Public centre

`fibers.run(function(scope) ... end)` establishes a root Scope. `fibers.current_scope()`,
`fibers.scope(...)` and `fibers.spawn(...)` provide the same compact participant-facing shape as the
useful part of original Fibers V1, without restoring its Lifetime/nursery machinery.
Structured boundaries account for forgotten resources and unhandled Task failures;
see `docs/STRUCTURED.md`. Named Op
combinators and exact direct twins are presentation conveniences over the same Op laws.

See `docs/PUBLIC.md` for the consolidated V1-facing surface.

## Responsibility and systems facilities

Scope/custody represents settlement responsibility. Task represents independently accountable execution. Timer, Stream, Socket, Process, File, Datagram and DNS cross a generic host boundary rather than introducing facility-specific scheduler paths.

See:

- `docs/SCOPE.md`
- `docs/TASK.md`
- `docs/HOST.md`
- `docs/STREAM_SOCKET.md`
- `docs/STREAMS_V1.md` (transactional ByteFlow, memory and buffered Streams)
- `docs/PROCESS.md`
- `docs/FILE.md`
- `docs/DNS_DATAGRAM.md`
- `docs/ROUTINE_DIAL.md`

## Architecture

The execution centre may retain immutable Op structure, disposable compiled indexes, retained Action/Worlds Question cursors, prospective protocol state, immutable prospective Worlds successors at exact-information barriers, exact commit evidence and participant-local post-commit interpretation.

It must not acquire resource-kind legality, mutable semantic ownership tables, private rollback journals, a second evaluator, or search-order causality.

`CONSTITUTION.md` and its executable counterpart `tests/constitution.lua` are the architectural gates.

## Examples and tutorial

The transactional memory-frame and buffered File examples are in
`examples/streams/`. The 29-numbered, executable [tutorial programmes](examples/tutorial/README.md) carry across the old V1 teaching progression using current Fibers–Worlds contracts. They deliberately reformulate examples for retired APIs and identify the differences. From `fibers/`, run `make examples`. The tutorial is part of `make release-check`.

## Validation

Run:

```sh
make test
make work
make style
make size
```

The suite includes Action algebra/composition, retained search, causal sections, sibling support, preference, recruitment, Channel causal-frontier/FIFO laws, Mailbox lifecycle/overload laws, Cell replacement, Counter additive/bound laws, Pulse coalescing/closure, derived Semaphore behaviour, hostile composition, custody, Task, host, Socket, Process, File, Datagram, DNS (including shared-engine stress), Routine and named dialling, deterministic work ratchets, constitution, shape, style and size checks.

See `docs/PERFORMANCE.md` for the performance discipline.

## Release hardening

`make release-check` runs both bundled packages' full verification suites.
`docs/RELEASE_HARDENING.md` records the historical-law audit, known gaps and
release gates; `docs/HISTORICAL_TEST_TRIAGE.csv` is its provisional test-file ledger.
The reproducible CPU benchmark runner is `python3 bench/repeat.py --help`.
Passing the current tests is not yet a V1 release decision.
