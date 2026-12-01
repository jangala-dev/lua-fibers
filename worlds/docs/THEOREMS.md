# Theorem targets

**Status: theorem targets and executable evidence; not mathematical proofs.**

The implementation and tests are evidence. The intended formalisation should
state the declarative relations independently and prove the executable kernel
correct against them.

## T1 Geometry well-formedness

Builder output has unique producer/consumer incidence, acyclic Face causality,
exact ingress/egress and the stated causal locality/Point availability law.

Evidence: `tests/run.lua`, `tests/adversarial.lua`.

## T2 Boundary fixed point

`boundary(G)` preserves surviving carriers literally, contains no Face/closed
causal interior and is idempotent:

```text
boundary(boundary(G)) = boundary(G)
```

Evidence: `tests/run.lua`, `tests/history.lua`, live benchmark.

## T3 Matching judgement well-definedness

The declarative partial matching relation depends only on exact open incidence,
target causal-development structure and the induced equality/locality laws. It
is independent of presentation order and of any particular search algorithm.

Evidence: `tests/query.lua`, differential suites.

## T4 World-side boundary sufficiency

For a fixed target/question policy, replacing historical source Geometry by
`boundary(source)` does not change the exact matching solutions. A retained query
engine keeps the outgoing source section rather than closed source history.

Evidence: `tests/history.lua`, ordinary and selected-section differentials.

## T5 Ingress quotient correctness

The endpoint-thread quotient retains exactly the target Membrane equalities
needed by the matching judgement; proper-descendant equality is neither lost nor
leaked between sibling branches.

Evidence: adversarial, nested and branching differential suites.

## T6 Engine soundness and completeness

For every finite Question `Q`, the factor/provenance/Hall engine emits exactly
`Solutions(Q)`: every `yes` is a lawful exact match satisfying `S,T,R,C,E0`, and
every such exact solution is eventually enumerated.

Evidence: `tests/differential.lua`, `tests/restricted-differential.lua`,
`tests/partial-differential.lua`, nested/branching differentials.

## T7 Search epistemics

Finite fuel exhaustion can yield only `more`, never semantic `no`. `no` is
returned only after exhaustive emptiness of one exact finite Question; `done`
only after exhaustion following one or more emitted solutions.

Evidence: native tests and the shape guard.

## T8 join congruence and frame preservation

Supplied open-boundary equations generate the implemented typed equality closure
on Strands/Points/Membranes. Unaffected carriers from the first part survive
literally in the result.

Evidence: native tests plus `tests/laws/close_link_laws.lua` and related
native algebra-law cases.

## T9 Mutual-support normalisation

The causal quotient of a cyclic SCC is one joint Face, the condensation is
acyclic, and external open boundary is preserved.

Evidence: `tests/laws/symmetric_close_cycle_joint.lua`,
`joint_scc_preserves_external_boundary.lua`, `multiple_joint_sccs.lua`.

## T10 Joint locality

A joint Face resides at the least common enclosing Membrane of the member Faces
after induced Membrane equations.

Evidence: `tests/laws/cross_locality_joint_lca.lua`,
`joint_scc_order_and_lca.lua`.

## T11 advance/history commuting result

`advance(world, development, equations)` is exactly boundary projection of the
ordinary join with `boundary(world)`. Optional `worlds.history` records that
transition without changing future kernel behaviour.

Evidence: definition of `advance`, `tests/history.lua`.

## T12 Presentation-order invariance

Non-semantic presentation choices — compatible equation-family order and Face
input/output enumeration order — do not change external causal result except for
fresh occurrence correspondence where exact materialisation differs.

Evidence: native algebra-law suite.

## T13 Question normal-form completeness

Selected-source queries, selected-target queries, optional targets, explicit
admissibility restrictions and exact seeds are all instances of the single
Question normal form `Q=(A,B,S,T,R,C,E0)` rather than distinct solve semantics.
The public engine agrees with brute-force finite relation enumeration on the
maintained generated suites.

Evidence: `tests/query.lua`, `tests/restricted-differential.lua`,
`tests/partial-differential.lua`.

## Longer-term theorem programme

Formal work should separate:

1. a mechanised declarative partial matching judgement and finite Question relation, separated from the factorised/Hall engine;
2. a declarative quotient/normal-form `JoinSpec` from DSU/SCC materialisation;
3. exact raw Geometry equality from any later support-sensitive observational
   quotient.

## Incidence research theorem targets

The following targets arise from the expanded non-authoritative incidence
experiments. They are not additional release claims.

### T14 Matching decomposition

Characterise the declarative matching judgement as a dependent substitution over
owned Point/Membrane context, coupled to injective allocation of exact Strand
occurrences. Imported Points should act as rigid constants; local distinct
variables should carry no implicit disequality.

Evidence: `speculation/modern/latent_structures.lua` plus the maintained
query/differential suites.

### T15 Structural-row / exact-fibre factorisation

For a fixed instantiated context, prove that structurally identical live Strands
form finite exact occurrence fibres and that unconstrained allocation of `k`
distinct demands from a fibre of size `n` yields the falling factorial
`n!/(n-k)!`, while preserving exact member identity under causal consumption.

Evidence: `speculation/modern/latent_structures.lua`.

### T16 Join image transport

State the largest useful class of joins for which image transport commutes with
carrier kind, placement and ordered Point incidence; characterise separately the
identification, rematerialisation and annihilation introduced by congruence and
SCC contraction. Determine the law for composing image transport across staged
joins.

0.6.3 promotes only the exact construction image and pointwise Presentation
transport as maintained laws.  The stronger classification/composition theorem
remains open.

Evidence: `speculation/modern/join_structures.lua`, the maintained
`tests/construction.lua`, and the between-Worlds construction-groupoid
experiments.

### T17 Factor-incidence realisation

For an appropriate class of external Theories, characterise when face-free
Point-Strand incidence may serve as a factor/configuration presentation and a
Face eliminating an internal Point is sound exactly when the Theory validates
the corresponding boundary consequence.

This target deliberately ranges beyond the current kernel theorem programme. It
should not be formalised until a small Theory contract has settled.

Evidence: `speculation/modern/factor_incidence.lua` and
`speculation/modern/theory_algebras.lua`.
