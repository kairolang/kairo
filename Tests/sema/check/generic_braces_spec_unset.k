// A field only a specialization has, with no value to assume (a safe pointer,
// a `bool`), is left unset by braces in a generic body: the body cannot name
// it. Using the value whole at an instance that specialization serves is the
// error it is at a concrete type, at the use that makes the instance. Reading
// another field, an instance the primary serves, a new value for the local
// before the use and an `eval if` branch the instance does not take are fine.

struct <T> F { var a: i32 = 0 }
struct <T> F<*T> { var a: i32 = 0; var p: *i32 }

struct <T> In { var a: i32 = 0 }
struct <T> In<*T> { var a: i32 = 0; var on: bool }
struct <T> Out { var inner: In<T> = In<T>(); var b: i32 = 0 }

fn <T> use(const f: F<T>) -> i32 {
    return f.a
}

fn <T> returned(t: T) -> F<T> {
    return F<T> { a: 1 }
}

fn <T> passed(t: T) -> i32 {
    var f = F<T> { a: 1 }
    f.a = 2
    return use<T>(f)
}

fn <T> nested(t: T) -> Out<T> {
    var o = Out<T> { inner: In<T> { a: 1 }, b: 2 }
    o.b = 3
    return o
}

fn <T> part(t: T) -> i32 {
    var f = F<T> { a: 1 }
    return f.a
}

fn <T> replaced(t: T, g: F<T>) -> i32 {
    var f = F<T> { a: 1 }
    f = g
    return use<T>(f)
}

fn <T> guarded(t: T) -> i32 {
    var f = F<T> { a: 1 }
    eval if typeof t == i32 {
        return use<T>(f)
    }

    return f.a
}

fn main() -> i32 {
    var x: i32 = 5
    returned(x)
    passed(x)
    nested(x)
    guarded(x)
    part(&x)
    replaced(&x, F<*i32> { a: 1, p: &x })
    guarded(&x)
    returned(&x)
    passed(&x)
    nested(&x)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:64:5: error [SC179E]: a 'F<*i32>' is used before its field 'p' is set, and {{.*}}
// CHECK: k:20:12: note {{.*}}: the braces are written here
// CHECK: k:9:{{[0-9]+}}: note {{.*}}: 'p' is declared here without an initializer
// CHECK-NOT: error
// CHECK: k:65:5: error [SC179E]: a 'F<*i32>' is used before its field 'p' is set, and {{.*}}
// CHECK: k:24:13: note {{.*}}: the braces are written here
// CHECK: k:26:19: note {{.*}}: the value is used here
// CHECK-NOT: error
// CHECK: k:66:5: error [SC179E]: a 'In<*i32>' is used before its field 'on' is set, and {{.*}}
// CHECK: k:30:{{[0-9]+}}: note {{.*}}: the braces are written here
// CHECK: k:32:12: note {{.*}}: the value is used here
// CHECK-NOT: error
