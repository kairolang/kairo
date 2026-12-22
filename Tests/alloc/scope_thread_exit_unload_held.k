// A shared library is unloaded while a thread of its own is arming the scope
// stack's exit hook, and another thread that opened scopes in it lives on. The
// hook leaves with the library all the same: the other thread's exit calls
// nothing unmapped.

// --- lit wiring -----------------------------------------------------------
// The loader runs with more static TLS room, as in scope_thread_exit_unload.k.
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %S/inputs/exit_lib.k %S/inputs/exit_lib_worker.c --target=x86_64-linux-gnu --shared -O2 -o %t.d/libexit.so --cache-dir %t.d/lib
// RUN: %kairo %S/inputs/exit_unload.c --target=x86_64-linux-gnu -l dl -o %t.d/loader --cache-dir %t.d/ld
// RUN: env GLIBC_TUNABLES=glibc.rtld.optional_static_tls=16384 %t.d/loader %t.d/libexit.so | %FileCheck %s
// CHECK: ok
