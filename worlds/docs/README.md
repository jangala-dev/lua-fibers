# Worlds documentation

**Status: maintained documentation authority map.**

Worlds keeps a deliberately small documentation surface. Prose has different
levels of authority and must not acquire semantic force merely by being present
in the repository.

The maintained documents are:

- `LAWS.md` — **normative semantic laws** for Worlds 0.6.4;
- `MODEL.md` — maintained explanatory model; if prose conflicts with `LAWS.md`,
  the laws win;
- `API.md` — maintained public Lua API for 0.6.4, including the optional
  `worlds.construction` and `worlds.presentation` edge modules;
- `QUERY.md` — normative finite matching Question and partial matching judgement;
- `SHAPE.md` — implementation/representation shape of the clean-boundary kernel;
- `LIVE.md` — the boundary-only execution result;
- `COMPLEXITY.md` — structural complexity notes;
- `THEOREMS.md` — theorem targets and executable evidence, not proofs;
- `PERFORMANCE.md` — maintained performance constitution and deterministic work-ratchet contract;
- `TRUST.md` — maintained in-process trust and borrowed-array contract;
- `VERIFICATION.md` — formal verification obligations;
- `RESEARCH.md` — explicitly non-authoritative research programme;
- `INCIDENCE-ATLAS.md` — explicitly non-authoritative atlas of latent structures
  exposed by the incidence experiments;
- `QUANTUM-CLASSICAL-CORRESPONDENCE.md` — explicitly non-authoritative early
  research note on quantum semantics and possible emergent classical sectors.

Other prose has a local home:

- `../tests/README.md` describes executable test/differential strategy;
- `../CHECKS.md` is the acceptance record captured for this release;
- `../speculation/README.md` indexes deliberately non-authoritative experiments.

`../tests/laws/` preserves compact native executable algebra-law cases retained across the 0.6 design. They do not enlarge the public semantic surface.