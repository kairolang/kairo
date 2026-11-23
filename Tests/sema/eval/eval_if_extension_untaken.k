// An extension's `eval if` adds only its taken branch's members: a member
// only an untaken branch declares does not exist on the type.

class Box { var v: i32 = 3 }

extend Box {
    eval if false {
        fn gone(self) -> i32 { return 0 }
    } else {
        fn kept(self) -> i32 { return self.v }
    }
}

fn main() -> i32 {
    var b = Box()
    return b.kept() + b.gone()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: eval_if_extension_untaken.k:16:25: error [R025E]: no member named 'gone' in 'Box'
