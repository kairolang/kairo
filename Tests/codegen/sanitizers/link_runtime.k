// A -fsanitize-address / -fsanitize-thread link adds the sanitizer's
// compiler-rt runtime, whole and ahead of the objects, with its .syms export
// list and the glibc libraries it calls. --sanitizer-runtime-dir is the only
// place searched when given. The fake runtime directory below holds empty
// archives: --print-ld-args plans the link without running it.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d/rt %t.d/empty
// RUN: touch %t.d/rt/libclang_rt.asan_static.a %t.d/rt/libclang_rt.asan.a %t.d/rt/libclang_rt.asan.a.syms
// RUN: touch %t.d/rt/libclang_rt.asan_cxx.a %t.d/rt/libclang_rt.tsan.a %t.d/rt/libclang_rt.tsan_cxx.a

// RUN: %kairo %s --target=x86_64-linux-gnu -fsanitize-address --sanitizer-runtime-dir=%t.d/rt --print-ld-args --cache-dir %t.d/k | %FileCheck %s --check-prefix=ASAN
// ASAN: --whole-archive {{[^ ]*}}rt/libclang_rt.asan_static.a --no-whole-archive
// ASAN-SAME: --whole-archive {{[^ ]*}}rt/libclang_rt.asan.a --no-whole-archive --dynamic-list={{[^ ]*}}rt/libclang_rt.asan.a.syms
// ASAN-SAME: --whole-archive {{[^ ]*}}rt/libclang_rt.asan_cxx.a --no-whole-archive {{[^ ]*}}.o
// ASAN-SAME: --no-as-needed -lpthread -lrt -lm -ldl -lresolv

// A runtime with no .syms file links without an export list.
// RUN: %kairo %s --target=x86_64-linux-gnu -fsanitize-thread --sanitizer-runtime-dir=%t.d/rt --print-ld-args --cache-dir %t.d/k | %FileCheck %s --check-prefix=TSAN
// TSAN: --whole-archive {{[^ ]*}}rt/libclang_rt.tsan.a --no-whole-archive --whole-archive {{[^ ]*}}rt/libclang_rt.tsan_cxx.a --no-whole-archive
// TSAN-NOT: asan

// The old layout's -<arch> names are found too.
// RUN: mkdir -p %t.d/old && touch %t.d/old/libclang_rt.tsan-x86_64.a %t.d/old/libclang_rt.tsan_cxx-x86_64.a
// RUN: %kairo %s --target=x86_64-linux-gnu -fsanitize-thread --sanitizer-runtime-dir=%t.d/old --print-ld-args --cache-dir %t.d/k | %FileCheck %s --check-prefix=OLD
// OLD: --whole-archive {{[^ ]*}}old/libclang_rt.tsan-x86_64.a --no-whole-archive --whole-archive {{[^ ]*}}old/libclang_rt.tsan_cxx-x86_64.a

// No runtime in the given directory: an error naming it, nothing linked.
// RUN: { %kairo %s --target=x86_64-linux-gnu -fsanitize-address --sanitizer-runtime-dir=%t.d/empty -o %t.d/a.exe --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --check-prefix=MISSING
// MISSING: error [L002E]: -fsanitize-address: the AddressSanitizer runtime (libclang_rt.asan.a and libclang_rt.asan_cxx.a) for x86_64{{.*}}linux-gnu was not found; looked in:
// MISSING-NEXT: {{.*}}empty
// MISSING-NEXT: the bundled toolchain ships no sanitizer runtimes: pass --sanitizer-runtime-dir
// RUN: test ! -e %t.d/a.exe

// Compiling alone needs no runtime.
// RUN: %kairo %s --target=x86_64-linux-gnu -fsanitize-address --sanitizer-runtime-dir=%t.d/empty -c -o %t.d/a.o --cache-dir %t.d/k
// RUN: test -s %t.d/a.o

// The two sanitizers do not combine.
// RUN: { %kairo %s --target=x86_64-linux-gnu -fsanitize-address -fsanitize-thread --sanitizer-runtime-dir=%t.d/rt --print-ld-args --cache-dir %t.d/k 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: error [L002E]: -fsanitize-address and -fsanitize-thread cannot be combined
