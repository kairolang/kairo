/// Byte search, one variant per CPU level.

/// The index of the first `needle` in `hay`, or null.
//@ cpu x86_64:  v4 | v3 | v1
//@ cpu aarch64: sve2 | neon
//@ cpu else:    base
//@ below 16: find_byte_scalar
pub fn find_byte(hay: [const u8;], needle: u8) -> usize?

priv fn find_byte_scalar(hay: [const u8;], needle: u8) -> usize?
priv fn find_byte_v1(hay: [const u8;], needle: u8) -> usize?
priv fn find_byte_v3(hay: [const u8;], needle: u8) -> usize?
priv fn find_byte_v4(hay: [const u8;], needle: u8) -> usize?
priv fn find_byte_neon(hay: [const u8;], needle: u8) -> usize?
priv fn find_byte_sve2(hay: [const u8;], needle: u8) -> usize?
priv fn find_byte_base(hay: [const u8;], needle: u8) -> usize?
