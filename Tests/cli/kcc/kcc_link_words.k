// Clang words that ask something of the link reach it. -fsanitize=address
// and =thread make the link add that runtime (and say which library is
// missing), -flto and -fno-lto set kairo's --lto, -pthread links pthread
// unless the run links no default libraries, -stdlib=libc++ and
// -static-libstdc++ are already what the link does. What the link cannot
// honour is an error naming the word: another sanitizer's runtime, and a
// C++ library other than libc++.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, sysroot-x86_64-linux-gnu, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d/rt %t.d/empty
// RUN: echo 'int main(void) { return 3; }' > %t.d/m.c
// RUN: touch %t.d/rt/libclang_rt.asan_static.a %t.d/rt/libclang_rt.asan.a %t.d/rt/libclang_rt.asan_cxx.a
// RUN: touch %t.d/rt/libclang_rt.tsan.a %t.d/rt/libclang_rt.tsan_cxx.a

// Sanitizers: the runtime joins the link, or the error names it.
// RUN: { %kcc --target=x86_64-linux-gnu %t.d/m.c -fsanitize=address -Xkairo --sanitizer-runtime-dir=%t.d/rt -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=ASAN
// ASAN: ld.lld {{.*}}--whole-archive {{[^ ]*}}rt/libclang_rt.asan.a
// RUN: { %kcc --target=x86_64-linux-gnu %t.d/m.c -fsanitize=thread -Xkairo --sanitizer-runtime-dir=%t.d/rt -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=TSAN
// TSAN: ld.lld {{.*}}--whole-archive {{[^ ]*}}rt/libclang_rt.tsan.a
// RUN: { %kcc --target=x86_64-linux-gnu %t.d/m.c -fsanitize=address,thread -Xkairo --sanitizer-runtime-dir=%t.d/rt -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: error: invalid argument '-fsanitize=address' not allowed with '-fsanitize=thread'
// RUN: { %kcc --target=x86_64-linux-gnu %t.d/m.c -fsanitize=address -Xkairo --sanitizer-runtime-dir=%t.d/empty -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=MISSING
// MISSING: error [L002E]: -fsanitize-address: the AddressSanitizer runtime (libclang_rt.asan.a
// RUN: { %kcc --target=x86_64-linux-musl %t.d/m.c -fsanitize=address -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=MUSL
// MUSL: -fsanitize-address: the AddressSanitizer runtime needs a dynamically linked glibc Linux target

// A -c run needs no runtime; -fno-sanitize= takes one back.
// RUN: %kcc --target=x86_64-linux-musl -fsanitize=address -c %t.d/m.c -o %t.d/m.o
// RUN: %kcc --target=x86_64-linux-musl -fsanitize=address -fno-sanitize=address %t.d/m.c -o %t.d/m_off

// A sanitizer with no runtime in the link is an error on a link and not on a
// -c run; one that traps needs none.
// RUN: { %kcc %t.d/m.c -fsanitize=undefined -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=UB
// UB: kcc: error: -fsanitize=undefined: the link has the runtimes of address and thread only
// RUN: %kcc -fsanitize=undefined -c %t.d/m.c -o %t.d/ub.o
// RUN: rm -f %t.d/trap
// RUN: %kcc %t.d/m.c -fsanitize=undefined -fsanitize-trap=undefined -o %t.d/trap
// RUN: %t.d/trap; test $? -eq 3

// The --lto level comes from -flto and -fno-lto, last word wins; a bad value is clang's error.
// RUN: { %kcc --target=x86_64-linux-gnu -O3 %t.d/m.c -flto -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LTO
// RUN: { %kcc --target=x86_64-linux-gnu -O3 %t.d/m.c -flto=thin -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LTO
// RUN: { %kcc --target=x86_64-linux-gnu -O3 %t.d/m.c -flto=auto -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=LTO
// LTO: ld.lld {{.*}}--lto-O3
// RUN: { %kcc --target=x86_64-linux-gnu -O3 %t.d/m.c -flto -fno-lto -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=NOLTO --implicit-check-not=--lto-O
// NOLTO: ld.lld
// RUN: { %kcc %t.d/m.c -flto=bogus -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=BADLTO
// BADLTO: kcc: error: unsupported argument 'bogus' to option '-flto='

// -pthread: libpthread joins a musl link, and not a -nostdlib one.
// RUN: { %kcc --target=x86_64-linux-musl %t.d/m.c -pthread -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=PTHREAD
// PTHREAD: ld.lld {{.*}}-lpthread
// RUN: { %kcc --target=x86_64-linux-musl %t.d/m.c -nostdlib -pthread -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=NOLIBS --implicit-check-not=-lpthread
// NOLIBS: ld.lld
// macOS has threads in the C library, so clang names no pthread there.
// RUN: %if sysroot-arm64-macosx %{ { %kcc --target=arm64-apple-macosx11.0 %t.d/m.c -pthread -Xkairo --print-ld-args -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=MACHO --implicit-check-not=-lpthread %}
// MACHO: ld64.lld

// The C++ library: libc++ is the link's own, any other is an error.
// RUN: { %kcc %t.d/m.c -stdlib=libstdc++ -o %t.d/a 2>&1 || true; } | %FileCheck %s --check-prefix=STDLIB
// STDLIB: kcc: error: -stdlib=libstdc++: the toolchain's C++ library is its own libc++
// RUN: rm -f %t.d/run
// RUN: %kcc %t.d/m.c -stdlib=libc++ -static-libstdc++ -o %t.d/run 2> %t.d/run.err
// RUN: not grep 'argument unused' %t.d/run.err
// RUN: %t.d/run; test $? -eq 3
