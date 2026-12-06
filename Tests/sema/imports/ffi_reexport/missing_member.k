// A symbol path through a re-exported header reports a name the header does
// not declare where it is written, the way a Kairo module's miss is reported:
// inside the header's namespace, and inside an aliased ffi import's handle.
import pubkos::kos::nope
import aliased::kh::kos::nope as n2
import aliased::kh::absent

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: missing_member.k:4:21: error [R015E]: 'nope' is not declared in 'kos'
// CHECK-DAG: missing_member.k:5:26: error [R015E]: 'nope' is not declared in 'kos'
// CHECK-DAG: missing_member.k:6:21: error [R015E]: 'absent' is not declared in 'kh'
