// -fsanitize-address and -fsanitize-thread instrument Kairo code, the builtin
// library's included. Clang's sanitizer codegen reads the main file's entry
// for every global and every function, so a TU compiled with a sanitizer must
// have one; this compiles the whole graph and needs no runtime (nothing links).

static table: [i32; 4] = [1, 2, 3, 4]

fn pick(i: usize) -> i32 {
    return table[i]
}

fn main() -> i32 {
    var local: [i32; 4] = [5, 6, 7, 8]
    return pick(1) + local[2] - 9
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -fsanitize-address --emit=llvm-ir -o %t.d/asan.ll --cache-dir %t.d/k
// RUN: %FileCheck %s --check-prefix=ASAN < %t.d/asan.ll
// ASAN: @main(
// ASAN: asan.module_ctor
// ASAN: attributes #{{[0-9]+}} = { {{.*}}sanitize_address

// RUN: %kairo %s -fsanitize-thread --emit=llvm-ir -o %t.d/tsan.ll --cache-dir %t.d/k
// RUN: %FileCheck %s --check-prefix=TSAN < %t.d/tsan.ll
// TSAN: @main(
// TSAN: call void @__tsan_func_entry(
// TSAN: attributes #{{[0-9]+}} = { {{.*}}sanitize_thread

// The flag is part of the object's cache key: an object built without it is
// not reused for a sanitized build of the same source.
// REQUIRES: llvm-nm
// RUN: %kairo %s -c -o %t.d/plain.o --cache-dir %t.d/c
// RUN: %nm %t.d/plain.o | %FileCheck %s --check-prefix=PLAIN
// PLAIN-NOT: __asan_
// RUN: %kairo %s -fsanitize-address -c -o %t.d/asan.o --cache-dir %t.d/c
// RUN: %nm %t.d/asan.o | %FileCheck %s --check-prefix=ASANOBJ
// ASANOBJ: U {{_?}}__asan_
