/// A kernel written once and stamped per CPU level, called through a dispatch slot
/// where a level above the build's is cheaper.

/// The number of bytes of `b` equal to `x`.
//@ cpu x86_64:  v3 | v1
//@ cpu aarch64: neon
//@ cpu else:    base count_scalar
//@ below 8: count_scalar
pub inline fn count(b: [const u8;], x: u8) -> usize

priv fn count_scalar(b: [const u8;], x: u8) -> usize
