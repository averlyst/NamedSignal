# NamedSignal

Todo-list for NamedSignal.

## Todo

- [ ] Figure out if stale states can be optimized/eliminated.
- [ ] Implement new Luau syntax/features (export-by-value, classes).
- [ ] Implement `coroutine.finally` to disconnect internal free Wait connection when thread closes.
  - Blocked: callbacks can't be removed, and a `coroutine.wrap`ped thread with one errors when it finishes.

## In Progress

## Done ✓

- [x] Improve performance overall and code cleanup.
- [x] Migrate docs to Astro Starlight w/ AvuraSoft theme and polish.
- [x] Independent tests and benchmarks, using Gohan's Cert as reference baseline.
- [x] Implement `coroutine.finally` to eagerly remove terminal threads from cache, reducing misses.
- [x] Migrate to CI workflow from template
- [x] Always use `task.spawn` when available in Wait, change `ERROR_INFO_MODE` to `"Auto"`.
- [x] Update benchmark results
- [x] Make a square logo
- [x] Add pesde installation instruction to web documentation
- [x] Freeze metatables to improve performance on new Luau version.
- [x] Remove dependence on Types module for public APIs to fix package managers that don't re-export them.
- [x] Add guidance for advanced troubleshooting Luau issues regarding arbitrary type solver limitations.
  - Related FFlags: LuauTypeFunctionSerdeIterationLimit
- [x] Update docs regarding performance to account for v2.3.0 improvements.
  - [x] Update technical documentation listing optimizations.
  - [x] Update comparisons to other libraries
