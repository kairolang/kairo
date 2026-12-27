// A program that uses sys::watch gets its object file on macOS: the callback a
// watcher gives FSEvents has the type the binding declares. Only code generation
// sees a difference between the two, a type check does not

import sys::error::*
import sys::os_str::*
import sys::poll
import sys::watch

fn main() -> i32 {
    try {
        var p = poll::Poller::create()
        var w = watch::Watcher()
        unsafe w.open(&p, 1, watch::Limits())
        unsafe w.add(
            &p,
            OsStr::of("."),
            watch::Scope::Tree,
            watch::What { content: true, metadata: true },
        )

        unsafe w.close(&p)
    } catch e {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-darwin || sysroot-arm64-macosx
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=arm64-apple-macosx -c %s -o %t/arm64.o
// RUN: test -s %t/arm64.o
