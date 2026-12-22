// `(a, b) = e` is a statement whose places are each assigned as by `=`: a
// const or non-place element is rejected where it stands, the value must be a
// tuple with a part for each place, and the form has no value and no compound
// spelling.

fn pair() -> (i32, i32) { return (1, 2) }
fn one() -> i32 { return 1 }
fn take(const x: (i32, i32)) {}

class Owned {
    pub var id: i32 = 0
    pub fn Owned(self) {}
    @move fn Owned(self, other: Self) { self.id = other.id }
}

fn const_places() {
    const c = 1
    var a = 0
    (a, c) = (1, 2)
    (c, a) = pair()
}

fn not_places() {
    var a = 0
    (a, one()) = pair()
    (5, a) = (1, 2)
}

fn arity() {
    var a = 0
    var b = 0
    (a, b) = (1, 2, 3)
    (a, b, a) = pair()
    (a, b) = one()
}

fn as_a_value() {
    var a = 0
    var b = 0
    take((a, b) = pair())
}

fn compound() {
    var a = 0
    var b = 0
    (a, b) += (1, 2)
}

fn moved_part() {
    var from = Owned()
    var into = from
    var to = Owned()
    var n = 0
    (to, n) = (from, 1)
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=__kairo
// CHECK-DAG: tuple_assign_reject.k:19:9: error [SC071E]: cannot assign to 'c': it is const
// CHECK-DAG: tuple_assign_reject.k:20:6: error [SC071E]: cannot assign to 'c': it is const
// CHECK-DAG: tuple_assign_reject.k:25:9: error [SC071E]: left side of assignment is not assignable
// CHECK-DAG: tuple_assign_reject.k:26:6: error [SC071E]: left side of assignment is not assignable
// CHECK-DAG: tuple_assign_reject.k:32:14: error [SC028E]: cannot convert '(i32, i32, i32)' to a tuple of 2 places
// CHECK-DAG: tuple_assign_reject.k:33:17: error [SC028E]: cannot convert '(i32, i32)' to a tuple of 3 places
// CHECK-DAG: tuple_assign_reject.k:34:14: error [SC028E]: cannot convert 'i32' to a tuple of 2 places
// CHECK-DAG: tuple_assign_reject.k:40:10: error [SC071E]: a tuple of places is assigned only by a statement of its own, which has no value
// CHECK-DAG: tuple_assign_reject.k:46:5: error [SC071E]: left side of assignment is not assignable
// CHECK-DAG: tuple_assign_reject.k:54:16: error [SC052E]: 'from' is used after being moved
