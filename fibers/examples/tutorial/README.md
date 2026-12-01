# Fibers–Worlds tutorial

These 29 runnable programmes carry forward the **numbering, subjects and teaching progression** of pre-Worlds Fibers V1's `examples/tutorial`. They use the current Fibers–Worlds API and are deliberately small, with executable assertions.

Run from the `fibers/` directory in this distribution:

```sh
./tools/run-lua examples/tutorial/00_getting_started.lua
make examples
```

**Environment:** These programmes use the Linux x86-64 FFI host and `texlua`. Examples 18 and 20–24 require local file, TCP/UDP or process support; 20 and 24 use `/bin/sh` or `/bin/cat`. Example 22 resolves a local name through an inline hosts-file fixture and does not depend on an external DNS server. All demonstrations use local resources only. There is no Roblox/Luau host in this distribution.

## Reading sequence

| Programmes | Subject | What to learn |
|---|---|---|
| 00–01 | Starting and direct methods | A worker, a rendezvous and inert `_op` values |
| 02–03 | Alternatives and names | Choice, Timer, named composition |
| 04–05 | Complete actions | Atomic reservation and transactional Task admission |
| 06–07 | Accountable work | Structured Scope boundaries and cooperative cancellation |
| 08–10 | Persistent information | Cell, Mailbox and Pulse |
| 11–15 | Action laws | Strong fallback, replayable versus post-commit callbacks, joint support and explicit cleanup |
| 16–19 | Failure and custody | Structured Task failure, explicit handling, common Stream and negotiated handover |
| 20–24 | Host facilities | Process pipes, TCP streams, DNS/named dialling, UDP and process lifecycle |
| 25–28 | Coordination | Published observations, absolute deadlines, service shutdown and robotic dispatch |

A short introduction is `00 → 01 → 04 → 05 → 06 → 08 → 11 → 15 → 16 → 19 → 22 → 28`.

## What changed from old V1

The programme names have been retained for traceability, **not** to suggest that the old APIs still exist. The new system has a smaller semantic centre and deliberately does not include `Lifetime`, `Effect`, the old nursery/supervisor APIs, `Flow`, `Stream.memory_pair`, a public pipe constructor or the `embed.external` feed API.

The most significant reformulations are:

- **07 Task cancellation:** an explicit, composable cancellation request, observed cooperatively by the Task. It does not claim pre-emptive cancellation of an arbitrary blocked operation.
- **12–13 Effects:** `map`/`guard` remain speculative and `wrap` executes post-commit; the old typed Effect merging, validation and discharge API has **not** been restored. Example 13 uses a pure guard and one post-commit callback, not effect coalescing.
- **14 Defeat obligations:** the old `on_defeat` callback is replaced by explicit Scope responsibility and retirement. It does not assert equivalent automatic loser cleanup.
- **16 Nursery failure:** unhandled failures are accounted for and reported at the structured boundary, without claiming the old automatic fail-fast nursery policy.
- **17 Supervision:** expected failures are explicitly consumed/acknowledged, allowing unrelated work to succeed; there is no Supervisor object.
- **18 Memory Stream:** uses a transactional memory pair, rollback-safe exact reads and the common Stream byte contract.
- **20 Pipes:** uses a Process stdio Stream; `File.pipe` is not a public operation.
- **22 Resolver:** uses the new accountable DNS Resolver and participant-side `Socket.dial` (Happy Eyeballs), with a local fixture.
- **25 Host signals:** uses a Task publishing to Cell/Pulse; it is **not** a demonstration of a real external callback/interrupt adapter.

A full one-to-one disposition of the numbered programmes is in `../../docs/HISTORICAL_TUTORIAL_PORT.csv`.

## Two important distinctions

**Transactional admission is not transactional I/O.** Committed resource admission can be composed with other Ops, but an operating-system effect which follows commitment cannot be rolled back. `wrap` is not part of speculative search.

**Custody is not lexical ancestry.** An explicit Scope can transfer responsibility, while a structured boundary arranges settlement and reports unhandled child failure. To let a resource outlive a Task, hand over its custody before the body returns.

## Other historical examples

The old `examples/recipes`, `examples/gameplay`, `examples/roblox`, `examples/embedding`, `examples/lifetimes` and `examples/case_studies` are **not** included in this tutorial port. Their semantics and host assumptions need separate review; this archive does not claim they are runnable under Fibers–Worlds.
