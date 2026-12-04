// A type that cannot be destroyed (a deleted destructor, or a C++ one that
// is deleted or not public) is only held through a pointer: a field, a
// local, a by-value parameter, a return value or a temporary of it is an
// error where it is written, and so is an array, a nullable or a container
// of it. A generic body's `var t: T` is reported at the instance that makes
// T such a type, and `@create` of a generic record whose `T` field is one
// at the construction.

ffi "c++" import "undestroyable_values.h"

class Pin {
    pub var n: i32 = 0
    fn Pin(self) { }
    fn op finally(self) = delete
}

class Hold {
    pub var p:  Pin
    pub var ps: [Pin; 2]
    pub var po: Pin? = null
    pub var pv: [Pin]
    pub var dd: DelDtor
    pub var pd: PrivDtor
    pub var pr: ProtDtor
    fn Hold(self) { }
}

fn locals() {
    var a = Pin()
    var o: Pin? = null
    var d: DelDtor
}

fn takes(p: Pin) { }

fn makes() -> Pin {
    return Pin()
}

fn takes_const(const p: Pin) -> i32 {
    return p.n
}

fn temps() -> i32 {
    Pin()
    var n = Pin().n
    return n + takes_const(Pin())
}

class <T> Box {
    pub var x: T
    fn Box(self) { }
}

fn <T> local_of() -> i32 {
    var t: T
    return 1
}

fn generics() -> i32 {
    var bp = @create Box<Pin>()
    return local_of<Pin>()
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: undestroyable_values.k:18:13: error [SC001E]: field 'p' holds a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:19:13: error [SC001E]: field 'ps' holds a '[Pin; 2]' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:20:13: error [SC001E]: field 'po' holds a 'Pin?' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:21:13: error [SC001E]: field 'pv' holds a '[Pin]' by value, which cannot be destroyed: its element type 'Pin' cannot be destroyed
// CHECK-DAG: undestroyable_values.k:22:13: error [SC001E]: field 'dd' holds a 'DelDtor' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:23:13: error [SC001E]: field 'pd' holds a 'PrivDtor' by value, which cannot be destroyed: its destructor is not public
// CHECK-DAG: undestroyable_values.k:24:13: error [SC001E]: field 'pr' holds a 'ProtDtor' by value, which cannot be destroyed: its destructor is not public
// CHECK-DAG: undestroyable_values.k:29:9: error [SC001E]: variable 'a' holds a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:30:9: error [SC001E]: variable 'o' holds a 'Pin?' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:31:9: error [SC001E]: variable 'd' holds a 'DelDtor' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:34:10: error [SC001E]: parameter 'p' takes a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:36:15: error [SC001E]: function 'makes' returns a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:45:5: error [SC001E]: a temporary 'Pin' cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:46:13: error [SC001E]: a temporary 'Pin' cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:47:28: error [SC001E]: a temporary 'Pin' cannot be destroyed: its destructor is deleted
// CHECK-DAG: undestroyable_values.k:61:22: error [SC001E]: cannot construct a 'Box<Pin>': its field 'x' cannot be destroyed, and a constructor must be able to destroy every part it has built
// CHECK-DAG: undestroyable_values.k:62:{{[0-9]+}}: error [SC001E]: in 'local_of<Pin>', variable 't' holds a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// A pointer to one is fine.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOT
// NOT-NOT: undestroyable_values.k:{{[0-9]+}}:{{[0-9]+}}: error {{.*}}'bp'
// The field 'pv' is the one error for '[Pin]': the library's own bodies
// instantiated for it are not reported again.
// NOT-NOT: error [SC001E]: in '[Pin]'
// NOT-NOT: error [SC001E]: in 'move<Pin>'
