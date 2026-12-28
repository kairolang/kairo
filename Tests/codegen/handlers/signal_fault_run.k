// A fatal signal the kernel raises reaches the program's `@handler(signal)`,
// with the message and the signal's number: a write through a null pointer
// (SIGSEGV), a SIGFPE (Kairo's own integer division is checked and never
// faults, so this one is raised), and a stack overflow, which the handler
// runs through on a stack of its own. The argument count picks the fault.

ffi "c" import "stdio.h"
ffi "c" import "stdlib.h"
ffi "c" import "signal.h"
ffi "c" import "unistd.h"

@handler(signal)
@no_warn(SC391W)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    unsafe {
        printf(
            "handler: %.*s (%d)\n",
            len as i32,
            msg as unsafe *const u8,
            signal,
        )

        fflush(&null)
        _Exit(7)
    }
}

// Not a tail call, and a call with an effect at every level, so no
// optimisation turns it into a loop.
fn deep(n: i32) -> i32 {
    var buf: [i32; 64]
    buf[(n & 63) as usize] = unsafe (getpid())
    return buf[((n * 7) & 63) as usize] - deep(n + 1)
}

fn main(argc: i32) -> i32 {
    if argc == 2 {
        var unsafe *p = unsafe ((unsafe (getpid()) as usize * 0) as unsafe *i32)
        unsafe {
            *p = 1
        }
    } else if argc == 3 {
        unsafe {
            raise(SignalNumber::SIGFPE as i32)
        }
    } else if argc == 4 {
        return deep(argc)
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: { %t.exe 1; echo "status $?"; } | %FileCheck %s --check-prefix=SEGV
// RUN: { %t.exe 1 2; echo "status $?"; } | %FileCheck %s --check-prefix=FPE
// RUN: { %t.exe 1 2 3; echo "status $?"; } | %FileCheck %s --check-prefix=SEGV
// RUN: { %t.exe; echo "status $?"; } | %FileCheck %s --check-prefix=NONE
// SEGV: handler: kairo: segmentation fault (SIGSEGV) (11)
// SEGV-NEXT: status 7
// FPE: handler: kairo: arithmetic exception (SIGFPE) (8)
// FPE-NEXT: status 7
// NONE-NOT: handler
// NONE: status 0
