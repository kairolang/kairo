// `[T;]` from a `[const u64;]` and `*T` from a `*const i64` deduce
// T = const u64 / const i64. A generic body is typed once, over T, so a
// write to a T place passes there and only that instance writes a const
// value. It is SC071E at the argument T is deduced from, naming the
// generic, the parameter and the const type, with a note at the write.
// A body that only reads its T is fine with const data, and a mutable
// argument is fine with a body that writes.

fn <T> first(s: [T;]) -> T {
    return s[0]
}

fn <T> dup0(s: [T;]) {
    s[0] = s[1]
}

fn <T> put(p: *T, q: *T) {
    *p = *q
}

fn <T> peek(p: *T) -> T {
    return *p
}

fn <T> through_local(s: [T;]) {
    var t: T = s[0]
    t = s[1]
}

fn <T> through_ptr(s: [T;]) {
    var q = &s[0]
}

fn main() -> i32 {
    var   v:  [u64]        = [1, 2, 3]
    const cs: [const u64;] = v
    var   ms: [u64;]       = v
    var   a:  i64          = 1
    var   b:  i64          = 2
    const pa: *const i64   = const &a
    const pb: *const i64   = const &b

    // Reads only, or a mutable argument: fine.
    var x = first(cs) + first(ms)
    var y = peek(pa)
    dup0(ms)
    put(&a, &b)
    through_local(ms)

    dup0(cs)
    put(pa, pb)
    through_local(cs)
    through_ptr(cs)
    later(cs)
    return 0
}

// Defined after its caller: its body is not typed yet when the call is.
fn <T> later(s: [T;]) {
    s[1] = s[0]
}

// A record's T is bound by its instance, and its constructor initializes
// a const field: no write, and fine.
class <T> Box {
    pub var v: T
    fn Box(self, a: T) {
        self.v = a
    }
}

fn records() -> i32 {
    var b = Box<const i32>(3)
    return b.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: const_deduced_write_through_t.k:50:10: error [SC071E]: 'dup0' writes a 'T', which is 'const u64' here, and a const value cannot be written; pass a mutable argument
// CHECK: const_deduced_write_through_t.k:14:5: note [I900N]: this assignment writes a 'T'
// CHECK: const_deduced_write_through_t.k:51:9: error [SC071E]: 'put' writes a 'T', which is 'const i64' here
// CHECK: const_deduced_write_through_t.k:18:5: note [I900N]: this assignment writes a 'T'
// CHECK: const_deduced_write_through_t.k:52:19: error [SC071E]: 'through_local' writes a 'T', which is 'const u64' here
// CHECK: const_deduced_write_through_t.k:27:5: note [I900N]: this assignment writes a 'T'
// CHECK: const_deduced_write_through_t.k:53:17: error [SC071E]: 'through_ptr' writes a 'T', which is 'const u64' here
// CHECK: const_deduced_write_through_t.k:31:13: note [I900N]: this takes a pointer that can write a 'T'
// CHECK: const_deduced_write_through_t.k:54:11: error [SC071E]: 'later' writes a 'T', which is 'const u64' here
// CHECK: const_deduced_write_through_t.k:60:5: note [I900N]: this assignment writes a 'T'
