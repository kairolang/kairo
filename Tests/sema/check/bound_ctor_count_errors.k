// `T(args)` in a body whose bounds declare constructor requirements is a call
// of all of them (interfaces-requirements.mdx, Constructor Requirements), so
// a count of arguments none of them takes is the error any call gets at the
// construction. A count one of them takes is accepted, whichever bound says
// it.

interface Zero { fn Zero(self) }
interface One { fn One(self, n: i32) }
interface Many derives Zero + One { }

fn <T impl One> too_many() -> T {
    return T(1, 2)
}

fn <T impl One> too_few() -> T {
    return T()
}

fn <T impl Zero> one_for_none() -> T {
    return T(1)
}

fn <T impl Many> neither() -> T {
    return T(1, 2)
}

fn <T impl Many> ok_none() -> T { return T() }
fn <T impl Many> ok_one() -> T { return T(1) }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: bound_ctor_count_errors.k:12:12: error [SC063E]: no matching overload for call to 'T'
// CHECK-NEXT: {{.*}}: note [I900N]: candidate not viable: expects 1 argument(s), 2 given
// CHECK: bound_ctor_count_errors.k:16:12: error [SC021E]: missing argument for parameter 'n'
// CHECK: bound_ctor_count_errors.k:20:12: error [SC063E]: no matching overload for call to 'T'
// CHECK-NEXT: {{.*}}: note [I900N]: candidate not viable: expects 0 argument(s), 1 given
// CHECK: bound_ctor_count_errors.k:24:12: error [SC063E]: no matching overload for call to 'T'
