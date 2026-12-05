// An array does not convert to a vector (collections.mdx, Conversions between
// the three): `a as [T]` is SC027E. Where the vector holds the array's own
// elements the fix-it is the owning copy `a.to_vec()`, the array's slice
// member; a vector of other elements and a nullable target get none. The
// fix-it replaces only ` as [T]`, after the operand as written: its own
// parentheses stay, and the error sits at the operand, where the cast starts.

class H {
    pub var items: [i32; 2] = [4, 5]
}

fn main() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var h = H{}
    var v = a as [i32]
    var w = a as [i64]
    var n = a as [i32]?
    var f = h.items as [i32]
    var g = (a) as [i32]
    var ok = a.to_vec()
    return ok.size() as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -w 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: array_as_vector_refused.k:15:13: error [SC027E]: no conversion from '[i32; 3]' to '[i32]': an array does not convert to a vector
// CHECK-NEXT: fix-it:"{{.*}}array_as_vector_refused.k":{15:14-15:23}:".to_vec()"
// CHECK: array_as_vector_refused.k:16:13: error [SC027E]: no conversion from '[i32; 3]' to '[i64]': an array does not convert to a vector
// CHECK-NOT: fix-it
// CHECK: array_as_vector_refused.k:17:13: error [SC027E]: no conversion from '[i32; 3]' to '[i32]': an array does not convert to a vector
// CHECK-NOT: fix-it
// CHECK: array_as_vector_refused.k:18:13: error [SC027E]: no conversion from '[i32; 2]' to '[i32]': an array does not convert to a vector
// CHECK-NEXT: fix-it:"{{.*}}array_as_vector_refused.k":{18:20-18:29}:".to_vec()"
// CHECK: array_as_vector_refused.k:19:14: error [SC027E]: no conversion from '[i32; 3]' to '[i32]': an array does not convert to a vector
// CHECK-NEXT: fix-it:"{{.*}}array_as_vector_refused.k":{19:16-19:25}:".to_vec()"
