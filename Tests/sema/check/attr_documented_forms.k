// Every form the built-in attributes document still type-checks: an
// attribute written bare, and each argument list the attributes that take
// one define. The check for an argument an attribute does not define
// (attr_undefined_args.k) reads the same table.

@packed
struct P1 {
    var a: u8
    var b: u32
}

@align(16)
struct P2 {
    var a: u8
}

@pack(2)
struct P3 {
    var a: u8
    var b: u32
}

@relocatable
class Handle {
    var fd: i32

    @move
    fn Handle(self, other: Self) {
        self.fd = other.fd
    }
}

@layout(declared)
struct Wire {
    var kind: u8
    var len:  u64
}

@layout(c)
struct Timespec {
    var sec:  i64
    var nsec: i64
}

struct Bits {
    @fieldwidth(3)
    var m: u8
}

@deprecated
fn old1(x: i32) -> i32 {
    return x
}

@deprecated("use new1")
fn old2(x: i32) -> i32 {
    return x
}

@no_warn(SC031W)
fn quiet(x: i32) -> i32 {
    return x
}

@unwind
fn relay(x: i32) -> i32 {
    return x
}

@no_unwind
fn keep(x: i32) -> i32 {
    return x
}

@hot_path
fn hot(x: i32) -> i32 {
    return x
}

@cold_path
fn cold(x: i32) -> i32 {
    return x
}

@pure
fn sq(x: i32) -> i32 {
    return x * x
}

@no_inline
fn ni(x: i32) -> i32 {
    return x
}

@always_inline
fn ai(x: i32) -> i32 {
    return x
}

@target("avx2,fma")
fn wide(x: i32) -> i32 {
    return x
}

@export("kairo_attr_forms")
fn exported(x: i32) -> i32 {
    return x
}

@open
enum Signal derives u8 {
    A = 1,
    B = 2
}

@init_priority(450)
var prio: i32 = 1

@unavailable("gone")
fn gone() { }

class Conv {
    var n: i32

    @implicit
    fn op as (const self) -> i32 {
        return self.n
    }

    @copy
    fn Conv(self, other: Self) {
        self.n = other.n
    }
}

fn main() -> i32 {
    var x = 1
    @likely
    if x == 1 {
        x = 2
    }

    @unlikely
    if x == 1 {
        x = 3
    }

    @unpredictable
    if x == 1 {
        x = 4
    }

    @assume(x > 0)
    return 0
}

// --- lit wiring ---
// @target("avx2,fma") names x86 features, so another host checks the file for x86_64.
// RUN: { %kairo %s --type-check-only %if !host-x86_64 %{--target=x86_64-unknown-linux-gnu%} 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --allow-empty
// CHECK-NOT: error [
