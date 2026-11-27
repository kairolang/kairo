// A named root that holds the whole include path supplied the header, even
// when clang then reaches the host's copy: wrap/vlib/v.h is a wrapper that
// #include_next's the host's vlib/v.h, so P012W stays silent. A first path
// component of "." is in every directory and claims nothing: dot.h includes
// <./vlib/v.h>, which the host supplies with no named root claiming vlib/.
// NIX_CFLAGS_COMPILE's -isystem dir plays the host's /usr/include.

ffi "c++" import "vlib/v.h"

fn main() -> i32 {
    return vlib_v()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-glibc
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --cxx-include %S/inputs/host_header/wrap 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/dot_import.k --type-check-only -I %S/inputs/host_header/dot 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: P012W
// QUIET-NOT: error

// The wrapper's root does not silence a missing root named beside it.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %s --type-check-only --cxx-include %S/inputs/host_header/wrap -I %S/inputs/host_header/missing_root 2>&1 | %FileCheck %s --check-prefix=MISS -DH=%S/inputs/host_header --implicit-check-not=P012W
// MISS: inputs/host_header/wrap/vlib/v.h:2:15: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// MISS: note [I900N]: the include root '[[H]]/missing_root' does not exist
