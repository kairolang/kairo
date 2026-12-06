// A comparison is derived only from an operator whose result the derived
// form reads: `!=` from an `op ==` returning bool, `<` `<=` `>` `>=` (and
// `==` / `!=` with no `op ==`) from an `op <=>` returning Ordering. From any
// other result nothing is derived, and the comparison is missing.

struct Proxy {
    var tag: i32
}

struct E {
    var v: i32
    fn op == (self, o: E) -> Proxy { return Proxy { tag: 1 } }
}

struct C {
    var v: i32
    fn op <=> (self, o: C) -> i32 { return self.v - o.v }
    fn op <= (self, o: C) -> bool { return self.v <= o.v }
}

fn f(a: E, b: E, c: C, d: C) {
    var x = a != b
    var y = c < d
    var z = c == d
    var w = c <= d
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-NOT: SC055E
// CHECK-NOT: SC202W
// CHECK: cmp_result_no_derive.k:22:13: error [SC066E]: no operator '!=' for operands 'E' and 'E'
// CHECK: cmp_result_no_derive.k:12:5: note [I900N]: 'op ==' returns 'Proxy'; '!=' is derived from it only when it returns 'bool'
// CHECK: cmp_result_no_derive.k:23:13: error [SC066E]: no operator '<' for operands 'C' and 'C'
// CHECK: cmp_result_no_derive.k:17:5: note [I900N]: 'op <=>' returns 'i32'; '<' is derived from it only when it returns 'Ordering'
// CHECK: cmp_result_no_derive.k:24:13: error [SC066E]: no operator '==' for operands 'C' and 'C'
// CHECK: cmp_result_no_derive.k:17:5: note [I900N]: 'op <=>' returns 'i32'; '==' is derived from it only when it returns 'Ordering'
