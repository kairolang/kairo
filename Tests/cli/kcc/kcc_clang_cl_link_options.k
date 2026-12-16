// kcc under clang-cl's command line: /link holds every word after it for
// the linker, as clang-cl reads it. They reach the link job after kairo's
// own words and never the compile line, where a /link would swallow the
// words kairo adds after it and leave the compile with no input.
// --freestanding keeps the test off an MSVC sysroot, which is not
// redistributable.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int add(int a, int b) { return a + b; }\n' > %t.d/a.c

// -### stays before /link: after it, it is a linker word too.
// RUN: cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /nologo a.c -### /link /subsystem:console /entry:start 2>&1 | %FileCheck %s
// CHECK-NOT: error:
// CHECK-NOT: error [
// CHECK-NOT: /subsystem
// CHECK: lld-link
// CHECK-SAME: /subsystem:console /entry:start

// The dash spelling, and /link with nothing after it.
// RUN: cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /nologo a.c -### -link /subsystem:windows 2>&1 | %FileCheck %s --check-prefix=DASH
// RUN: cd %t.d && %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /nologo a.c -### /link 2>&1 | %FileCheck %s --check-prefix=EMPTY
// DASH-NOT: error:
// DASH-NOT: error [
// DASH: lld-link
// DASH-SAME: /subsystem:windows
// EMPTY-NOT: error:
// EMPTY-NOT: error [
// EMPTY: lld-link
