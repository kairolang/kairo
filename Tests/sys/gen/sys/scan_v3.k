/// find_byte for x86_64 level v3. This file is built on its own with that level's CPU
/// features, so it takes a pointer and a length and calls nothing it does not define.

/// The index of the first `needle` in the `len` bytes at `hay`, or `len`.
pub fn find_byte_v3(hay: unsafe *const u8, len: usize, needle: u8) unsafe -> usize {
    return tail_v3(hay, 0, len, needle)
}

priv fn tail_v3(hay: unsafe *const u8, at: usize, len: usize, needle: u8) unsafe -> usize {
    var i = at
    while i < len {
        if unsafe hay[i] == needle { return i }
        i += 1
    }
    return len
}
