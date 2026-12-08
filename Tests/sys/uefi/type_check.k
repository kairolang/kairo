// fs, tty and pipe type-check on x86_64 and aarch64 UEFI, and what UEFI
// cannot do (links, locks, permission bits) is a compile error at each use
// that names the reason.

// CHECK-NOT: error
// LOST-DAG: error [{{[A-Z0-9]+}}]: 'lock' is unavailable: UEFI's file protocol has no locks
// LOST-DAG: error [{{[A-Z0-9]+}}]: 'symlink' is unavailable: UEFI's file systems (FAT) have no links
// LOST-DAG: error [{{[A-Z0-9]+}}]: 'set_mode' is unavailable: UEFI keeps no permission bits

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi, sysroot-aarch64-uefi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/inputs/use_fw_io.k 2>&1 | %FileCheck --allow-empty %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-uefi %S/inputs/use_fw_io.k 2>&1 | %FileCheck --allow-empty %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-uefi %S/inputs/use_unavailable.k 2>&1 || true; } | %FileCheck %s --check-prefix=LOST
