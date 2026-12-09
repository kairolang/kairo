// A watched directory's file system can be unmounted while the watch lives:
// on Linux the watch holds no descriptor to its anchor. The watch then ends
// with Stopped. The shell does the unmount, in a private mount namespace.

import sys::error::*
import sys::handle
import sys::os_str::*
import sys::poll
import sys::poll::Completion
import sys::time
import sys::watch
import sys::watch::Event
import sys::watch::Scope

import sys::fs

fn say(const s: string) {
    try {
        handle::write(handle::stdout(), s.bytes())
        handle::write(handle::stdout(), b"\n")
    } catch e {
    }
}

fn run() panic(NetError!) -> i32 {
    var p = poll::Poller::create()
    var w = watch::Watcher()
    unsafe w.open(&p, 7, watch::Limits())
    unsafe w.add(&p, OsStr::of("m"), Scope::Tree, watch::What { content: true, metadata: true })
    // the shell unmounts "m" once "ready" exists
    var h = fs::open(OsStr::of("ready"), fs::OpenOptions { write: true, create: true })
    var stopped = false
    var got: [Completion] = []
    var b = watch::Batch()
    const end = time::monotonic_ns() + 1500 * 1000000
    while time::monotonic_ns() < end {
        p.wait(&got, 5000000)
        for const c in got {
            unsafe w.take(&p, c, &b)
            for e in b {
                match e {
                    case .Stopped(const watch, const error) {
                        stopped = true
                    }
                    case _ {
                    }
                }
            }
        }
    }

    say(if stopped => "stopped" else => "FAIL not stopped")
    unsafe w.close(&p)
    var open = true
    for var round: i32 = 0; round < 200 && open; ++round {
        p.wait(&got, 10000000)
        for const c in got {
            if !unsafe w.take(&p, c, &b) {
                open = false
            }
        }
    }

    return 0
}

fn main() -> i32 {
    try {
        return run()
    } catch e {
        say("FAIL: raised")
        return 1
    }
}

// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s -o %t/unmount.exe
// RUN: cd %t && unshare -rm sh -c 'mkdir m && mount -t tmpfs t m && { ./unmount.exe & p=$!; until [ -e ready ]; do sleep 0.05; done; umount m && echo unmounted; wait $p; }' | %FileCheck %s
// REQUIRES: shell, host-linux

// CHECK-NOT: FAIL
// CHECK: unmounted
// CHECK: stopped
