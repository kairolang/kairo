// A move-only value at a `const x: T?` parameter moves into the `T?` it
// becomes: used after, it is the by-value parameter's error, and a const one
// cannot be moved. A `T?` passed whole is a borrow.

fn take(const v: string?) -> i32 {
    return if v? => 1 else => 0
}

fn two(const v: string?, n: usize) -> i32 {
    return n as i32
}

class Sink {
    fn add(self, const v: string?) { }
    fn op + (const self, const v: string?) -> i32 {
        return 1
    }
}

struct Named {
    var name: string
}

fn reread() -> usize {
    var s: string = "abc"
    take(s)
    return s.size()
}

fn field() -> usize {
    var b = Named { name: "abc" }
    take(b.name)
    return b.name.size()
}

fn konst() -> i32 {
    const s: string = "abc"
    return take(s)
}

fn pointee(p: *Named) -> i32 {
    return take(p->name)
}

fn same_call() -> i32 {
    var s: string = "abc"
    return two(s, s.size())
}

fn members() -> i32 {
    var k         = Sink()
    var s: string = "abc"
    k.add(s)
    var n = k + s
    return k + s
}

fn fine() -> usize {
    var s: string = "abc"
    take(s.copy())
    var n: string? = "abc"
    take(n)
    take(n)
    take("abc")
    take(null)
    return s.size()
}

fn <T> has(const v: T?) -> i32 {
    return if v? => 1 else => 0
}

fn <T> twice(a: T) -> i32 {
    return has<T>(a) + has<T>(a)
}

fn <T> lent(a: T?) -> i32 {
    return has<T>(a) + has<T>(a)
}

fn main() -> i32 {
    lent<string>("abc")
    twice(4)
    return twice("abc")
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=": error"
// CHECK: :27:12: error [SC052E]: 's' is used after being moved
// CHECK: :26:10: note [I900N]: 's' was moved here, into the 'string?' a 'const' parameter takes
// CHECK: :26:11: note [I900N]: 's' has a 'copy' method: write 's.copy()' here if a copy was meant
// CHECK: :33:12: error [SC052E]: 'b.name' is used after being moved
// CHECK: :32:10: note [I900N]: 'b.name' was moved here, into the 'string?' a 'const' parameter takes
// CHECK: :38:17: error [SC182E]: cannot copy a value of type 'string'
// CHECK: :38:17: note [I900N]: 's' is const, so the transfer into the 'string?' a 'const' parameter takes cannot move it
// CHECK: :42:17: error [SC373E]: cannot move a value of type 'string' out of 'p->name'
// CHECK: :47:19: error [SC052E]: 's' is used after being moved
// CHECK: :47:16: note [I900N]: 's' was moved here, into the 'string?' a 'const' parameter takes
// CHECK: :54:17: error [SC052E]: 's' is used after being moved
// CHECK: :53:11: note [I900N]: 's' was moved here, into the 'string?' a 'const' parameter takes
// CHECK: :84:12: error [SC052E]: 'a' is used after being moved in 'twice<string>'
