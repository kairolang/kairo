// When every candidate member's clause is false for the instance, each note
// names the clause, as for free functions. In a generic body the parameter is
// open, so neither candidate is removed.

class <T> M {
    fn M(self) { }
    fn M(self, a: T, b: i32) requires typeof T == i32 { }
    fn M(self, a: T, b: i64) requires typeof T == bool { }
    fn f(self, a: T, b: i32) -> i32 requires typeof T == i32 {
        return 1
    }

    fn f(self, a: T, b: i64) -> i32 requires typeof T == bool {
        return 2
    }

    fn own(self, a: T) -> i32 = self.f(a, 0)
}

fn <U> both(m: *M<U>, x: U) -> i32 = m->f(x, 0)

fn main() -> i32 {
    var m = M<string>()
    var r = m.f("x", 0)
    var w = M<string>("x", 0)
    var i = M("x", 0)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: member_clause_none_viable.k:17:{{[0-9]+}}: error [SC064E]: call to 'f' is ambiguous
// CHECK-DAG: member_clause_none_viable.k:20:{{[0-9]+}}: error [SC064E]: call to 'f' is ambiguous
// CHECK-DAG: member_clause_none_viable.k:24:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'f'
// CHECK-DAG: member_clause_none_viable.k:9:5: note [I900N]: candidate not viable: its 'requires' clause does not hold: this is false for T = string
// CHECK-DAG: member_clause_none_viable.k:13:5: note [I900N]: candidate not viable: its 'requires' clause does not hold: this is false for T = string
// CHECK-DAG: member_clause_none_viable.k:25:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'M'
// CHECK-DAG: member_clause_none_viable.k:26:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'M'
// CHECK-DAG: member_clause_none_viable.k:7:5: note [I900N]: candidate not viable: its 'requires' clause does not hold: this is false for T = string
