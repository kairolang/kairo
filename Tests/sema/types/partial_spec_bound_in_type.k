// A partial specialization selected by a conformance, read where a type
// names a member of the instantiation (`Sel<Seq>::Out` in an alias). Types
// are resolved before a conformance can be tested, so there the bound is
// taken to hold and checked afterwards: an argument that conforms gets the
// partial's member, and one that does not is an error at the type
// (SC158E), not a silent read of the wrong body.
interface Named {
    fn name(const self) -> i32
}

class Seq {
    pub fn Seq(self) { }
    pub fn name(const self) -> i32 { return 3 }
}

struct <T> Sel {
    pub type Out = i8
}

struct <T impl Named> Sel<T> {
    pub type Out = i16
}

type yes = Sel<Seq>::Out
type no  = Sel<i64>::Out                                // [no]

fn <T, U> same() -> i32 requires __builtin_is_same<T, U>() {
    return 0
}

fn main() -> i32 {
    return same<yes, i16>()
}

// --- lit wiring -----------------------------------------------------------
// RUN: sed 's|.*// \[no\]$||' %s > %t.k
// RUN: %kairo %t.k --type-check-only
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: partial_spec_bound_in_type.k:25:12: error [SC158E]: a type names a member of 'Sel<i64>' where the conformance that selects its partial specialization cannot be tested yet, and the conformance does not hold
// CHECK-NEXT: partial_spec_bound_in_type.k:20:{{[0-9]+}}: note [SC158N]: this conformance; while types are being resolved it is taken to hold
