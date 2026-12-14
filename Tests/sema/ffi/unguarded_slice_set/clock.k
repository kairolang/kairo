// Corpus for plain_first.k and clock_first.k. A guarded import is parsed
// as a header set of its own, which defines struct timespec in musl's
// <bits/alltypes.h>.
eval if defined!(__linux__) {
    ffi "c++" import "clock.h" as c

    pub type Timespec = c::slice::timespec_s

    pub fn fill(t: unsafe *Timespec) unsafe {
        c::slice::fill(t)
    }
}
