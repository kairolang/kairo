// Imported by main.k.

priv eval PER: usize = 2

pub ffi "c" fn last_of(n: usize, const a: [i32; n * PER], k: i32) -> i32 {
    return a[n * PER - 1] * 10 + k
}

pub ffi "c++" fn first_to(n: usize, @inout a: [i32; n], k: i32) {
    a[0] = k
}

pub fn total(n: usize, const a: [i32; n]) -> i32 {
    var s = 0
    for v in a {
        s += v
    }

    return s
}
