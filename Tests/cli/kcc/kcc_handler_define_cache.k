// A handler written in C is announced to the build by its macro. Under kcc a -D
// of it reaches the Kairo library's code and the library's cache key together,
// so a link with the handler and one without keep a library each, whichever
// was built first.

fn main() -> i32 {
    crash!("stop")
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf '#include <stdlib.h>\nvoid kairo_crash_handler(const unsigned char *msg, size_t len, int code) { _Exit(7); }\n' > %t.d/hc.c
// RUN: cd %t.d && %kcc -c %s -o main.o
// RUN: cd %t.d && env KAIRO_CACHE_DIR=%t.d/cache env KAIRO_NO_CACHE=0 %kcc main.o hc.c -D__KAIRO_CRASH_HANDLER_SET__ -o with1
// RUN: cd %t.d && env KAIRO_CACHE_DIR=%t.d/cache env KAIRO_NO_CACHE=0 %kcc main.o -o without1
// RUN: test $(ls %t.d/cache/lib | wc -l) -eq 2
// RUN: rm -rf %t.d/cache/lib
// RUN: cd %t.d && env KAIRO_CACHE_DIR=%t.d/cache env KAIRO_NO_CACHE=0 %kcc main.o -o without2
// RUN: cd %t.d && env KAIRO_CACHE_DIR=%t.d/cache env KAIRO_NO_CACHE=0 %kcc main.o hc.c -D__KAIRO_CRASH_HANDLER_SET__ -o with2
// RUN: { for p in with1 without1 without2 with2; do %t.d/$p; echo "$p $?"; done; } 2>&1 | %FileCheck %s
// CHECK: with1 7
// CHECK: without1 {{[1-9][0-9]+}}
// CHECK: without2 {{[1-9][0-9]+}}
// CHECK: with2 7

// The last word for the macro decides, as in clang.
// RUN: cd %t.d && env KAIRO_CACHE_DIR=%t.d/cache env KAIRO_NO_CACHE=0 %kcc main.o -D__KAIRO_CRASH_HANDLER_SET__ -U__KAIRO_CRASH_HANDLER_SET__ -o undef
