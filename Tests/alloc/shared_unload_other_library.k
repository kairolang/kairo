// Kairo libraries in one process share the heap's entry points, and each ends
// threads by itself: unloading one takes nothing another needs when a thread
// ends.

// --- lit wiring -----------------------------------------------------------
// The loader runs with more static TLS room, as in scope_thread_exit_unload.k.
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %S/inputs/two_images.k --target=x86_64-linux-gnu --shared -O2 -o %t.d/libbase.so --cache-dir %t.d/base
// RUN: %kairo %S/inputs/two_images.k --target=x86_64-linux-gnu --shared -O2 -o %t.d/libfirst.so --cache-dir %t.d/first
// RUN: %kairo %S/inputs/two_images.k --target=x86_64-linux-gnu --shared -O2 -o %t.d/libsecond.so --cache-dir %t.d/second
// RUN: %kairo %S/inputs/two_images_loader.c --target=x86_64-linux-gnu -L %t.d -l base -l dl -l pthread -o %t.d/loader --cache-dir %t.d/ld
// RUN: env LD_LIBRARY_PATH=%t.d GLIBC_TUNABLES=glibc.rtld.optional_static_tls=16384 %t.d/loader %t.d/libfirst.so %t.d/libsecond.so | %FileCheck %s
// CHECK: ok
