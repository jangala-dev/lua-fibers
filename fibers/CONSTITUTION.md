# Fibers execution constitution

## Authority

Worlds is the sole authority for programme semantics. Fibers may construct, search and privately advance immutable prospective worlds, but only Runtime publication replaces the current live world.

The execution centre may retain only:

- immutable `Op` structure and disposable compiled indexes;
- finite retained Action and Worlds Question cursors;
- prospective protocol state whose live source remains exact Worlds authority;
- immutable prospective Worlds successors at genuine exact-information barriers;
- exact commit evidence and reconstructible mechanical indexes;
- participant-local post-commit interpretation.

It must not acquire a second representation of semantic legality, ownership, causality, transaction validity or negative evidence.

## One execution path

`fibers.action` is the sole Action evaluator. There is no reference executor plus accelerator and Runtime cannot inject an alternate evaluator.

`fibers.perform` is the sole fibre yield/resume boundary. Root fibres and Tasks use the same execution protocol.

Scheduler coalitions are runtime structure over participant Ops. They are not another Op combinator and do not manufacture user `together` or causal order.

## Worlds boundary

Protocol state is materialised late with `W.development_builder()` and published by `W.advance`.

Deferred exact protocols delegate closure and matching to Worlds Questions. They may privately advance an immutable prospective world so later dynamic work sees the exact successor. Losing branches discard those prospective worlds.

Fibers-side indexes and caches are semantically disposable: deleting them may repeat work but must not change which commits are lawful.

## Facilities

Runtime and Action must not branch on Channel, Mailbox, Scope, Task, Timer, Socket, Process, File or other facility kinds.

Persistent protocols provide **whole unordered causal-section laws**. Action owns composition, preference, causal sections, search, fuel/suspension and materialisation. A protocol must not create a private candidate source, search coroutine or complete-action evaluator.

Exact facilities provide ordinary Geometry builders. Host adapters contain mechanics only.

Responsibility, cancellation and lifecycle remain explicit Worlds authority. No Lua ownership table, semantic child count, private rollback journal or resource-specific reactor may decide validity.

## Composition

Search order is never causal order. `and_then` creates causal succession. `each` shares a parent without sibling supply. `together` adds only explicitly permitted sibling support. Strong `or_else` fallback requires negative evidence about the complete preferred action.

## Commit effects

`guard` and `map` are speculative. `wrap` is participant-local post-commit work and executes exactly once for a committed action. Host syscalls remain bounded post-commit effects unless represented as ordinary host observations/interests.

New fibre starts and protocol-state locators are derived from exact commit evidence rather than discovered by global live-frontier scans.

## Stop signals

Stop and reassess if a change requires:

1. resource-kind legality in Runtime or Action;
2. a mutable Lua table to determine semantic ownership or validity;
3. a second Action evaluator or transaction journal;
4. search or storage order to become causal order;
5. sibling support outside the explicit `together`/coalition/protocol laws;
6. a host effect to be treated as rollback-capable transactional state;
7. an ordinary steady-state protocol hot path to require a global frontier scan where exact commit evidence is available.
