// Braces in a generic body are typed against one declaration of the record.
// Where a specialization serves the instance and they do not build it, the use
// that makes the instance is an error: a field the specialization does not
// have, an array field of another length, a field left out that has no default
// there. The same braces at an instance the primary serves are fine, and an
// `eval if` branch the instance does not take is not judged.

class NoDef {
    pub var v: i32
    fn NoDef(self, v: i32) {
        self.v = v
    }
}

struct <T> Miss {
    var a: u32 = 0
    var b: u32 = 0
    fn Miss(self, n: i32) { }
}

struct <T> Miss<*T> {
    var a: u32 = 0
    var z: u32 = 0
    fn Miss(self, n: i32) { }
}

struct <T> Plain { var a: u32 = 0; var b: u32 = 0 }
struct <T> Plain<*T> { var a: u32 = 0; var z: u32 = 0 }

struct <T> Len {
    var a: [u8; 2] = [0, 0]
    fn Len(self, n: i32) { }
}

struct <T> Len<*T> {
    var a: [u8; 3] = [0, 0, 0]
    fn Len(self, n: i32) { }
}

struct <T> More {
    var a: u32 = 0
    fn More(self, n: i32) { }
}

struct <T> More<*T> {
    var a: u32   = 0
    var n: NoDef
    fn More(self, n: i32) {
        self.n = NoDef(n)
    }
}

fn <T> miss(p: T) -> Miss<T> {
    return Miss<T> { a: 1, b: 2 }
}

fn <T> plain(p: T) -> Plain<T> {
    return Plain<T> { a: 1, b: 2 }
}

fn <T> len(p: T) -> Len<T> {
    return Len<T> { a: [1, 2] }
}

fn <T> more(p: T) -> More<T> {
    return More<T> { a: 1 }
}

fn <T> guarded(p: T) -> u32 {
    eval if typeof p == i32 {
        var m = Miss<T> { a: 1, b: 2 }
        return m.b
    }

    return 0
}

fn main() -> i32 {
    var x: i32 = 5
    miss(x)
    plain(x)
    len(x)
    more(x)
    guarded(x)
    guarded(&x)
    miss(&x)
    plain(&x)
    len(&x)
    more(&x)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: k:86:5: error [SC040E]: 'Miss<*i32>' has no field named 'b'
// CHECK: note {{.*}}: the braces are written here
// CHECK: note {{.*}}: 'Miss<*i32>' is declared here
// CHECK-NOT: error
// CHECK: k:87:5: error [SC040E]: 'Plain<*i32>' has no field named 'b'
// CHECK-NOT: error
// CHECK: k:88:5: error [SC028E]: field 'a' of 'Len<*i32>' is a '[u8; 3]', and the braces give it a '[u8; 2]'
// CHECK-NOT: error
// CHECK: k:89:5: error [SC371E]: this initializer leaves out field 'n' of 'More<*i32>', which then needs a default, and {{.*}}
// CHECK-NOT: error
