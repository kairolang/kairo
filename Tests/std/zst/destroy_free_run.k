// XFAIL: *
// `@destroy` of a pointer to a zero-sized object runs its destructor and
// gives back no bytes; `@free` of a `*T` built from an `@alloc T` block
// does the same. Waits on the dynamic size the allocator is handed for a
// zero-sized pointee being 0: today both calls end in a segmentation fault.

struct Marker {}

fn main() -> i32 {
    var *p = @create Marker()
    @destroy p

    var u? = @alloc Marker
    if !u? { return 1 }
    var *q = u.construct()
    @free q
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
