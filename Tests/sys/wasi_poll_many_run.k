// sys::poll on WASI with more handles than 63 in one wait: 70 reads of
// stdin, a pipe that stays empty, are queued ahead of a read of a file,
// and the file's read still finishes in the first wait; none waits behind
// the others. The 70 are then cancelled. A wait with a timeout and nothing
// queued lasts it. A wasm32-wasi module only runs under a WASI runtime, so
// the run is skipped where wasmtime is not installed; the compile and the
// link are not.

import sys::error::*
import sys::fs
import sys::handle
import sys::handle::RawHandle
import sys::os_str::*
import sys::poll
import sys::poll::Completion
import sys::time

eval IDLE: usize = 70

fn run() panic(NetError!) -> i32 {
    const path = OsStr::of("f")
    var w = fs::open(path, fs::OpenOptions { write: true, create: true, truncate: true })
    if handle::write(w.raw(), b"k") != 1 { return 10 }
    var r = fs::open(path, fs::OpenOptions { read: true })

    var p = poll::Poller::create()
    // attached first, so it is the last the poller looks at
    var file = poll::Source()
    var fop  = poll::Op()
    var fbuf: [u8; 1]
    var finto: [u8;] = fbuf[0..1]
    unsafe p.attach(&file, r.raw(), 1000)
    unsafe p.submit_read(&file, &fop, &finto, null)

    var srcs: [poll::Source; 70]
    var ops:  [poll::Op; 70]
    var seen: [u8; 70]
    for var i: usize = 0; i < IDLE; ++i {
        unsafe p.attach(&srcs[i], RawHandle { value: 0 }, i)
        var into: [u8;] = seen[i..i + 1]
        unsafe p.submit_read(&srcs[i], &ops[i], &into, null)
    }

    var got: [Completion] = []
    got.reserve(2 * IDLE)
    p.wait(&got, 1000000000)
    if got.size() != 1 { return 11 }
    match got[0] {
        case .Finished(const key, const token, const bytes) {
            if key != 1000 || bytes != 1 || fbuf[0] != 0x6B { return 12 }
        }
        case _ { return 13 }
    }

    for var i: usize = 0; i < IDLE; ++i {
        unsafe p.cancel(&srcs[i], &ops[i])
    }

    p.wait(&got, 0)
    if got.size() != IDLE { return 14 }
    for const done in got {
        match done {
            case .Cancelled(const key, const token) { }
            case _ { return 15 }
        }
    }

    for var i: usize = 0; i < IDLE; ++i {
        unsafe p.detach(&srcs[i])
    }

    unsafe p.detach(&file)
    const t0 = time::monotonic_ns()
    p.wait(&got, 2500000)
    if got.size() != 0 { return 16 }
    if time::monotonic_ns() - t0 < 2500000 { return 17 }
    return 0
}

fn main() -> i32 {
    try {
        fs::set_current_dir(OsStr::of("/data"))
        const r = run()
        if r == 0 {
            handle::write(handle::stdout(), b"wasi poll ok\n")
        }

        return r
    } catch {
        return 99
    }
}

// --- lit wiring -----------------------------------------------------------
// stdin is a pipe from `sleep`, empty while the program runs. The last line
// type-checks the same program for wasi-threads (shared memory and atomics),
// where `wake` from another thread ends a wait on the wake word; no sysroot
// here links a threaded module.
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys %t.dir %t.wasm && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %s -o %t.wasm
// RUN: sh -c 'command -v wasmtime >/dev/null || { echo "no wasmtime: run skipped"; exit 0; }; sleep 3 | wasmtime run --dir %t.dir::/data %t.wasm | grep -q "wasi poll ok"'
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi --mfeatures +atomics,+bulk-memory %s
