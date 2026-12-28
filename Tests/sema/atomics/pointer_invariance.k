// `&n` of an `atomic i64` is a `*atomic i64`. It reaches a `*i64`, and a
// `*i64` reaches it, by no implicit path and no safe cast, at any depth: an
// access through the plain side would not be atomic. Overloads on the two
// coexist, a read-only view may be added, a value is read, and a cast in
// unsafe code stays possible.

ffi "c++" import "inputs/refs.hh"

struct Holder { var p: *i64 }

fn plain(p: *i64) { }

fn shared(p: *atomic i64) { }

fn view(p: *const atomic i64) { }

fn value(x: i64) { }

fn either(p: *i64) -> i32 {
    return 1
}

fn either(p: *atomic i64) -> bool {
    return true
}

fn deep(p: *const *atomic i64) { }

fn items(xs: [const i64;]) { }

fn bump(@inout x: i64) {
    x += 1
}

fn <T> generic(p: *T) { }

fn <T> generic_inout(@inout x: T) { }

fn accepted(n: *atomic i64, m: *i64) {
    shared(n)
    view(n)
    value(*n)
    value(*n + 1)
    var picked: bool = either(n)
    var same         = if picked => n else => n
    shared(same)
    var maybe: *atomic i64? = n
    unsafe {
        var raw  = n as unsafe *atomic i64
        var bare = raw as unsafe *i64
        var back = bare as unsafe *atomic i64
    }
}

fn refused(q: *atomic i64, m: *i64) {
    var n: atomic i64 = 5
    var k: i64        = 1
    plain(&n)
    shared(&k)
    var i1: *i64        = q
    var i2: *atomic i64 = m
    var i3: *i64?       = q
    var c1              = q as *i64
    var c2              = m as *atomic i64
    var h               = Holder { p: q }
    var pp              = m
    deep(&pp)
    var j = if k == 1 => &n else => &k
    generic(&n)
}

fn refused_view(a: *[atomic i64; 2]) {
    items(*a)
}

fn refused_inout() {
    var n: atomic i64 = 5
    bump(&n)
    generic_inout(&n)
}

fn refused_foreign() {
    var n: atomic i32 = 5
    var r             = read_ref(n)
    bump_ref(&n)
    bump_ptr(&n)
}

fn refused_results() {
    var n: atomic i64 = 5
    var a             = &(n = 6)
    var b             = &(n += 6)
    var c             = &++n
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: pointer_invariance.k:58:{{[0-9]+}}: error [SC063E]
// CHECK: pointer_invariance.k:59:{{[0-9]+}}: error [SC063E]
// CHECK: pointer_invariance.k:60:{{[0-9]+}}: error [SC028E]
// CHECK: a write through a plain pointer would not be atomic
// CHECK: pointer_invariance.k:61:{{[0-9]+}}: error [SC028E]
// CHECK: pointer_invariance.k:62:{{[0-9]+}}: error [SC028E]
// CHECK: pointer_invariance.k:63:{{[0-9]+}}: error [SC030E]
// CHECK: pointer_invariance.k:64:{{[0-9]+}}: error [SC030E]
// CHECK: pointer_invariance.k:65:{{[0-9]+}}: error [SC028E]
// CHECK: pointer_invariance.k:67:{{[0-9]+}}: error [SC063E]
// CHECK: pointer_invariance.k:68:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: pointer_invariance.k:69:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: pointer_invariance.k:73:{{[0-9]+}}: error [SC063E]
// CHECK: pointer_invariance.k:78:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: an atomic cannot be passed as '@inout i64'
// CHECK: pointer_invariance.k:79:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: an atomic cannot be passed as '@inout
// CHECK: pointer_invariance.k:85:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: pointer_invariance.k:86:{{[0-9]+}}: error [{{[A-Z]+[0-9]+E}}]
// CHECK: pointer_invariance.k:91:{{[0-9]+}}: error [SC069E]
// CHECK: pointer_invariance.k:92:{{[0-9]+}}: error [SC069E]
// CHECK: pointer_invariance.k:93:{{[0-9]+}}: error [SC069E]
