// The zero-overhead bench: one operation run `n` times, either through sys
// or through the os call sys makes, so the two can be compared by
// instruction count (perf stat -e instructions:u) and by syscall count
// (strace -c -f). `run.py` drives it; the cost of one operation is the
// difference between a run of 2n and a run of n, divided by n, so the
// program's start and the setup outside the loop drop out.
//
//     hot <what> <sys|os> <n>
//
// Every operation leaves its result in `sink` so neither side's loop can be
// folded away.

eval if defined!(__linux__) {
    import os::linux::elf_misc as linux_elf_misc
    import os::linux::libc as linux_libc
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
    import os::posix::types as posix_types
}

import std::ctypes::c_char
import sys::args
import sys::error::*
import sys::fs
import sys::handle
import sys::handle::RawHandle
import sys::mem
import sys::net
import sys::net::OsAddr
import sys::net::SocketAddr
import sys::os_str::*
import sys::osthread
import sys::poll
import sys::poll::Completion
import sys::rand
import sys::sync
import sys::time

var sink: u64 = 0
var word: u32 = 0

fn nothing(arg: unsafe *void) { }

fn nothing_c(arg: unsafe *void) -> unsafe *void {
    return &null
}

fn number(s: OsStr) -> u64 {
    var v: u64 = 0
    for const c in s.bytes() {
        v = v * 10 + (c - 0x30) as u64
    }

    return v
}

fn same(s: OsStr, t: string) -> bool {
    return s.bytes() == OsStr::of(t).bytes()
}

fn open_raw(path: string, write: bool) panic(FsError!) -> handle::Handle {
    return fs::open(
        OsStr::of(path),
        fs::OpenOptions { read: !write, write: write },
    )
}

// one function per operation, so each loop is inlined as it would be in a
// program of its own size
@no_inline
fn op_read(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    var   store: [u8; 64]
    var   buf:   [u8;]    = store[0..64]
    var   h               = open_raw("/dev/zero", false)
    const raw             = h.raw()
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            sink += handle::read(raw, &buf) as u64
        } else {
            sink += unsafe linux_sys::read(
                raw.value as i32,
                unsafe (buf.data() as unsafe *void),
                buf.size(),
            ) as u64
        }
    }
}

@no_inline
fn op_write(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    var   store: [u8; 64]
    var   buf:   [u8;]    = store[0..64]
    var   h               = open_raw("/dev/null", true)
    const raw             = h.raw()
    const out             = store[0..64]
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            sink += handle::write(raw, out) as u64
        } else {
            sink += unsafe linux_sys::write(
                raw.value as i32,
                unsafe (buf.data() as unsafe *const void),
                64,
            ) as u64
        }
    }
}

@no_inline
fn op_open_close(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    const        path   = OsStr::of("/dev/null")
    const unsafe *cpath = unsafe ("/dev/null".data() as unsafe *const c_char)
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            var h = fs::open_at(fs::cwd(), path, fs::OpenOptions { read: true })
            sink += h.raw().value as u64
            handle::close(h)
        } else {
            const fd = unsafe linux_sys::openat(
                posix_fcntl::AT_FDCWD,
                cpath,
                posix_fcntl::O_RDONLY | posix_fcntl::O_CLOEXEC,
                0,
            )

            sink += fd as u64
            unsafe linux_sys::close(fd as i32)
        }
    }
}

@no_inline
fn op_metadata(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    const        path   = OsStr::of("/dev/null")
    const unsafe *cpath = unsafe ("/dev/null".data() as unsafe *const c_char)
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            sink += fs::metadata(path, true).size
        } else {
            var st: linux_types::Statx
            sink += unsafe linux_sys::statx(
                posix_fcntl::AT_FDCWD,
                cpath,
                0,
                linux_misc::STATX_BASIC_STATS | linux_misc::STATX_BTIME,
                unsafe &st,
            ) as u64
            sink += st.stx_size
        }
    }
}

@no_inline
fn op_monotonic_ns(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            sink += time::monotonic_ns()
        } else {
            var ts: posix_types::Timespec
            unsafe posix_libc::clock_gettime(
                posix_misc::CLOCK_MONOTONIC,
                unsafe &ts,
            )

            sink += ts.tv_nsec as u64
        }
    }
}

@no_inline
fn op_rand(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    var store: [u8; 64]
    var buf:   [u8;]    = store[0..64]
    var bytes: [u8;]    = store[0..16]
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            rand::fill(&bytes)
        } else {
            unsafe linux_sys::getrandom(
                unsafe (bytes.data() as unsafe *void),
                16,
                0,
            )
        }

        sink += store[3] as u64
    }
}

@no_inline
fn op_page_size(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            sink += mem::page_size() as u64
        } else {
            sink += linux_libc::getauxval(linux_elf_misc::AT_PAGESZ) as u64
        }
    }
}

@no_inline
fn op_map(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            const at = mem::map(4096)
            sink += at as u64
            unsafe mem::release(at, 4096)
        } else {
            const r = unsafe linux_sys::mmap(
                &null,
                4096,
                posix_misc::PROT_READ | posix_misc::PROT_WRITE,
                posix_misc::MAP_PRIVATE | posix_misc::MAP_ANONYMOUS,
                -1,
                0,
            )

            sink += r as u64
            unsafe linux_sys::munmap(unsafe (r as usize as unsafe *void), 4096)
        }
    }
}

@no_inline
fn op_sync(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    // uncontended: the word is not the expected value, so the wait
    // returns at once, and the wake finds nobody
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            if sync::wait(const &word, 1, null) {
                sink += 1
            }

            sync::wake_one(const &word)
        } else {
            sink += unsafe linux_sys::futex_wait_bitset(
                unsafe (&word as unsafe *u32),
                1,
                &null,
            ) as u64
            sink += unsafe linux_sys::futex_wake(
                unsafe (&word as unsafe *u32),
                1,
            ) as u64
        }
    }
}

@no_inline
fn op_net(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    var store: [u8; 64]
    var buf:   [u8;]    = store[0..64]
    // one UDP socket on the loopback, connected to itself
    const any? = SocketAddr::parse("127.0.0.1:0")
    var   s    = net::open(net::Family::V4, net::Kind::Datagram)
    if any != null {
        net::bind(s.raw(), OsAddr::of(any))
    }

    var at: OsAddr
    net::local_addr(s.raw(), &at)
    net::connect(s.raw(), at)
    const fd  = s.raw().value as i32
    const out = store[0..32]
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            sink += net::send(s.raw(), out) as u64
            sink += net::recv(s.raw(), &buf) as u64
        } else {
            sink += unsafe linux_sys::sendto(
                fd,
                unsafe (buf.data() as unsafe *const void),
                32,
                posix_socket::MSG_NOSIGNAL,
                &null,
                0,
            ) as u64
            sink += unsafe linux_sys::recvfrom(
                fd,
                unsafe (buf.data() as unsafe *void),
                64,
                0,
                &null,
                &null,
            ) as u64
        }
    }
}

@no_inline
fn op_thread(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    for var i: u64 = 0; i < n; ++i {
        if sys_side {
            var t = unsafe osthread::create(
                nothing,
                &null,
                osthread::Options {},
            )

            osthread::join(t)
        } else {
            var th: posix_types::PthreadT
            unsafe posix_libc::pthread_create(
                unsafe &th,
                &null,
                nothing_c,
                &null,
            )

            unsafe posix_libc::pthread_join(th, &null)
        }

        sink += 1
    }
}

@no_inline
fn op_poll(what: OsStr, sys_side: bool, n: u64) panic(NetError!) {
    var   store: [u8; 64]
    var   buf:   [u8;]    = store[0..64]
    const path            = OsStr::of("/dev/null")
    // one byte through a pipe per round: written, then read as a
    // completion (sys) or after readiness (os: epoll_pwait, read)
    var fds: [i32; 2]
    unsafe linux_sys::pipe2(unsafe &fds[0], posix_fcntl::O_CLOEXEC)
    const one         = store[0..1]
    var   into: [u8;] = store[8..9]
    if sys_side {
        // the epoll path needs a test build (-D KAIRO_SYS_TEST)
        eval if defined!(KAIRO_SYS_TEST) {
            if same(what, "poll_epoll") {
                poll::test_allow_io_uring(false)
            }
        }

        var p                 = poll::Poller::create()
        var src               = poll::Source()
        var rec               = poll::Op()
        var got: [Completion] = []
        unsafe p.attach(&src, RawHandle { value: fds[0] as isize }, 1)
        for var i: u64 = 0; i < n; ++i {
            unsafe linux_sys::write(
                fds[1],
                unsafe (one.data() as unsafe *const void),
                1,
            )

            unsafe p.submit_read(&src, &rec, &into, null)
            p.wait(&got, null)
            sink += got.size() as u64
        }
    } else {
        const ep = unsafe linux_sys::epoll_create1(posix_fcntl::O_CLOEXEC) as i32
        var ev: linux_types::EpollEvent
        ev.events = linux_misc::EPOLLIN
        unsafe linux_sys::epoll_ctl(
            ep,
            linux_misc::EPOLL_CTL_ADD,
            fds[0],
            unsafe &ev,
        )

        var evs: [linux_types::EpollEvent; 4]
        for var i: u64 = 0; i < n; ++i {
            unsafe linux_sys::write(
                fds[1],
                unsafe (one.data() as unsafe *const void),
                1,
            )

            sink += unsafe linux_sys::epoll_pwait(
                ep,
                unsafe &evs[0],
                4,
                -1,
                &null,
            ) as u64
            sink += unsafe linux_sys::read(
                fds[0],
                unsafe (into.data() as unsafe *void),
                1,
            ) as u64
        }
    }
}

fn run(what: OsStr, sys_side: bool, n: u64) panic(NetError!) -> i32 {
    if same(what, "read") {
        op_read(what, sys_side, n)
    } else if same(what, "write") {
        op_write(what, sys_side, n)
    } else if same(what, "open_close") {
        op_open_close(what, sys_side, n)
    } else if same(what, "metadata") {
        op_metadata(what, sys_side, n)
    } else if same(what, "monotonic_ns") {
        op_monotonic_ns(what, sys_side, n)
    } else if same(what, "rand") {
        op_rand(what, sys_side, n)
    } else if same(what, "page_size") {
        op_page_size(what, sys_side, n)
    } else if same(what, "map") {
        op_map(what, sys_side, n)
    } else if same(what, "sync") {
        op_sync(what, sys_side, n)
    } else if same(what, "net") {
        op_net(what, sys_side, n)
    } else if same(what, "thread") {
        op_thread(what, sys_side, n)
    } else if same(what, "poll") || same(what, "poll_epoll") {
        op_poll(what, sys_side, n)
    } else {
        return 2
    }

    return 0
}

fn main() -> i32 {
    const what?  = args::get(1)
    const side?  = args::get(2)
    const count? = args::get(3)
    if what == null || side == null || count == null {
        return 3
    }

    try {
        return run(what, same(side, "sys"), number(count))
    } catch {
        return 1
    }
}
