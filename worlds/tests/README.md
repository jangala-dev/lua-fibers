# Worlds test strategy

The semantic laws live in `../docs/LAWS.md`. Tests are executable evidence, not a second prose specification.

## Gate

`make full-check` runs the native 0.6 semantic, query, construction, presentation, history, trust, adversarial, work, mechanical-work, centre and shape suites together with the differential families and the retained algebra-law cases in `tests/laws/`.

The differential suites compare optimised matching/closure/advance paths with deliberately simpler independent enumerations. They are not comparisons with an obsolete Worlds implementation.

`tests/laws/` contains compact executable cases for composition laws retained across the 0.6 design: cut associativity/order invariance, tensor/each, together support, partial cuts, joint SCC normalisation, locality and unordered joint incidence. The small `law_support.lua` helper delegates directly to the public 0.6 API; there is no compatibility Worlds implementation.

## Speculation

`make speculation-check` runs deliberately non-authoritative experiments in `../speculation/`. These are excluded from `full-check`.

## Benchmarks and work gates

`make bench`, `make stress` and `make live` are development/performance probes. Captured benchmark output is not stored as correctness evidence.

`work.lua` and `mechanical-work.lua` are deterministic performance-regression gates. They protect query work, borrowed observation, identity joins, retained realisations, trusted development construction and local live advance without wall-clock thresholds.

## Centre/edge architecture

`centre.lua` loads `worlds._kernel` directly and exercises Geometry, `boundary` and `join` while asserting that neither disposable acceleration nor the matching engine has been loaded. This guards the one-way dependency from edge to centre.
