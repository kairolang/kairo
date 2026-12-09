/// A function dispatched by CPU level, for the dispatch tests.

/// The level number of the copy that runs: each copy reads the feature
/// macros of its own level.
//@ cpu x86_64:  v4 | v3 | v2 | v1
//@ cpu aarch64: neon
//@ cpu else:    base variant_base
pub inline fn variant() -> u32

priv fn variant_base() -> u32 {
    return 0
}

/// `x` plus the level number of the copy that runs: a call each time, for
/// the dispatch cost bench (a loop cannot hoist it).
//@ cpu x86_64:  v4 | v3 | v2 | v1
//@ cpu aarch64: neon
//@ cpu else:    base step_base
pub inline fn step(x: u64) -> u64

priv fn step_base(x: u64) -> u64 {
    return x
}
