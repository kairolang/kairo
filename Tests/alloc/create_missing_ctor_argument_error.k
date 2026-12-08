// @create checks constructor arguments like a direct call: a zero-argument
// @create of a class whose only constructor takes an argument is an error.

// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s

class Good {
    pub var v: i64 = 0
    fn Good(self, x: i64) { self.v = x }
}

fn main() -> i32 {
    var a = Good()
    var *g = @create Good()
    var *h = @create Good(1)
    return 0
}

// CHECK: create_missing_ctor_argument_error.k:12:13: error [SC021E]: missing argument for parameter 'x'
// CHECK: create_missing_ctor_argument_error.k:13:22: error [SC021E]: missing argument for parameter 'x'
