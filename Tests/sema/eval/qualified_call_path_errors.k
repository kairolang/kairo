class <T> Box {
    eval static fn sz() -> usize {
        return sizeof(T)
    }
}

class <T> Pick {
    pub var n: usize
    eval fn Pick(self, n: usize) {
        self.n = n
    }
}

eval fn width(p: Pick<i64>) -> usize {
    return p.n
}

fn main() -> i32 {
    var a: [i32; Box<i32, i64>::sz()]
    var b: [i32; Box<Nope>::sz()]
    var c: [i32; width(Pick<i32, i64>(2))]
    var d: [i32; Box<i64>::sz()]
    return 0
}

// The generic arguments written on the path before an eval call in a
// computed value (`Box<i32, i64>::sz()`) are checked where the value is
// resolved: too many is an arity error on the record, as in a type
// position, and an argument that does not resolve leaves the length
// uncomputed. A generic eval class's construction (`Pick<i32, i64>(2)`)
// is checked the same way. `Box<i64>::sz()` on line 22 is fine.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: qualified_call_path_errors.k:19:{{[0-9]+}}: error [R032E]: 'Box' takes at most 1 generic argument(s), but 2 were given
// CHECK-DAG: qualified_call_path_errors.k:20:{{[0-9]+}}: error [R021E]: unknown type name 'Nope'
// CHECK-DAG: qualified_call_path_errors.k:20:{{[0-9]+}}: error [SC192E]: an array length must be computed at compile time: a generic argument of this call's path does not resolve
// CHECK-DAG: qualified_call_path_errors.k:21:{{[0-9]+}}: error [R032E]: 'Pick' takes at most 1 generic argument(s), but 2 were given

// Exactly those four: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-4: error [
// COUNT-NOT: error [
