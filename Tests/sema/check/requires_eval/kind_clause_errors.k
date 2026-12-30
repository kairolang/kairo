// A clause that asks what kind of type T is (`__builtin_is_integral`,
// `__builtin_is_floating_point`, `__builtin_is_pointer`) and is false for the
// argument is an error at the use. One in a generic body stays open there,
// and is an error where the body is used with a type it is false for.

struct Pair {
    var a: i32 = 1
    var b: i32 = 2
}

fn <T> whole(const x: T) -> i32 requires __builtin_is_integral<T>() {
    return 1
}

fn <T> real(const x: T) -> i32 requires __builtin_is_floating_point<T>() {
    return 2
}

fn <T> address(const x: T) -> i32 requires __builtin_is_pointer<T>() {
    return 3
}

fn <T> relay(const x: T) -> i32 {
    return whole(x)
}

class <T> Cell {
    pub var v: T

    pub fn Cell(self, v: T) {
        self.v = v
    }

    pub fn grow(self) -> i32 requires __builtin_is_integral<T>() {
        return 4
    }
}

fn two(const x: i32) -> i32 requires __builtin_is_integral<i32>() {
    return x
}

fn main() -> i32 {
    var n  = 3
    var *p = &n
    var s  = Pair {}
    var c  = Cell<f64>(1.5)
    var r  = whole(1.5) + real(n) + address(n) + whole(p) + whole(s)
    r += c.grow()
    r += relay(n)
    r += relay(1.5 as f32)
    return r + whole(true) + real(1.5) + address(p) + two(n)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: kind_clause_errors.k:48:14: error [SC300E]: 'whole<f64>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:11:42: note [SC300N]: this is false for T = f64
// CHECK-NEXT: kind_clause_errors.k:48:27: error [SC300E]: 'real<i32>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:15:41: note [SC300N]: this is false for T = i32
// CHECK-NEXT: kind_clause_errors.k:48:37: error [SC300E]: 'address<i32>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:19:44: note [SC300N]: this is false for T = i32
// CHECK-NEXT: kind_clause_errors.k:48:50: error [SC300E]: 'whole<*i32>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:11:42: note [SC300N]: this is false for T = *i32
// CHECK-NEXT: kind_clause_errors.k:48:61: error [SC300E]: 'whole<Pair>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:11:42: note [SC300N]: this is false for T = Pair
// CHECK-NEXT: kind_clause_errors.k:49:10: error [SC153E]: 'grow' cannot be called on 'Cell<f64>': its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:34:39: note [SC153N]: this is false for 'Cell<f64>'
// CHECK-NEXT: kind_clause_errors.k:51:10: error [SC300E]: 'whole<f32>' cannot be used: its 'requires' clause does not hold
// CHECK-NEXT: kind_clause_errors.k:11:42: note [SC300N]: this is false for T = f32
// CHECK-NEXT: kind_clause_errors.k:24:12: note [I900N]: in instantiation of 'whole<f32>' required here
