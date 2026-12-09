// Imported by main.k: a `pub inline` function large enough that the
// optimizer's own cost model leaves a call of it out of line.

@always_inline
pub inline fn churn(seed: u64) -> u64 {
    var h = seed
    for var i: u64 = 0; i < 4; ++i {
        h ^= h >> 33
        h *= 0xff51afd7ed558ccd
        h ^= h >> 29
        h *= 0xc4ceb9fe1a85ec53
        h ^= h >> 32
        if (h & 1) == 0 { h += 0x9e3779b97f4a7c15 } else { h -= 0x632be59bd9b4e019 }
        if (h & 2) == 0 { h ^= h << 7 } else { h ^= h >> 11 }
        if (h & 4) == 0 { h = h * 5 + 1 } else { h = h * 3 + 7 }
        h ^= (h >> 13) * 0x94d049bb133111eb
        h += (h << 17) ^ (h >> 9)
    }

    return h
}
