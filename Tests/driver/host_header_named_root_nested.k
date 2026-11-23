// P012W for an include a header under a named root makes: top.h (under the
// -I root hdrs) includes <vlib/v.h>, which the named root root/ claims
// (it has vlib/) but lacks, so the host's copy is used. The warning sits on
// the include line in top.h, with a note at the import that reached it.
// NIX_CFLAGS_COMPILE's -isystem dir plays the host's /usr/include.

ffi "c++" import "top.h"

fn main() -> i32 {
    return vlib_v()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-glibc
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only -I %S/inputs/host_header/hdrs --cxx-include %S/inputs/host_header/root 2>&1 | %FileCheck %s -DH=%S/inputs/host_header --implicit-check-not=P012W
// CHECK: [[H]]/hdrs/top.h:2:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// CHECK-NEXT: host_header_named_root_nested.k:7:18: note [I900N]: 'top.h' is imported here
// CHECK-NEXT: note [I900N]: the include root '[[H]]/root' has 'vlib' but not 'vlib/v.h'
// CHECK-NEXT: note [P012N]: searched the include roots [[H]]/hdrs, [[H]]/root and the sysroot

// Without a root that claims vlib/, the host header is the floor working as
// documented: no warning.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only -I %S/inputs/host_header/hdrs 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: P012W
// QUIET-NOT: error
