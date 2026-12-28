// A Kairo shared library built at -O2, where the linker drops the sections
// nothing refers to, is still known to have been compiled with or without the
// oom handler's define: beside a handler the one built with it links and runs,
// and the one built without it is refused. A library is judged by all its
// objects, so one that holds an object built without the define is refused too,
// also an object that never allocates.

ffi "c" import "stdio.h"

ffi "c" {
    fn lib_make() -> i32
}

@handler(oom)
@no_warn(SC391W)
fn on_oom(size: usize, align: usize) -> bool {
    unsafe {
        printf("oom handler\n")
        fflush(&null)
    }

    return true
}

fn main() -> i32 {
    unsafe {
        printf("created %d\n", lib_make())
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/retry_lib.k --shared -O2 -D__KAIRO_OOM_HANDLER_SET__ -o %t.d/libwith.so --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %t.d/libwith.so -o %t.d/with.exe --cache-dir %t.d/c
// RUN: %t.d/with.exe | %FileCheck %s --check-prefix=RAN
// RAN: oom handler
// RAN-NEXT: oom handler
// RAN-NEXT: created 41
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/retry_lib.k --shared -O2 -o %t.d/libwithout.so --cache-dir %t.d/c
// RUN: { env KAIRO_NO_CACHE=0 %kairo %s %t.d/libwithout.so -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.d/no.exe
// CHECK: error [L008E]: {{.*}}libwithout.so was compiled without that define
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/add.k -c --emit-scope=inputs -o %t.d/add.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/retry_lib.k %t.d/add.o --shared -O2 -D__KAIRO_OOM_HANDLER_SET__ -o %t.d/libmixed.so --cache-dir %t.d/c
// RUN: { env KAIRO_NO_CACHE=0 %kairo %s %t.d/libmixed.so -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s --check-prefix=MIXED
// RUN: test ! -e %t.d/no.exe
// MIXED: error [L008E]: {{.*}}libmixed.so was compiled without that define, {{.*}}and any object linked into it too
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/add.k -c --emit-scope=inputs -D__KAIRO_OOM_HANDLER_SET__ -o %t.d/add.o --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/retry_lib.k %t.d/add.o --shared -O2 -D__KAIRO_OOM_HANDLER_SET__ -o %t.d/libmixed.so --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %t.d/libmixed.so -o %t.d/mixed.exe --cache-dir %t.d/c
// RUN: %t.d/mixed.exe | %FileCheck %s --check-prefix=RAN
