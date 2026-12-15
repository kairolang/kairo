// `@cxx::new` takes a construction, `T(args)` or `unsafe T(args)`, or the
// array form `[T; n]`: anything else after it is S052E, an array or a
// grouped construction under the prefix included.

class Plain {
    pub var v: i32 = 0
    pub fn Plain(self, x: i32) {
        self.v = x
    }
}

fn main() -> i32 {
    var unsafe *a = @cxx::new unsafe [i32; 4]
    var unsafe *b = @cxx::new unsafe unsafe Plain(1)
    var unsafe *c = @cxx::new unsafe (Plain(2))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: unsafe_ctor_create_parse.k:13:21: error [S052E]: expected a construction after '@cxx::new': '@cxx::new T(args)', or '@cxx::new [T; n]' for an array
// CHECK-NEXT: unsafe_ctor_create_parse.k:13:39: error [S052E]: expected expression, found 'i32'
// CHECK-NEXT: unsafe_ctor_create_parse.k:14:21: error [S052E]: expected a construction after '@cxx::new': '@cxx::new T(args)', or '@cxx::new [T; n]' for an array
// CHECK-NEXT: unsafe_ctor_create_parse.k:15:21: error [S052E]: expected a construction after '@cxx::new': '@cxx::new T(args)', or '@cxx::new [T; n]' for an array
