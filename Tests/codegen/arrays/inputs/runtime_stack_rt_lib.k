// The shared library of runtime_stack_rt_shared_run.k: a runtime array of its
// own, filled and summed.

ffi "c" fn rta_lib_sum(n: usize) -> u64 {
    var a: [u8; n]
    for var i: usize = 0; i < n; ++i {
        a[i] = (i % 7) as u8
    }

    var s: u64 = 0
    for var i: usize = 0; i < n; ++i {
        s += a[i] as u64
    }

    return s
}
