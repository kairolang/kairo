// sys::net and the socket operations of sys::poll type-check on x86_64 and
// aarch64 UEFI, the generator's matrix has a firmware call for every
// function, and what UEFI cannot do (a Unix socket's name) is a compile
// error at each use that names the reason.

// MATRIX: net::accept accept4 hand:accept_darwin accept4 accept4 hand:accept_uefi hand:accept_windows accept4 lost lost lost lost
// MATRIX: net::connect hand:connect_posix hand:connect_posix hand:connect_posix hand:connect_posix hand:connect_uefi connect hand:connect_wasip2 lost lost lost lost
// MATRIX: net::lookup hand:lookup_posix hand:lookup_posix hand:lookup_posix hand:lookup_posix hand:lookup_uefi hand:lookup_windows hand:lookup_wasip2 lost lost lost lost
// CHECK-NOT: error
// LOST-DAG: error [{{[A-Z0-9]+}}]: 'unix' is unavailable: the firmware's TCP and UDP protocols have no Unix family: UEFI sockets are IPv4 and IPv6 only
// LOST-DAG: error [{{[A-Z0-9]+}}]: 'unix_abstract' is unavailable: abstract Unix names are Linux's

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, sysroot-aarch64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py matrix | %FileCheck --check-prefix=MATRIX %s
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/inputs/use_net.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi %S/inputs/use_net.k 2>&1 | %FileCheck --allow-empty %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/inputs/use_unix.k 2>&1 || true; } | %FileCheck %s --check-prefix=LOST
