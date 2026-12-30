// A binder that names a payload is a use of the matched value. In a generic
// body the value is moved at an instance whose type cannot be copied, so a
// binder read after that is an error at that instance.
enum <T> Holder {
    Some { v: T },
    None,
}

fn <T> eat(h: Holder<T>) -> usize { return 1 }
fn <T> look(const v: T) -> usize { return 1 }

fn <T> after_a_call(from: Holder<T>) -> usize {
    var h = from
    match h {
        case .Some(const v) {
            eat(h)
            return look(v)
        }
        default { return 0 }
    }
}

fn main() -> i32 {
    var n = after_a_call(Holder<i32>::Some { v: 1 })
    var s = after_a_call(Holder<string>::Some { v: "s".copy() })
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: match_binder_after_move_generic.k:[[#@LINE-7]]:{{[0-9]+}}: error [SC052E]: 'h' is used after being moved in 'after_a_call<string>'
// CHECK-NOT: error
