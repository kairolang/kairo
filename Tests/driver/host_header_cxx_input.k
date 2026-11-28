// P012W covers the includes of a C or C++ input as it covers an ffi import's
// headers: in the default Linux build a host system directory comes after
// every sysroot root, and when a root named on the command line is missing,
// or holds the header's first directory but not the header, the host's copy
// stood in. The warning sits on the include line of the input, or of the
// header under a named root that made the include. A header the host alone
// provides stays silent whatever roots are named, as does a header a named
// root holds.
// NIX_CFLAGS_COMPILE's -isystem dir plays the host's /usr/include.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-glibc
// RUN: rm -rf %t && mkdir -p %t

// A named root holds vlib/ but not vlib/v.h.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc --type-check-only -I %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=HOLD -DH=%S/inputs/host_header --implicit-check-not=P012W
// HOLD: [[H]]/use_v.cc:2:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// HOLD-NEXT: note [I900N]: the include root '[[H]]/root' has 'vlib' but not 'vlib/v.h'
// HOLD-NEXT: note [P012N]: searched the include roots [[H]]/root and the sysroot before the host's system directories

// A named root that does not exist, as --cxx-include or --ffi-include.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc --type-check-only --cxx-include %t/missing 2>&1 | %FileCheck %s --check-prefix=MISS -DT=%t --implicit-check-not=P012W
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc --type-check-only --ffi-include %t/missing 2>&1 | %FileCheck %s --check-prefix=MISS -DT=%t --implicit-check-not=P012W
// MISS: use_v.cc:2:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory
// MISS-NEXT: note [I900N]: the include root '[[T]]/missing' does not exist

// The include a header under a named root makes is reported at its line.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_top.cc --type-check-only -I %S/inputs/host_header/hdrs -I %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=NEST -DH=%S/inputs/host_header --implicit-check-not=P012W
// NEST: [[H]]/hdrs/top.h:2:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[H]]/host', not in an include root
// NEST-NEXT: note [I900N]: the include root '[[H]]/root' has 'vlib' but not 'vlib/v.h'

// A warning, not an error: the program builds and runs on the host's header.
// RUN: rm -f %t.exe
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc -o %t.exe -I %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=WARN --implicit-check-not=P012W
// WARN: use_v.cc:2:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory
// RUN: %t.exe; test $? -eq 7

// Silent: no root named; a root that does not claim vlib/; a root that holds
// the header.
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc --type-check-only 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc --type-check-only -I %S/inputs/host_header/hdrs --cxx-include %S/inputs/host_header/hdrs 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %S/inputs/host_header/host' %kairo %S/inputs/host_header/use_v.cc --type-check-only -I %S/inputs/host_header/full -I %S/inputs/host_header/root 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: P012W
// QUIET-NOT: error
