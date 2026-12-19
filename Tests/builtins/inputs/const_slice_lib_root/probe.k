// A module of a library root that builds a `[const X;]` from a byte string,
// from a list literal, from a list literal passed as an argument and from a
// pack. The value is the sum of the sizes, weighted so a wrong one shows.

pub fn bytes() -> usize {
    const nl: [const u8;] = b"\n\n"
    return nl.size()
}

pub fn list() -> usize {
    const xs: [const i32;] = [1, 2, 3]
    return xs.size()
}

fn width(const s: [const i32;]) -> usize {
    return s.size()
}

pub fn arg() -> usize {
    return width([4, 5])
}

fn count(...xs: i32) -> usize {
    return xs.size()
}

pub fn packed() -> usize {
    return count(1, 2, 3)
}

pub fn total() -> usize {
    return bytes() * 1000 + list() * 100 + arg() * 10 + packed()
}
