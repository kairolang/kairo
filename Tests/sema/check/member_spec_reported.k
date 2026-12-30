// A member specialization that an error was reported at still counts as
// written: the check that runs again for the next input of the command does
// not ask for the combination it fixes
// REQUIRES: host-linux || sysroot-x86_64-linux-gnu

// RUN: rm -rf %t.d && cp -r %S/inputs/member_spec_reported %t.d
// RUN: cd %t.d && { %kairo -c specs.k x.k y.k --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: specs.k:16:{{[0-9]+}}: error [R052E]: two specializations of 'm' have arguments that are one type for this target
// CHECK: specs.k:12:{{[0-9]+}}: note [R052N]: the other specialization is here
