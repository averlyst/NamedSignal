# NamedSignal

Todo-list for NamedSignal.

## Todo

- [ ] Migrate to CI workflow from template
- [ ] Figure out if stale states can be optimized/eliminated.
- [ ] Refactor: clean up code and implement new Luau syntax/features.

## In Progress

## Done ✓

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
