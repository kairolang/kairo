// `offsetof` through a tuple member is a fixed place in both forms. The type
// form takes no index yet (SC116E, with the object form as the way to
// write it); the object form takes any index.

struct In { var x: i8; var y: i32 }
struct S { var a: i32; var t: (i8, i64); var arr: [In; 3] }

fn forms(s: S, i: usize) {
    var a = offsetof S.t.1
    var b: unsafe *i64 = offsetof s.t.1
    var c: unsafe *i32 = offsetof s.arr[i].y
    var d = offsetof S.arr[2].y
}

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: :{{9|10|11}}:{{[0-9]+}}: error
// CHECK: offsetof.k:12:22: error [SC116E]: an index in the type form of 'offsetof' is not supported yet; take it through an object, 'offsetof p->a[2].b'
// CHECK-NOT: error
