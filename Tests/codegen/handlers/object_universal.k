// A universal Mach-O file holds one object or archive per architecture. Only the
// target's says whether the program has a handler.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

// --- lit wiring -----------------------------------------------------------
// CHECK: "crash handler found"
// NONE-NOT: handler found
// REQUIRES: clang, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: echo 'void other(void) {}' > %t.d/other.c
// RUN: %clang_c --target=arm64-apple-macos -c %t.d/def.c -o %t.d/def.o
// RUN: %clang_c --target=x86_64-apple-macos -c %t.d/other.c -o %t.d/other.o
// RUN: python3 %S/inputs/object_files.py universal %t.d/both.o arm64:%t.d/def.o x86_64:%t.d/other.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target arm64-apple-macos %s %t.d/both.o --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-apple-macos %s %t.d/both.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: %llvm-ar rcs %t.d/def.a %t.d/def.o
// RUN: %llvm-ar rcs %t.d/other.a %t.d/other.o
// RUN: python3 %S/inputs/object_files.py universal %t.d/both.a arm64:%t.d/def.a x86_64:%t.d/other.a
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target arm64-apple-macos %s %t.d/both.a --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-apple-macos %s %t.d/both.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
