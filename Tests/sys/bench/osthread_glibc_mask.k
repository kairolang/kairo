// sys::osthread::create on glibc. From 2.32 pthread_create blocks every
// signal across the clone and the new thread restores the mask itself, so a
// program built against 2.32 or later makes no rt_sigprocmask of its own
// around it; one built against the 2.31 floor may run on 2.31, so sys blocks
// every signal around the call and the new thread restores the creator's
// mask. sys's block is SIG_SETMASK with sigfillset's set, which strace shows
// as ~[RTMIN RT_1]; glibc's own is SIG_BLOCK.

import sys::osthread

fn work(arg: unsafe *void) {}

fn main() -> i32 {
    try {
        var t = unsafe osthread::create(work, &null, osthread::Options {})
        osthread::join(t)
    } catch {
        return 1
    }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64, strace
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s --target x86_64-linux-gnu -o %t/old
// RUN: strace -f -e trace=rt_sigprocmask,clone,clone3 %t/old 2>&1 | %FileCheck --check-prefix=OLD %s
// OLD: rt_sigprocmask(SIG_SETMASK, ~[RTMIN RT_1], [], 8) = 0
// OLD: clone
// OLD: exited with 0

// The headers of a newer glibc: the floor's, with the release the os layer
// reads from them raised. The program still runs on the host's glibc.
// RUN: cp -r %S/../../../Lib/os %t/os
// RUN: sed -i 's/= __GLIBC_MINOR__!/= 42/' %t/os/linux/misc.k
// RUN: %kairo --os-dir=%t/os --sys-dir %t/sys %s --target x86_64-linux-gnu -o %t/new
// RUN: strace -f -e trace=rt_sigprocmask,clone,clone3 %t/new 2>&1 | %FileCheck --check-prefix=NEW %s
// NEW-NOT: SIG_SETMASK, ~[RTMIN RT_1]
// NEW: clone
// NEW-NOT: SIG_SETMASK, ~[RTMIN RT_1]
// NEW: exited with 0
