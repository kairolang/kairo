// Scripts/release.py package writes folders 0755 and files readable by everyone,
// owned by root, whatever modes the staged tree has

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/inputs/package_modes/run.py %S/../../../Scripts %t | %FileCheck %s
// CHECK: tar 0o755 0 0 root root kairo-0.0.0
// CHECK-NEXT: tar 0o755 0 0 root root kairo-0.0.0/sysroot
// CHECK-NEXT: tar 0o644 0 0 root root kairo-0.0.0/sysroot/data.h
// CHECK-NEXT: tar 0o755 0 0 root root kairo-0.0.0/sysroot/tool
// CHECK: zip 0o100644 kairo-0.0.0/sysroot/data.h
// CHECK-NEXT: zip 0o100755 kairo-0.0.0/sysroot/tool
