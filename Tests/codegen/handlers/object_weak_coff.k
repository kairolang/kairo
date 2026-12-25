// In COFF a weak reference and a weak definition are both weak externals. Only
// the definition is the program's handler: a reference nobody resolves is the
// address 0.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

// --- lit wiring -----------------------------------------------------------
// CHECK: "crash handler found"
// NONE-NOT: handler found
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo '__attribute__((weak)) void kairo_crash_handler(void); void call(void) { if (kairo_crash_handler) kairo_crash_handler(); }' > %t.d/ref.c
// RUN: echo '__attribute__((weak)) void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %t.d/ref.c -o %t.d/ref.o
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-pc-windows-msvc %s %t.d/ref.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty %}
// RUN: %clang_c --target=x86_64-pc-windows-msvc -c %t.d/def.c -o %t.d/def.o
// RUN: %if sysroot-x86_64-windows-msvc %{ { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-pc-windows-msvc %s %t.d/def.o --type-check-only 2>&1 || true; } | %FileCheck %s %}
// RUN: %clang_c --target=i686-pc-windows-msvc -c %t.d/ref.c -o %t.d/ref.o
// RUN: %if sysroot-i686-windows-msvc %{ %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target i686-pc-windows-msvc %s %t.d/ref.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty %}
// RUN: %clang_c --target=i686-pc-windows-msvc -c %t.d/def.c -o %t.d/def.o
// RUN: %if sysroot-i686-windows-msvc %{ { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target i686-pc-windows-msvc %s %t.d/def.o --type-check-only 2>&1 || true; } | %FileCheck %s %}
// RUN: %clang_c --target=x86_64-w64-windows-gnu -c %t.d/ref.c -o %t.d/ref.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-w64-windows-gnu %s %t.d/ref.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: %clang_c --target=x86_64-w64-windows-gnu -c %t.d/def.c -o %t.d/def.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-w64-windows-gnu %s %t.d/def.o --type-check-only 2>&1 || true; } | %FileCheck %s
