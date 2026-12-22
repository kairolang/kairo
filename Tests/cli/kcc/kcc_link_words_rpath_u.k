// -rpath <dir> and -u <symbol> are the linker's: the driver spellings reach the
// link as -Wl, does, with nothing left to warn about as unused.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'int main(void) { return 0; }' > %t.d/m.c
// RUN: %kcc --target=x86_64-linux-musl %t.d/m.c -rpath /kairo/rp -u kairo_u_sym -o %t.d/a -### 2>&1 | %FileCheck %s
// CHECK-NOT: unused
// CHECK: {{^}}ld.lld
// CHECK-SAME: -rpath /kairo/rp
// CHECK-SAME: -u kairo_u_sym
