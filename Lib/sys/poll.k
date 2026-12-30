/// --- The Kairo Project ------------------------- Lib/sys/poll.k --- ///
///
///   sys::poll: completion-based I/O for an event loop. A caller submits a
///   read or a write on a handle together with an `Op` it owns; the
///   `Poller` reports each finished `Op` once, with its byte count or its
///   error, as a `Completion` in the list the caller passes to `wait`.
///
///   Besides reads and writes, a socket's accept, connect, send and receive
///   are operations of their own on the hosted targets (io_uring opcodes,
///   epoll and kqueue readiness, AcceptEx and ConnectEx on the completion
///   port) and on UEFI (the firmware's tokens, through standin/sock.k).
///   Addresses pass as the OS's bytes (`sys::net::OsAddr`), so this module
///   does not import sys::net.
///
///   Per target:
///     Linux      io_uring where the kernel has it and lets the process
///                use it (5.11 and later, asked once), else epoll
///     macOS, FreeBSD, NetBSD   kqueue
///     Windows    an I/O completion port
///     WASI       poll_oneoff
///     UEFI       a loop over the console, the clock and the events of
///                the sockets' firmware tokens (a wait is a WaitForEvent)
///     no OS      a loop over the console and the clock
///   io_uring and the completion port do the I/O themselves. The others
///   say when a handle is ready, and the read or write is made then, inside
///   `wait`: the caller sees the same completions either way.
///
///   The poller keeps the addresses of every `Source`, `Op` and buffer it is
///   given until the operation is reported or the source detached. A
///   connect's address is the exception: it is used only during the submit.
///   The queues of pending operations run through the `Op`s themselves, so
///   it allocates nothing but, on WASI, the table of what one wait watches,
///   which `attach` grows.
///
///   Written by hand. The ring handling follows liburing's and Zig's
///   std.os.linux.IoUring (one shared mapping, an identity index array,
///   tail published with a release store). A connect on a readiness
///   backend follows mio's (connect, then SO_ERROR and getpeername once
///   writable), and the completion port's socket calls libuv's and mio's
///   (AcceptEx and ConnectEx loaded through WSAIoctl); mio is under the MIT
///   license, libuv under the MIT license.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*
import module::handle::RawHandle

// WASI preview 2: wasi-libc's POSIX calls (its poll waits on wasi:io
// pollables), under the names the hosted read, accept and connect use
eval if defined!(__wasip2__) {
    import os::wasi::errno_values as posix_errno
    import os::wasi::libc as posix_libc
    import os::wasi::misc as posix_fcntl
    import os::wasi::misc as posix_misc
    import os::wasi::misc as posix_socket
    import os::wasi::types as posix_types
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::mman as linux_mman
    import os::linux::shim as linux_shim
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
    import module::signal
} else if defined!(__APPLE__) {
    import os::darwin::event as kq_event
    import os::darwin::libc as kq_libc
    import os::darwin::socket as kq_socket
} else if defined!(__FreeBSD__) {
    import os::freebsd::event as kq_event
    import os::freebsd::libc as kq_libc
    import os::freebsd::socket as kq_socket
} else if defined!(__NetBSD__) {
    import os::netbsd::event as kq_event
    import os::netbsd::libc as kq_libc
    import os::netbsd::socket as kq_socket
} else if defined!(_WIN32) && !defined!(__UEFI__) {
    import builtin::ctypes::c_char
    import builtin::ctypes::c_wchar
    import os::windows::misc as win_misc
    import os::windows::mswsock as win_mswsock
    import os::windows::shim as win_shim
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winerror_error as winerror
    import os::windows::winerror_misc as winerror_misc
    import os::windows::winnt_misc as winnt
    import os::windows::winsock2 as winsock
} else if defined!(__wasi__) {
    import os::wasi::api as wasi
    import os::wasi::wasip1 as wasip1
    import module::standin::pipe as standin_pipe
    import module::time
    eval if defined!(__wasm_atomics__) {
        import module::sync
    }
} else {
    import os::arch::cpu as arch_cpu
    import os::arch::thread as arch_thread
    import module::standin::console
    import module::standin::pipe as standin_pipe
    import module::time
}

eval if defined!(__UEFI__) {
    import os::uefi::uefibasetype as efi_base
    import module::standin::sock
}

/// One finished operation. `key` is the key its handle was attached with,
/// `token` the address of the `Op`, as submitted.
pub enum Completion {
    /// The operation finished: `bytes` is the count read or written; for an
    /// accept, the length of the peer's address; for a connect, 0.
    Finished { key: usize, token: usize, bytes: usize },
    /// The failure, as its call would have raised it:
    /// `sys::error::raise_io` gives the condition's own type back.
    Failed { key: usize, token: usize, error: IoError },
    /// `cancel` reached it before it finished.
    Cancelled { key: usize, token: usize },
    /// A child watched by `watch_exit` ended.
    ChildExited { key: usize },
}

/// How many completions `wait` takes per call when the caller's list has no
/// capacity yet.
pub eval DEFAULT_BATCH: usize = 64

// where an Op is
priv eval IDLE:   u8 = 0 // not submitted, or reported
priv eval QUEUED: u8 = 1 // on its Source's queue until the handle is ready
priv eval FLIGHT: u8 = 2 // the OS has it
priv eval DONE:   u8 = 3 // finished, on the poller's list until `wait` reports it

// what a Source is attached as
priv eval DETACHED: u8 = 0
priv eval IO:       u8 = 1
priv eval EXIT:     u8 = 2

// an Op's direction, and the index of its queue in a Source
priv eval READ:  usize = 0
priv eval WRITE: usize = 1

// what an Op does beside its direction: a read or write, a socket's receive
// or send, an accept (on the read queue), a connect (on the write queue)
priv eval PLAIN:   u8 = 0
priv eval SOCK:    u8 = 1
priv eval ACCEPT:  u8 = 2
priv eval CONNECT: u8 = 3
priv eval READY:   u8 = 4 // kqueue: finishes when the handle is readable, with no I/O

// what raw_io answers when the handle has nothing now; no errno is this large
priv eval WOULD_BLOCK: isize = -0x40000000

// Where the OS writes the events of one wait. It is the poller's, so a wait
// neither zeroes an array on the stack nor allocates. WASI: what one wait
// hands poll_oneoff, two subscriptions per attached Source and the clock's,
// with room for each event; `attach` grows it.
eval if backend!(wasip2) {
    // WASI preview 2: one pollfd per attached Source that has work, and the
    // Source each stands for; `attach` grows both
    prot struct Table {
        pub var fds:   [posix_types::PollFd]
        pub var srcs:  [unsafe *Source]
        pub var count: usize                 = 0 // attached Sources
    }
} else if defined!(__wasi__) {
    prot struct Table {
        pub var subs:  [wasi::Subscription]
        pub var evs:   [wasi::Event]
        pub var count: usize                = 0 // attached Sources
    }
} else if defined!(__linux__) {
    prot struct Table {
        pub var events: [linux_types::EpollEvent; 64]
    }
} else if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    prot struct Table {
        pub var events: [kq_libc::Kevent; 64]
    }
} else if defined!(_WIN32) && !defined!(__UEFI__) {
    prot struct Table {
        pub var entries: [win_types::OVERLAPPED_ENTRY; 64]
    }
} else {
    prot struct Table {
        priv var _unused: u8 = 0
    }
}

// the OS's own record of one operation, and of one exit watch
eval if defined!(_WIN32) && !defined!(__UEFI__) {
    prot type OsOp   = win_types::OVERLAPPED
    prot type OsPost = win_types::WAIT_POST

    // AcceptEx writes both addresses here, each with 16 bytes it reserves
    prot struct OsArea {
        pub var b: [u8; 288]
    }
} else {
    prot struct OsArea {
        priv var _unused: u8 = 0
    }

    prot struct OsOp {
        priv var _unused: u8 = 0
    }

    prot struct OsPost {
        priv var _unused: u8 = 0
    }
}

/// One read or write in flight. It stays at one address, and alive, from
/// `submit_*` until its `Completion` is returned: it cannot be copied or
/// moved. After that it may be submitted again.
pub class Op {
    prot var os:        OsOp
    prot var next:      unsafe *Op     = &null
    prot var src:       unsafe *Source = &null
    prot var rbuf:      [u8;]
    prot var wbuf:      [const u8;]
    prot var offset:    u64            = 0
    prot var bytes:     usize          = 0
    prot var key:       usize          = 0
    prot var dir:       usize          = 0
    prot var code:      i32            = 0
    prot var state:     u8             = 0
    prot var how:       u8             = 0 // PLAIN, SOCK, ACCEPT or CONNECT
    prot var at:        bool           = false // `_offset` holds the caller's offset
    prot var cancelled: bool           = false
    prot var alen:      u32            = 0 // accept: the peer's length; connect: 1 once it is under way
    prot var sock:      isize          = -1 // the socket an accept made, until `take_socket`
    prot var area:      OsArea

    /// An operation not yet submitted.
    pub fn Op(self) { }

    @copy fn Op(self, const other: Self) = delete
    @move fn Op(self, other: Self) = delete

    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || (defined!(_WIN32) && !defined!(__UEFI__)) || defined!(__wasip2__) || defined!(__UEFI__) {
        /// Closes the socket a finished accept made, if it was not taken.
        pub fn op finally(self) {
            unsafe drop_socket(unsafe &self)
        }

        /// The socket a finished `submit_accept` made, given to the caller;
        /// null when there is none (not an accept, or taken already). A
        /// socket not taken is closed when the Op is submitted again or
        /// dropped.
        pub fn take_socket(self) -> RawHandle? {
            if self.sock == -1 {
                return null
            }

            const r = RawHandle { value: self.sock }
            self.sock = -1
            return r
        }
    }
}

/// One attached handle, or one watched child. The caller owns it and keeps
/// it at one address from `attach` or `watch_exit` until `detach`: the OS's
/// event carries its address, so no table maps handles to state.
pub class Source {
    prot var raw:     RawHandle      = RawHandle { value: -1 }
    prot var key:     usize          = 0
    prot var rhead:   unsafe *Op     = &null
    prot var rtail:   unsafe *Op     = &null
    prot var whead:   unsafe *Op     = &null
    prot var wtail:   unsafe *Op     = &null
    prot var next:    unsafe *Source = &null // the poller's list, where the OS keeps none
    prot var pending: usize          = 0 // Ops submitted and not yet reported
    prot var wait:    usize          = 0 // Windows: the registered wait of an exit watch
    prot var post:    OsPost
    prot var kind:    u8             = 0
    prot var armed:   bool           = false // an exit watch the OS still holds
    prot var skip:    bool           = false // Windows: a call that succeeds at once posts no packet

    /// A source not yet attached.
    pub fn Source(self) { }

    @copy fn Source(self, const other: Self) = delete
    @move fn Source(self, other: Self) = delete
}

// What a Poller holds. Plain values, so a Poller moves by copying them.
prot struct Core {
    pub var raw:       isize          = -1 // the ring, the epoll set, the kqueue or the port
    pub var wake:      isize          = -1 // Linux: the eventfd `wake` writes
    pub var timer:     isize          = -1 // Linux epoll before 5.11: the timerfd that ends a wait between two milliseconds; Windows: the waitable timer that does
    pub var packet:    isize          = -1 // Windows: the wait completion packet that posts `timer` to the port
    pub var tstate:    u8             = 0 // Windows: whether `packet` is associated (TIMER_ARMED) or still comes from a past wait (TIMER_STALE)
    pub var done_head: unsafe *Op     = &null // finished Ops `wait` has not reported yet
    pub var done_tail: unsafe *Op     = &null
    pub var exits:     unsafe *Source = &null // ended children `wait` had no room for, through `next`
    pub var sources:   unsafe *Source = &null // WASI, no OS: every attached Source; Linux: the exit watches by SIGCHLD
    pub var chld:      bool           = false // Linux: `wake` is on the SIGCHLD list (signal::child_wake_add)
    pub var ring:      Ring
    pub var table:     Table
}

/// One event queue. Move-only: it owns the ring, the epoll set, the kqueue
/// or the completion port. Every `Op` must have been reported, and every
/// `Source` detached, before it is dropped. One thread uses a poller at a
/// time; only `wake` may be called from another.
/// It is larger than two words: it holds the array the OS writes a wait's
/// events into (on WASI, a table `attach` grows), so a wait neither zeroes
/// nor allocates, and on Linux the addresses of the mapped ring, so a submit
/// touches no other memory.
pub class Poller {
    priv var _c: Core

    priv fn Poller(self, c: Core) {
        self._c = c
    }

    // `other` keeps none of the handles: they are cleared in it before the
    // move, since a WASI Core moves its table and is not read after.
    /// Takes the event queue from `other`, which is left empty.
    @move
    pub fn Poller(self, other: Self) {
        const raw    = other._c.raw
        const wake   = other._c.wake
        const timer  = other._c.timer
        const packet = other._c.packet
        other._c.raw    = -1
        other._c.wake   = -1
        other._c.timer  = -1
        other._c.packet = -1
        eval if defined!(__linux__) {
            const on   = other._c.ring.on
            const chld = other._c.chld
            other._c.ring.on = false
            other._c.chld    = false
            self._c          = other._c
            self._c.ring.on  = on
            self._c.chld     = chld
        } else {
            self._c = other._c
        }

        self._c.raw    = raw
        self._c.wake   = wake
        self._c.timer  = timer
        self._c.packet = packet
    }

    /// Closes the event queue.
    pub fn op finally(self) {
        unsafe os_close(&self._c)
    }

    /// A new poller. Its handles are not inherited by a program this one
    /// starts.
    pub static fn create() panic(SpawnError!) -> Poller {
        var c: Core
        unsafe os_create(&c)
        return Poller(c)
    }

    /// Starts watching `h`; every completion of an `Op` on it carries `key`.
    /// The handle may be switched to non-blocking (epoll, kqueue). On
    /// Windows it must have been opened overlapped (`pipe::create(true)`),
    /// and it stays bound to this poller's port until it is closed. Unsafe:
    /// the poller keeps `src`'s address, so `src` stays where it is, and `h`
    /// open, until `detach`.
    pub fn attach(self, @inout src: Source, h: RawHandle, key: usize) unsafe panic(SpawnError!) {
        const unsafe *s = unsafe &src
        if s->kind != DETACHED {
            crash!("sys::poll: attach of a Source that is attached already")
        }

        s->raw  = h
        s->key  = key
        s->kind = IO
        try {
            os_attach(&self._c, s)
        } catch e {
            s->kind = DETACHED
            panic e
        }
    }

    eval if backend!(linux, darwin, freebsd, netbsd, windows) {
        /// Reports one `ChildExited` with `key` when `child` ends. `child`
        /// is what the OS watches a process by, which
        /// `process::Child::exit_watch` gives: its pidfd on Linux, its
        /// process id on macOS and the BSDs and on Linux before 5.3 (seen
        /// through SIGCHLD there, which wakes the poller), its process handle
        /// on Windows. The child is not reaped. Unsafe as `attach` is. On Windows an
        /// exit that was already on its way may still be reported after
        /// `detach`.
        pub fn watch_exit(self, @inout src: Source, child: RawHandle, key: usize) unsafe panic(SpawnError!) {
            const unsafe *s = unsafe &src
            if s->kind != DETACHED {
                crash!("sys::poll: watch_exit of a Source that is attached already")
            }

            s->raw  = child
            s->key  = key
            s->kind = EXIT
            try {
                os_watch_exit(&self._c, s)
            } catch e {
                s->kind = DETACHED
                panic e
            }
        }
    } else {
        /// Not where the tier runs one program and cannot start another.
        @unavailable("the tier runs one program and cannot start another, so there is no child to watch")
        pub fn watch_exit(self, @inout src: Source, child: RawHandle, key: usize) unsafe panic(SpawnError!) {
            crash!("sys::poll: watch_exit on a tier that starts no program")
        }
    }

    /// Stops watching `src`, which may then move or go away. Every `Op`
    /// submitted on it must have been reported first: cancel what is
    /// pending and take its completions, then detach. Detach before closing
    /// the handle.
    pub fn detach(self, @inout src: Source) unsafe panic(NetError!) {
        const unsafe *s = unsafe &src
        if s->kind == DETACHED {
            return
        }

        if s->pending != 0 {
            crash!("sys::poll: detach of a Source with operations still pending")
        }

        os_detach(&self._c, s)
        if s->kind == EXIT {
            unlink_exit_ready(&self._c, s)
        }

        s->kind  = DETACHED
        s->armed = false
    }

    /// Starts reading into `buf`, at `offset` for a file (null: where the
    /// handle stands; on Windows, the start of a file). `rec` and `buf`
    /// stay valid and in place until the Op's `Completion` is returned.
    /// Raises only when the request cannot be queued; a failure of the read
    /// itself is a `Failed` completion.
    pub inline fn submit_read(self, @inout src: Source, @inout rec: Op, @inout buf: [u8;], offset: u64?) unsafe panic(NetError!) {
        const unsafe *o = unsafe &rec
        load(unsafe &src, o, READ, offset)
        o->rbuf = buf
        os_submit(&self._c, o)
    }

    /// Starts writing `bytes`, at `offset` for a file (null: where the
    /// handle stands; on Windows, the end of a file). The completion's
    /// count may be less than `bytes.size()`.
    pub inline fn submit_write(self, @inout src: Source, @inout rec: Op, bytes: [const u8;], offset: u64?) unsafe panic(NetError!) {
        const unsafe *o = unsafe &rec
        load(unsafe &src, o, WRITE, offset)
        o->wbuf = bytes
        os_submit(&self._c, o)
    }

    eval if backend!(linux, darwin, freebsd, netbsd, windows, wasip2, uefi) {
        /// Starts accepting one connection on the listening socket of `src`.
        /// `peer` gets the peer's address in the OS's form
        /// (`sys::net::OsAddr::space()`), and the `Finished` completion's
        /// `bytes` is its length; the new socket is `rec.take_socket()`. It
        /// is blocking and not inherited. `peer` stays valid until then.
        pub fn submit_accept(self, @inout src: Source, @inout rec: Op, @inout peer: [u8;]) unsafe panic(NetError!) {
            const unsafe *o = unsafe &rec
            load(unsafe &src, o, READ, null)
            o->how  = ACCEPT
            o->rbuf = peer
            os_submit(&self._c, o)
        }

        /// Starts connecting the socket of `src` to `addr`, the OS's form of
        /// an address (`sys::net::OsAddr::bytes()`); `Finished` when it is
        /// connected. `addr` is used only during the call, so it may be a
        /// temporary. A second connect on a socket whose first is pending
        /// fails at once, as a `Failed` completion. On Windows the socket is
        /// bound to the wildcard address of its family first when it is not
        /// bound.
        pub fn submit_connect(self, @inout src: Source, @inout rec: Op, addr: [const u8;]) unsafe panic(NetError!) {
            const unsafe *o = unsafe &rec
            load(unsafe &src, o, WRITE, null)
            o->how  = CONNECT
            o->wbuf = addr
            os_submit(&self._c, o)
        }

        /// Starts receiving into `buf` from the socket of `src`; 0 bytes when
        /// the peer has shut down its side.
        pub fn submit_recv(self, @inout src: Source, @inout rec: Op, @inout buf: [u8;]) unsafe panic(NetError!) {
            const unsafe *o = unsafe &rec
            load(unsafe &src, o, READ, null)
            o->how  = SOCK
            o->rbuf = buf
            os_submit(&self._c, o)
        }

        /// Starts sending `bytes` on the socket of `src`; the count may be
        /// less. Never raises SIGPIPE: a peer that is gone fails the Op
        /// with kind `BrokenPipe`.
        pub fn submit_send(self, @inout src: Source, @inout rec: Op, bytes: [const u8;]) unsafe panic(NetError!) {
            const unsafe *o = unsafe &rec
            load(unsafe &src, o, WRITE, null)
            o->how  = SOCK
            o->wbuf = bytes
            os_submit(&self._c, o)
        }
    } else {
        /// Starts accepting a connection on the listening socket of `src`. The
        /// tier has no sockets: naming it is a compile error.
        @unavailable("the tier has no sockets")
        pub fn submit_accept(self, @inout src: Source, @inout rec: Op, @inout peer: [u8;]) unsafe panic(NetError!) {
            crash!("sys::poll: submit_accept on a tier with no sockets")
        }

        /// Starts connecting the socket of `src` to `addr`. The tier has no
        /// sockets: naming it is a compile error.
        @unavailable("the tier has no sockets")
        pub fn submit_connect(self, @inout src: Source, @inout rec: Op, addr: [const u8;]) unsafe panic(NetError!) {
            crash!("sys::poll: submit_connect on a tier with no sockets")
        }

        /// Starts receiving into `buf` from the socket of `src`. The tier has
        /// no sockets: naming it is a compile error.
        @unavailable("the tier has no sockets")
        pub fn submit_recv(self, @inout src: Source, @inout rec: Op, @inout buf: [u8;]) unsafe panic(NetError!) {
            crash!("sys::poll: submit_recv on a tier with no sockets")
        }

        /// Starts sending `bytes` on the socket of `src`. The tier has no
        /// sockets: naming it is a compile error.
        @unavailable("the tier has no sockets")
        pub fn submit_send(self, @inout src: Source, @inout rec: Op, bytes: [const u8;]) unsafe panic(NetError!) {
            crash!("sys::poll: submit_send on a tier with no sockets")
        }
    }

    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        // sys::watch's hook: finishes `rec` once, with zero bytes, when the
        // handle of `src` is readable, and reads nothing. Its readiness is
        // asked at submit and on each event, so one that came before the
        // submit is not lost.
        prot fn submit_ready(self, @inout src: Source, @inout rec: Op) unsafe panic(NetError!) {
            const unsafe *o = unsafe &rec
            load(unsafe &src, o, READ, null)
            o->how = READY
            os_submit(&self._c, o)
        }
    }

    eval if defined!(_WIN32) && !defined!(__UEFI__) {
        // sys::watch's hooks. `attach_queued` attaches as `attach` does but
        // leaves the skip-on-success mode off, so every overlapped call the
        // caller makes on `h` completes through the port. `adopt` counts
        // `rec` in flight on `src` and gives its OVERLAPPED, zeroed, to the
        // caller, who makes the overlapped call; `unadopt` takes it back
        // when that call failed at once, so no packet comes.
        prot fn attach_queued(self, @inout src: Source, h: RawHandle, key: usize) unsafe panic(SpawnError!) {
            const unsafe *s = unsafe &src
            if s->kind != DETACHED {
                crash!("sys::poll: attach of a Source that is attached already")
            }

            s->raw  = h
            s->key  = key
            s->kind = IO
            try {
                os_attach_mode(&self._c, s, false)
            } catch e {
                s->kind = DETACHED
                panic e
            }
        }

        prot fn adopt(self, @inout src: Source, @inout rec: Op) unsafe -> unsafe *win_types::OVERLAPPED {
            const unsafe *o = unsafe &rec
            load(unsafe &src, o, READ, null)
            const unsafe *words = ((unsafe &o->os) as unsafe *void) as unsafe *u8
            os_at = (words as usize) - (o as usize)
            for var i: usize = 0; i < sizeof win_types::OVERLAPPED; ++i {
                *(words + i) = 0
            }

            o->state = FLIGHT
            return unsafe &o->os
        }

        prot fn unadopt(self, @inout src: Source, @inout rec: Op) unsafe {
            const unsafe *o = unsafe &rec
            o->state = IDLE
            src.pending = src.pending - 1
        }
    }

    /// Asks for `rec` to finish early. It still completes, once: as
    /// `Cancelled`, or with its result if it finished first. An Op that is
    /// not pending is left alone.
    pub fn cancel(self, @inout src: Source, @inout rec: Op) unsafe {
        os_cancel(&self._c, unsafe &src, unsafe &rec)
    }

    /// Makes a `wait` in another thread return now. Safe from any thread.
    pub fn wake(const self) {
        os_wake(self._c.raw, self._c.wake)
    }

    /// Waits for completions, at most `timeout_ns` (null: no limit). `out`
    /// is cleared, then filled with up to `out.capacity()` completions;
    /// with no capacity it first reserves `DEFAULT_BATCH`, the only
    /// allocation a wait ever makes. Empty after: the time passed, `wake`
    /// was called, or the wait was interrupted.
    pub inline fn wait(self, @inout out: [Completion], timeout_ns: u64?) panic(NetError!) {
        out.clear()
        @unlikely
        if out.capacity() == 0 {
            out.reserve(DEFAULT_BATCH)
        }

        unsafe {
            drain(&self._c, &out)
            os_wait(&self._c, &out, timeout_ns)
        }
    }

    eval if defined!(__linux__) && defined!(KAIRO_SYS_TEST) {
        /// Test builds only: whether this poller runs on io_uring.
        pub fn test_on_io_uring(const self) -> bool {
            return self._c.ring.on
        }
    }
}

eval if defined!(__linux__) && defined!(KAIRO_SYS_TEST) {
    /// Test builds only: pollers made from now on skip io_uring (false), or
    /// ask the kernel for it again (true).
    pub fn test_allow_io_uring(allow: bool) {
        if allow {
            uring_state = URING_UNKNOWN
        } else {
            uring_state = URING_ABSENT
        }
    }

    /// Test builds only: epoll waits from now on take the kernel to lack
    /// epoll_pwait2 (false), and end a wait between two milliseconds with a
    /// timerfd, or ask the kernel again (true).
    pub fn test_allow_epoll_pwait2(allow: bool) {
        __builtin_atomic_store(
            &pwait2_state,
            if allow => PROBE_UNKNOWN else => PROBE_ABSENT,
            MemoryOrder::Relaxed,
        )
    }
}

/// Reads what `h` has now, up to `buf.size()` bytes; 0 at the end of
/// input, null when a read would have to wait. On Windows `h` must be an
/// overlapped handle. With no OS a console that has nothing answers null; a
/// pipe end of `sys::pipe` on WASI or with no OS answers from its ring.
//@ posix:   read(h, buf); on would_block => null
//@ windows, wasi, wasip2, else: hand
//@ wasi, uefi, legacy, freestanding: if standin_pipe::is_pipe(h.value) => read_pipe_now(h, &buf)
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
pub inline fn read_nonblocking(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize?

/// Writes what `h` takes now of `bytes` and returns how many; null when a
/// write would have to wait. On Windows `h` must be an overlapped handle.
//@ posix:   write(h, bytes); on would_block => null
//@ windows, wasi, wasip2, else: hand
//@ wasi, uefi, legacy, freestanding: if standin_pipe::is_pipe(h.value) => write_pipe_now(h, bytes)
//@ posix: on EBADF => check cold::deny_search(h.value as i32)
pub inline fn write_nonblocking(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize?

// --- by hand ----------------------------------------------------------------

// --- every target: the list of finished Ops ---------------------------------

// Readies `o` for a submit on `src`.
priv inline fn load(src: unsafe *Source, o: unsafe *Op, dir: usize, offset: u64?) unsafe {
    @unlikely
    if src->kind != IO || o->state != IDLE {
        misuse(src, o)
    }

    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || (defined!(_WIN32) && !defined!(__UEFI__)) || defined!(__wasip2__) || defined!(__UEFI__) {
        @unlikely
        if o->sock != -1 {
            drop_socket(o)
        }
    }

    o->src       = src
    o->key       = src->key
    o->dir       = dir
    o->how       = PLAIN
    o->alen      = 0
    o->next      = &null
    o->bytes     = 0
    o->code      = 0
    o->cancelled = false
    o->at        = offset != null
    o->offset    = 0
    if offset != null {
        o->offset = offset
    }

    src->pending = src->pending + 1
}

@cold_path @no_inline
priv fn misuse(src: unsafe *Source, o: unsafe *Op) unsafe {
    if src->kind != IO {
        crash!("sys::poll: submit on a Source that is not attached")
    }

    crash!("sys::poll: an Op was submitted again before its completion was taken")
}

// Puts a finished Op on the list `wait` reports from.
priv inline fn finish(@inout c: Core, o: unsafe *Op) unsafe {
    o->state = DONE
    o->next  = &null
    if c.done_tail == &null {
        c.done_head = o
    } else {
        c.done_tail->next = o
    }

    c.done_tail = o
}

// Reports `o`. Nothing reads the Op after this: the caller may reuse it.
priv inline fn report(o: unsafe *Op, @inout out: [Completion]) unsafe {
    o->state        = IDLE
    o->src->pending = o->src->pending - 1
    @likely
    if !o->cancelled && o->code == 0 {
        out.push(
            Completion::Finished { key: o->key, token: o as usize, bytes: o->bytes },
        )

        return
    }

    report_other(o, &out)
}

@no_inline
priv fn report_other(o: unsafe *Op, @inout out: [Completion]) unsafe {
    if o->cancelled {
        out.push(Completion::Cancelled { key: o->key, token: o as usize })
    } else {
        out.push(
            Completion::Failed { key: o->key, token: o as usize, error: io_error(o->code) },
        )
    }
}

// Reports finished Ops, then ended children, while `out` has room.
priv inline fn drain(@inout c: Core, @inout out: [Completion]) unsafe {
    if c.done_head != &null || c.exits != &null {
        drain_lists(&c, &out)
    }
}

priv fn drain_lists(@inout c: Core, @inout out: [Completion]) unsafe {
    while c.done_head != &null && out.size() < out.capacity() {
        const unsafe *o = c.done_head
        c.done_head = o->next
        if c.done_head == &null {
            c.done_tail = &null
        }

        report(o, &out)
    }

    while c.exits != &null && out.size() < out.capacity() {
        const unsafe *src = c.exits
        c.exits   = src->next
        src->next = &null
        out.push(Completion::ChildExited { key: src->key })
    }
}

// Reports that the child `src` watches ended; with no room in `out`, the
// next `wait` does.
priv fn exit_ready(@inout c: Core, src: unsafe *Source, @inout out: [Completion]) unsafe {
    if out.size() < out.capacity() {
        out.push(Completion::ChildExited { key: src->key })
        return
    }

    src->next = c.exits
    c.exits   = src
}

// A detached watch reports nothing after: its end is taken back if `wait`
// had no room for it yet.
priv fn unlink_exit_ready(@inout c: Core, src: unsafe *Source) unsafe {
    var        prev: unsafe *Source = &null
    var unsafe *at                  = c.exits
    while at != &null && at != src {
        prev = at
        at   = at->next
    }

    if at == &null {
        return
    }

    if prev == &null {
        c.exits = src->next
    } else {
        prev->next = src->next
    }

    src->next = &null
}

// How many OS events `wait` may take: one per free slot of `out`, at most `max`.
priv fn room(const out: [Completion], max: usize) -> usize {
    const free = out.capacity() - out.size()
    if free < max {
        return free
    }

    return max
}

// `ns` in whole milliseconds, rounded up.
priv fn whole_ms(ns: u64) -> u64 {
    if ns % 1000000 != 0 {
        return ns / 1000000 + 1
    }

    return ns / 1000000
}

// --- readiness: the handle says when, and the read or write is made here ----

eval if !(defined!(_WIN32) && !defined!(__UEFI__)) {
    // One try of `o`. False: the handle has nothing now, and `o` is as it was.
    priv inline fn attempt(o: unsafe *Op) unsafe -> bool {
        const r = raw_io(o)
        if r == WOULD_BLOCK {
            return false
        }

        if r >= 0 {
            o->bytes = r as usize
        } else {
            var code = (-r) as i32
            eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
                code = cold::search_code(code, o->src->raw.value as i32)
            }

            cold::trap_misuse(code)
            o->code = code
        }

        return true
    }

    priv fn enqueue(o: unsafe *Op) unsafe {
        const unsafe *src = o->src
        o->state = QUEUED
        if o->dir == WRITE {
            if src->wtail == &null {
                src->whead = o
            } else {
                src->wtail->next = o
            }

            src->wtail = o
        } else {
            if src->rtail == &null {
                src->rhead = o
            } else {
                src->rtail->next = o
            }

            src->rtail = o
        }
    }

    // Makes the queued Ops of one direction, oldest first, until one would
    // wait; with `once`, at most one, for a handle that blocks. A finished
    // Op goes into `out` when it has room and no older one waits on the
    // poller's list, else onto that list.
    priv fn pump(@inout c:   Core,
                 src:        unsafe *Source,
                 dir:        usize,
                 once:       bool,
                 @inout out: [Completion]) unsafe {
        loop {
            var unsafe *o = src->rhead
            if dir == WRITE {
                o = src->whead
            }

            if o == &null || !attempt(o) {
                return
            }

            if dir == WRITE {
                src->whead = o->next
                if src->whead == &null {
                    src->wtail = &null
                }
            } else {
                src->rhead = o->next
                if src->rhead == &null {
                    src->rtail = &null
                }
            }

            if c.done_head == &null && out.size() < out.capacity() {
                report(o, &out)
            } else {
                finish(&c, o)
            }

            if once {
                return
            }
        }
    }

    // A submit where the handle does not block: made now when nothing is
    // queued ahead of it, else queued. A connect is never queued untried:
    // its address is the caller's only until the submit returns.
    priv inline fn submit_ready(@inout c: Core, o: unsafe *Op) unsafe {
        var unsafe *head = o->src->rhead
        if o->dir == WRITE {
            head = o->src->whead
        }

        // a second connect behind a pending one fails here: a call to the
        // system could take the pending one's error from the socket
        @unlikely
        if o->how == CONNECT && head != &null && head->how == CONNECT {
            eval if defined!(__UEFI__) {
                o->code = cold::efi_code(efi_base::EFI_ALREADY_STARTED as usize)
            } else if backend!(linux, darwin, freebsd, netbsd, wasip2) {
                o->code = posix_errno::EALREADY
            }

            finish(&c, o)
            return
        }

        if (head == &null || o->how == CONNECT) && attempt(o) {
            finish(&c, o)
            return
        }

        enqueue(o)
    }

    // Takes a queued Op off its Source and finishes it as cancelled.
    priv fn cancel_queued(@inout c: Core, src: unsafe *Source, o: unsafe *Op) unsafe {
        if o->state != QUEUED {
            return
        }

        var        prev: unsafe *Op = &null
        var unsafe *at              = src->rhead
        if o->dir == WRITE {
            at = src->whead
        }

        while at != &null && at != o {
            prev = at
            at   = at->next
        }

        if at == &null {
            return
        }

        if prev != &null {
            prev->next = o->next
        } else if o->dir == WRITE {
            src->whead = o->next
        } else {
            src->rhead = o->next
        }

        if o->next == &null {
            if o->dir == WRITE {
                src->wtail = prev
            } else {
                src->rtail = prev
            }
        }

        o->cancelled = true
        finish(&c, o)
    }
}

// --- Linux, macOS, the BSDs: the read or write itself -----------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasip2__) {
    // A plain read or write. On WASI preview 2 a socket's does not wait:
    // wasi-libc's poll can call a stream ready before it is, and a read
    // that waited there would hold the poller. Its stdin, files and pipes
    // read as they are: their readiness is exact, and wasi-libc has no
    // O_NONBLOCK for stdio.
    priv fn posix_io(fd: i32, write: bool, at: unsafe *void, len: usize) unsafe -> isize {
        eval if defined!(__wasip2__) {
            var r: isize = 0
            if write {
                r = posix_libc::sendto(
                    fd,
                    at,
                    len,
                    posix_socket::MSG_DONTWAIT,
                    &null,
                    0,
                )
            } else {
                r = posix_libc::recvfrom(
                    fd,
                    at,
                    len,
                    posix_socket::MSG_DONTWAIT,
                    &null,
                    &null,
                )
            }

            // not a socket: wasi-libc answers EOPNOTSUPP (it has no recvfrom there)
            if r != -1
                || (cold::libc_code() != posix_errno::EOPNOTSUPP
                    && cold::libc_code() != posix_errno::ENOTSOCK) {
                return r
            }
        }

        if write {
            return posix_libc::write(fd, at, len)
        }

        return posix_libc::read(fd, at, len)
    }

    // The flags of a send and a receive. A send raises no SIGPIPE. On WASI
    // preview 2, which has no signals (and whose UDP refuses the flag),
    // neither waits: wasi-libc's poll can call a socket readable before it
    // is (the first wait on a stream), so a call there that would block
    // leaves the Op queued for the next wait.
    eval if defined!(__wasip2__) {
        priv eval SEND_FLAGS: i32 = posix_socket::MSG_DONTWAIT
        priv eval RECV_FLAGS: i32 = posix_socket::MSG_DONTWAIT
    } else {
        priv eval SEND_FLAGS: i32 = posix_socket::MSG_NOSIGNAL
        priv eval RECV_FLAGS: i32 = 0
    }

    // A socket made by accept, in the state sys gives every socket: not
    // inherited, and on macOS not raising SIGPIPE. macOS has no accept4,
    // so a program started on another thread in between inherits it.
    priv fn take_accepted(o: unsafe *Op, fd: i32) unsafe {
        eval if defined!(__APPLE__) {
            posix_libc::fcntl(fd, posix_fcntl::F_SETFD, posix_fcntl::FD_CLOEXEC)
            var one: i32 = 1
            posix_libc::setsockopt(
                fd,
                posix_socket::SOL_SOCKET,
                kq_socket::SO_NOSIGPIPE,
                (unsafe &one) as unsafe *const void,
                4,
            )
        }

        o->sock = fd as isize
    }

    // An accept: the peer's length, WOULD_BLOCK, or the code negated.
    priv fn raw_accept(o: unsafe *Op) unsafe -> isize {
        const fd                                  = o->src->raw.value as i32
        var   addr: unsafe *posix_types::SockAddr = &null
        var   len:  u32                           = 0
        var   lenp: unsafe *u32                   = &null
        if o->rbuf.size() != 0 {
            addr = (unsafe &o->rbuf[0]) as unsafe *posix_types::SockAddr
            len  = cold::clamp_u32(o->rbuf.size())
            lenp = unsafe &len
        }

        loop {
            var r: isize = 0
            eval if defined!(__linux__) {
                r = linux_sys::accept4(fd, addr, lenp, linux_misc::SOCK_CLOEXEC)
            } else if defined!(__APPLE__) {
                r = posix_libc::accept(fd, addr, lenp) as isize
            } else if defined!(__wasip2__) {
                // no program to inherit it: nothing to close on exec
                r = posix_libc::accept4(fd, addr, lenp, 0) as isize
            } else {
                r = kq_libc::accept4(fd, addr, lenp, kq_socket::SOCK_CLOEXEC) as isize
            }

            eval if !defined!(__linux__) {
                if r == -1 {
                    r = -(cold::libc_code() as isize)
                }
            }

            if r >= 0 {
                take_accepted(o, r as i32)
                return len as isize
            }

            const code = (-r) as i32
            if cold::interrupted(code) {
                continue
            }

            if cold::would_block(code) {
                return WOULD_BLOCK
            }

            return r
        }
    }

    // A connect: 0 once connected, WOULD_BLOCK while under way, or the code
    // negated. The first try starts it; a later one (the handle turned
    // writable) reads SO_ERROR, and asks for the peer to tell a connect
    // that is done from a wake that came early.
    priv fn raw_connect(o: unsafe *Op) unsafe -> isize {
        const fd       = o->src->raw.value as i32
        var   r: isize = 0
        if o->alen == 0 {
            var at: unsafe *const posix_types::SockAddr = &null
            if o->wbuf.size() != 0 {
                at = (unsafe &o->wbuf[0]) as unsafe *const posix_types::SockAddr
            }

            eval if defined!(__linux__) {
                r = linux_sys::connect(fd, at, cold::clamp_u32(o->wbuf.size()))
            } else {
                r = posix_libc::connect(fd, at, cold::clamp_u32(o->wbuf.size())) as isize
                if r == -1 {
                    r = -(cold::libc_code() as isize)
                }
            }

            if r >= 0 {
                return 0
            }

            // an interrupted connect goes on in the kernel, as one that is in progress
            const code = (-r) as i32
            if code == posix_errno::EINPROGRESS || cold::interrupted(code) {
                o->alen = 1
                return WOULD_BLOCK
            }

            return r
        }

        var err:  i32                          = 0
        var elen: u32                          = 4
        var peer: posix_types::SockAddrStorage
        var plen: u32                          = (sizeof posix_types::SockAddrStorage) as u32
        eval if defined!(__linux__) {
            r = linux_sys::getsockopt(
                fd,
                posix_socket::SOL_SOCKET,
                posix_socket::SO_ERROR,
                (unsafe &err) as unsafe *void,
                unsafe &elen,
            )

            if (r as usize) >= cold::ERR_MIN {
                return r
            }
        } else {
            if posix_libc::getsockopt(
                fd,
                posix_socket::SOL_SOCKET,
                posix_socket::SO_ERROR,
                (unsafe &err) as unsafe *void,
                unsafe &elen,
            ) == -1 {
                return -(cold::libc_code() as isize)
            }
        }

        if err != 0 {
            return -(err as isize)
        }

        eval if defined!(__linux__) {
            r = linux_sys::getpeername(
                fd,
                (unsafe &peer) as unsafe *posix_types::SockAddr,
                unsafe &plen,
            )
        } else {
            r = posix_libc::getpeername(
                fd,
                (unsafe &peer) as unsafe *posix_types::SockAddr,
                unsafe &plen,
            ) as isize
            if r == -1 {
                r = -(cold::libc_code() as isize)
            }
        }

        if r >= 0 {
            return 0
        }

        if (-r) as i32 == posix_errno::ENOTCONN {
            return WOULD_BLOCK
        }

        return r
    }

    eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        // 0 when the handle is readable now, else WOULD_BLOCK; a poll that
        // fails says readable, so the caller's own read sees the failure
        priv fn raw_ready(o: unsafe *Op) unsafe -> isize {
            var pfd: posix_types::PollFd
            pfd.fd      = o->src->raw.value as i32
            pfd.events  = posix_misc::POLLIN
            pfd.revents = 0
            loop {
                const r = posix_libc::poll(unsafe &pfd, 1, 0)
                if r == 0 {
                    return WOULD_BLOCK
                }

                if r == -1 && cold::interrupted(cold::libc_code()) {
                    continue
                }

                return 0
            }
        }
    }

    priv fn drop_socket(o: unsafe *Op) unsafe {
        if o->sock != -1 {
            posix_libc::close(o->sock as i32)
            o->sock = -1
        }
    }

    // The bytes done, WOULD_BLOCK, or the failure's code negated. An
    // interrupted call is made again.
    priv fn raw_io(o: unsafe *Op) unsafe -> isize {
        eval if defined!(__wasip2__) {
            if standin_pipe::is_pipe(o->src->raw.value) {
                return pipe_io(o)
            }
        }

        @unlikely
        if o->how == ACCEPT {
            return raw_accept(o)
        }

        @unlikely
        if o->how == CONNECT {
            return raw_connect(o)
        }

        eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
            @unlikely
            if o->how == READY {
                return raw_ready(o)
            }
        }

        const fd               = o->src->raw.value as i32
        var   at: unsafe *void = &null
        var   n:  usize        = 0
        if o->dir == WRITE {
            n = o->wbuf.size()
            if n != 0 {
                at = (unsafe &o->wbuf[0]) as unsafe *const void as unsafe *void
            }
        } else {
            n = o->rbuf.size()
            if n != 0 {
                at = (unsafe &o->rbuf[0]) as unsafe *void
            }
        }

        if n == 0 {
            return 0
        }

        loop {
            var r: isize = 0
            eval if defined!(__linux__) {
                if o->how == SOCK {
                    if o->dir == WRITE {
                        r = linux_sys::sendto(
                            fd,
                            at,
                            n,
                            posix_socket::MSG_NOSIGNAL,
                            &null,
                            0,
                        )
                    } else {
                        r = linux_sys::recvfrom(fd, at, n, 0, &null, &null)
                    }
                } else if o->dir == WRITE {
                    if o->at {
                        r = linux_sys::pwrite64(fd, at, n, o->offset as i64)
                    } else {
                        r = linux_sys::write(fd, at, n)
                    }
                } else if o->at {
                    r = linux_sys::pread64(fd, at, n, o->offset as i64)
                } else {
                    r = linux_sys::read(fd, at, n)
                }
            } else {
                // macOS refuses a length past INT_MAX
                const len = cold::clamp_max(n, 0x7FFFFFFF)
                if o->how == SOCK {
                    if o->dir == WRITE {
                        r = posix_libc::sendto(
                            fd,
                            at,
                            len,
                            SEND_FLAGS,
                            &null,
                            0,
                        )
                    } else {
                        r = posix_libc::recvfrom(
                            fd,
                            at,
                            len,
                            RECV_FLAGS,
                            &null,
                            &null,
                        )
                    }
                } else if o->dir == WRITE {
                    if o->at {
                        r = posix_libc::pwrite(fd, at, len, o->offset as i64)
                    } else {
                        r = posix_io(fd, true, at, len)
                    }
                } else if o->at {
                    r = posix_libc::pread(fd, at, len, o->offset as i64)
                } else {
                    r = posix_io(fd, false, at, len)
                }

                if r == -1 {
                    r = -(cold::libc_code() as isize)
                }
            }

            if r >= 0 {
                return r
            }

            const code = (-r) as i32
            if cold::interrupted(code) {
                continue
            }

            if cold::would_block(code) {
                return WOULD_BLOCK
            }

            return r
        }
    }
}

// --- Linux: io_uring, else epoll -------------------------------------------

eval if defined!(__linux__) {
    // One mapped io_uring. `tail` and `sent` count sqes since the ring was
    // made: `tail` those written, `sent` those the kernel has taken.
    prot struct Ring {
        pub var sq_tail:  unsafe *u32                     = &null
        pub var cq_head:  unsafe *u32                     = &null
        pub var cq_tail:  unsafe *u32                     = &null
        pub var sqes:     unsafe *linux_types::IoUringSqe = &null
        pub var cqes:     unsafe *linux_types::IoUringCqe = &null
        pub var map:      unsafe *void                    = &null
        pub var map_len:  usize                           = 0
        pub var sqes_len: usize                           = 0
        pub var tail:     u64                             = 0
        pub var sent:     u64                             = 0
        pub var entries:  u32                             = 0
        pub var sq_mask:  u32                             = 0
        pub var cq_mask:  u32                             = 0
        pub var on:       bool                            = false // this poller runs on the ring, not on epoll
        pub var armed:    bool                            = false // the wake eventfd's poll request is in the ring
    }

    // whether the kernel gives this process io_uring; asked once
    priv eval   URING_UNKNOWN: u8 = 0
    priv eval   URING_PRESENT: u8 = 1
    priv eval   URING_ABSENT:  u8 = 2
    priv static uring_state:   u8 = 0

    priv eval RING_ENTRIES: u32 = 256

    // what the ring code relies on: one mapping for both rings (5.4), no
    // completion dropped (5.5), offset -1 for "where the file stands" (5.6),
    // reads that wait without a worker thread (5.7), a timeout in enter (5.11)
    priv eval RING_NEEDS: u32 = linux_shim::IORING_FEAT_SINGLE_MMAP | linux_shim::IORING_FEAT_NODROP | linux_shim::IORING_FEAT_RW_CUR_POS | linux_shim::IORING_FEAT_FAST_POLL | linux_shim::IORING_FEAT_EXT_ARG

    // user_data: an Op's address; a watched Source's address with bit 0 set;
    // WAKE_TAG for the eventfd; 0 for a request whose completion nobody reads
    priv eval WAKE_TAG: u64 = 2

    priv inline fn failed(r: isize) -> bool {
        return (r as usize) >= cold::ERR_MIN
    }

    priv inline fn neg(code: i32) -> isize {
        return -(code as isize)
    }

    // POLLIN as a poll request's mask: the two halves swap on a big-endian kernel
    priv inline fn poll_in() -> u32 {
        const mask = posix_misc::POLLIN as u32
        eval if defined!(__BIG_ENDIAN__) {
            return (mask << 16) | (mask >> 16)
        } else {
            return mask
        }
    }

    // Makes a ring and maps it. Returns its fd, or what the kernel said.
    priv fn ring_open(@inout ring: Ring) unsafe -> isize {
        var params: linux_types::IoUringParams
        const fd = linux_sys::io_uring_setup(RING_ENTRIES, unsafe &params)
        if failed(fd) {
            return fd
        }

        if (params.features & RING_NEEDS) != RING_NEEDS {
            linux_sys::close(fd as i32)
            return neg(posix_errno::ENOSYS)
        }

        const sq_len = (params.sq_off.array as usize) + (params.sq_entries as usize) * 4
        const cq_len = (params.cq_off.cqes as usize) + (params.cq_entries as usize) * sizeof linux_types::IoUringCqe
        var len = sq_len
        if cq_len > len {
            len = cq_len
        }

        const access = posix_misc::PROT_READ | posix_misc::PROT_WRITE
        const how    = posix_misc::MAP_SHARED | linux_mman::MAP_POPULATE
        const m = linux_sys::mmap(
            &null,
            len,
            access,
            how,
            fd as i32,
            linux_shim::IORING_OFF_SQ_RING,
        )

        if failed(m) {
            linux_sys::close(fd as i32)
            return m
        }

        const sqes_len = (params.sq_entries as usize) * sizeof linux_types::IoUringSqe
        const s = linux_sys::mmap(
            &null,
            sqes_len,
            access,
            how,
            fd as i32,
            linux_shim::IORING_OFF_SQES,
        )

        if failed(s) {
            linux_sys::munmap((m as usize) as unsafe *void, len)
            linux_sys::close(fd as i32)
            return s
        }

        const unsafe *base = (m as usize) as unsafe *u8
        ring.sq_tail  = (base + (params.sq_off.tail as usize)) as unsafe *u32
        ring.cq_head  = (base + (params.cq_off.head as usize)) as unsafe *u32
        ring.cq_tail  = (base + (params.cq_off.tail as usize)) as unsafe *u32
        ring.cqes     = (base + (params.cq_off.cqes as usize)) as unsafe *linux_types::IoUringCqe
        ring.sqes     = (s as usize) as unsafe *linux_types::IoUringSqe
        ring.sq_mask  = *((base + (params.sq_off.ring_mask as usize)) as unsafe *u32)
        ring.cq_mask  = *((base + (params.cq_off.ring_mask as usize)) as unsafe *u32)
        ring.entries  = params.sq_entries
        ring.map      = (m as usize) as unsafe *void
        ring.map_len  = len
        ring.sqes_len = sqes_len
        ring.tail     = 0
        ring.sent     = 0
        ring.armed    = false
        ring.on       = true

        // slot i of the submission ring is sqe i, for good
        const unsafe *array = (base + (params.sq_off.array as usize)) as unsafe *u32
        for var i: u32 = 0; i < params.sq_entries; ++i {
            *(array + (i as usize)) = i
        }

        return fd
    }

    // Tells the kernel of the sqes written since the last call and, with
    // `min` above 0, sleeps until that many completions are there or
    // `timeout_ns` passes. A wait that a signal or its time ends answers 0.
    priv inline fn ring_enter(@inout c: Core, min: u32, timeout_ns: u64?) unsafe -> isize {
        __builtin_atomic_store(
            c.ring.sq_tail as *u32,
            (c.ring.tail & 0xFFFFFFFF) as u32,
            MemoryOrder::Release,
        )

        var ts:    linux_types::KernelTimespec
        var arg:   linux_types::IoUringGeteventsArg
        var flags: u32                              = 0
        var argp:  unsafe *const void               = &null
        var argsz: usize                            = 0
        if min != 0 {
            flags = linux_shim::IORING_ENTER_GETEVENTS
            if timeout_ns != null {
                flags      = flags | linux_shim::IORING_ENTER_EXT_ARG
                ts.tv_sec  = (timeout_ns / 1000000000) as i64
                ts.tv_nsec = (timeout_ns % 1000000000) as i64
                arg.ts     = (((unsafe &ts) as unsafe *void) as usize) as u64
                argp       = (unsafe &arg) as unsafe *const void
                argsz      = sizeof linux_types::IoUringGeteventsArg
            }
        }

        loop {
            const n = (c.ring.tail - c.ring.sent) as u32
            const r = linux_sys::io_uring_enter(
                c.raw as i32,
                n,
                min,
                flags,
                argp,
                argsz,
            )

            if !failed(r) {
                c.ring.sent = c.ring.sent + (r as u64)
                return r
            }

            if r == neg(posix_errno::ETIME) {
                return 0
            }

            if r == neg(posix_errno::EINTR) {
                if min != 0 {
                    return 0
                }

                continue
            }

            return r
        }
    }

    // A free sqe, zeroed. Null only when the kernel refuses the sqes
    // queued even with every completion taken off the ring.
    priv inline fn ring_sqe(@inout c: Core) unsafe -> unsafe *linux_types::IoUringSqe {
        @unlikely
        if c.ring.tail - c.ring.sent >= (c.ring.entries as u64) {
            ring_full(&c)
            if c.ring.tail - c.ring.sent >= (c.ring.entries as u64) {
                return &null
            }
        }

        const unsafe *s = c.ring.sqes + ((c.ring.tail as u32 & c.ring.sq_mask) as usize)
        c.ring.tail     = c.ring.tail + 1
        s->opcode       = 0
        s->flags        = 0
        s->ioprio       = 0
        s->fd           = 0
        s->off          = 0
        s->addr         = 0
        s->len          = 0
        s->op_flags     = 0
        s->user_data    = 0
        s->buf_index    = 0
        s->personality  = 0
        s->splice_fd_in = 0
        s->addr3        = 0
        s->pad2         = 0
        return s
    }

    // Writes `o` into the ring. False: the ring is full.
    priv inline fn ring_queue(@inout c: Core, o: unsafe *Op) unsafe -> bool {
        const unsafe *s = ring_sqe(&c)
        @unlikely
        if s == &null {
            return false
        }

        s->fd        = o->src->raw.value as i32
        s->user_data = (o as usize) as u64
        o->state     = FLIGHT
        @unlikely
        if o->how != PLAIN {
            ring_sock(s, o)
            return true
        }

        var n: usize = 0
        if o->dir == WRITE {
            s->opcode = linux_shim::IORING_OP_WRITE
            n         = o->wbuf.size()
            if n != 0 {
                s->addr = (((unsafe &o->wbuf[0]) as unsafe *const void) as usize) as u64
            }
        } else {
            s->opcode = linux_shim::IORING_OP_READ
            n         = o->rbuf.size()
            if n != 0 {
                s->addr = (((unsafe &o->rbuf[0]) as unsafe *void) as usize) as u64
            }
        }

        s->len = cold::clamp_i32(n) as u32
        // -1: where the file stands
        s->off = 0xFFFFFFFFFFFFFFFF
        if o->at {
            s->off = o->offset
        }

        return true
    }

    // The sqe of a socket's accept, connect, send or receive.
    @no_inline
    priv fn ring_sock(s: unsafe *linux_types::IoUringSqe, o: unsafe *Op) unsafe {
        if o->how == ACCEPT {
            // the kernel writes the peer's length into the Op as it finishes
            s->opcode   = linux_shim::IORING_OP_ACCEPT
            s->op_flags = linux_misc::SOCK_CLOEXEC as u32
            o->alen     = cold::clamp_u32(o->rbuf.size())
            if o->rbuf.size() != 0 {
                s->addr = (((unsafe &o->rbuf[0]) as unsafe *void) as usize) as u64
                s->off  = (((unsafe &o->alen) as unsafe *void) as usize) as u64
            }

            return
        }

        if o->how == CONNECT {
            s->opcode = linux_shim::IORING_OP_CONNECT
            s->off    = o->wbuf.size() as u64
            if o->wbuf.size() != 0 {
                s->addr = (((unsafe &o->wbuf[0]) as unsafe *const void) as usize) as u64
            }

            return
        }

        var n: usize = 0
        if o->dir == WRITE {
            s->opcode   = linux_shim::IORING_OP_SEND
            s->op_flags = posix_socket::MSG_NOSIGNAL as u32
            n           = o->wbuf.size()
            if n != 0 {
                s->addr = (((unsafe &o->wbuf[0]) as unsafe *const void) as usize) as u64
            }
        } else {
            s->opcode = linux_shim::IORING_OP_RECV
            n         = o->rbuf.size()
            if n != 0 {
                s->addr = (((unsafe &o->rbuf[0]) as unsafe *void) as usize) as u64
            }
        }

        s->len = cold::clamp_i32(n) as u32
    }

    // Keeps one poll request on the wake eventfd in the ring.
    priv inline fn ring_arm(@inout c: Core) unsafe {
        @likely
        if c.ring.armed {
            return
        }

        const unsafe *s = ring_sqe(&c)
        if s == &null {
            return
        }

        s->opcode    = linux_shim::IORING_OP_POLL_ADD
        s->fd        = c.wake as i32
        s->op_flags  = poll_in()
        s->user_data = WAKE_TAG
        c.ring.armed = true
    }

    priv fn wake_drain(fd: isize) unsafe {
        var count: u64 = 0
        linux_sys::read(fd as i32, (unsafe &count) as unsafe *void, 8)
    }

    // The sqes have no room: send them. A kernel that holds completions
    // back (the completion ring full) takes none until the ring is read,
    // so every completion goes to the side lists first.
    @cold_path @no_inline
    priv fn ring_full(@inout c: Core) unsafe {
        var none: [Completion] = []
        ring_reap(&c, &none, 0)
        ring_enter(&c, 0, null)
    }

    // `ring_reap` for a wait: a read, write, send or receive that finished,
    // as most are, is reported here; at the first completion of any other
    // kind (a wake, an exit, an accept or connect, a failure, a signal) or
    // with `out` full, ring_reap takes that one and the rest.
    priv inline fn ring_reap_fast(@inout c: Core, @inout out: [Completion]) unsafe {
        var head = *c.ring.cq_head
        const tail = __builtin_atomic_load(
            c.ring.cq_tail as *const u32,
            MemoryOrder::Acquire,
        )

        while head != tail {
            const unsafe *e   = c.ring.cqes + ((head & c.ring.cq_mask) as usize)
            const        data = e->user_data
            const        res  = e->res
            // an Op's address has its two low bits clear; WAKE_TAG and an
            // exit's tag do not, and 0 is a cancel's
            @unlikely
            if data == 0
                || (data & 3) != 0
                || res < 0
                || out.size() >= out.capacity()
                || ((data as usize) as unsafe *Op)->how > SOCK {
                __builtin_atomic_store(
                    c.ring.cq_head as *u32,
                    head,
                    MemoryOrder::Release,
                )

                ring_reap(&c, &out, 0)
                return
            }

            head = (((head as u64) + 1) & 0xFFFFFFFF) as u32
            const unsafe *o = (data as usize) as unsafe *Op
            o->state        = IDLE
            o->src->pending = o->src->pending - 1
            out.push(
                Completion::Finished { key: o->key, token: o as usize, bytes: res as usize },
            )
        }

        __builtin_atomic_store(
            c.ring.cq_head as *u32,
            head,
            MemoryOrder::Release,
        )
    }

    // Takes every completion off the ring: into `out` while it has room,
    // else onto the side lists the next `wait` reports from, so a ring left
    // full never holds one back. The completion of the request tagged `drop`
    // is thrown away; true when it was there.
    priv fn ring_reap(@inout c: Core, @inout out: [Completion], drop: u64) unsafe -> bool {
        var found = false
        loop {
            // read again each time: a request asked again below may take
            // completions itself when the sqes are full
            const head = *c.ring.cq_head
            if head == __builtin_atomic_load(
                c.ring.cq_tail as *const u32,
                MemoryOrder::Acquire,
            ) {
                return found
            }

            const unsafe *e   = c.ring.cqes + ((head & c.ring.cq_mask) as usize)
            const        data = e->user_data
            const        res  = e->res
            __builtin_atomic_store(
                c.ring.cq_head as *u32,
                (((head as u64) + 1) & 0xFFFFFFFF) as u32,
                MemoryOrder::Release,
            )

            if data == 0 {
                continue
            }

            if data == drop {
                found = true
                continue
            }

            if data == WAKE_TAG {
                c.ring.armed = false
                wake_drain(c.wake)
                continue
            }

            if (data & 1) != 0 {
                const unsafe *src = ((data - 1) as usize) as unsafe *Source
                src->armed = false
                if res >= 0 {
                    exit_ready(&c, src, &out)
                }

                continue
            }

            const unsafe *o = (data as usize) as unsafe *Op
            // cut short inside the kernel by a signal: asked again; a
            // connect goes on by itself and is not
            if res == -posix_errno::EINTR && o->how != CONNECT && ring_queue(&c, o) {
                continue
            }

            if res >= 0 && o->how == ACCEPT {
                take_accepted(o, res)
                o->bytes = o->alen as usize
            } else if res >= 0 && o->how == CONNECT {
                o->bytes = 0
            } else if res >= 0 {
                o->bytes = res as usize
            } else if res == -posix_errno::ECANCELED {
                o->cancelled = true
            } else {
                const code = cold::search_code(-res, o->src->raw.value as i32)
                cold::trap_misuse(code)
                o->code = code
            }

            if out.size() < out.capacity() {
                report(o, &out)
            } else {
                finish(&c, o)
            }
        }
    }

    // whether the kernel has epoll_pwait2 (5.11); asked once
    priv eval   PROBE_UNKNOWN: u8 = 0
    priv eval   PROBE_PRESENT: u8 = 1
    priv eval   PROBE_ABSENT:  u8 = 2
    priv static pwait2_state:  u8 = 0

    // the epoll data of the timer; Sources are aligned and the wake is 0
    priv eval TIMER_TAG: u64 = 1

    // Waits in the epoll set for at most `limit` (null: no limit), to the
    // nanosecond: epoll_pwait's milliseconds where they say it exactly.
    priv inline fn epoll_sleep(@inout c: Core,
                               ev:       unsafe *linux_types::EpollEvent,
                               max:      i32,
                               limit:    u64?) unsafe -> isize {
        if limit == null {
            return linux_sys::epoll_pwait(c.raw as i32, ev, max, -1, &null)
        }

        if limit == 0 {
            return linux_sys::epoll_pwait(c.raw as i32, ev, max, 0, &null)
        }

        if limit % 1000000 == 0 && limit / 1000000 <= 0x7FFFFFFF {
            return linux_sys::epoll_pwait(
                c.raw as i32,
                ev,
                max,
                (limit / 1000000) as i32,
                &null,
            )
        }

        return epoll_sleep_ns(&c, ev, max, limit)
    }

    // A wait whose limit is no whole number of milliseconds: epoll_pwait2
    // takes it; before 5.11 a timerfd in the set ends the wait.
    @no_inline
    priv fn epoll_sleep_ns(@inout c: Core,
                           ev:       unsafe *linux_types::EpollEvent,
                           max:      i32,
                           limit:    u64) unsafe -> isize {
        var it: linux_types::KernelItimerspec
        it.it_value.tv_sec  = (limit / 1000000000) as i64
        it.it_value.tv_nsec = (limit % 1000000000) as i64
        if __builtin_atomic_load(const &pwait2_state, MemoryOrder::Relaxed) != PROBE_ABSENT {
            const r = linux_sys::epoll_pwait2(
                c.raw as i32,
                ev,
                max,
                unsafe &it.it_value,
                &null,
            )

            // EPERM: a seccomp profile older than the call
            if !cold::probe_enosys(r) && !cold::probe_eperm(r) {
                __builtin_atomic_store(
                    &pwait2_state,
                    PROBE_PRESENT,
                    MemoryOrder::Relaxed,
                )

                return r
            }

            __builtin_atomic_store(
                &pwait2_state,
                PROBE_ABSENT,
                MemoryOrder::Relaxed,
            )
        }

        if c.timer == -1 {
            const t = linux_sys::timerfd_create(
                posix_misc::CLOCK_MONOTONIC,
                linux_misc::TFD_CLOEXEC | linux_misc::TFD_NONBLOCK,
            )

            if failed(t) {
                return t
            }

            const r = epoll_add(&c, t as i32, linux_misc::EPOLLIN, TIMER_TAG)
            if failed(r) {
                linux_sys::close(t as i32)
                return r
            }

            c.timer = t
        }

        const set = linux_sys::timerfd_settime(
            c.timer as i32,
            0,
            unsafe &it,
            &null,
        )

        if failed(set) {
            return set
        }

        const n = linux_sys::epoll_pwait(c.raw as i32, ev, max, -1, &null)
        // Disarmed whether it fired or not: one left running would end a
        // later wait early. Disarming also drops a tick not read, so its
        // event, if `n` holds it, is only skipped.
        it.it_value.tv_sec  = 0
        it.it_value.tv_nsec = 0
        linux_sys::timerfd_settime(c.timer as i32, 0, unsafe &it, &null)
        return n
    }

    // Reports each child on the SIGCHLD list that has ended (not reaped:
    // WNOWAIT), and takes it off the list, while `out` has room.
    priv fn reap_exits(@inout c: Core, @inout out: [Completion]) unsafe {
        var unsafe *at = c.sources
        while at != &null && out.size() < out.capacity() {
            const unsafe *src = at
            at = src->next
            var info: linux_types::SigInfo
            const r = linux_sys::waitid(
                linux_shim::P_PID,
                src->raw.value as i32,
                unsafe &info,
                posix_misc::WEXITED | posix_misc::WNOHANG | posix_misc::WNOWAIT,
                &null,
            )

            // ECHILD: reaped already, so it has ended
            if (failed(r) && r == neg(posix_errno::ECHILD))
                || (!failed(r) && linux_types::siginfo_pid(unsafe &info) != 0) {
                unlink_exit(&c, src)
                out.push(Completion::ChildExited { key: src->key })
            }
        }
    }

    priv fn unlink_exit(@inout c: Core, src: unsafe *Source) unsafe {
        if c.sources == src {
            c.sources = src->next
        } else {
            var unsafe *at = c.sources
            while at != &null && at->next != src {
                at = at->next
            }

            if at != &null {
                at->next = src->next
            }
        }

        src->next  = &null
        src->armed = false
    }

    priv fn epoll_add(@inout c: Core, fd: i32, events: u32, data: u64) unsafe -> isize {
        var e: linux_types::EpollEvent
        e.events = events
        linux_types::epoll_set_data_u64(unsafe &e, data)
        return linux_sys::epoll_ctl(
            c.raw as i32,
            linux_misc::EPOLL_CTL_ADD,
            fd,
            unsafe &e,
        )
    }

    priv fn os_create(@inout c: Core) unsafe panic(SpawnError!) {
        const ev = linux_sys::eventfd2(
            0,
            linux_misc::EFD_CLOEXEC | linux_misc::EFD_NONBLOCK,
        )

        if failed(ev) {
            cold::spawn_neg(ev)
        }

        c.wake = ev
        // the ring needs 5.11; without a pollable pidfd (5.3) the kernel is
        // older, or a test forces the SIGCHLD path, which is epoll's
        if uring_state != URING_ABSENT && signal::pidfd_pollable() {
            const fd = ring_open(&c.ring)
            if !failed(fd) {
                uring_state = URING_PRESENT
                c.raw       = fd
                return
            }

            // the first answer is kept: a kernel without io_uring, or a
            // sandbox that blocks it, does not change while the program runs
            if uring_state == URING_UNKNOWN {
                uring_state = URING_ABSENT
            }
        }

        const ep = linux_sys::epoll_create1(linux_misc::EPOLL_CLOEXEC)
        if failed(ep) {
            os_close(&c)
            cold::spawn_neg(ep)
        }

        c.raw = ep
        const r = epoll_add(&c, ev as i32, linux_misc::EPOLLIN, 0)
        if failed(r) {
            os_close(&c)
            cold::spawn_neg(r)
        }
    }

    priv fn os_close(@inout c: Core) unsafe {
        if c.chld {
            // before the close: no handler may write to a reused fd
            signal::child_wake_remove(c.wake as i32)
            c.chld = false
        }

        if c.ring.on {
            linux_sys::munmap(c.ring.sqes as unsafe *void, c.ring.sqes_len)
            linux_sys::munmap(c.ring.map, c.ring.map_len)
            c.ring.on = false
        }

        if c.raw != -1 {
            linux_sys::close(c.raw as i32)
            c.raw = -1
        }

        if c.wake != -1 {
            linux_sys::close(c.wake as i32)
            c.wake = -1
        }

        if c.timer != -1 {
            linux_sys::close(c.timer as i32)
            c.timer = -1
        }
    }

    priv fn os_attach(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        if c.ring.on {
            return
        }

        const fd = src->raw.value as i32
        const events = linux_misc::EPOLLIN | linux_misc::EPOLLOUT | linux_misc::EPOLLRDHUP | linux_misc::EPOLLET
        const r = epoll_add(&c, fd, events, (src as usize) as u64)
        if failed(r) {
            // epoll takes no regular file. One never makes a read or write
            // wait, so its Ops are made at submit and it needs no event.
            if r == neg(posix_errno::EPERM) {
                return
            }

            cold::deny_search_if((-r) as i32, fd)
            cold::spawn_neg_trap(r)
        }

        const flags = linux_sys::fcntl(fd, posix_fcntl::F_GETFL, 0)
        if failed(flags) {
            cold::spawn_neg_trap(flags)
        }

        if ((flags as i32) & posix_fcntl::O_NONBLOCK) == 0 {
            const set = linux_sys::fcntl(
                fd,
                posix_fcntl::F_SETFL,
                ((flags as i32) | posix_fcntl::O_NONBLOCK) as usize,
            )

            if failed(set) {
                cold::spawn_neg_trap(set)
            }
        }
    }

    priv fn os_watch_exit(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        const fd = src->raw.value as i32
        if !signal::pidfd_pollable() {
            // `raw` is the pid. Every SIGCHLD adds to this poller's wake
            // eventfd, and each wait looks at every child on the list: at
            // its start (one that ended before the watch) and on each wake.
            if !c.chld {
                signal::child_wake_add(c.wake as i32)
                c.chld = true
            }

            src->next  = c.sources
            c.sources  = src
            src->armed = true
            return
        }

        if c.ring.on {
            const unsafe *s = ring_sqe(&c)
            if s == &null {
                cold::fail_spawn(posix_errno::EBUSY)
            }

            s->opcode    = linux_shim::IORING_OP_POLL_ADD
            s->fd        = fd
            s->op_flags  = poll_in()
            s->user_data = ((src as usize) as u64) | 1
        } else {
            const r = epoll_add(
                &c,
                fd,
                linux_misc::EPOLLIN | linux_misc::EPOLLONESHOT,
                (src as usize) as u64,
            )

            if failed(r) {
                cold::deny_search_if((-r) as i32, fd)
                cold::spawn_neg_trap(r)
            }
        }

        src->armed = true
    }

    priv fn os_detach(@inout c: Core, src: unsafe *Source) unsafe panic(NetError!) {
        if src->kind == EXIT && !signal::pidfd_pollable() {
            unlink_exit(&c, src)
            return
        }

        if !c.ring.on {
            var e: linux_types::EpollEvent
            // ENOENT, EPERM: a regular file was never in the set
            linux_sys::epoll_ctl(
                c.raw as i32,
                linux_misc::EPOLL_CTL_DEL,
                src->raw.value as i32,
                unsafe &e,
            )

            return
        }

        if src->kind != EXIT || !src->armed {
            return
        }

        // Take the poll request back, and its completion out of the ring:
        // that completion carries the Source's address, and the Source may
        // be gone when the next `wait` reads the ring.
        const        tag = ((src as usize) as u64) | 1
        const unsafe *s  = ring_sqe(&c)
        if s == &null {
            cold::fail_net(posix_errno::EBUSY)
        }

        s->opcode = linux_shim::IORING_OP_ASYNC_CANCEL
        s->addr   = tag
        // The request is cancelled or was finished already: either way its
        // completion comes. Every other completion goes to the side lists,
        // so the ring is empty before each sleep and has room for it.
        var none: [Completion] = []
        while !ring_reap(&c, &none, tag) {
            const r = ring_enter(&c, 1, null)
            if failed(r) && r != neg(posix_errno::EBUSY) {
                cold::fail_net((-r) as i32)
            }
        }
    }

    priv inline fn os_submit(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        if !c.ring.on {
            submit_ready(&c, o)
            return
        }

        @unlikely
        if !ring_queue(&c, o) {
            o->src->pending = o->src->pending - 1
            cold::fail_net(posix_errno::EBUSY)
        }

        @unlikely
        if o->how == CONNECT {
            ring_send_connect(&c, o)
        }
    }

    // Sends the connect just written, and the sqes before it, now: its
    // address is the caller's only until the submit returns, and the kernel
    // has copied what it needs once it takes the sqe
    // (IORING_FEAT_SUBMIT_STABLE).
    @no_inline
    priv fn ring_send_connect(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        const at = c.ring.tail - 1
        ring_enter(&c, 0, null)
        @unlikely
        if c.ring.sent <= at {
            ring_full(&c)
        }

        @unlikely
        if c.ring.sent <= at {
            // refused: made a no-op, so the address is not read later
            const unsafe *s = c.ring.sqes + ((at as u32 & c.ring.sq_mask) as usize)
            s->opcode       = 0
            s->addr         = 0
            s->off          = 0
            s->user_data    = 0
            o->state        = IDLE
            o->src->pending = o->src->pending - 1
            cold::fail_net(posix_errno::EBUSY)
        }
    }

    priv fn os_cancel(@inout c: Core, src: unsafe *Source, o: unsafe *Op) unsafe {
        if !c.ring.on {
            cancel_queued(&c, src, o)
            return
        }

        if o->state != FLIGHT {
            return
        }

        // a full ring takes no cancel: the Op then finishes by itself
        const unsafe *s = ring_sqe(&c)
        if s != &null {
            s->opcode = linux_shim::IORING_OP_ASYNC_CANCEL
            s->addr   = (o as usize) as u64
        }
    }

    priv fn os_wake(raw: isize, wake: isize) {
        // EAGAIN: the counter is full, so a wake is pending already
        var one: u64 = 1
        unsafe linux_sys::write(
            wake as i32,
            (unsafe &one) as unsafe *const void,
            8,
        )
    }

    priv inline fn os_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        @likely
        if c.ring.on {
            ring_arm(&c)
            // what is there already needs no sleep, only the queued sqes sent
            const ready = out.size() > 0
                || *c.ring.cq_head != __builtin_atomic_load(
                    c.ring.cq_tail as *const u32,
                    MemoryOrder::Acquire,
                )

            var r: isize = 0
            if !ready {
                r = ring_enter(&c, 1, timeout_ns)
            } else if c.ring.tail != c.ring.sent {
                r = ring_enter(&c, 0, null)
            }

            // EBUSY, EAGAIN: the kernel wants completions reaped first, which is next
            @unlikely
            if failed(r) && r != neg(posix_errno::EBUSY) && r != neg(posix_errno::EAGAIN) {
                cold::trap_misuse((-r) as i32)
                cold::fail_net((-r) as i32)
            }

            ring_reap_fast(&c, &out)
            return
        }

        epoll_wait(&c, &out, timeout_ns)
    }

    // A wait on epoll.
    @no_inline
    priv fn epoll_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        const max = room(out, 64)
        if max == 0 {
            return
        }

        var limit? = timeout_ns
        if c.sources != &null {
            reap_exits(&c, &out)
        }

        if out.size() > 0 {
            limit = 0
        }

        const n = epoll_sleep(&c, unsafe &c.table.events[0], max as i32, limit)
        if failed(n) {
            if cold::interrupted_neg(n) {
                return
            }

            cold::trap_misuse((-n) as i32)
            cold::fail_net((-n) as i32)
        }

        for var i: usize = 0; i < (n as usize); ++i {
            const unsafe *e   = unsafe &c.table.events[i]
            const        data = linux_types::epoll_data_u64(e)
            if data == TIMER_TAG {
                continue
            }

            if data == 0 {
                wake_drain(c.wake)
                // a SIGCHLD, or a `wake` call: either way look again
                if c.sources != &null {
                    reap_exits(&c, &out)
                }

                continue
            }

            const unsafe *src = (data as usize) as unsafe *Source
            if src->kind == EXIT {
                src->armed = false
                exit_ready(&c, src, &out)
                continue
            }

            const what = e->events
            if (what & (linux_misc::EPOLLIN | linux_misc::EPOLLRDHUP | linux_misc::EPOLLHUP | linux_misc::EPOLLERR)) != 0 {
                pump(&c, src, READ, false, &out)
            }

            if (what & (linux_misc::EPOLLOUT | linux_misc::EPOLLHUP | linux_misc::EPOLLERR)) != 0 {
                pump(&c, src, WRITE, false, &out)
            }
        }

        drain(&c, &out)
    }
} else {
    prot struct Ring {
        priv var _unused: u8 = 0
    }
}

// --- macOS, FreeBSD, NetBSD: kqueue -----------------------------------------

eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // the types of a kevent record's filter and flags: NetBSD's are wider.
    // prot, with kev, kq_call and kq_change: sys::watch drives a kqueue too
    eval if defined!(__NetBSD__) {
        prot type KqFilter = u32
        prot type KqFlags  = u32
    } else {
        prot type KqFilter = i16
        prot type KqFlags  = u16
    }

    prot fn kev(ident:  usize,
                filter: KqFilter,
                flags:  KqFlags,
                fflags: u32,
                udata:  usize) unsafe -> kq_libc::Kevent {
        var k: kq_libc::Kevent
        k.filter = filter
        k.flags  = flags
        k.fflags = fflags
        k.udata  = udata as unsafe *void
        eval if defined!(__FreeBSD__) {
            k.ident = ident as u64
        } else {
            k.ident = ident
        }

        return k
    }

    prot fn kq_call(kq:       i32,
                    changes:  unsafe *const kq_libc::Kevent,
                    nchanges: usize,
                    events:   unsafe *kq_libc::Kevent,
                    nevents:  usize,
                    timeout:  unsafe *const posix_types::Timespec) unsafe -> i32 {
        eval if defined!(__NetBSD__) {
            return kq_libc::kevent(
                kq,
                changes,
                nchanges,
                events,
                nevents,
                timeout,
            )
        } else {
            return kq_libc::kevent(
                kq,
                changes,
                nchanges as i32,
                events,
                nevents as i32,
                timeout,
            )
        }
    }

    // Makes one change. Returns 0, or the errno. An interrupted call has
    // made its change already.
    prot fn kq_change(kq:     isize,
                      ident:  usize,
                      filter: KqFilter,
                      flags:  KqFlags,
                      fflags: u32,
                      udata:  usize) unsafe -> i32 {
        const k = kev(ident, filter, flags, fflags, udata)
        if kq_call(kq as i32, unsafe &k, 1, &null, 0, &null) == 0 {
            return 0
        }

        const code = cold::libc_code()
        if cold::interrupted(code) {
            return 0
        }

        return code
    }

    priv eval KQ_EDGE: KqFlags = kq_event::EV_ADD | kq_event::EV_CLEAR
    priv eval KQ_ONCE: KqFlags = kq_event::EV_ADD | kq_event::EV_ONESHOT

    priv fn os_create(@inout c: Core) unsafe panic(SpawnError!) {
        const kq = kq_libc::kqueue()
        if kq == -1 {
            cold::spawn_errno()
        }

        c.raw = kq as isize
        posix_libc::fcntl(kq, posix_fcntl::F_SETFD, posix_fcntl::FD_CLOEXEC)
        // ident 0 of the user filter is `wake`
        const code = kq_change(c.raw, 0, kq_event::EVFILT_USER, KQ_EDGE, 0, 0)
        if code != 0 {
            os_close(&c)
            cold::fail_spawn(code)
        }
    }

    priv fn os_close(@inout c: Core) unsafe {
        if c.raw != -1 {
            posix_libc::close(c.raw as i32)
            c.raw = -1
        }
    }

    priv fn os_attach(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        const fd    = src->raw.value as i32
        const ident = src->raw.value as usize
        const flags = posix_libc::fcntl(fd, posix_fcntl::F_GETFL, 0)
        if flags == -1 {
            cold::spawn_errno_trap()
        }

        if (flags & posix_fcntl::O_NONBLOCK) == 0
            && posix_libc::fcntl(
                fd,
                posix_fcntl::F_SETFL,
                flags | posix_fcntl::O_NONBLOCK,
            ) == -1 {
            // A watcher's kqueue has no such mode (ENOTTY), and no read or
            // write to block. A device without it would block the poller
            const code                   = cold::libc_code()
            var   st:  posix_types::Stat
            if code != posix_errno::ENOTTY
                || posix_libc::fstat(fd, unsafe &st) != 0
                || (st.st_mode & posix_misc::S_IFMT) == posix_misc::S_IFCHR
                || (st.st_mode & posix_misc::S_IFMT) == posix_misc::S_IFBLK {
                cold::trap_misuse(code)
                cold::fail_spawn(code)
            }
        }

        // A handle kqueue has no filter for (some files and devices) never
        // makes a read or write wait: its Ops are made at submit.
        var code = kq_change(
            c.raw,
            ident,
            kq_event::EVFILT_READ,
            KQ_EDGE,
            0,
            src as usize,
        )

        if code == 0 {
            code = kq_change(
                c.raw,
                ident,
                kq_event::EVFILT_WRITE,
                KQ_EDGE,
                0,
                src as usize,
            )
        }

        if code != 0
            && code != posix_errno::EINVAL
            && code != posix_errno::ENODEV
            && code != posix_errno::EPERM
            && code != posix_errno::ENOTSUP {
            kq_change(
                c.raw,
                ident,
                kq_event::EVFILT_READ,
                kq_event::EV_DELETE,
                0,
                0,
            )

            cold::trap_misuse(code)
            cold::fail_spawn(code)
        }
    }

    priv fn os_watch_exit(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        var code = kq_change(
            c.raw,
            src->raw.value as usize,
            kq_event::EVFILT_PROC,
            KQ_ONCE,
            kq_event::NOTE_EXIT,
            src as usize,
        )

        // The child ended already and is not reaped: a user event, fired
        // as it is added and named by the Source's address, reports it.
        if code == posix_errno::ESRCH {
            code = kq_change(
                c.raw,
                src as usize,
                kq_event::EVFILT_USER,
                KQ_ONCE,
                kq_event::NOTE_TRIGGER,
                src as usize,
            )
        }

        if code != 0 {
            cold::fail_spawn(code)
        }

        src->armed = true
    }

    // An event is read and handled inside one `wait`, so none outlives the
    // delete. ENOENT: the filter was never added, or was one-shot and fired.
    priv fn os_detach(@inout c: Core, src: unsafe *Source) unsafe panic(NetError!) {
        const ident = src->raw.value as usize
        if src->kind == EXIT {
            kq_change(
                c.raw,
                ident,
                kq_event::EVFILT_PROC,
                kq_event::EV_DELETE,
                0,
                0,
            )

            kq_change(
                c.raw,
                src as usize,
                kq_event::EVFILT_USER,
                kq_event::EV_DELETE,
                0,
                0,
            )

            return
        }

        kq_change(
            c.raw,
            ident,
            kq_event::EVFILT_READ,
            kq_event::EV_DELETE,
            0,
            0,
        )

        kq_change(
            c.raw,
            ident,
            kq_event::EVFILT_WRITE,
            kq_event::EV_DELETE,
            0,
            0,
        )
    }

    priv fn os_submit(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        submit_ready(&c, o)
    }

    priv fn os_cancel(@inout c: Core, src: unsafe *Source, o: unsafe *Op) unsafe {
        cancel_queued(&c, src, o)
    }

    priv fn os_wake(raw: isize, wake: isize) {
        unsafe kq_change(
            raw,
            0,
            kq_event::EVFILT_USER,
            0,
            kq_event::NOTE_TRIGGER,
            0,
        )
    }

    priv fn os_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        const max = room(out, 64)
        if max == 0 {
            return
        }

        var ts:    posix_types::Timespec
        var limit: unsafe *const posix_types::Timespec = &null
        if out.size() > 0 {
            limit = unsafe &ts
        } else if timeout_ns != null {
            ts.tv_sec  = (timeout_ns / 1000000000) as i64
            ts.tv_nsec = (timeout_ns % 1000000000) as i64
            limit      = unsafe &ts
        }

        const n = kq_call(
            c.raw as i32,
            &null,
            0,
            unsafe &c.table.events[0],
            max,
            limit,
        )

        if n == -1 {
            const code = cold::libc_code()
            if cold::interrupted(code) {
                return
            }

            cold::trap_misuse(code)
            cold::fail_net(code)
        }

        for var i: usize = 0; i < (n as usize); ++i {
            const unsafe *e     = unsafe &c.table.events[i]
            const        filter = e->filter
            const unsafe *src   = (e->udata as usize) as unsafe *Source
            if src == &null {
                continue
            }

            match filter {
                case kq_event::EVFILT_PROC, kq_event::EVFILT_USER {
                    src->armed = false
                    out.push(Completion::ChildExited { key: src->key })
                } case kq_event::EVFILT_READ {
                    pump(&c, src, READ, false, &out)
                } case kq_event::EVFILT_WRITE {
                    pump(&c, src, WRITE, false, &out)
                }
                default { }
            }
        }

        drain(&c, &out)
    }
}

// --- Windows: an I/O completion port ----------------------------------------

eval if defined!(_WIN32) && !defined!(__UEFI__) {
    // how far into an Op its OVERLAPPED sits; every submit writes the same value
    priv static os_at: usize = 0

    // the byte count of the packet an exit watch posts; `wake` posts 0
    priv eval EXIT_MARK: u32 = 1

    priv inline fn hnd(value: isize) -> win_types::HANDLE {
        return unsafe (value as usize as win_types::HANDLE)
    }

    // Records how an operation that did not succeed ended.
    priv fn settle(o: unsafe *Op, code: i32) unsafe {
        // the other end of a pipe is closed, or a file has no more: the end of input
        if o->dir == READ
            && (code == winerror::ERROR_BROKEN_PIPE as i32
                || code == winerror::ERROR_HANDLE_EOF as i32) {
            return
        }

        if code == winerror::ERROR_OPERATION_ABORTED as i32 {
            o->cancelled = true
            return
        }

        cold::trap_misuse(code)
        o->code = code
    }

    // --- sockets ---

    // AcceptEx and ConnectEx, loaded once (a race stores the same pointer)
    priv static accept_ex:  usize = 0
    priv static connect_ex: usize = 0

    // the room AcceptEx wants for each address: the largest sockaddr and 16
    priv eval ACCEPT_ADDR: u32 = 144

    priv inline fn sock(value: isize) -> win_types::SOCKET {
        return value as win_types::SOCKET
    }

    // A Winsock extension function, through WSAIoctl; null when the
    // provider has none (the code is in WSAGetLastError).
    priv fn ext_fn(s: win_types::SOCKET, accept: bool) unsafe -> unsafe *void {
        const have = if accept => accept_ex else => connect_ex
        if have != 0 {
            return have as unsafe *void
        }

        var guid = if accept => win_shim::WSAID_ACCEPTEX else => win_shim::WSAID_CONNECTEX
        var p: unsafe *void = &null
        var n: u32          = 0
        if win::WSAIoctl(
            s,
            winsock::SIO_GET_EXTENSION_FUNCTION_POINTER,
            (unsafe &guid) as unsafe *void,
            sizeof win_types::GUID as u32,
            (unsafe &p) as unsafe *void,
            sizeof usize as u32,
            unsafe &n,
            &null,
        ) == win_misc::SOCKET_ERROR {
            return &null
        }

        if accept {
            accept_ex = p as usize
        } else {
            connect_ex = p as usize
        }

        return p
    }

    // The family of a sockaddr in its first two bytes (Windows is little-endian).
    priv fn family_at(b: unsafe *const u8) unsafe -> i32 {
        return (*b as i32) | ((*(b + 1) as i32) << 8)
    }

    priv fn drop_socket(o: unsafe *Op) unsafe {
        if o->sock != -1 {
            win::closesocket(sock(o->sock))
            o->sock = -1
        }
    }

    // What a socket call that finished needs after: an accepted socket takes
    // the listener's state (so getpeername and shutdown work on it) and its
    // peer goes into the caller's bytes; a connected one takes its own.
    priv fn sock_done(o: unsafe *Op) unsafe {
        const s = sock(o->src->raw.value)
        if o->how == ACCEPT {
            var listener = s
            win::setsockopt(
                sock(o->sock),
                winsock::SOL_SOCKET,
                win_mswsock::SO_UPDATE_ACCEPT_CONTEXT,
                (unsafe &listener) as unsafe *const c_char,
                sizeof win_types::SOCKET as i32,
            )

            o->bytes = 0
            if o->rbuf.size() != 0 {
                var n = cold::clamp_i32(o->rbuf.size())
                if win::getpeername(
                    sock(o->sock),
                    (unsafe &o->rbuf[0]) as unsafe *win_types::SOCKADDR,
                    unsafe &n,
                ) == 0 {
                    o->bytes = n as usize
                }
            }
        } else if o->how == CONNECT {
            win::setsockopt(
                s,
                winsock::SOL_SOCKET,
                win_mswsock::SO_UPDATE_CONNECT_CONTEXT,
                &null,
                0,
            )

            o->bytes = 0
        }
    }

    // Starts a socket call; true when it finished at once. False with
    // `code` 0: pending. False with a code: refused.
    priv fn sock_start(o: unsafe *Op, @inout code: i32) unsafe -> bool {
        const s = sock(o->src->raw.value)
        if o->how == SOCK {
            var b:     win_types::WSABUF
            var flags: u32               = 0
            var r:     i32               = 0
            if o->dir == WRITE {
                b.len = cold::clamp_u32(o->wbuf.size())
                if o->wbuf.size() != 0 {
                    b.buf = (unsafe &o->wbuf[0]) as unsafe *const c_char as unsafe *c_char
                }

                r = win::WSASend(s, unsafe &b, 1, &null, 0, unsafe &o->os)
            } else {
                b.len = cold::clamp_u32(o->rbuf.size())
                if o->rbuf.size() != 0 {
                    b.buf = (unsafe &o->rbuf[0]) as unsafe *c_char
                }

                r = win::WSARecv(
                    s,
                    unsafe &b,
                    1,
                    &null,
                    unsafe &flags,
                    unsafe &o->os,
                )
            }

            if r == 0 {
                return true
            }
        } else if o->how == ACCEPT {
            // the new socket is made now, of the listener's family
            var          at:     [u8; 128]
            var          n:      i32       = 128
            const unsafe *fn_ptr           = ext_fn(s, true)
            if fn_ptr == &null
                || win::getsockname(
                    s,
                    (unsafe &at[0]) as unsafe *win_types::SOCKADDR,
                    unsafe &n,
                ) == win_misc::SOCKET_ERROR {
                code = cold::wsa_code()
                return false
            }

            const flags = winsock::WSA_FLAG_OVERLAPPED | winsock::WSA_FLAG_NO_HANDLE_INHERIT
            const n_sock = win::WSASocketW(
                family_at(unsafe &at[0]),
                winsock::SOCK_STREAM,
                0,
                &null,
                0,
                flags,
            )

            if n_sock == win_misc::INVALID_SOCKET {
                code = cold::wsa_code()
                return false
            }

            o->sock = n_sock as isize
            if win::AcceptEx(
                fn_ptr,
                s,
                n_sock,
                (unsafe &o->area.b[0]) as unsafe *void,
                0,
                ACCEPT_ADDR,
                ACCEPT_ADDR,
                &null,
                unsafe &o->os,
            ) != 0 {
                return true
            }
        } else {
            const unsafe *fn_ptr = ext_fn(s, false)
            if fn_ptr == &null || o->wbuf.size() < 2 {
                code = if fn_ptr == &null => cold::wsa_code() else => winerror_misc::WSAEINVAL
                return false
            }

            // ConnectEx does not say that it copies the address before it
            // returns, and the caller's lasts no longer: the Op's copy does
            const n = o->wbuf.size()
            if n > sizeof OsArea {
                code = winerror_misc::WSAEINVAL
                return false
            }

            const unsafe *from = unsafe &o->wbuf[0]
            for var i: usize = 0; i < n; ++i {
                o->area.b[i] = *(from + i)
            }

            // ConnectEx needs a bound socket: the wildcard of its family,
            // unless the caller bound it (WSAEINVAL then, ignored)
            const unsafe *to           = unsafe &o->area.b[0]
            var          any: [u8; 28]
            for var i: usize = 0; i < 28; ++i {
                any[i] = 0
            }

            any[0] = *to
            any[1] = *(to + 1)
            const fam = family_at(to)
            if fam == winsock::AF_INET || fam == winsock::AF_INET6 {
                const size = if fam == winsock::AF_INET => 16 else => 28
                win::bind(
                    s,
                    (unsafe &any[0]) as unsafe *const win_types::SOCKADDR,
                    size,
                )
            }

            if win::ConnectEx(
                fn_ptr,
                s,
                to as unsafe *const win_types::SOCKADDR,
                cold::clamp_i32(n),
                &null,
                0,
                &null,
                unsafe &o->os,
            ) != 0 {
                return true
            }
        }

        code = cold::win_code()
        if code == winerror::ERROR_IO_PENDING as i32 {
            code = 0
        }

        return false
    }

    // --- a timeout between two milliseconds ---
    //
    // GetQueuedCompletionStatusEx takes whole milliseconds. A wait whose limit
    // is no whole number of them arms the poller's waitable timer (high
    // resolution from Windows 10 1803) to the limit, in 100 ns steps rounded
    // up, and associates it with the poller's wait completion packet, which
    // posts a TIMER_MARK packet to the port when the timer fires. The rounded
    // up milliseconds stay as the wait's own limit behind it. A wait that ends
    // first takes the association back; one the timer is firing during
    // (STATUS_PENDING) leaves TIMER_STALE, and that packet is swallowed when
    // it comes. After Go's runtime (netpoll_windows.go).

    // the byte count of the packet the timer posts
    priv eval TIMER_MARK: u32 = 2

    priv eval TIMER_IDLE:  u8 = 0
    priv eval TIMER_ARMED: u8 = 1
    priv eval TIMER_STALE: u8 = 2

    // ntdll's wait completion packet calls, looked up once (a race stores the
    // same pointers): Windows 8 has them, Wine does not, and without them a
    // limit is kept in whole milliseconds, rounded up
    priv eval   PACKETS_UNKNOWN: u8    = 0
    priv eval   PACKETS_PRESENT: u8    = 1
    priv eval   PACKETS_ABSENT:  u8    = 2
    priv static packets:         u8    = 0
    priv static nt_create:       usize = 0
    priv static nt_associate:    usize = 0
    priv static nt_cancel:       usize = 0

    @cold_path @no_inline
    priv fn packets_find() unsafe {
        // "ntdll.dll"
        var name: [u16; 10] = [0x6E, 0x74, 0x64, 0x6C, 0x6C, 0x2E, 0x64, 0x6C, 0x6C, 0]
        const unsafe *nt = win::GetModuleHandleW(
            (unsafe &name[0]) as unsafe *const c_wchar,
        )

        var found = PACKETS_ABSENT
        if nt != &null {
            const unsafe *create = win::GetProcAddress(
                nt,
                "NtCreateWaitCompletionPacket".c_str(),
            )

            const unsafe *associate = win::GetProcAddress(
                nt,
                "NtAssociateWaitCompletionPacket".c_str(),
            )

            const unsafe *cancel = win::GetProcAddress(
                nt,
                "NtCancelWaitCompletionPacket".c_str(),
            )

            if create != &null && associate != &null && cancel != &null {
                nt_create    = create as usize
                nt_associate = associate as usize
                nt_cancel    = cancel as usize
                found        = PACKETS_PRESENT
            }
        }

        packets = found
    }

    // The timer and its packet, where ntdll has the packet calls. A timer
    // without the high-resolution flag (Windows 10 before 1803) still fires
    // between two milliseconds, at the system timer's resolution.
    @cold_path @no_inline
    priv fn timer_make(@inout c: Core) unsafe panic(SpawnError!) {
        if packets == PACKETS_UNKNOWN {
            packets_find()
        }

        if packets != PACKETS_PRESENT {
            return
        }

        var unsafe *timer = win::CreateWaitableTimerExW(
            &null,
            &null,
            win_misc::CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
            winnt::TIMER_ALL_ACCESS,
        )

        if timer == &null {
            timer = win::CreateWaitableTimerExW(
                &null,
                &null,
                0,
                winnt::TIMER_ALL_ACCESS,
            )
        }

        if timer == &null {
            cold::spawn_null()
        }

        c.timer = (timer as usize) as isize
        var packet: win_types::HANDLE = &null
        const status = win::NtCreateWaitCompletionPacket(
            nt_create as unsafe *void,
            unsafe &packet,
            winnt::TIMER_ALL_ACCESS,
            &null,
        )

        if status < 0 {
            cold::spawn_status(status)
        }

        c.packet = (packet as usize) as isize
    }

    // Arms the timer to `ns` from now. False: it could not be armed, and the
    // wait keeps whole milliseconds. `fired` is set when the limit was over
    // before the packet was associated.
    priv fn timer_arm(@inout c: Core, ns: u64, @inout fired: bool) unsafe -> bool {
        var due: win_types::LARGE_INTEGER
        // negative: relative, in 100 ns steps, rounded up
        var steps = ns / 100
        if ns % 100 != 0 {
            steps += 1
        }

        due.QuadPart = -(steps as i64)
        if win::SetWaitableTimer(hnd(c.timer), unsafe &due, 0, 0) == 0 {
            return false
        }

        var signaled: win_types::BOOLEAN = 0
        const status = win::NtAssociateWaitCompletionPacket(
            nt_associate as unsafe *void,
            hnd(c.packet),
            hnd(c.raw),
            hnd(c.timer),
            &null,
            &null,
            0,
            TIMER_MARK,
            unsafe &signaled,
        )

        if status < 0 {
            return false
        }

        c.tstate = TIMER_ARMED
        fired    = signaled != 0
        return true
    }

    // Takes back an association the wait did not use. A packet already
    // posted is removed with it.
    priv fn timer_disarm(@inout c: Core) unsafe {
        const status = win::NtCancelWaitCompletionPacket(
            nt_cancel as unsafe *void,
            hnd(c.packet),
            1,
        )

        c.tstate = if status == winnt::STATUS_PENDING => TIMER_STALE else => TIMER_IDLE
    }

    priv fn os_create(@inout c: Core) unsafe panic(SpawnError!) {
        const unsafe *port = win::CreateIoCompletionPort(
            win::invalid_handle_value(),
            &null,
            0,
            0,
        )

        if port == &null {
            cold::spawn_null()
        }

        c.raw = (port as usize) as isize
        try {
            timer_make(&c)
        } catch e {
            os_close(&c)
            panic e
        }
    }

    priv fn os_close(@inout c: Core) unsafe {
        // closing the packet takes back its association
        if c.packet != -1 {
            win::CloseHandle(hnd(c.packet))
            c.packet = -1
        }

        if c.timer != -1 {
            win::CloseHandle(hnd(c.timer))
            c.timer = -1
        }

        if c.raw != -1 {
            win::CloseHandle(hnd(c.raw))
            c.raw = -1
        }
    }

    priv fn os_attach(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        os_attach_mode(&c, src, true)
    }

    priv fn os_attach_mode(@inout c: Core, src: unsafe *Source, skip: bool) unsafe panic(SpawnError!) {
        const unsafe *h = hnd(src->raw.value)
        if win::CreateIoCompletionPort(h, hnd(c.raw), 0, 0) == &null {
            cold::spawn_null_trap()
        }

        // where Windows grants it, a call that succeeds at once posts no
        // packet, and its Op is finished at submit
        src->skip = skip
            && win::SetFileCompletionNotificationModes(
                h,
                winbase::FILE_SKIP_COMPLETION_PORT_ON_SUCCESS,
            ) != 0
    }

    priv fn os_watch_exit(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        var wait: win_types::HANDLE = &null
        src->post.port  = hnd(c.raw)
        src->post.key   = src->key as win_types::ULONG_PTR
        src->post.bytes = EXIT_MARK
        if win::RegisterWaitForSingleObject(
            unsafe &wait,
            hnd(src->raw.value),
            unsafe &src->post,
        ) == 0 {
            cold::spawn_bool_trap()
        }

        src->wait  = wait as usize
        src->armed = true
    }

    // A handle stays bound to its port until it is closed; only an exit
    // watch has something to take back. The call returns after a callback
    // that is running has posted its packet.
    priv fn os_detach(@inout c: Core, src: unsafe *Source) unsafe panic(NetError!) {
        if src->kind == EXIT && src->wait != 0 {
            win::UnregisterWaitEx(
                hnd(src->wait as isize),
                win::invalid_handle_value(),
            )

            src->wait = 0
        }
    }

    priv fn os_submit(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        const unsafe *src   = o->src
        const unsafe *words = ((unsafe &o->os) as unsafe *void) as unsafe *u8
        os_at = (words as usize) - (o as usize)
        for var i: usize = 0; i < sizeof win_types::OVERLAPPED; ++i {
            *(words + i) = 0
        }

        // the offset's two words sit after two pointer-sized ones, low half
        // first; all ones is the end of a file
        var offset = o->offset
        if !o->at && o->dir == WRITE {
            offset = 0xFFFFFFFFFFFFFFFF
        }

        *((words + 2 * sizeof usize) as unsafe *u64) = offset
        o->state                                     = FLIGHT
        if o->how != PLAIN {
            var code: i32 = 0
            if sock_start(o, &code) {
                // done at once; without the skip mode its packet still comes
                if src->skip {
                    o->bytes = o->os.InternalHigh as usize
                    sock_done(o)
                    finish(&c, o)
                }

                return
            }

            if code == 0 {
                return
            }

            // refused at once: no packet comes
            settle(o, code)
            drop_socket(o)
            finish(&c, o)
            return
        }

        var ok: win_types::BOOL = 0
        if o->dir == WRITE {
            var at: unsafe *const void = &null
            if o->wbuf.size() != 0 {
                at = (unsafe &o->wbuf[0]) as unsafe *const void
            }

            ok = win::WriteFile(
                hnd(src->raw.value),
                at,
                cold::clamp_u32(o->wbuf.size()),
                &null,
                unsafe &o->os,
            )
        } else {
            var at: unsafe *void = &null
            if o->rbuf.size() != 0 {
                at = (unsafe &o->rbuf[0]) as unsafe *void
            }

            ok = win::ReadFile(
                hnd(src->raw.value),
                at,
                cold::clamp_u32(o->rbuf.size()),
                &null,
                unsafe &o->os,
            )
        }

        if ok != 0 {
            // done at once; without the skip mode its packet still comes
            if src->skip {
                o->bytes = o->os.InternalHigh as usize
                finish(&c, o)
            }

            return
        }

        const code = cold::win_code()
        if code == winerror::ERROR_IO_PENDING as i32 {
            return
        }

        // refused at once: no packet comes
        settle(o, code)
        finish(&c, o)
    }

    priv fn os_cancel(@inout c: Core, src: unsafe *Source, o: unsafe *Op) unsafe {
        if o->state == FLIGHT {
            win::CancelIoEx(hnd(src->raw.value), unsafe &o->os)
        }
    }

    priv fn os_wake(raw: isize, wake: isize) {
        unsafe win::PostQueuedCompletionStatus(hnd(raw), 0, 0, &null)
    }

    priv fn os_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        const max = room(out, 64)
        if max == 0 {
            return
        }

        loop {
            // past INFINITE - 1 milliseconds there is no limit; between two
            // milliseconds the timer ends the wait, and the milliseconds,
            // rounded up, stay behind it
            var ms = winbase::INFINITE
            if out.size() > 0 {
                ms = 0
            } else if timeout_ns != null {
                if whole_ms(timeout_ns) < (winbase::INFINITE as u64) {
                    ms = whole_ms(timeout_ns) as u32
                }

                @unlikely
                if timeout_ns % 1000000 != 0 && c.packet != -1 && c.tstate == TIMER_IDLE {
                    var fired = false
                    if timer_arm(&c, timeout_ns, &fired) && fired {
                        ms = 0
                    }
                }
            }

            var got:   u32  = 0
            var stale: bool = false // the only packet was one a past wait could not take back
            if win::GetQueuedCompletionStatusEx(
                hnd(c.raw),
                unsafe &c.table.entries[0],
                max as u32,
                unsafe &got,
                ms,
                0,
            ) == 0 {
                const code = cold::win_code()
                if code != winerror_misc::WAIT_TIMEOUT as i32 {
                    cold::trap_misuse(code)
                    cold::fail_net(code)
                }

                got = 0
            }

            for var i: usize = 0; i < (got as usize); ++i {
                const unsafe *e = unsafe &c.table.entries[i]
                if e->lpOverlapped == &null {
                    // an exit watch's packet, the timer's, or a wake's (no
                    // bytes, says nothing)
                    const bytes = e->dwNumberOfBytesTransferred
                    match bytes {
                        case EXIT_MARK {
                            out.push(
                                Completion::ChildExited { key: e->lpCompletionKey as usize },
                            )
                        } case TIMER_MARK where c.tstate == TIMER_STALE {
                            c.tstate = TIMER_IDLE
                            stale    = got == 1
                        } case TIMER_MARK {
                            c.tstate = TIMER_IDLE
                        }
                        default { }
                    }

                    continue
                }

                const unsafe *o = ((e->lpOverlapped as usize) - os_at) as unsafe *Op
                // the operation's NTSTATUS; negative is a failure
                const status = (o->os.Internal as usize) as i32
                if status >= 0 {
                    o->bytes = e->dwNumberOfBytesTransferred as usize
                    sock_done(o)
                } else {
                    settle(o, cold::nt_code(status))
                    drop_socket(o)
                }

                report(o, &out)
            }

            @unlikely
            if c.tstate == TIMER_ARMED {
                timer_disarm(&c)
            }

            // a stale timer packet ended nothing the caller asked for: wait again
            if !stale {
                return
            }
        }
    }

    // The event `now_windows` waits on, one per thread: made at the
    // thread's first call, closed when the thread ends. ReadFile and
    // WriteFile reset it as they start, so it serves every call.
    priv class NowEvent {
        pub var h: usize = 0

        pub fn NowEvent(self) { }

        @copy fn NowEvent(self, const other: Self) = delete
        @move fn NowEvent(self, other: Self) = delete

        pub fn op finally(self) {
            if self.h != 0 {
                unsafe win::CloseHandle(hnd(self.h as isize))
            }
        }
    }

    priv thread now_event: NowEvent

    @cold_path @no_inline
    priv fn now_event_make() unsafe panic(FsError!) {
        const unsafe *ev = win::CreateEventW(&null, 1, 0, &null)
        if ev == &null {
            cold::fs_null()
        }

        now_event.h = ev as usize
    }

    // One read or write that is taken back at once when it would wait. The
    // event's low bit keeps the result off a completion port the handle is
    // bound to.
    priv fn now_windows(h: RawHandle, at: unsafe *void, size: usize, write: bool) unsafe panic(FsError!) -> usize? {
        const unsafe *hh = hnd(h.value)
        if now_event.h == 0 {
            now_event_make()
        }

        const unsafe *ev                       = hnd(now_event.h as isize)
        var          ov: win_types::OVERLAPPED
        var          n:  u32                   = 0
        ov.hEvent = unsafe (((ev as usize) | 1) as win_types::HANDLE)
        var ok: win_types::BOOL = 0
        if write {
            ok = win::WriteFile(
                hh,
                at as unsafe *const void,
                cold::clamp_u32(size),
                unsafe &n,
                unsafe &ov,
            )
        } else {
            ok = win::ReadFile(
                hh,
                at,
                cold::clamp_u32(size),
                unsafe &n,
                unsafe &ov,
            )
        }

        var code: i32 = 0
        if ok == 0 {
            code = cold::win_code()
            if code == winerror::ERROR_IO_PENDING as i32 {
                // nothing now: take it back, then learn whether bytes came first
                win::CancelIoEx(hh, unsafe &ov)
                code = 0
                if win::GetOverlappedResult(hh, unsafe &ov, unsafe &n, 1) == 0 {
                    code = cold::win_code()
                }
            }
        }

        if code == 0 {
            return n as usize
        }

        if code == winerror::ERROR_OPERATION_ABORTED as i32 {
            return null
        }

        if !write
            && (code == winerror::ERROR_BROKEN_PIPE as i32
                || code == winerror::ERROR_HANDLE_EOF as i32) {
            return 0
        }

        cold::trap_misuse(code)
        cold::fail_fs(code)
        return null
    }

    priv fn read_nonblocking_windows(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize? {
        if buf.size() == 0 {
            return 0
        }

        return unsafe now_windows(
            h,
            unsafe (&buf[0] as unsafe *void),
            buf.size(),
            false,
        )
    }

    priv fn write_nonblocking_windows(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize? {
        if bytes.size() == 0 {
            return 0
        }

        return unsafe now_windows(
            h,
            unsafe (&bytes[0] as unsafe *const void as unsafe *void),
            bytes.size(),
            true,
        )
    }
}

// --- WASI and no OS: the poller keeps the list of its Sources ---------------

eval if !(defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || (defined!(_WIN32) && !defined!(__UEFI__))) {
    // set by `wake`, taken by the next `wait` of any poller: a wait that
    // ends early with nothing is always allowed
    priv static woken: u32 = 0

    priv fn take_wake() -> bool {
        return __builtin_atomic_exchange(&woken, 0, MemoryOrder::AcqRel) != 0
    }

    priv fn os_create(@inout c: Core) unsafe panic(SpawnError!) {
        eval if defined!(__wasi__) {
            table_fit(&c)
        }
    }

    priv fn os_close(@inout c: Core) unsafe { }

    priv fn os_attach(@inout c: Core, src: unsafe *Source) unsafe panic(SpawnError!) {
        src->next = c.sources
        c.sources = src
        eval if defined!(__wasi__) {
            c.table.count = c.table.count + 1
            table_fit(&c)
        }
    }

    priv fn os_detach(@inout c: Core, src: unsafe *Source) unsafe panic(NetError!) {
        var        prev: unsafe *Source = &null
        var unsafe *at                  = c.sources
        while at != &null && at != src {
            prev = at
            at   = at->next
        }

        if at == &null {
            return
        }

        if prev == &null {
            c.sources = src->next
        } else {
            prev->next = src->next
        }

        eval if defined!(__wasi__) {
            c.table.count = c.table.count - 1
        }
    }

    priv fn os_cancel(@inout c: Core, src: unsafe *Source, o: unsafe *Op) unsafe {
        cancel_queued(&c, src, o)
    }

    priv fn os_wake(raw: isize, wake: isize) {
        __builtin_atomic_store(&woken, 1, MemoryOrder::Release)
        eval if defined!(__wasi__) && defined!(__wasm_atomics__) {
            sync::wake_all(const &woken)
        }
    }
}

// --- WASI preview 2: wasi-libc's poll ---------------------------------------

eval if backend!(wasip2) {
    // A blocking handle is never tried before poll says it is ready, as on
    // preview 1; a connect starts at once, and a non-blocking one is then
    // waited for as writable.
    priv fn os_submit(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        if o->how == CONNECT || standin_pipe::is_pipe(o->src->raw.value) {
            submit_ready(&c, o)
        } else {
            enqueue(o)
        }
    }

    // Room for every attached Source's pollfd. It only grows.
    priv fn table_fit(@inout c: Core) unsafe {
        const need = c.table.count + 1
        if c.table.fds.size() < need {
            var fd:   posix_types::PollFd
            var none: unsafe *Source      = &null
            c.table.fds.resize(need, fd)
            c.table.srcs.resize(need, none)
        }
    }

    priv fn os_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        var        n:   usize = 0
        var unsafe *src       = c.sources
        while src != &null {
            var ev: i16 = 0
            if standin_pipe::is_pipe(src->raw.value) {
                pump_pipe(&c, src, &out)
            } else {
                if src->rhead != &null {
                    ev = ev | posix_misc::POLLIN
                }

                if src->whead != &null {
                    ev = ev | posix_misc::POLLOUT
                }
            }

            if ev != 0 {
                c.table.fds[n].fd      = src->raw.value as i32
                c.table.fds[n].events  = ev
                c.table.fds[n].revents = 0
                c.table.srcs[n]        = src
                n                      = n + 1
            }

            src = src->next
        }

        var limit? = timeout_ns
        if out.size() > 0 || take_wake() {
            limit = 0
        }

        // nothing queued and no limit: only a wake could end this wait, and
        // with one thread none can come
        if n == 0 && limit == null {
            return
        }

        // whole milliseconds, rounded up so a wait is never cut short
        var ms: i32 = -1
        if limit != null {
            var whole = limit / 1000000
            if limit % 1000000 != 0 {
                whole = whole + 1
            }

            ms = cold::clamp_i32(whole as usize)
        }

        if posix_libc::poll(unsafe &c.table.fds[0], n as posix_types::NfdsT, ms) == -1 {
            const code = cold::libc_code()
            if cold::interrupted(code) {
                return
            }

            cold::fail_net(code)
        }

        const done = posix_misc::POLLERR | posix_misc::POLLHUP | posix_misc::POLLNVAL
        for var i: usize = 0; i < n; ++i {
            const        re = c.table.fds[i].revents
            const unsafe *s = c.table.srcs[i]
            if (re & (posix_misc::POLLIN | done)) != 0 {
                pump(&c, s, READ, true, &out)
            }

            if (re & (posix_misc::POLLOUT | done)) != 0 {
                pump(&c, s, WRITE, true, &out)
            }
        }

        drain(&c, &out)
    }

    // Once, as posix_io does it: a socket's does not wait.
    priv fn read_nonblocking_wasip2(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize? {
        var at: unsafe *void = &null
        if buf.size() != 0 {
            at = unsafe ((unsafe &buf[0]) as unsafe *void)
        }

        return unsafe nonblocking_wasip2(h, false, at, buf.size())
    }

    priv fn write_nonblocking_wasip2(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize? {
        var at: unsafe *void = &null
        if bytes.size() != 0 {
            at = unsafe ((unsafe &bytes[0]) as unsafe *const void as unsafe *void)
        }

        return unsafe nonblocking_wasip2(h, true, at, bytes.size())
    }

    priv fn nonblocking_wasip2(h: RawHandle, write: bool, at: unsafe *void, len: usize) unsafe panic(FsError!) -> usize? {
        if len == 0 {
            return 0
        }

        loop {
            const r = posix_io(h.value as i32, write, at, len)
            if r >= 0 {
                return r as usize
            }

            const code = cold::libc_code()
            if cold::would_block(code) {
                return null
            }

            if !cold::interrupted(code) {
                cold::trap_misuse(code)
                cold::fail_fs(code)
            }
        }
    }
}

// --- WASI preview 1: poll_oneoff --------------------------------------------

eval if backend!(wasi) {
    // A WASI handle cannot be switched to non-blocking without losing its
    // other flags, so nothing is tried before poll_oneoff says the handle is
    // ready, and one Op is made per ready event.
    priv fn os_submit(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        if standin_pipe::is_pipe(o->src->raw.value) {
            submit_ready(&c, o)
        } else {
            enqueue(o)
        }
    }

    priv fn raw_io(o: unsafe *Op) unsafe -> isize {
        if standin_pipe::is_pipe(o->src->raw.value) {
            return pipe_io(o)
        }

        const fd       = o->src->raw.value as i32
        var   was: u64 = 0
        var   end: u64 = 0
        // no positioned read or write is bound: move, do it, move back
        if o->at {
            var r = wasi::fd_seek(fd, 0, wasip1::WHENCE_CUR as u8, unsafe &was)
            if r == 0 {
                r = wasi::fd_seek(
                    fd,
                    o->offset as i64,
                    wasip1::WHENCE_SET as u8,
                    unsafe &end,
                )
            }

            if r != 0 {
                return -(r as isize)
            }
        }

        var n: u32 = 0
        var r: u16 = 0
        loop {
            if o->dir == WRITE {
                var iov: wasi::CIoVec
                iov.buf_len = o->wbuf.size() as u32
                if o->wbuf.size() != 0 {
                    iov.buf = unsafe &o->wbuf[0]
                }

                r = wasi::fd_write(fd, unsafe &iov, 1, unsafe &n)
            } else {
                var iov: wasi::IoVec
                iov.buf_len = o->rbuf.size() as u32
                if o->rbuf.size() != 0 {
                    iov.buf = unsafe &o->rbuf[0]
                }

                r = wasi::fd_read(fd, unsafe &iov, 1, unsafe &n)
            }

            if !cold::interrupted_ret(r) {
                break
            }
        }

        if o->at {
            wasi::fd_seek(fd, was as i64, wasip1::WHENCE_SET as u8, unsafe &end)
        }

        if r == 0 {
            return n as isize
        }

        if cold::would_block(r) {
            return WOULD_BLOCK
        }

        return -(r as isize)
    }

    // Room in the table for every attached Source's two subscriptions and
    // the clock's. It only grows.
    priv fn table_fit(@inout c: Core) unsafe {
        const need = 2 * c.table.count + 1
        if c.table.subs.size() < need {
            var sub: wasi::Subscription
            var ev:  wasi::Event
            c.table.subs.resize(need, sub)
            c.table.evs.resize(need, ev)
        }
    }

    priv fn os_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        const unsafe *subs       = unsafe &c.table.subs[0]
        var          n:    usize = 0
        var unsafe   *src        = c.sources
        while src != &null {
            if standin_pipe::is_pipe(src->raw.value) {
                pump_pipe(&c, src, &out)
            } else if src->rhead != &null {
                const unsafe *s = subs + n
                s->userdata                    = (src as usize) as u64
                s->u.tag                       = wasip1::EVENTTYPE_FD_READ as u8
                s->u.u.fd_read.file_descriptor = src->raw.value as i32
                n                              = n + 1
            }

            if src->whead != &null && !standin_pipe::is_pipe(src->raw.value) {
                const unsafe *s = subs + n
                s->userdata                     = ((src as usize) as u64) | 1
                s->u.tag                        = wasip1::EVENTTYPE_FD_WRITE as u8
                s->u.u.fd_write.file_descriptor = src->raw.value as i32
                n                               = n + 1
            }

            src = src->next
        }

        var limit? = timeout_ns
        if out.size() > 0 || take_wake() {
            limit = 0
        }

        eval if defined!(__wasm_atomics__) {
            // Nothing queued: the wait is on the wake word alone, to the
            // nanosecond, and another thread's `wake` ends it at once.
            if n == 0 {
                if limit == null || limit != 0 {
                    sync::wait(const &woken, 0, limit)
                    take_wake()
                }

                return
            }

            // poll_oneoff takes no wake from another thread, and WASI
            // preview 1 makes no handle a thread could write to end it, so
            // a wait on handles is cut into 1 ms slices: a wake ends it
            // within one, as an empty list.
            if limit == null || limit > 1000000 {
                limit = 1000000
            }
        }

        if limit != null {
            const unsafe *s = subs + n
            s->userdata            = 0
            s->u.tag               = wasip1::EVENTTYPE_CLOCK as u8
            s->u.u.clock.id        = wasip1::CLOCKID_MONOTONIC
            s->u.u.clock.timeout   = limit
            s->u.u.clock.precision = 1
            s->u.u.clock.flags     = 0
            n                      = n + 1
        }

        // nothing queued and no limit: only a wake could end this wait, and
        // with one thread none can come
        if n == 0 {
            return
        }

        const unsafe *evs     = unsafe &c.table.evs[0]
        var          got: u32 = 0
        const        r        = wasi::poll_oneoff(subs, evs, n, unsafe &got)
        if r != 0 {
            if cold::interrupted_ret(r) {
                return
            }

            cold::fail_net(r)
        }

        for var i: usize = 0; i < (got as usize); ++i {
            const data = (evs + i)->userdata
            if data == 0 {
                continue
            }

            pump(
                &c,
                ((data & ~(1 as u64)) as usize) as unsafe *Source,
                (data & 1) as usize,
                true,
                &out,
            )
        }

        drain(&c, &out)
    }

    priv fn read_nonblocking_wasi(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize? {
        if buf.size() == 0 {
            return 0
        }

        var iov: wasi::IoVec
        var n:   u32         = 0
        iov.buf     = unsafe &buf[0]
        iov.buf_len = buf.size() as u32
        loop {
            const r = unsafe wasi::fd_read(
                h.value as i32,
                unsafe &iov,
                1,
                unsafe &n,
            )

            if r == 0 {
                return n as usize
            }

            if cold::would_block(r) {
                return null
            }

            cold::fs_ret_trap_intr(r)
        }
    }

    priv fn write_nonblocking_wasi(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize? {
        if bytes.size() == 0 {
            return 0
        }

        var iov: wasi::CIoVec
        var n:   u32          = 0
        iov.buf     = unsafe &bytes[0]
        iov.buf_len = bytes.size() as u32
        loop {
            const r = unsafe wasi::fd_write(
                h.value as i32,
                unsafe &iov,
                1,
                unsafe &n,
            )

            if r == 0 {
                return n as usize
            }

            if cold::would_block(r) {
                return null
            }

            cold::fs_ret_trap_intr(r)
        }
    }
}

// --- WASI and no OS: pipe ends (standin/pipe.k) ----------------------------

eval if backend!(wasip2, wasi, uefi, legacy16, legacy, freestanding) {
    // One try of `o` on a pipe end: the ring answers at once, so a pipe end
    // is never handed to the OS's wait, and its Ops are made on submit and
    // at the start of each wait.
    priv fn pipe_io(o: unsafe *Op) unsafe -> isize {
        const h        = o->src->raw.value
        var   r: isize = 0
        if o->dir == WRITE {
            r = standin_pipe::pipe_write(h, o->wbuf)
        } else {
            r = standin_pipe::pipe_read(h, &o->rbuf)
        }

        if r == standin_pipe::WOULD_BLOCK {
            return WOULD_BLOCK
        }

        if r == standin_pipe::BROKEN_PIPE {
            return -(cold::BROKEN_PIPE_CODE as isize)
        }

        return r
    }

    priv fn read_pipe_now(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize? {
        const n = standin_pipe::pipe_read(h.value, &buf)
        if n < 0 {
            return null
        }

        return n as usize
    }

    priv fn write_pipe_now(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize? {
        const n = standin_pipe::pipe_write(h.value, bytes)
        if n == standin_pipe::BROKEN_PIPE {
            cold::fail_broken_pipe()
        }

        if n < 0 {
            return null
        }

        return n as usize
    }
}

eval if backend!(wasip2, wasi) {
    // A WASI wait makes what a pipe end's ring allows first: a pipe end is
    // ready or not by its ring alone, and once one Op finishes, `out` is
    // not empty and the wait on the file descriptors does not block.
    priv fn pump_pipe(@inout c: Core, src: unsafe *Source, @inout out: [Completion]) unsafe {
        pump(&c, src, READ, false, &out)
        pump(&c, src, WRITE, false, &out)
    }
}

// --- no OS: a loop over the console and the clock ---------------------------

eval if !(defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || (defined!(_WIN32) && !defined!(__UEFI__)) || defined!(__wasi__)) {
    // A handle is a console slot or a stand-in pipe end. A write is taken
    // at once; a read that gets nothing waits for input.
    priv fn raw_io(o: unsafe *Op) unsafe -> isize {
        const slot = o->src->raw.value
        eval if defined!(__UEFI__) {
            if sock::is_sock(slot) {
                return sock_io(o)
            }
        }

        if standin_pipe::is_pipe(slot) {
            return pipe_io(o)
        }

        if o->dir == WRITE {
            return console::console_write(slot, o->wbuf) as isize
        }

        if o->rbuf.size() == 0 {
            return 0
        }

        const n = console::console_read(slot, &o->rbuf)
        if n == 0 {
            return WOULD_BLOCK
        }

        return n as isize
    }

    priv fn os_submit(@inout c: Core, o: unsafe *Op) unsafe panic(NetError!) {
        submit_ready(&c, o)
    }

    // Asks every Source's console again until something finishes, the time
    // passes, or `wake` is called (from an interrupt handler: nothing else
    // runs while this does).
    priv fn os_wait(@inout c: Core, @inout out: [Completion], timeout_ns: u64?) unsafe panic(NetError!) {
        const start = time::monotonic_ns()
        loop {
            var unsafe *src = c.sources
            while src != &null {
                pump(&c, src, READ, false, &out)
                pump(&c, src, WRITE, false, &out)
                src = src->next
            }

            drain(&c, &out)
            if out.size() > 0 || take_wake() {
                return
            }

            if timeout_ns != null && time::monotonic_ns() - start >= timeout_ns {
                return
            }

            eval if defined!(__UEFI__) {
                idle(&c, timeout_ns, start)
            } else {
                pause_or_yield()
            }
        }
    }

    // A pass over the Sources found nothing: another thread may be the one that
    // fills them (a raise into a Watch, a write to a pipe), and under UEFI no
    // timer takes the core from this one, so it is let run.
    priv fn pause_or_yield() {
        eval if arch_thread::PRESENT {
            if arch_thread::started() {
                arch_thread::yield_now()
                return
            }
        }

        arch_cpu::pause()
    }

    priv fn read_nonblocking_else(h: RawHandle, @inout buf: [u8;]) panic(FsError!) -> usize? {
        if buf.size() == 0 {
            return 0
        }

        const n = console::console_read(h.value, &buf)
        if n == 0 {
            return null
        }

        return n
    }

    priv fn write_nonblocking_else(h: RawHandle, bytes: [const u8;]) panic(FsError!) -> usize? {
        return console::console_write(h.value, bytes)
    }
}

// --- UEFI: sockets (standin/sock.k) -----------------------------------------

eval if defined!(__UEFI__) {
    // One try of a socket's operation: its record owns the bytes in flight
    // and the firmware's tokens (standin/netefi.k), so this starts the
    // operation the first time and asks after it the next.
    priv fn sock_io(o: unsafe *Op) unsafe -> isize {
        const unsafe *hd              = sock::head_of(o->src->raw.value)
        var          what: u8         = sock::RECV
        var          at:   unsafe *u8 = &null
        var          n:    usize      = 0
        var          alen: u32        = 0
        var          made: isize      = -1
        if o->how == ACCEPT {
            what = sock::ACCEPT
            n    = o->rbuf.size()
            if n != 0 {
                at = unsafe &o->rbuf[0]
            }
        } else if o->how == CONNECT {
            what = sock::CONNECT
            n    = o->wbuf.size()
            if n != 0 {
                at = unsafe (&o->wbuf[0] as unsafe *const u8 as unsafe *u8)
            }
        } else if o->dir == WRITE {
            what = sock::SEND
            n    = o->wbuf.size()
            if n != 0 {
                at = unsafe (&o->wbuf[0] as unsafe *const u8 as unsafe *u8)
            }
        } else {
            n = o->rbuf.size()
            if n != 0 {
                at = unsafe &o->rbuf[0]
            }
        }

        const r = (hd->step)(hd, what, at, n, unsafe &alen, unsafe &made)
        if r == sock::WAIT {
            return WOULD_BLOCK
        }

        if r >= 0 && what == sock::ACCEPT {
            o->sock = made
        }

        return r
    }

    // A socket nobody took from an accept: closed.
    priv fn drop_socket(o: unsafe *Op) unsafe {
        if o->sock != -1 {
            const unsafe *hd = sock::head_of(o->sock)
            (hd->drop)(hd)
            o->sock = -1
        }
    }

    // Between two passes over the Sources: with a socket's operation in
    // flight, waits for its event, the time to run out, or 10 ms, whichever
    // comes first (a `wake` from an interrupt handler sets a word and no
    // event, and a console has none either); else spins as a console loop
    // does.
    priv fn idle(@inout c: Core, timeout_ns: u64?, start: u64) unsafe {
        var        evs: [unsafe *void; 32]
        var        n:   usize              = 0
        var unsafe *src                    = c.sources
        while src != &null {
            if src->kind == IO
                && (src->rhead != &null || src->whead != &null)
                && sock::is_sock(src->raw.value) {
                const unsafe *hd = sock::head_of(src->raw.value)
                for var i: usize = 0; i < 2; ++i {
                    if hd->events[i] != &null && n < 32 {
                        evs[n] = hd->events[i]
                        ++n
                    }
                }
            }

            src = src->next
        }

        if n == 0 {
            pause_or_yield()
            return
        }

        var limit: u64 = 10000000
        if timeout_ns != null {
            const used      = time::monotonic_ns() - start
            const left: u64 = if used >= timeout_ns => 1 else => timeout_ns - used
            if left < limit {
                limit = left
            }
        }

        sock::wait_events(unsafe &evs[0], n, limit)
    }
}
