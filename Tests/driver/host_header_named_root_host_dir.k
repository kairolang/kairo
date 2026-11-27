// An include root named on the command line that is itself one of the host's
// system directories supplies the header as the host does: P012W stays
// silent for it, both as an -I root (clang drops an -I that duplicates a
// system directory, so the header resolves through the host directory) and
// as the only --cxx-include root. Another named root that claims the
// header's directory still gets the warning.
// NIX_CFLAGS_COMPILE's -isystem dir plays the host's /usr/include.

ffi "c++" import "vlib/v.h"

fn main() -> i32 {
    return vlib_v()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-glibc
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only -I %S/inputs/host_header/host 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --cxx-include %S/inputs/host_header/host/ 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: P012W
// QUIET-NOT: error

// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only -I %S/inputs/host_header/host --cxx-include %S/inputs/host_header/root 2>&1 | %FileCheck %s -DH=%S/inputs/host_header --implicit-check-not=P012W
// CHECK: host_header_named_root_host_dir.k:9:18: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// CHECK-NEXT: note [I900N]: the include root '[[H]]/root' has 'vlib' but not 'vlib/v.h'
