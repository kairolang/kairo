// `atomic T` is a type of its own: every message and the Sema dump write the
// qualifier, last of the three, whichever order it was declared in.

type Counter = atomic i64

class Stats {
    pub var hits: Counter           = 0
    pub var last: *const atomic i64

    fn Stats(self, last: *const atomic i64) {
        self.last = last
    }
}

fn main() -> i32 {
    var n: atomic i64        = 5
    var s                    = Stats(const &n)
    var a: string            = &n
    var b: string            = &s.hits
    var c: string            = s.last
    var d: typeof n          = 1
    var e: string            = &d
    var f: atomic typeof n   = 1
    var g: string            = &f
    var h: *atomic const i64 = "h"
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK-DAG: :18:21: error [SC028E]: cannot convert '*atomic i64' to 'string'
// CHECK-DAG: :19:21: error [SC028E]: cannot convert '*atomic i64' to 'string'
// CHECK-DAG: :20:21: error [SC028E]: cannot convert '*const atomic i64' to 'string'
// CHECK-DAG: :22:21: error [SC028E]: cannot convert '*i64' to 'string'
// CHECK-DAG: :24:21: error [SC028E]: cannot convert '*atomic i64' to 'string'
// CHECK-DAG: :25:32: error [SC028E]: cannot convert 'string' to '*const atomic i64'
// RUN: { %kairo --type-check-only --print-sema %s 2>&1 || true; } | %FileCheck %s --check-prefix=DUMP
// DUMP: NamedIdentExpr {{.*}}@ 18:22 {{.*}}: atomic i64
