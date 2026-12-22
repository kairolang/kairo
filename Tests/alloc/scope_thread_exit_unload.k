// A shared library that opened scopes on a thread is unloaded while that
// thread lives: the scope stack's exit hook leaves with the library, so the
// thread's exit calls nothing unmapped.
//
// The builtin library's thread variables are initial-exec, and with a scope in
// them they pass glibc's default static TLS room for a loaded library, so the
// loader runs with more of it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %S/inputs/exit_lib.k --target=x86_64-linux-gnu --shared -O2 -o %t.d/libexit.so --cache-dir %t.d/lib
// RUN: %kairo %S/inputs/exit_unload.c --target=x86_64-linux-gnu -l dl -o %t.d/loader --cache-dir %t.d/ld
// RUN: env GLIBC_TUNABLES=glibc.rtld.optional_static_tls=16384 %t.d/loader %t.d/libexit.so | %FileCheck %s
// CHECK: ok
