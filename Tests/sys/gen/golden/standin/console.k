/// The firmware console, for the tiers with no os family.

/// Reads from console `slot` into `buf`; returns the bytes read.
pub fn console_read(slot: isize, @inout buf: [u8;]) -> usize
