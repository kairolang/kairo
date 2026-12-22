// A thin archive holds paths, not members. The handler, the global allocator's
// record and the note that asks for the Kairo library are found in the files it
// names, and a file that is gone says nothing.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

eval if defined!(__KAIRO_GLOBAL_ALLOCATOR_SET__) {
    compile_error!("global allocator found")
}

// --- lit wiring -----------------------------------------------------------
// CHECK: "crash handler found"
// ALLOC: "global allocator found"
// NONE-NOT: handler found
// REQUIRES: kcc, clang, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {}' > %t.d/def.c
// RUN: %clang_c --target=x86_64-linux-gnu -c %t.d/def.c -o %t.d/def.o
// RUN: %llvm-ar rcsT %t.d/def.a %t.d/def.o
// RUN: head -c 8 %t.d/def.a | grep thin
// RUN: { %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/def.a --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: rm %t.d/def.o
// RUN: %kairo --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target x86_64-linux-gnu %s %t.d/def.a --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not="handler found" --allow-empty
// RUN: %kairo %S/../../alloc/sga_split.k -c --emit-scope=inputs -o %t.d/alloc.o --cache-dir %t.d/c
// RUN: %llvm-ar rcsT %t.d/alloc.a %t.d/alloc.o
// RUN: { %kairo %s %t.d/alloc.a --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ALLOC
// RUN: %kcc %t.d/alloc.a -o %t.d/x -### 2>&1 | %FileCheck %s --check-prefix=PLAN
// PLAN: {{alloc.a .*}}<kairo-library>
