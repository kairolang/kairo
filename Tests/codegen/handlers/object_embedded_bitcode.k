// A native object can carry bitcode beside its code. The link uses its symbol
// table, so that is what says whether it has a handler: after a relocatable
// link the bitcode covers only the inputs that had some.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

// --- lit wiring -----------------------------------------------------------
// CHECK: "crash handler found"
// NONE-NOT: handler found
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: echo 'void other(void) {}' > %t.d/other.c
// RUN: %clang_c --target=x86_64-linux-gnu -c -flto -ffat-lto-objects %t.d/def.c -o %t.d/fat-def.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/fat-def.o --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: %clang_c --target=x86_64-linux-gnu -c -flto -ffat-lto-objects %t.d/other.c -o %t.d/fat.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/fat.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// The handler in the code alone, as GNU ld -r joins a fat object and a plain one.
// RUN: %clang_c --target=x86_64-linux-gnu -c -flto %t.d/other.c -o %t.d/elf.bc
// RUN: printf '.globl kairo_crash_handler\nkairo_crash_handler: ret\n.section .llvm.lto,"e",@progbits\n.incbin "elf.bc"\n' > %t.d/elf.s
// RUN: cd %t.d && %clang_c --target=x86_64-linux-gnu -c elf.s -o elf.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/elf.o --type-check-only 2>&1 || true; } | %FileCheck %s
// Mach-O keeps the bitcode in __LLVM,__bitcode.
// RUN: %clang_c --target=arm64-apple-macos -c -flto %t.d/other.c -o %t.d/macho.bc
// RUN: printf '.globl _kairo_crash_handler\n_kairo_crash_handler: ret\n.section __LLVM,__bitcode\n.incbin "macho.bc"\n' > %t.d/macho.s
// RUN: cd %t.d && %clang_c --target=arm64-apple-macos -c macho.s -o macho.o
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target arm64-apple-macos %s %t.d/macho.o --type-check-only 2>&1 || true; } | %FileCheck %s
