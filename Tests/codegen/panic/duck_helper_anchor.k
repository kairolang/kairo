class Boom {
    fn value(const self) panic -> i32 { panic 3 }
}

fn <T: type> drop_it(t: T) { t.value() }

fn main() -> i32 {
    drop_it(Boom())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The static_assert of the panic check sits in a preamble helper, which has no
// bytes of the file. Its error stays clang's (CL001E, no re-wrapped CL002E)
// and is reported at the call in the generic body that reached the helper,
// then the note for the instantiation at main's call.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: { %kairo %s -fduck-generics -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// CHECK: duck_helper_anchor.k:5:30: error [CL001E]: static assertion failed{{.*}}a call through a '<T: type>' parameter that may panic is not yet supported
// CHECK-NOT: CL002E
// CHECK-NOT: duck_helper_anchor.k:5:30: note
// CHECK: duck_helper_anchor.k:8:5: note [I900N]: in instantiation of function template specialization {{.*}}drop_it{{.*}}Boom{{.*}} requested here
