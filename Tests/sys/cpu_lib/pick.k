/// Functions selected by CPU level, for the selection test.

/// The level number of the variant the build's level selected.
//@ cpu x86_64:  v3 | v1
//@ cpu aarch64: neon
//@ cpu else:    base
pub fn variant() -> u32

/// The sum of `xs`. Every variant adds in its own order and gives the same sum.
//@ cpu x86_64:  v3 | v1
//@ cpu aarch64: neon
//@ cpu else:    base
//@ below 4: sum_small
pub fn sum(xs: [const u32;]) -> u64

priv fn variant_v1() -> u32 {
    return 1
}

priv fn variant_v3() -> u32 {
    return 3
}

priv fn variant_neon() -> u32 {
    return 0
}

priv fn variant_base() -> u32 {
    return 0
}

priv fn sum_small(xs: [const u32;]) -> u64 {
    var s: u64 = 0
    for var i: usize = 0; i < xs.size(); ++i {
        s += xs[i]
    }
    return s
}

priv fn sum_v1(xs: [const u32;]) -> u64 {
    return sum_small(xs)
}

// four running sums, as a vector unit would keep them
priv fn sum_v3(xs: [const u32;]) -> u64 {
    var lanes: [u64; 4] = [0, 0, 0, 0]
    var i: usize = 0
    while i + 4 <= xs.size() {
        for var k: usize = 0; k < 4; ++k {
            lanes[k] += xs[i + k]
        }
        i += 4
    }
    var s = lanes[0] + lanes[1] + lanes[2] + lanes[3]
    while i < xs.size() {
        s += xs[i]
        i += 1
    }
    return s
}

priv fn sum_neon(xs: [const u32;]) -> u64 {
    return sum_v3(xs)
}

priv fn sum_base(xs: [const u32;]) -> u64 {
    return sum_small(xs)
}
