// sys::watch misuse is a crash with a message: dropping a Watcher that is
// open, and taking a completion that is not the watcher's.

import sys::env
import sys::error::*
import sys::os_str::*
import sys::pipe
import sys::poll
import sys::poll::Completion
import sys::watch

fn drop_open() panic(SpawnError!) {
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 1, watch::Limits())
}

fn foreign() panic(NetError!) {
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 1, watch::Limits())
    var b = watch::Batch()
    unsafe w.take(&p, Completion::Finished { key: 1, token: 12345, bytes: 0 }, &b)
}

fn main() -> i32 {
    try {
        const which? = env::get(OsStr::of("WATCH_MISUSE"))
        if which == null {
            return 0
        }

        // "drop" or "take"
        if which.bytes()[0] == 0x64 {
            drop_open()
        } else {
            foreign()
        }
    } catch e {
        return 2
    }

    return 3
}

// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s -o %t/misuse.exe
// RUN: env WATCH_MISUSE=drop not --crash %t/misuse.exe 2>&1 | %FileCheck --check-prefix=DROP %s
// RUN: env WATCH_MISUSE=take not --crash %t/misuse.exe 2>&1 | %FileCheck --check-prefix=TAKE %s
// REQUIRES: shell, host-linux || host-darwin

// DROP: sys::watch: a Watcher dropped while it is open or closing
// TAKE: sys::watch: take of a completion that is not the watcher's
