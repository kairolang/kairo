// build.py passes --native only where the driver implements it (Linux hosts), so a source build
// on macOS or Windows does not die on its first native object with U017E.

// --- lit wiring -----------------------------------------------------------
// RUN: python3 %S/inputs/build_native_host/check.py %S/../../.. | %FileCheck %s
// CHECK: linux True
// CHECK-NEXT: macos False
// CHECK-NEXT: windows False
// CHECK-NEXT: linux --no-native False
// CHECK-NEXT: linux host sysroot False
// CHECK-NEXT: linux cross False
