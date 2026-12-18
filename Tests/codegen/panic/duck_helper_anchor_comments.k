// Two comment lines above the code: the call's place must not move onto them.
// Bytes of a comment carry no token, so a token that walked would land here.
class Boom {
    fn value(const self) panic -> i32 { panic 3 }
}

fn <T: type> drop_it(t: T) { t.value() }

fn main() -> i32 {
    drop_it(Boom())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The panic check wraps the call in the generic body in a comma that has no
// bytes of its own. It is expanded at the call, so the error is reported at
// the call (7:30) and not on a comment line, then the instantiation at main's
// call.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK: duck_helper_anchor_comments.k:7:30: error [CL001E]: static assertion failed{{.*}}a call through a '<T: type>' parameter that may panic is not yet supported
// CHECK-NOT: CL002E
// CHECK-NOT: duck_helper_anchor_comments.k:7:30: note
// CHECK: duck_helper_anchor_comments.k:10:5: note [I900N]: in instantiation of function template specialization {{.*}}drop_it{{.*}}Boom{{.*}} requested here
