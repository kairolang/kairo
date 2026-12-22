// A handler is used when its file was compiled by an earlier `kairo -c` and the
// run that links sees only the object: the link reads the handler's symbol and
// builds the library to call it. The oom handler's define is given: the link
// does not take it from an object. The argument count picks the failure.

import builtin::base::alloc::*

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"

class Empty {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        return &null
    }

    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {}
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    unsafe {
        printf("crash handler: %.*s\n", len as i32, msg as unsafe *const u8)
        fflush(&null)
        _Exit(7)
    }
}

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        printf("signal handler: %d\n", signal)
        fflush(&null)
        _Exit(8)
    }
}

@handler(oom)
@no_warn(SC391W)
fn on_oom(size: usize, align: usize) -> bool {
    unsafe {
        printf("oom handler\n")
        fflush(&null)
        _Exit(9)
    }
}

@no_inline
fn at(x: usize) -> usize {
    return x
}

fn main(argc: i32) -> i32 {
    if argc == 1 {
        crash!("boom")
    } else if argc == 2 {
        // inside a character: the crash is the builtin library's own
        var s = "h\xc3\xa9llo w\xc3\xb6rld, long enough to live on the heap for certain"
        return s[at(2)] as i32
    } else if argc == 3 {
        var unsafe *p = unsafe ((at(0)) as unsafe *i32)
        unsafe {
            *p = 1
        }
    } else {
        var *p = @create(in: Empty) i32(1)
        return *p
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d %t.o %t.exe
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c --emit-scope=inputs -o %t.o --cache-dir %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.o --kairo-lib -D__KAIRO_OOM_HANDLER_SET__ -o %t.exe --cache-dir %t.d
// RUN: { %t.exe; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=CRASH
// CRASH: crash handler: {{.*}}boom
// CRASH-NEXT: status 7
// RUN: { %t.exe 1; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=LIB
// LIB: crash handler:
// LIB-NEXT: status 7
// RUN: { %t.exe 1 2; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=SEGV
// SEGV: signal handler: 11
// SEGV-NEXT: status 8
// RUN: { %t.exe 1 2 3; echo "status $?"; } 2>&1 | %FileCheck %s --check-prefix=OOM
// OOM: oom handler
// OOM-NEXT: status 9
