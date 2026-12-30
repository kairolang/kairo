// The values of braces in a generic body are judged by the fields of the
// specialization that serves the instance, as braces of its concrete type are:
// a wider number into a narrower field, a literal that does not fit, a list
// literal of another length or with an element that does not fit, a value of a
// type the field does not take. Each is an error at the use that makes the
// instance. A value that converts is fine, and so is every value for a field of
// the type the primary gives it.

struct <T> Wide { var a: i64 = 0; var s: [i32; 2] = [0, 0] }
struct <T> Wide<*T> { var a: i32 = 0; var s: [i32; 2] = [0, 0] }

struct <T> Lit { var a: i32 = 0 }
struct <T> Lit<*T> { var a: u8 = 0 }

struct <T> List { var a: [i32; 2] = [0, 0] }
struct <T> List<*T> { var a: [u8; 2] = [0, 0] }

struct <T> Str { var a: string = "" }
struct <T> Str<*T> { var a: i32 = 0 }

struct <T> View { var a: [i32; 2] = [0, 0] }
struct <T> View<*T> { var a: [const i32;] }

fn <T> narrow(p: T, n: i64) -> Wide<T> {
    return Wide<T> { a: n, s: [1, 2] }
}

fn <T> fits(p: T) -> Wide<T> {
    return Wide<T> { a: 7, s: [1, 2] }
}

fn <T> literal(p: T) -> Lit<T> {
    return Lit<T> { a: 300 }
}

fn <T> small(p: T) -> Lit<T> {
    return Lit<T> { a: if (sizeof T > 4) => 200 else => 100 }
}

fn <T> list(p: T) -> List<T> {
    return List<T> { a: [1, 300] }
}

fn <T> pair(p: T) -> List<T> {
    return List<T> { a: [1, 2] }
}

fn <T> text(p: T) -> Str<T> {
    return Str<T> { a: "x" }
}

fn <T> view(p: T) -> View<T> {
    return View<T> { a: [1, 2] }
}

fn main() -> i32 {
    var x: i32 = 5
    narrow(x, 1)
    literal(x)
    list(x)
    text(x)
    view(x)
    fits(&x)
    small(&x)
    pair(&x)
    narrow(&x, 1)
    literal(&x)
    list(&x)
    text(&x)
    view(&x)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:66:5: error [SC028E]: field 'a' of 'Wide<*i32>' is a 'i32', and the braces give it a 'i64'
// CHECK: k:25:{{[0-9]+}}: note {{.*}}: the braces are written here
// CHECK: k:10:{{[0-9]+}}: note {{.*}}: 'a' is declared here
// CHECK-NOT: error
// CHECK: k:67:5: error [SC028E]: field 'a' of 'Lit<*i32>' is a 'u8', and the braces give it a 'i32'
// CHECK-NOT: error
// CHECK: k:68:5: error [SC028E]: field 'a' of 'List<*i32>' is a '[u8; 2]', and the braces give it a '[i32; 2]'
// CHECK-NOT: error
// CHECK: k:69:5: error [SC028E]: field 'a' of 'Str<*i32>' is a 'i32', and the braces give it a 'string'
// CHECK-NOT: error
// CHECK: k:70:5: error [SC028E]: field 'a' of 'View<*i32>' is a '{{.*}}', and the braces give it a '[i32; 2]'
// CHECK-NOT: error
