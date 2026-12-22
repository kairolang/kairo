// A shared library whose atexit names no module is unloaded while a thread that
// opened scopes in it lives on. The scope stack's exit hook names the library
// itself, so it leaves with it: the thread's exit calls nothing unmapped.

// --- lit wiring -----------------------------------------------------------
// The loader runs with more static TLS room, as in scope_thread_exit_unload.k.
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %S/inputs/exit_lib.k %S/inputs/exit_lib_no_module.c --target=x86_64-linux-gnu --shared -O2 -o %t.d/libexit.so --cache-dir %t.d/lib
// RUN: %kairo %S/inputs/exit_unload.c --target=x86_64-linux-gnu -l dl -o %t.d/loader --cache-dir %t.d/ld
// RUN: env GLIBC_TUNABLES=glibc.rtld.optional_static_tls=16384 %t.d/loader %t.d/libexit.so | %FileCheck %s
// CHECK: ok
