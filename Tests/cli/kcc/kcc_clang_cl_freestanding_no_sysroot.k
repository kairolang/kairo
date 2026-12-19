// kcc under clang-cl's command line with --freestanding: an MSVC root that
// holds no CRT, no libc++ and no Windows SDK libraries is no error. The link
// line names what the build asks for and the linker finds the rest. Without
// --freestanding the same root is refused.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d/empty
// RUN: printf 'int add(int a, int b) { return a + b; }\n' > %t.d/a.c

// RUN: cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding -Xkairo --sysroot-exact -Xkairo --sysroot=%t.d/empty /nologo a.c -### /link /subsystem:console 2>&1 | %FileCheck %s
// CHECK-NOT: error:
// CHECK-NOT: error [
// CHECK: lld-link
// CHECK-SAME: /subsystem:console

// RUN: { cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --sysroot-exact -Xkairo --sysroot=%t.d/empty /nologo a.c -### 2>&1 || true; } | %FileCheck %s --check-prefix=HOSTED
// HOSTED: error [L002E]: MSVC libraries not found
