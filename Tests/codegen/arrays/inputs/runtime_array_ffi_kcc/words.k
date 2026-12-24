// Included by host.cc: each runtime-array parameter is a pointer to C++.

pub ffi "c" fn ksum(n: usize, const a: [i32; n], k: i32) -> i32 {
    var s = 0
    for v in a {
        s += v
    }

    return s * 100 + k
}

pub ffi "c" fn kbump(n: usize, @inout a: [i32; n]) {
    for var i: usize = 0; i < a.size(); ++i {
        a[i] += 1
    }
}
