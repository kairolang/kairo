// A specialization gives a field a type for which a function called in its value has no
// instance: a `compile_error!` in it is reported, and a bound the type does not meet
// leaves the number to the type of the first declaration's field, which the
// specialization's field does not take. A type argument written in the call is not the
// field's: that number goes in.

interface Add {
    fn op + (const self, const o: Self) -> Self
}

interface Tag {
    static fn tag() -> i32
}

extend i32 impl Tag {
    static fn tag() -> i32 {
        return 32
    }
}

/// No instance for a type of eight bytes.
fn <T impl Add> narrow(t: T) -> T {
    eval if sizeof T == 8 {
        compile_error!("four bytes at the most")
    }

    return t + t
}

fn <T impl Tag> tagged(t: T) -> T {
    return t
}

/// `narrow`, one call further in.
fn <T impl Add> through(t: T) -> T {
    return narrow(t) + t
}

struct <T> Whole { var v: T; var k: i32 }
struct <T> Whole<*T> { var v: *T; var k: i64 }
struct <T> Part { var v: T; var k: i32 }
struct <T> Part<*T> { var v: *T; var k: f64 }

fn <T> gated(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: 1 + narrow(4) }
}

fn <T> gated_written(t: T) -> Whole<T> {
    return Whole<T> { v: t, k: narrow<i32>(4) }
}

fn <T> bound(t: T) -> Part<T> {
    return Part<T> { v: t, k: 1 + tagged(4) }
}

fn <T> bound_written(t: T) -> Part<T> {
    return Part<T> { v: t, k: tagged<i32>(4) }
}

fn <T> deep(t: T, b: bool) -> Whole<T> {
    return Whole<T> { v: t, k: if b => through(4) else => 1 }
}

fn main() -> i32 {
    var y: i32 = 3
    eval if defined!(GATED) {
        gated(&y)
        deep(&y, true)
    } else {
        gated_written(&y)
        bound(&y)
        bound_written(&y)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -DGATED -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=GATED
// RUN: test ! -e %t.exe
// CHECK-NOT: error
// CHECK: k:71:9: error [SC028E]: field 'k' of 'Part<*i32>' is a 'f64', and the braces work its value out in a 'i32', which can give another number; cast the value 'as i32' to take that one
// CHECK-NOT: error
// GATED-NOT: error
// GATED: k:24:11: error [CL001E]: static assertion failed: four bytes at the most
// GATED-NOT: error
