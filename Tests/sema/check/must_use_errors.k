// `@must_use` is for a function or a method: on a type, a variable or a
// field it is a misplaced attribute (SC143E), and it takes no arguments.

@must_use
class K {
    var a: i32 = 0
}

@must_use
var g: i32 = 0

class H {
    @must_use
    var f: i32 = 0

    @must_use(1)
    fn ok(self) -> i32 {
        return 1
    }
}

@must_use
fn fine() -> i32 {
    return 1
}

fn main() -> i32 {
    var _ = fine()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC145E
// CHECK: must_use_errors.k:4:1: error [SC143E]: '@must_use' applies only to a function or a method
// CHECK: must_use_errors.k:9:1: error [SC143E]: '@must_use' applies only to a function or a method
// CHECK: must_use_errors.k:13:5: error [SC143E]: '@must_use' applies only to a function or a method
// CHECK: must_use_errors.k:16:5: error [SC144E]: '@must_use' takes no arguments
