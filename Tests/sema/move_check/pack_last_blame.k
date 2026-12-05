// A pack that is its function's last generic parameter blames its own
// uncopyable element (SC182E), not the parameter before it. A variadic
// enum's pack-expanded payload that wraps the pack (`Box<E>`, `[E]`) is
// SC116E at the field.

fn <T> one(x: T) -> i32 {
    return 1
}

fn <U, ...T> last(u: U, ...args: T) -> i32 {
    var n = 0
    for arg in args {
        n += one(arg)
    }

    return n
}

class <X> Box { var v: X }

enum <T, ...E> Boxed { Ok { v: T }, Err { e: Box<E> }... }
enum <T, ...E> Listed { Ok { v: T }, Err { e: [E] }... }

fn main() -> i32 {
    return last("s", 1, "t")
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: pack_last_blame.k:21:46: error [SC116E]: field 'e' of pack-expanded variant 'Err' builds a type from the pack
// CHECK-DAG: pack_last_blame.k:22:47: error [SC116E]: field 'e' of pack-expanded variant 'Err' builds a type from the pack
// CHECK-DAG: pack_last_blame.k:25:12: error [SC182E]: cannot copy a value of type 'string' in 'last<string, i32, string>': 'arg' is an element of a pack, which a transfer copies
