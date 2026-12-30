// A C++ file that includes a header of --emit-headers is built as the header
// says: with __KAIRO_OOM_HANDLER_SET__ as the run that wrote it had it, however
// the file itself is compiled. Beside an oom handler the object of a header
// written with the define links and runs, and one of a header written without it
// is refused.

ffi "c" import "stdio.h"

import box

ffi "c" {
    fn host() -> i32
}

@handler(oom)
@no_warn(SC391W)
fn on_oom(size: usize, align: usize) -> bool {
    return false
}

fn main() -> i32 {
    unsafe {
        printf("host %d\n", host())
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, kcc
// RUN: rm -rf %t.d && mkdir -p %t.d/with %t.d/without
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/box.k -I %S -D__KAIRO_OOM_HANDLER_SET__ --type-check-only --emit-headers=%t.d/with --cache-dir %t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %S/box.k -I %S --type-check-only --emit-headers=%t.d/without --cache-dir %t.d/c
// RUN: printf '#include "box.hh"\nextern "C" int host() { return box::boxed<int>(4); }\n' > %t.d/host.cc
// Each C++ file is compiled the other way from its header.
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %t.d/host.cc -I %t.d/with -o %t.d/with.o -Xkairo --cache-dir=%t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kcc -D__KAIRO_OOM_HANDLER_SET__ -c %t.d/host.cc -I %t.d/without -o %t.d/without.o -Xkairo --cache-dir=%t.d/c
// RUN: env KAIRO_NO_CACHE=0 %kairo %s %t.d/with.o -I %S -o %t.d/with.exe --cache-dir %t.d/c
// RUN: { %t.d/with.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=RAN
// RAN: host 4
// RAN: status 0
// RUN: { env KAIRO_NO_CACHE=0 %kairo %s %t.d/without.o -I %S -o %t.d/no.exe --cache-dir %t.d/c 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.d/no.exe
// CHECK: error [L008E]: {{.*}}without.o includes a header of --emit-headers written without that define, {{.*}}write the headers again {{.*}}without.o again with -D__KAIRO_OOM_HANDLER_SET__
