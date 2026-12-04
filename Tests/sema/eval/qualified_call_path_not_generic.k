class Plain {
    eval K: usize = 4

    eval static fn sz() -> usize {
        return 4
    }

    class Inner {
        eval static fn sz() -> usize {
            return 2
        }
    }
}

class Pc {
    pub var n: usize
    eval fn Pc(self, n: usize) {
        self.n = n
    }
}

class <eval C: Pc> W {
    eval static fn get() -> usize {
        return C.n
    }
}

fn main() -> i32 {
    var a: [i32; Plain<i32>::sz()]
    var b: [i32; Plain<i32>::K]
    var c: [i32; Plain<i32>::Inner::sz()]
    var d: [i32; Plain::sz()]
    var e: [i32; W<Pc<i32>(4)>::get()]
    var f: [i32; W<Pc(4)>::get()]
    return 0
}

// A generic argument list written on a record with no generic parameters
// in a computed value is refused (R032E), as on an ordinary call's path
// (`Plain<i32>::f()`) and in a type position (`Plain<i32>`): on the name
// right before the member (lines 29 and 30), on an earlier name of the
// path (line 31), and on an eval class built as a generic argument
// (line 33). `Plain::sz()` on line 32 and `W<Pc(4)>` on line 34 are fine.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: qualified_call_path_not_generic.k:29:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: qualified_call_path_not_generic.k:30:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: qualified_call_path_not_generic.k:31:{{[0-9]+}}: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: qualified_call_path_not_generic.k:33:{{[0-9]+}}: error [R032E]: 'Pc' is not generic and takes no generic arguments

// Exactly those four: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-4: error [
// COUNT-NOT: error [
