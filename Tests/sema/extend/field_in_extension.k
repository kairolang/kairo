// The body of an extension and of an interface holds functions and types and
// no field: a static, a constant or a variable there is an error where it is
// written, in a visibility group too. Static functions, types and a method's
// own static stay

class C {
    pub static total: i32 = 1
    pub fn C(self) { }
}

extend C {
    static n: i32 = 5
    pub static const k: i32 = 6
    var v: i32 = 7
    const c: i32 = 8
    eval e: i32 = 9
    pub {
        static grouped: i32 = 10
    }
}

class <T> Box {
    pub var v: i32 = 0
}

extend <T> Box<T> {
    static made: i32 = 0
}

interface Counted {
    static count: i32
    fn next(self) -> i32
}

extend C {
    type Num = i32
    pub struct Pair { var a: i32 }
    static fn six() -> Self::Num { return 6 }
    pub fn next(self) -> i32 {
        static calls: i32 = 0
        calls += 1
        return calls + C::total
    }
}

interface Stepped {
    type Num
    static fn first() -> i32
    fn next(self) -> i32
}

// a field that is no field has its own error and no second one
extend C {
    static untyped i32
}

fn main() -> i32 {
    var c = C()
    return c.next() + C::six()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: field_in_extension.k:12:12: error [S048E]: 'n' is a field in an extension body, which declares functions and types only
// CHECK: field_in_extension.k:13:22: error [S048E]: 'k' is a field in an extension body
// CHECK: field_in_extension.k:14:9: error [S048E]: 'v' is a field in an extension body
// CHECK: field_in_extension.k:15:11: error [S048E]: 'c' is a field in an extension body
// CHECK: field_in_extension.k:16:10: error [S048E]: 'e' is a field in an extension body
// CHECK: field_in_extension.k:18:16: error [S048E]: 'grouped' is a field in an extension body
// CHECK: field_in_extension.k:27:12: error [S048E]: 'made' is a field in an extension body
// CHECK: field_in_extension.k:31:12: error [S048E]: 'count' is a field in an interface body, which declares functions and types only
// CHECK: field_in_extension.k:54:12: error [S058E]: a field declares its type; write 'untyped: T'
// CHECK: field_in_extension.k:54:20: error [S048E]: expected a field, method, or nested type in the type body
