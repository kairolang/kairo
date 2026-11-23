ffi "c++" import "vector"

/// The even numbers below `n`.
pub fn evens(n: u32) -> [u32] {
    var out: [u32]
    for var i: u32 = 0; i < n; i += 2 {
        out.push(i)
    }

    return out
}

pub fn total(const xs: [u32]) -> u32 {
    var sum: u32 = 0
    for x in xs {
        sum += x
    }

    return sum
}

pub fn append(@inout xs: [u32], x: u32) {
    xs.push(x)
}

/// Doubles the first element through a pointer.
pub fn double_first(xs: unsafe *[u32]) {
    if xs == &null || xs->is_empty() {
        return
    }

    (*xs)[0] = (*xs)[0] * 2
}
