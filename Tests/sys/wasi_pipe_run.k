// sys::pipe on WASI, which has no call that makes a pipe: the ring buffer
// of the targets with no OS joins two handles of one program. Bytes come
// out in order across the ring's end; a read of an empty pipe whose write
// end is open, and a write to a full one, raise would-block at once; an
// empty pipe whose write end is closed reads as its end; a write to a pipe
// whose read end is closed raises BrokenPipe. In sys::poll a pipe end is
// ready by its ring, beside stdin, a host pipe that stays empty: a read or
// a write on the pipe end finishes in a wait with no limit, which returns
// at once instead of waiting on stdin. The calls that take a file treat a
// pipe end as a POSIX pipe: seek and sync_all raise InvalidInput,
// handle_metadata says Other, open_at under it raises NotADirectory, and
// tty::write_text writes to it. wasip2_pipe_run.k runs the same program on
// preview 2.

import sys::cold
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::pipe
import sys::poll
import sys::poll::Completion
import sys::time
import sys::tty

// the byte at position `i` of the stream the ring test writes
fn at(i: usize) -> u8 {
    return (i % 251) as u8
}

fn ring() panic(FsError!, SpawnError!) -> i32 {
    var p = pipe::create(false)
    if handle::write(p.write.raw(), b"abc") != 3 { return 1 }
    var buf: [u8; 8]
    var view: [u8;] = buf[0..8]
    if handle::read(p.read.raw(), &view) != 3 || buf[0] != 0x61 || buf[2] != 0x63 { return 2 }
    try {
        handle::read(p.read.raw(), &view)
        return 3
    } catch e: IoError {
        if !cold::would_block(e.code) { return 4 }
    }

    // 5000 offered to the empty ring: it takes 4096 and is then full
    var big = [u8]::with_size(5000)
    for var i: usize = 0; i < 5000; ++i {
        big[i] = at(i)
    }
    if handle::write(p.write.raw(), big) != 4096 { return 5 }
    try {
        handle::write(p.write.raw(), big)
        return 6
    } catch e: IoError {
        if !cold::would_block(e.code) { return 7 }
    }

    // 1000 out, then the last 904 in: they wrap past the ring's end
    var chunk = [u8]::with_size(1000)
    var part: [u8;] = chunk
    if handle::read(p.read.raw(), &part) != 1000 || chunk[999] != at(999) { return 8 }
    const tail: [const u8;] = big[4096..5000]
    if handle::write(p.write.raw(), tail) != 904 { return 9 }

    var w = p.write
    handle::close(w)
    var total: usize = 1000
    loop {
        const got = handle::read(p.read.raw(), &part)
        if got == 0 { break }
        for var k: usize = 0; k < got; ++k {
            if chunk[k] != at(total + k) { return 10 }
        }
        total += got
    }
    if total != 5000 { return 11 }

    var q = pipe::create(true)
    var r = q.read
    handle::close(r)
    try {
        handle::write(q.write.raw(), b"x")
        return 12
    } catch e: IoError {
        if e.kind != ErrorKind::BrokenPipe { return 13 }
    }
    return 0
}

fn polled() panic(NetError!, FsError!, SpawnError!) -> i32 {
    var p = pipe::create(true)
    var pl = poll::Poller::create()
    var got: [Completion] = []
    got.reserve(8)

    var input = poll::Source()
    var iop = poll::Op()
    var ibuf: [u8; 1]
    var iinto: [u8;] = ibuf[0..1]
    unsafe pl.attach(&input, handle::stdin(), 1)
    unsafe pl.submit_read(&input, &iop, &iinto, null)

    var rs = poll::Source()
    var rop = poll::Op()
    var rbuf: [u8; 4]
    var rinto: [u8;] = rbuf[0..4]
    unsafe pl.attach(&rs, p.read.raw(), 2)
    unsafe pl.submit_read(&rs, &rop, &rinto, null)

    // nothing is ready: the wait lasts its limit and ends empty
    pl.wait(&got, 2000000)
    if got.size() != 0 { return 20 }

    if handle::write(p.write.raw(), b"hi") != 2 { return 21 }
    var t0 = time::monotonic_ns()
    pl.wait(&got, null)
    if time::monotonic_ns() - t0 > 1000000000 { return 22 }
    if got.size() != 1 { return 23 }
    match got[0] {
        case .Finished(const key, const token, const bytes) {
            if key != 2 || bytes != 2 || rbuf[0] != 0x68 || rbuf[1] != 0x69 { return 24 }
        }
        case _ { return 25 }
    }

    // a write waits while the ring is full and finishes once a read makes room
    var ws = poll::Source()
    var wop = poll::Op()
    unsafe pl.attach(&ws, p.write.raw(), 3)
    var full = [u8]::with_size(4096)
    if handle::write(p.write.raw(), full) != 4096 { return 26 }
    unsafe pl.submit_write(&ws, &wop, b"xyz", null)
    pl.wait(&got, 2000000)
    if got.size() != 0 { return 27 }
    if poll::write_nonblocking(p.write.raw(), b"x") != null { return 28 }
    var room: [u8; 16]
    var rview: [u8;] = room[0..16]
    if poll::read_nonblocking(p.read.raw(), &rview) != 16 { return 29 }
    t0 = time::monotonic_ns()
    pl.wait(&got, null)
    if time::monotonic_ns() - t0 > 1000000000 { return 30 }
    if got.size() != 1 { return 31 }
    match got[0] {
        case .Finished(const key, const token, const bytes) {
            if key != 3 || bytes != 3 { return 32 }
        }
        case _ { return 33 }
    }

    unsafe pl.cancel(&input, &iop)
    pl.wait(&got, 0)
    if got.size() != 1 { return 34 }
    match got[0] {
        case .Cancelled(const key, const token) {
            if key != 1 { return 35 }
        }
        case _ { return 36 }
    }

    unsafe pl.detach(&input)
    unsafe pl.detach(&rs)
    unsafe pl.detach(&ws)
    return 0
}

fn fs_calls() panic(FsError!, SpawnError!) -> i32 {
    var p = pipe::create(false)
    try {
        fs::seek(p.read.raw(), 0, fs::Whence::Start)
        return 40
    } catch e: IoError {
        if e.kind != ErrorKind::InvalidInput { return 41 }
    }
    try {
        fs::sync_all(p.write.raw())
        return 42
    } catch e: IoError {
        if e.kind != ErrorKind::InvalidInput { return 43 }
    }
    const md = fs::handle_metadata(p.read.raw())
    if md.file_type != fs::FileType::Other || md.size != 0 { return 44 }
    try {
        fs::open_at(p.read.raw(), OsStr::of("x"), fs::OpenOptions { read: true })
        return 45
    } catch e: IoError {
        if e.kind != ErrorKind::NotADirectory { return 46 }
    }
    if tty::write_text(p.write.raw(), b"t") != 1 { return 47 }
    var one: [u8; 1]
    var view: [u8;] = one[0..1]
    if handle::read(p.read.raw(), &view) != 1 || one[0] != 0x74 { return 48 }
    return 0
}

fn main() -> i32 {
    try {
        var r = ring()
        if r == 0 {
            r = polled()
        }

        if r == 0 {
            r = fs_calls()
        }

        if r == 0 {
            handle::write(handle::stdout(), b"wasi pipe ok\n")
        }

        return r
    } catch {
        return 99
    }
}

// CHECK: wasi pipe ok

// --- lit wiring -----------------------------------------------------------
// stdin is a pipe from `sleep`, empty while the program runs. The last line
// type-checks the program for wasi-threads (shared memory and atomics).
// REQUIRES: shell, sysroot-wasm32-wasi, wasmtime
// RUN: rm -rf %t.sys %t.wasm
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target wasm32-wasi %s -o %t.wasm
// RUN: sleep 3 | %wasmtime run %t.wasm | %FileCheck %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi --mfeatures +atomics,+bulk-memory %s
