// Which definitions of kairo_crash_handler a linked input counts for: an
// external one in an object, a bitcode object or an archive member, hidden or
// weak included. A file-local function is not the program's handler, and
// neither is one in a shared library.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: echo 'static void kairo_crash_handler(void) {} void (*keep)(void) = kairo_crash_handler;' > %t.d/local.c
// RUN: %clang_c --target=x86_64-linux-gnu -c -fvisibility=hidden %t.d/def.c -o %t.d/hidden.o
// RUN: %clang_c --target=x86_64-linux-gnu -c -flto %t.d/def.c -o %t.d/bitcode.o
// RUN: %clang_c --target=arm64-apple-macos -c -flto %t.d/def.c -o %t.d/macho-bitcode.o
// RUN: %clang_c --target=x86_64-linux-gnu -c -Dkairo_crash_handler="__attribute__((weak)) kairo_crash_handler" %t.d/def.c -o %t.d/weak.o
// RUN: %llvm-ar rcs %t.d/def.a %t.d/hidden.o
// An archive's members are asked, whether it has a symbol table or none.
// RUN: %llvm-ar rcS %t.d/notable.a %t.d/hidden.o
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/local.c -o %t.d/local.o
// RUN: %clang_c --target=x86_64-linux-gnu -shared -nostdlib -fPIC -fuse-ld=lld %t.d/def.c -o %t.d/libdef.so
// A shared library in an archive does not count; the object after it does.
// RUN: %llvm-ar rcs %t.d/mixed.a %t.d/libdef.so %t.d/weak.o
// RUN: %llvm-ar rcs %t.d/shared.a %t.d/libdef.so
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/hidden.o --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/bitcode.o --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target arm64-apple-macos %s %t.d/macho-bitcode.o --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/weak.o --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/def.a --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/notable.a --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/mixed.a --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: "crash handler found"
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/local.o %t.d/libdef.so %t.d/shared.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// NONE-NOT: handler found
