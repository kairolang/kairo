// An ELF object whose symbol table claims 2^58 entries says nothing of the
// program, on its own or in an archive: the reader stops at the first entry it
// cannot read, and the linker reports the file.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

// --- lit wiring -----------------------------------------------------------
// NONE-NOT: handler found
// REQUIRES: clang, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/def.c -o %t.d/def.o
// RUN: python3 %S/inputs/object_files.py endless-symbols %t.d/endless.o %t.d/def.o
// RUN: %llvm-ar rcS %t.d/endless.a %t.d/endless.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/endless.o --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/endless.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
