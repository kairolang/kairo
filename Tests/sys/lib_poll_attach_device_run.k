// A poller refuses a device that has no non-blocking mode, because a read of it
// could block every other handle. macOS answers ENOTTY for /dev/dtracehelper, as
// it does for a kqueue, which a poller takes. /dev/null has the mode

import std::io::println
import sys::error::*
import sys::fs
import sys::os_str::*
import sys::poll

fn attach(path: string) panic(NetError!) -> bool {
    var h   = fs::open(OsStr::of(path), fs::OpenOptions {})
    var p   = poll::Poller::create()
    var src = poll::Source()
    try {
        unsafe p.attach(&src, h.raw(), 1)
    } catch e: IoError {
        println(f"{path} refused {e.code}")
        return false
    }

    unsafe p.detach(&src)
    println(f"{path} attached")
    return true
}

fn main() -> i32 {
    try {
        attach("/dev/null")
        attach("/dev/dtracehelper")
    } catch e {
        println("raised")
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-darwin
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/gen.py sys gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %s -o %t/attach.exe
// RUN: %t/attach.exe | %FileCheck %s
// CHECK:      /dev/null attached
// CHECK-NEXT: /dev/dtracehelper refused 25
