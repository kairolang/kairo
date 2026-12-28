// The oom handler's file and the program are compiled apart. Whether the call
// out of a failed allocation returns is fixed when each part is compiled. An
// object's handler turns the define on for the link, and a link built with the
// define refuses Kairo code that calls oom_retry and was compiled without it. A
// handler in a C object of its own turns nothing on.

ffi "c" import "stdio.h"

import builtin::base::alloc::*

static fails_left: i32 = 2

class Flaky {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        if fails_left > 0 {
            fails_left -= 1
            return &null
        }

        return System::alloc(size, align)
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        System::free(ptr, size, align)
    }
}

fn main() -> i32 {
    var *p = @create(in: Flaky) i32(41)
    unsafe {
        printf("created %d\n", *p)
        fflush(&null)
    }

    @destroy(in: Flaky) p
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, kcc, llvm-ar
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/handler.k -c --emit-scope=inputs -o %t.d/h.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -D__KAIRO_OOM_HANDLER_SET__ -c --emit-scope=inputs -o %t.d/with.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.d/without.o --cache-dir %t.d/c
// An object's handler, every Kairo part with the define: the handler runs.
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/with.o %t.d/h.o --kairo-lib -o %t.d/objs.exe --cache-dir %t.d/c
// RUN: { %t.d/objs.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %t.d/h.o -o %t.d/src.exe --cache-dir %t.d/c
// RUN: { %t.d/src.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// CHECK: oom handler
// CHECK-NEXT: oom handler
// CHECK-NEXT: created 41
// CHECK-NEXT: status 0
// A Kairo part without it is refused, wherever the handler is.
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/without.o %t.d/h.o --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=REFUSED
// RUN: test ! -e %t.d/no.exe
// RUN: { env KAIRO_NO_CACHE=0 %kairo %S/handler.k %t.d/without.o --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=REFUSED
// RUN: test ! -e %t.d/no.exe
// RUN: rm -f %t.d/w.a && %llvm-ar rcs %t.d/w.a %t.d/without.o
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/h.o %t.d/w.a --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=MEMBER
// RUN: test ! -e %t.d/no.exe
// REFUSED: error [L008E]: {{.*}}the program is built to call an '@handler(oom)' (__KAIRO_OOM_HANDLER_SET__), but {{.*}}without.o was compiled without that define, so a retry the handler asks for there runs into undefined code; rebuild {{.*}}without.o with -D__KAIRO_OOM_HANDLER_SET__
// MEMBER: error [L008E]: {{.*}}w.a{{.*}} was compiled without that define
// Code that never calls oom_retry is no part of the check: an object by path,
// and an archive member.
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/add.k -c --emit-scope=inputs -o %t.d/add.o --cache-dir %t.d/c
// RUN: rm -f %t.d/a.a && %llvm-ar rcs %t.d/a.a %t.d/add.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %S/handler.k %t.d/add.o %t.d/a.a -o %t.d/add.exe --cache-dir %t.d/c
// RUN: { %t.d/add.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// A member that does call it counts only when the link takes it.
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/unused.k -c --emit-scope=inputs -o %t.d/unused.o --cache-dir %t.d/c
// RUN: rm -f %t.d/u.a && %llvm-ar rcs %t.d/u.a %t.d/unused.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %S/handler.k %t.d/add.o %t.d/u.a -o %t.d/unpulled.exe --cache-dir %t.d/c
// RUN: { %t.d/unpulled.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// A relocatable object that holds the library keeps working.
// RUN: %if system-linux %{ env KAIRO_NO_CACHE=0 %kairo %s %S/handler.k --ld-flags=-r --no-crt --no-default-libs -o %t.d/rel.o --cache-dir %t.d/c %}
// RUN: %if system-linux %{ env KAIRO_NO_CACHE=0 %kairo %t.d/rel.o -o %t.d/rel.exe --cache-dir %t.d/c %}
// RUN: %if system-linux %{ { %t.d/rel.exe; echo "status $?"; } 2>&1 | %FileCheck %s %}
// RUN: %if system-linux %{ env KAIRO_NO_CACHE=0 %kairo %t.d/rel.o --kairo-lib -o %t.d/rel2.exe --cache-dir %t.d/c %}
// RUN: %if system-linux %{ { %t.d/rel2.exe; echo "status $?"; } 2>&1 | %FileCheck %s %}
// RUN: %if system-linux %{ env KAIRO_NO_CACHE=0 %kcc %t.d/rel.o -o %t.d/rel3.exe -Xkairo --cache-dir=%t.d/c %}
// RUN: %if system-linux %{ { %t.d/rel3.exe; echo "status $?"; } 2>&1 | %FileCheck %s %}
// A C object's own handler turns nothing on, and a C object is no part of the
// check: the library never returns from the call and ends the program.
// RUN: printf '#include <stddef.h>\n_Bool kairo_oom_handler(size_t n, size_t a) { return 1; }\n' > %t.d/c.c
// RUN: %kairo %t.d/c.c -c -o %t.d/c.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/without.o %t.d/c.o --kairo-lib -o %t.d/c.exe --cache-dir %t.d/c
// RUN: { %t.d/c.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=DEFAULT
// An object built to retry, in a link without a handler, only ends it too.
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/with.o --kairo-lib -o %t.d/rev.exe --cache-dir %t.d/c
// RUN: { %t.d/rev.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=DEFAULT
// DEFAULT: kairo: out of memory
// DEFAULT: status 134
// kcc: the define on every part, and a .k with its own handler and no define.
// RUN: env KAIRO_NO_CACHE=0 %kcc -D__KAIRO_OOM_HANDLER_SET__ -c %s -o %t.d/km.o -Xkairo --cache-dir=%t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc -D__KAIRO_OOM_HANDLER_SET__ -c %S/handler.k -o %t.d/kh.o -Xkairo --cache-dir=%t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc -D__KAIRO_OOM_HANDLER_SET__ %t.d/km.o %t.d/kh.o -o %t.d/kcc.exe -Xkairo --cache-dir=%t.d/c
// RUN: { %t.d/kcc.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// RUN: cat %S/handler.k %s > %t.d/one.k
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %t.d/one.k -o %t.d/one.o -Xkairo --cache-dir=%t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/one.o -o %t.d/one.exe -Xkairo --cache-dir=%t.d/c
// RUN: { %t.d/one.exe; echo "status $?"; } 2>&1 | %FileCheck %s
// A relocatable link is never refused; its output is, by the link that takes
// it. Nor is a link under --no-builtins, which has no library to return.
// RUN: %if system-linux %{ env KAIRO_NO_CACHE=0 %kairo %t.d/without.o %t.d/h.o --ld-flags=-r --no-crt --no-default-libs -o %t.d/r0.o --cache-dir %t.d/c %}
// RUN: %if system-linux %{ { env KAIRO_NO_CACHE=0 %kairo %t.d/r0.o --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=JOINED %}
// RUN: test ! -e %t.d/no.exe
// JOINED: error [L008E]: {{.*}}r0.o was compiled without that define
// It gets past the check to the linker, which has no library to resolve from.
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/without.o %t.d/h.o --no-builtins --no-oslib --no-syslib --no-stdlib -o %t.d/bare.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=BARE --implicit-check-not="compiled without that define"
// BARE: error [L002E]: undefined symbol
// A C++ object whose included Kairo generic allocates is a part as well.
// RUN: printf '#include "box.k"\nint cxx_part() { return box::boxed<int>(1); }\n' > %t.d/x.cc
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %t.d/x.cc -I %S -o %t.d/x.o -Xkairo --cache-dir=%t.d/c
// RUN: { env KAIRO_NO_CACHE=0 %kairo %S/handler.k %t.d/x.o %t.d/with.o --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// RUN: test ! -e %t.d/no.exe
// CXX: error [L008E]: {{.*}}x.o was compiled without that define
// Its LLVM bitcode too.
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %t.d/x.cc -I %S -flto=full -o %t.d/x-full.o -Xkairo --cache-dir=%t.d/c
// RUN: { env KAIRO_NO_CACHE=0 %kairo %S/handler.k %t.d/x-full.o %t.d/with.o --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=LTO
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %t.d/x.cc -I %S -flto=thin -o %t.d/x-thin.o -Xkairo --cache-dir=%t.d/c
// RUN: { env KAIRO_NO_CACHE=0 %kairo %S/handler.k %t.d/x-thin.o %t.d/with.o --kairo-lib -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=LTO
// RUN: test ! -e %t.d/no.exe
// LTO: error [L008E]: {{.*}}x-{{full|thin}}.o was compiled without that define
// RUN: env KAIRO_NO_CACHE=0 %kcc -D__KAIRO_OOM_HANDLER_SET__ -c %t.d/x.cc -I %S -o %t.d/xd.o -Xkairo --cache-dir=%t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/handler.k %t.d/xd.o %t.d/with.o --kairo-lib -o %t.d/cxx.exe --cache-dir %t.d/c
// RUN: { %t.d/cxx.exe; echo "status $?"; } 2>&1 | %FileCheck %s
