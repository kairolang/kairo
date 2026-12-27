// `OpenOptions { read: false, directory: true }` is a handle for the `_at` calls
// alone: it opens a folder that may not be read, and every call that would read,
// write or sync through it raises PermissionDenied, those of sys::poll,
// sys::tty and sys::net included. A closed handle still stops the program.

import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*

eval if defined!(__linux__) {
    import sys::net
    import sys::poll
    import sys::tty
}

fn search(dir: handle::RawHandle, name: OsStr) panic(FsError!) -> handle::Handle {
    return fs::open_at(
        dir,
        name,
        fs::OpenOptions { read: false, directory: true, nofollow: true },
    )
}

fn denied(what: fn() panic(FsError!)) -> bool {
    try {
        what()
    } catch e: PermissionDenied {
        return true
    } catch { }

    return false
}

// what Windows and every POSIX target answer alike
fn reach(h: handle::RawHandle) panic(FsError!) -> i32 {
    if fs::handle_metadata(h).file_type != fs::FileType::Dir {
        return 10
    }

    fs::create_dir_at(h, OsStr::of("sub"), 0o700)
    var sub = search(h, OsStr::of("sub"))
    var made = fs::open_at(
        sub.raw(),
        OsStr::of("f"),
        fs::OpenOptions { write: true, create_new: true },
    )

    handle::close(made)
    if fs::metadata_at(sub.raw(), OsStr::of("f"), false).file_type != fs::FileType::File {
        return 11
    }

    fs::rename_at(sub.raw(), OsStr::of("f"), h, OsStr::of("g"), false)
    if fs::metadata_at(h, OsStr::of("g"), false).size != 0 {
        return 12
    }

    fs::remove_at(h, OsStr::of("g"), false)
    handle::close(sub)
    fs::remove_at(h, OsStr::of("sub"), true)

    // on WASI the handle is one opened with `read`, which syncs
    eval if !defined!(__wasi__) {
        if !denied(fn () |h| panic(FsError!) { fs::sync_all(h) }) {
            return 13
        }

        if !denied(fn () |h| panic(FsError!) { fs::sync_data(h) }) {
            return 14
        }
    }

    return 0
}

// the calls that stop on a closed handle: the same code of the OS comes from a
// search handle, and there it is raised
fn refused(h: handle::RawHandle, file: handle::RawHandle) panic(FsError!) -> i32 {
    eval if !defined!(_WIN32) && !defined!(__wasi__) {
        if !denied(fn () |h| panic(FsError!) {
               var b: [u8; 4]
               var s: [u8;] = b[0..4]
               handle::read(h, &s)
           }) {
            return 20
        }

        if !denied(fn () |h| panic(FsError!) { handle::write(h, b"x") }) {
            return 21
        }

        if !denied(fn () |h| panic(FsError!) {
               var b: [u8; 4]
               var s: [u8;] = b[0..4]
               handle::read_at(h, &s, 0)
           }) {
            return 22
        }

        if !denied(fn () |h| panic(FsError!) { handle::write_at(h, b"x", 0) }) {
            return 23
        }

        if !denied(fn () |h| panic(FsError!) {
               var b: [u8; 4]
               var s: [u8;] = b[0..4]
               var all: [[u8;]; 1] = [s]
               var v: [[u8;];] = all[0..1]
               handle::read_v(h, v)
           }) {
            return 24
        }

        if !denied(fn () |h| panic(FsError!) {
               var all: [[const u8;]; 1] = [b"x"]
               var v: [[const u8;];] = all[0..1]
               handle::write_v(h, v)
           }) {
            return 25
        }

        if !denied(fn () |h| panic(FsError!) { fs::seek(h, 0, fs::Whence::Start) }) {
            return 26
        }

        if !denied(fn () |h| panic(FsError!) { fs::set_len(h, 0) }) {
            return 27
        }

        if !denied(fn () |h| panic(FsError!) { fs::set_times(h, 0, 0) }) {
            return 28
        }

        if !denied(fn () |h| panic(FsError!) { fs::handle_set_mode(h, 0o700) }) {
            return 29
        }

        if !denied(fn () |h| panic(FsError!) { fs::lock(h, fs::LockKind::Shared) }) {
            return 30
        }

        if !denied(fn () |h| panic(FsError!) { fs::try_lock(h, fs::LockKind::Shared) }) {
            return 31
        }

        if !denied(fn () |h| panic(FsError!) { fs::unlock(h) }) {
            return 32
        }

        if !denied(fn () |h, file| panic(FsError!) { fs::copy_range(h, file, 4) }) {
            return 33
        }

        if !denied(fn () |h, file| panic(FsError!) { fs::copy_range(file, h, 4) }) {
            return 34
        }
    }

    return 0
}

// the calls of sys::poll, sys::tty and sys::net that take a handle. Only
// Linux's search handle answers them all with the code of a closed handle
eval if defined!(__linux__) {
    fn no(what: fn() panic(NetError!)) -> bool {
        try {
            what()
        } catch e: PermissionDenied {
            return true
        } catch { }

        return false
    }

    // whether the operation `p` holds ends as PermissionDenied
    fn ends_refused(@inout p: poll::Poller) panic(NetError!) -> bool {
        var got:    [poll::Completion] = []
        var refused                    = false
        p.wait(&got, 1000000000)
        for const done in got {
            match done {
                case .Failed(const key, const token, const error) {
                    refused = error.kind == ErrorKind::PermissionDenied
                }
                default { }
            }
        }

        return refused
    }

    fn elsewhere(h: handle::RawHandle) panic(NetError!) -> i32 {
        if !no(fn () |h| panic(NetError!) {
               var b: [u8; 4]
               var s: [u8;] = b[0..4]
               poll::read_nonblocking(h, &s)
           }) {
            return 50
        }

        if !no(fn () |h| panic(NetError!) { poll::write_nonblocking(h, b"x") }) {
            return 51
        }

        if !no(fn () |h| panic(NetError!) { tty::write_text(h, b"x") }) {
            return 52
        }

        if !no(fn () |h| panic(NetError!) { tty::enter_raw(h) }) {
            return 53
        }

        if !no(fn () |h| panic(NetError!) {
               var m: tty::Mode
               tty::restore(h, m)
           }) {
            return 54
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               net::bind(h, a)
           }) {
            return 55
        }

        if !no(fn () |h| panic(NetError!) { net::listen(h, 1) }) {
            return 56
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               net::connect(h, a)
           }) {
            return 57
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               var s = net::accept(h, &a)
           }) {
            return 58
        }

        if !no(fn () |h| panic(NetError!) { net::shutdown(h, net::Shutdown::Write) }) {
            return 59
        }

        if !no(fn () |h| panic(NetError!) { net::send(h, b"x") }) {
            return 60
        }

        if !no(fn () |h| panic(NetError!) {
               var b: [u8; 4]
               var s: [u8;] = b[0..4]
               net::recv(h, &s)
           }) {
            return 61
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               net::send_to(h, b"x", a)
           }) {
            return 62
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               var b: [u8; 4]
               var s: [u8;] = b[0..4]
               net::recv_from(h, &s, &a)
           }) {
            return 63
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               net::local_addr(h, &a)
           }) {
            return 64
        }

        if !no(fn () |h| panic(NetError!) {
               var a: net::OsAddr
               net::peer_addr(h, &a)
           }) {
            return 65
        }

        if !no(fn () |h| panic(NetError!) { net::set_nodelay(h, true) }) {
            return 66
        }

        if !no(fn () |h| panic(NetError!) { net::nodelay(h) }) {
            return 67
        }

        if !no(fn () |h| panic(NetError!) { net::set_reuse_address(h, true) }) {
            return 68
        }

        if !no(fn () |h| panic(NetError!) { net::set_nonblocking(h, true) }) {
            return 69
        }

        if !no(fn () |h| panic(NetError!) { net::set_read_timeout(h, 1000) }) {
            return 70
        }

        if !no(fn () |h| panic(NetError!) { net::set_write_timeout(h, 1000) }) {
            return 71
        }

        if !no(fn () |h| panic(NetError!) { net::set_linger(h, 1) }) {
            return 72
        }

        // io_uring asks the OS nothing at attach: the operation ends refused
        var ring = poll::Poller::create()
        if ring.test_on_io_uring() {
            var src         = poll::Source()
            var rec         = poll::Op()
            var b:  [u8; 4]
            var s:  [u8;]   = b[0..4]
            unsafe ring.attach(&src, h, 1)
            unsafe ring.submit_read(&src, &rec, &s, null)
            const refused = ends_refused(&ring)
            unsafe ring.detach(&src)
            if !refused {
                return 75
            }
        }

        poll::test_allow_io_uring(false)
        // epoll takes no directory, so a write to a folder opened with `read`
        // is made at the submit, and ends refused too
        var epoll = poll::Poller::create()
        var listed = fs::open(
            OsStr::of("."),
            fs::OpenOptions { directory: true },
        )

        var dir_src = poll::Source()
        var dir_rec = poll::Op()
        unsafe epoll.attach(&dir_src, listed.raw(), 1)
        unsafe epoll.submit_write(&dir_src, &dir_rec, b"x", null)
        const refused = ends_refused(&epoll)
        unsafe epoll.detach(&dir_src)
        if !refused {
            return 76
        }

        // with epoll the attach of a search handle is refused
        if !no(fn () |h| panic(NetError!) {
               var p   = poll::Poller::create()
               var src = poll::Source()
               unsafe p.attach(&src, h, 1)
           }) {
            return 73
        }

        if !no(fn () |h| panic(NetError!) {
               var p   = poll::Poller::create()
               var src = poll::Source()
               unsafe p.watch_exit(&src, h, 2)
           }) {
            return 74
        }

        return 0
    }
}

// a call on a handle that was closed behind its number
fn closed(name: OsStr, opts: fs::OpenOptions, call: [const u8;]) panic(NetError!) -> i32 {
    // opened first, so that neither takes the number
    var other = fs::open(OsStr::of("."), fs::OpenOptions { directory: true })
    var only = fs::open(
        OsStr::of("."),
        fs::OpenOptions { read: false, directory: true },
    )

    var   h     = fs::open(name, opts)
    const raw   = handle::Handle::release(h)
    var   owned = unsafe handle::Handle::adopt(raw)
    handle::close(owned)

    eval if defined!(__linux__) {
        if call == b"poll" {
            poll::write_nonblocking(raw, b"x")
        }

        if call == b"tty" {
            tty::write_text(raw, b"x")
        }

        if call == b"net" {
            net::set_nonblocking(raw, true)
        }

        if call == b"send" {
            net::send(raw, b"x")
        }

        // whatever the other handle is, a closed one stops the program
        if call == b"copy-from-folder" {
            fs::copy_range(other.raw(), raw, 4)
        }

        if call == b"copy-to-search" {
            fs::copy_range(raw, only.raw(), 4)
        }
    }

    if call == b"file" || call == b"search" {
        fs::sync_all(raw)
    }

    return 40
}

fn run() panic(NetError!) -> i32 {
    const dir  = OsStr::of("drop")
    const file = OsStr::of("file")

    var made = fs::open(
        file,
        fs::OpenOptions { write: true, create: true, truncate: true },
    )

    handle::write(made.raw(), b"data")
    handle::close(made)
    try {
        fs::create_dir(dir, 0o700)
    } catch e: AlreadyExists { }

    const which: OsString? = env::get(OsStr::of("SYS_TEST_CLOSED"))
    if which != null {
        const call: [const u8;] = which.as_os_str().bytes()
        eval if !defined!(_WIN32) {
            if call == b"search" {
                return closed(
                    dir,
                    fs::OpenOptions { read: false, directory: true },
                    call,
                )
            }
        }

        return closed(file, fs::OpenOptions {}, call)
    }

    // write and search, no read. Root reads it all the same, and Windows and
    // WASI have no such bits: the calls below are checked there too
    eval if !defined!(_WIN32) && !defined!(__wasi__) {
        fs::set_mode(dir, 0o300)
    }

    var h    = search(fs::cwd(), dir)
    var data = fs::open(file, fs::OpenOptions { write: true })
    var code = reach(h.raw())
    if code == 0 {
        code = refused(h.raw(), data.raw())
    }

    eval if defined!(__linux__) {
        if code == 0 {
            code = elsewhere(h.raw())
        }
    }

    eval if !defined!(_WIN32) && !defined!(__wasi__) {
        fs::set_mode(dir, 0o700)
    }

    return code
}

fn main() -> i32 {
    // a WASI runtime preopens the directory as /data
    var dir: OsString = OsString::from_bytes(b"/data")
    eval if !defined!(__wasi__) {
        const named: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
        if named == null {
            return 99
        }

        dir = OsString::from_bytes(named.as_os_str().bytes())
    }

    try {
        fs::set_current_dir(dir.as_os_str())
        return run()
    } catch {
        return 100
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %t.exe
// RUN: for c in file search poll tty net send copy-from-folder copy-to-search; do { env SYS_TEST_DIR=%t.dir SYS_TEST_CLOSED=$c %t.exe 2>&1; echo "exit $?"; } | %FileCheck %s || exit 1; done
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu %{ rm -rf %t.dir %t.exe && mkdir %t.dir && %kairo --sys-dir %t.sys -DKAIRO_SYS_TEST --target=x86_64-linux-gnu %s -o %t.exe && env SYS_TEST_DIR=%t.dir %t.exe %}
// CHECK: sys: a call was given a handle that is not open
// CHECK-NOT: exit 0
// CHECK-NOT: exit 40
