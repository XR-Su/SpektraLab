# Branch context: x-main

`x-main` is a version derived from `main` that develops independently. Treat the two
branches as separate versions as they evolve, with their own product decisions.

When this context was first recorded, `x-main`, local `main` and the locally cached
`origin/main` all pointed to `cd4970fb4ebd5a1fbb8a13c0603b134a0694466c`. There were no
committed differences between them at that point. Check their current heads before relying
on this historical baseline; the live remote was not checked.

## Photo management

Changes to how photos are managed are the main direction for this version. The details
will be decided and implemented incrementally; do not assume a specific new workflow or
that existing library capabilities have already changed. Update this context as decisions
are made, and keep the relevant library documentation aligned with actual behavior.

## Incorporating changes from main

Changes from `main` may be brought into this branch over time. Evaluate them individually
for this version rather than assuming the branches should stay identical. Resolve any
conflicts with this version's established design and behavior in mind, and revisit product
decisions explicitly when a change would affect them.

## Updates

This version does not check for updates or show update prompts. Keep both automatic
and manual update checks disabled when incorporating changes from `main`.
