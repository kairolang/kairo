/// --- The Kairo Project --------------------------- Lib/sys/signal.k --- ///
///
///   sys::signal: the asynchronous notifications a process receives. This
///   module sets what one does (its default, or nothing) and sends one to
///   the process itself. Windows has only the console events: Interrupt is
///   Ctrl+C, Quit is Ctrl+Break and Terminate is the console closing (a
///   Watch reports logoff and shutdown as Terminate too); the other signals
///   do not exist there, which `number` says.
///
///   With no OS (UEFI, legacy BIOS, freestanding) there is no kernel to send
///   a signal, so the module stands in for it: `number` is the Linux
///   numbering, a Watch is a stand-in pipe that `raise` writes the Signal's
///   value to (the program goes on), `ignore` makes `raise` drop the
///   signal, and a signal nothing watches or ignores takes POSIX's default:
///   Child and WindowChange do nothing, the rest end the program through the
///   signal crash path (the program's `@signal_handler`, else the crash
///   report). CPU faults are not Signals: they reach `@signal_handler` only.
///
///   A program never runs code inside a signal. It asks for a `Watch`,
///   whose pipe receives one byte per arrival (the Signal's value), and
///   reads it through sys::poll like any other handle. The handler only
///   writes that byte: on POSIX a sigaction handler that keeps errno, on
///   Windows the console control handler (Ctrl+C, Ctrl+Break, close,
///   logoff, shutdown), which runs on a thread of its own. So Ctrl+C is
///   `Signal::Interrupt` on every hosted OS, read the same way.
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
import module::start as sys_start

// Watch's imports, only where it exists. handle as a module, not its
// names: importing the names puts signal's lost-tier error behind fs's
// backend errors, past the error limit of a build that uses both
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32)
     || backend!(uefi, legacy16, legacy, freestanding) {
    import module::handle
    import module::pipe
}

eval if backend!(uefi, legacy16, legacy, freestanding) {
    import module::standin::pipe as standin_pipe
    import module::sync
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::arch::cpu as arch_cpu
    import os::linux::sys as linux_sys
}

eval if defined!(_WIN32) {
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winerror_error as winerror
}

/// The signals a program names.
pub enum Signal derives u8 {
    /// The user asks the program to stop (Ctrl+C).
    Interrupt,
    /// The user asks the program to quit (Ctrl+\ on POSIX, Ctrl+Break on
    /// Windows).
    Quit,
    /// A polite request to end the program.
    Terminate,
    /// The terminal closed or the controlling connection dropped.
    Hangup,
    /// The first signal with a meaning the program chooses.
    User1,
    /// The second signal with a meaning the program chooses.
    User2,
    /// A child process changed state.
    Child,
    /// A write to a pipe or socket with no reader.
    Pipe,
    /// The terminal window changed size.
    WindowChange,
    /// A timer set for the program expired.
    Alarm,
}

/// The OS's number for `s`, or null when this OS has no such signal.
pub fn number(s: Signal) -> i32? {
    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        if s == Signal::Interrupt {
            return posix_misc::SIGINT
        }

        if s == Signal::Quit {
            return posix_misc::SIGQUIT
        }

        if s == Signal::Terminate {
            return posix_misc::SIGTERM
        }

        if s == Signal::Hangup {
            return posix_misc::SIGHUP
        }

        if s == Signal::User1 {
            return posix_misc::SIGUSR1
        }

        if s == Signal::User2 {
            return posix_misc::SIGUSR2
        }

        if s == Signal::Child {
            return posix_misc::SIGCHLD
        }

        if s == Signal::Pipe {
            return posix_misc::SIGPIPE
        }

        if s == Signal::WindowChange {
            return posix_misc::SIGWINCH
        }

        return posix_misc::SIGALRM
    } else if defined!(_WIN32) {
        if s == Signal::Interrupt {
            return win_misc::CTRL_C_EVENT as i32
        }

        if s == Signal::Quit {
            return win_misc::CTRL_BREAK_EVENT as i32
        }

        if s == Signal::Terminate {
            return win_misc::CTRL_CLOSE_EVENT as i32
        }

        return null
    } else if backend!(uefi, legacy16, legacy, freestanding) {
        // the Linux numbering, the one __builtin_signal takes
        if s == Signal::Interrupt {
            return 2
        }

        if s == Signal::Quit {
            return 3
        }

        if s == Signal::Terminate {
            return 15
        }

        if s == Signal::Hangup {
            return 1
        }

        if s == Signal::User1 {
            return 10
        }

        if s == Signal::User2 {
            return 12
        }

        if s == Signal::Child {
            return 17
        }

        if s == Signal::Pipe {
            return 13
        }

        if s == Signal::WindowChange {
            return 28
        }

        return 14
    } else {
        return null
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32)
     || backend!(uefi, legacy16, legacy, freestanding) {
    /// Signals received as data. While a Watch lives, each signal it names
    /// writes one byte, the Signal's value, to its pipe: attach `read_end` to a
    /// `sys::poll::Poller` and read. Arrivals of one signal before a read may
    /// coalesce into one byte (POSIX does not queue them). Dropping the Watch
    /// gives each signal back the action it had. Move-only.
    ///
    /// On Windows a Watch sees Interrupt (Ctrl+C), Quit (Ctrl+Break) and
    /// Terminate (the console closing, logoff, shutdown); for Terminate the
    /// process is ended a few seconds after the byte is written (5 s for
    /// close, 20 s for shutdown by default), so the program finishes up then.
    ///
    /// With no OS the byte comes from `raise` (a thread's, or the program's
    /// own); a Watch then also takes over its signals' ignore flags: it
    /// clears one `ignore` set and puts it back when dropped.
    pub class Watch {
        priv var _pipe: pipe::Pipe
        priv var _mask: u16        = 0 // bit per Signal value: what this Watch installed
        priv var _old:  OldActions

        priv fn Watch(self, @move p: pipe::Pipe) {
            self._pipe = p
        }

        /// Takes the signal watch from `other`, which is left empty.
        @move
        pub fn Watch(self, other: Self) {
            self._pipe  = other._pipe
            self._mask  = other._mask
            self._old   = other._old
            other._mask = 0
        }

        /// Gives each signal back the action it had.
        pub fn op finally(self) {
            for var i: u8 = 0; i < SIGNALS; ++i {
                if (self._mask & ((1 as u16) << i as u16)) != 0 {
                    unwatch(i as Signal, &self._old)
                }
            }
        }

        /// Starts receiving `signals`. A signal this OS does not have is
        /// Unsupported. A signal some other Watch (or sys::poll's child-exit
        /// watch on Linux before 5.3) holds already, or one named twice, is
        /// InvalidInput.
        pub static fn create(signals: [const Signal;]) panic(SpawnError!) -> Watch {
            var w = Watch(pipe::create(true))
            for var i: usize = 0; i < signals.size(); ++i {
                const s = signals[i]
                if (w._mask & ((1 as u16) << (s as u8) as u16)) != 0 {
                    cold::fail_spawn_invalid()
                }

                watch(s, w._pipe.write.raw(), &w._old)
                w._mask = w._mask | ((1 as u16) << (s as u8) as u16)
            }

            return w
        }

        /// The pipe's read end: non-blocking (overlapped on Windows), for
        /// `Poller::attach`. Each byte read is a Signal's value: `b as Signal`.
        pub fn read_end(const self) -> handle::RawHandle {
            return self._pipe.read.raw()
        }

        /// The blocking wait, for a program with no poller: a blocking read
        /// of one byte from `read_end`, returned as its Signal.
        /// `const s = w.wait()  // Signal::Interrupt after Ctrl+C`
        /// Not for a Watch whose read end a poller has a read pending on.
        pub fn wait(const self) panic(FsError!) -> Signal {
            return wait_byte(self._pipe.read.raw()) as Signal
        }
    }
}

/// Gives `s` back its default action. A signal this OS does not have
/// raises `Unsupported`; `number` tells first.
//@ posix, windows: hand
//@ else: hand
pub fn reset(s: Signal) panic(SpawnError!)

/// Makes the process ignore `s`. A signal this OS does not have raises
/// `Unsupported`.
//@ posix, windows: hand
//@ else: hand
pub fn ignore(s: Signal) panic(SpawnError!)

/// Sends `s` to this process. A signal this OS does not have raises
/// `Unsupported`.
//@ posix, windows: hand
//@ else: hand
pub fn raise(s: Signal) panic(SpawnError!)

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn set_action(s: Signal, handler: posix_types::SigHandler) panic(SpawnError!) {
        const n? = number(s)
        if n == null {
            panic Unsupported { code: 0 }
        }

        if unsafe sys_start::sig_install(n, handler, 0, &null) == -1 {
            cold::spawn_errno()
        }
    }

    priv fn reset_posix(s: Signal) panic(SpawnError!) {
        set_action(s, posix_libc::sig_dfl())
    }

    priv fn ignore_posix(s: Signal) panic(SpawnError!) {
        set_action(s, posix_libc::sig_ign())
    }

    priv fn raise_posix(s: Signal) panic(SpawnError!) {
        const n? = number(s)
        if n == null {
            panic Unsupported { code: 0 }
        }

        if posix_libc::raise(n) != 0 {
            cold::spawn_errno()
        }
    }
}

eval if defined!(_WIN32) {
    // Only Ctrl+C can be turned off and on for a process: a null handler
    // with TRUE ignores it, with FALSE restores it.
    priv fn set_ctrl_c(s: Signal, off: i32) panic(SpawnError!) {
        if s != Signal::Interrupt {
            panic Unsupported { code: winerror::ERROR_NOT_SUPPORTED as i32 }
        }

        if unsafe win::SetConsoleCtrlHandler(&null, off) == 0 {
            cold::spawn_bool()
        }
    }

    priv fn reset_windows(s: Signal) panic(SpawnError!) {
        set_ctrl_c(s, 0)
    }

    priv fn ignore_windows(s: Signal) panic(SpawnError!) {
        set_ctrl_c(s, 1)
    }

    // GenerateConsoleCtrlEvent sends only Ctrl+C and Ctrl+Break
    priv fn raise_windows(s: Signal) panic(SpawnError!) {
        const n? = number(s)
        if n == null || s == Signal::Terminate {
            panic Unsupported { code: winerror::ERROR_NOT_SUPPORTED as i32 }
        }

        if win::GenerateConsoleCtrlEvent(n as u32, 0) == 0 {
            cold::spawn_bool()
        }
    }
}

// --- Watch ------------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32)
     || backend!(uefi, legacy16, legacy, freestanding) {
    priv eval SIGNALS: u8 = 10 // the values of Signal

    // The write end each watched signal's handler writes to, plus one (0: none),
    // indexed by the OS's signal number (by Signal value on Windows), and the
    // byte it writes. A handler cannot allocate or lock, so it reads these: a
    // fixed table, set before the handler is installed and cleared after it is
    // taken back. Every signal Signal names is below 32 on every POSIX OS.
    priv eval   SLOTS:     usize       = 32
    priv static slot_fd:   [isize; 32]
    priv static slot_byte: [u8; 32]

    // Claims slot `n` for write end `w`; false when something holds it already.
    priv fn claim(n: usize, w: handle::RawHandle, s: Signal) -> bool {
        var free: isize = 0
        slot_byte[n] = s as u8
        return __builtin_atomic_cas(
            &slot_fd[n],
            &free,
            w.value + 1,
            false,
            MemoryOrder::AcqRel,
            MemoryOrder::Relaxed,
        )
    }

    priv fn unclaim(n: usize) {
        __builtin_atomic_store(&slot_fd[n], 0, MemoryOrder::Release)
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    prot struct OldActions {
        pub var a: [posix_types::Sigaction; 10]
    }

    // Runs inside the signal: one load and one write(2), errno kept for the
    // code it interrupted. A full pipe drops the byte; one is there already.
    priv fn on_signal(sig: i32) {
        if sig < 0 || (sig as usize) >= SLOTS {
            return
        }

        const fd = __builtin_atomic_load(
            const &slot_fd[sig as usize],
            MemoryOrder::Acquire,
        ) - 1
        if fd < 0 {
            return
        }

        const b     = slot_byte[sig as usize]
        const saved = posix_libc::err()
        unsafe posix_libc::write(fd as i32, (const &b) as unsafe *const void, 1)
        posix_libc::set_err(saved)
    }

    // One byte from the non-blocking read end: poll(2) until it is there.
    priv fn wait_byte(h: handle::RawHandle) panic(FsError!) -> u8 {
        loop {
            var b: u8 = 0
            if unsafe posix_libc::read(
                h.value as i32,
                (unsafe &b) as unsafe *void,
                1,
            ) == 1 {
                return b
            }

            const code = cold::libc_code()
            if code == posix_errno::EAGAIN || code == posix_errno::EWOULDBLOCK {
                var pfd: posix_types::PollFd
                pfd.fd     = h.value as i32
                pfd.events = posix_misc::POLLIN
                // EINTR: read again
                unsafe posix_libc::poll(unsafe &pfd, 1, -1)
            } else if code != posix_errno::EINTR {
                cold::fail_fs(code)
            }
        }
    }

    priv fn watch(s: Signal, w: handle::RawHandle, @inout old: OldActions) panic(SpawnError!) {
        const n? = number(s)
        if n == null {
            panic Unsupported { code: 0 }
        }

        if !claim(n as usize, w, s) {
            cold::fail_spawn_invalid()
        }

        // SA_RESTART: a read the signal cuts short goes on instead of failing
        if unsafe sys_start::sig_install(
            n,
            on_signal,
            posix_misc::SA_RESTART,
            unsafe &old.a[s as u8 as usize],
        ) == -1 {
            const code = cold::libc_code()
            unclaim(n as usize)
            cold::fail_spawn(code)
        }
    }

    // The old action first, then the slot: a handler still running may
    // write one byte to the pipe, which is still open.
    priv fn unwatch(s: Signal, @inout old: OldActions) {
        const n = number(s) ?? 0
        unsafe posix_libc::sigaction(n, unsafe &old.a[s as u8 as usize], &null)
        unclaim(n as usize)
    }
} else if defined!(_WIN32) {
    prot struct OldActions {
        priv var _unused: u8 = 0
    }

    // The console runs this on a thread of its own, one per event: a
    // plain thread, so it may wait. TRUE: handled, FALSE: the next handler
    // (the default ends the process).
    priv fn on_ctrl(ctrl_type: u32) -> i32 {
        var s = Signal::Terminate
        if ctrl_type == win_misc::CTRL_C_EVENT as u32 {
            s = Signal::Interrupt
        } else if ctrl_type == win_misc::CTRL_BREAK_EVENT as u32 {
            s = Signal::Quit
        }

        const w = __builtin_atomic_load(
            const &slot_fd[s as u8 as usize],
            MemoryOrder::Acquire,
        ) - 1
        if w < 0 {
            return 0
        }

        const        b                         = s as u8
        const unsafe *h                        = unsafe (w as usize as win_types::HANDLE)
        var          ov: win_types::OVERLAPPED
        var          n:  u32                   = 0
        if unsafe win::WriteFile(
            h,
            (const &b) as unsafe *const void,
            1,
            unsafe &n,
            unsafe &ov,
        ) == 0
            && cold::win_code() == winerror::ERROR_IO_PENDING as i32 {
            unsafe win::GetOverlappedResult(h, unsafe &ov, unsafe &n, 1)
        }

        // returning would end the process now: the program gets until the
        // OS's own limit to finish
        if s == Signal::Terminate {
            win::Sleep(winbase::INFINITE)
        }

        return 1
    }

    // One byte from the overlapped read end, waited for through its OVERLAPPED.
    priv fn wait_byte(h: handle::RawHandle) panic(FsError!) -> u8 {
        const unsafe *hh                       = unsafe (h.value as usize as win_types::HANDLE)
        var          b:  u8                    = 0
        var          n:  u32                   = 0
        var          ov: win_types::OVERLAPPED
        if unsafe win::ReadFile(
            hh,
            (unsafe &b) as unsafe *void,
            1,
            unsafe &n,
            unsafe &ov,
        ) == 0 {
            if cold::win_code() != winerror::ERROR_IO_PENDING as i32 {
                cold::fs_bool_trap()
            }

            if unsafe win::GetOverlappedResult(hh, unsafe &ov, unsafe &n, 1) == 0 {
                cold::fs_bool_trap()
            }
        }

        return b
    }

    priv fn watch(s: Signal, w: handle::RawHandle, @inout old: OldActions) panic(SpawnError!) {
        if s != Signal::Interrupt && s != Signal::Quit && s != Signal::Terminate {
            panic Unsupported { code: winerror::ERROR_NOT_SUPPORTED as i32 }
        }

        if !claim(s as u8 as usize, w, s) {
            cold::fail_spawn_invalid()
        }

        // the shim holds one handler, so adding it again replaces it; it
        // stays for the process and answers FALSE for a signal no Watch holds
        if unsafe win::SetConsoleCtrlHandler(on_ctrl, 1) == 0 {
            const code = cold::win_code()
            unclaim(s as u8 as usize)
            cold::fail_spawn(code)
        }
    }

    priv fn unwatch(s: Signal, @inout old: OldActions) {
        unclaim(s as u8 as usize)
    }
} else if backend!(uefi, legacy16, legacy, freestanding) {
    prot struct OldActions {
        // bit per Signal value: the ignore flags this Watch cleared
        pub var ignored: u16 = 0
    }

    // One lock for slot_fd, ign_mask and what raise does with them, so a
    // raise never writes to the pipe of a Watch that is already gone.
    priv static table_lock: u32 = 0
    // the signals `ignore` dropped, a bit per Linux number
    priv static ign_mask: u32 = 0
    // counts the raises that wrote a byte; `wait` sleeps on it
    priv static arrivals: u32 = 0

    priv fn bit_of(n: usize) -> u32 {
        return (1 as u32) << n as u32
    }

    priv fn watch(s: Signal, w: handle::RawHandle, @inout old: OldActions) panic(SpawnError!) {
        const n = (number(s) ?? 0) as usize
        sync::lock(&table_lock)
        if !claim(n, w, s) {
            sync::unlock(&table_lock)
            cold::fail_spawn_invalid()
        }

        // a Watch sees the signal even when it was ignored, as on POSIX
        if (ign_mask & bit_of(n)) != 0 {
            old.ignored = old.ignored | ((1 as u16) << (s as u8) as u16)
            ign_mask    = ign_mask & ~bit_of(n)
        }

        sync::unlock(&table_lock)
    }

    priv fn unwatch(s: Signal, @inout old: OldActions) {
        const n = (number(s) ?? 0) as usize
        sync::lock(&table_lock)
        if (old.ignored & ((1 as u16) << (s as u8) as u16)) != 0 {
            ign_mask = ign_mask | bit_of(n)
        }

        unclaim(n)
        sync::unlock(&table_lock)
    }

    // One byte from the pipe: sleep on `arrivals` until a raise writes one.
    // `seen` is read before the pipe, so a raise in between is not missed.
    priv fn wait_byte(h: handle::RawHandle) panic(FsError!) -> u8 {
        loop {
            const seen = __builtin_atomic_load(
                const &arrivals,
                MemoryOrder::Acquire,
            )

            var b:    [u8; 1]
            var view: [u8;]   = b[0..1]
            if standin_pipe::pipe_read(h.value, &view) == 1 {
                return b[0]
            }

            sync::wait(const &arrivals, seen, null)
        }
    }

    priv fn reset_else(s: Signal) panic(SpawnError!) {
        sync::lock(&table_lock)
        ign_mask = ign_mask & ~bit_of((number(s) ?? 0) as usize)
        sync::unlock(&table_lock)
    }

    priv fn ignore_else(s: Signal) panic(SpawnError!) {
        sync::lock(&table_lock)
        ign_mask = ign_mask | bit_of((number(s) ?? 0) as usize)
        sync::unlock(&table_lock)
    }

    priv fn die(sig: SIGNAL, msg: [const u8;]) -> ! {
        __builtin_signal(&msg[0], msg.size(), sig)
    }

    // POSIX's default for a signal nothing watches or ignores: Child and
    // WindowChange are dropped, the rest end the program through the same
    // path a fatal signal takes (the program's @signal_handler, else the
    // crash report).
    priv fn default_action(s: Signal) {
        if s == Signal::Interrupt {
            die(SIGNAL::SIGINT, b"kairo: interrupt (SIGINT)")
        }

        if s == Signal::Quit {
            die(SIGNAL::SIGQUIT, b"kairo: quit (SIGQUIT)")
        }

        if s == Signal::Terminate {
            die(SIGNAL::SIGTERM, b"kairo: terminated (SIGTERM)")
        }

        if s == Signal::Hangup {
            die(SIGNAL::SIGHUP, b"kairo: hangup (SIGHUP)")
        }

        if s == Signal::User1 {
            die(SIGNAL::SIGUSR1, b"kairo: user signal 1 (SIGUSR1)")
        }

        if s == Signal::User2 {
            die(SIGNAL::SIGUSR2, b"kairo: user signal 2 (SIGUSR2)")
        }

        if s == Signal::Pipe {
            die(SIGNAL::SIGPIPE, b"kairo: broken pipe (SIGPIPE)")
        }

        if s == Signal::Alarm {
            die(SIGNAL::SIGALRM, b"kairo: alarm clock (SIGALRM)")
        }
    }

    // Ignored: dropped. Watched: one byte into the Watch's pipe, and the
    // program goes on. Neither: the default action.
    priv fn raise_else(s: Signal) panic(SpawnError!) {
        const n     = (number(s) ?? 0) as usize
        var   taken = false
        sync::lock(&table_lock)
        if (ign_mask & bit_of(n)) != 0 {
            taken = true
        } else {
            const fd = __builtin_atomic_load(
                const &slot_fd[n],
                MemoryOrder::Acquire,
            ) - 1
            if fd >= 0 {
                var one: [u8; 1]
                one[0] = s as u8
                const view: [const u8;] = one[0..1]
                // a full pipe has the byte already
                standin_pipe::pipe_write(fd, view)
                __builtin_atomic_fetch_add(&arrivals, 1, MemoryOrder::Release)
                taken = true
            }
        }

        sync::unlock(&table_lock)
        if taken {
            sync::wake_all(const &arrivals)
        } else {
            default_action(s)
        }
    }
}

// --- the child-exit watch below Linux 5.3 -----------------------------------

eval if defined!(__linux__) {
    priv eval   PIDFD_UNKNOWN: u8 = 0
    priv eval   PIDFD_PRESENT: u8 = 1
    priv eval   PIDFD_ABSENT:  u8 = 2
    priv static pidfd_state:   u8 = 0

    /// Whether this kernel reports a child's end on its pidfd (Linux 5.3,
    /// the release that added pidfd_open, which is what is asked). Below
    /// that, sys::poll sees a child end through SIGCHLD and sys::process
    /// keeps no pidfd. The first answer is kept.
    pub fn pidfd_pollable() -> bool {
        var state = __builtin_atomic_load(
            const &pidfd_state,
            MemoryOrder::Relaxed,
        )

        if state == PIDFD_UNKNOWN {
            const fd = unsafe linux_sys::pidfd_open(
                unsafe linux_sys::getpid() as i32,
                0,
            )

            // EPERM: a seccomp profile older than the call
            if cold::probe_enosys(fd) || cold::probe_eperm(fd) {
                state = PIDFD_ABSENT
            } else {
                state = PIDFD_PRESENT
                if fd >= 0 {
                    unsafe linux_sys::close(fd as i32)
                }
            }

            __builtin_atomic_store(&pidfd_state, state, MemoryOrder::Relaxed)
        }

        return state == PIDFD_PRESENT
    }

    eval if defined!(KAIRO_SYS_TEST) {
        /// Test builds only: from now on the kernel is taken to have no
        /// pollable pidfd (false), or is asked again (true).
        pub fn test_allow_pidfd(allow: bool) {
            __builtin_atomic_store(
                &pidfd_state,
                if allow => PIDFD_UNKNOWN else => PIDFD_ABSENT,
                MemoryOrder::Relaxed,
            )
        }
    }

    // The wake eventfds of the pollers that watch children by pid: the
    // SIGCHLD handler writes to every one, so each such poller wakes on
    // every child's end, with no timer. Each entry is the fd plus one (0:
    // free), set and cleared by compare-and-swap. `chld_busy` counts
    // handlers running: a poller leaving waits for it to reach 0 after
    // clearing its entry, so no handler writes to an fd closed after that.
    priv eval   WAKERS:    usize        = 256
    priv static chld_wake: [isize; 256]
    priv static chld_busy: u32          = 0
    priv static chld_lock: u32          = 0
    priv static chld_on:   bool         = false

    // Runs inside SIGCHLD: an add of 1 to each registered eventfd, errno kept.
    priv fn on_child(sig: i32) {
        __builtin_atomic_fetch_add(&chld_busy, 1, MemoryOrder::Acquire)
        const one: u64 = 1
        for var i: usize = 0; i < WAKERS; ++i {
            const fd = __builtin_atomic_load(
                const &chld_wake[i],
                MemoryOrder::Acquire,
            ) - 1
            if fd >= 0 {
                // raw syscall: no errno to keep; EAGAIN (the count is at its
                // maximum) leaves the poller woken anyway
                unsafe linux_sys::write(
                    fd as i32,
                    (const &one) as unsafe *const void,
                    8,
                )
            }
        }

        __builtin_atomic_fetch_sub(&chld_busy, 1, MemoryOrder::Release)
    }

    /// Adds a poller's wake eventfd to those SIGCHLD writes to, installing
    /// the SIGCHLD handler on the first call (it stays for the process).
    /// sys::poll calls it for a poller's first watch by pid; a Watch that
    /// holds Child already is InvalidInput, as a Watch on Child is after
    /// this. 256 pollers at once at most: one more is OutOfMemory.
    pub fn child_wake_add(fd: i32) panic(SpawnError!) {
        var free: u32 = 0
        while !__builtin_atomic_cas(
            &chld_lock,
            &free,
            1,
            false,
            MemoryOrder::Acquire,
            MemoryOrder::Relaxed,
        ) {
            free = 0
            arch_cpu::pause()
        }

        try {
            if !chld_on {
                const n = posix_misc::SIGCHLD
                // the slot marks SIGCHLD taken; on_child, not on_signal, reads the wakers
                if !claim(
                    n as usize,
                    handle::RawHandle { value: 0x7FFFFFFF },
                    Signal::Child,
                ) {
                    cold::fail_spawn_invalid()
                }

                // SA_NOCLDSTOP: a child that stops or continues has not ended
                if unsafe sys_start::sig_install(
                    n,
                    on_child,
                    posix_misc::SA_RESTART | posix_misc::SA_NOCLDSTOP,
                    &null,
                ) == -1 {
                    const code = cold::libc_code()
                    unclaim(n as usize)
                    cold::fail_spawn(code)
                }

                chld_on = true
            }

            var placed = false
            for var i: usize = 0; i < WAKERS && !placed; ++i {
                var empty: isize = 0
                placed = __builtin_atomic_cas(
                    &chld_wake[i],
                    &empty,
                    (fd as isize) + 1,
                    false,
                    MemoryOrder::AcqRel,
                    MemoryOrder::Relaxed,
                )
            }

            if !placed {
                cold::fail_spawn(posix_errno::ENOMEM)
            }
        } catch e {
            __builtin_atomic_store(&chld_lock, 0, MemoryOrder::Release)
            panic e
        }

        __builtin_atomic_store(&chld_lock, 0, MemoryOrder::Release)
    }

    /// Takes `fd` out again; once this returns no SIGCHLD handler writes
    /// to it, so the caller may close it.
    pub fn child_wake_remove(fd: i32) {
        for var i: usize = 0; i < WAKERS; ++i {
            var held: isize = (fd as isize) + 1
            if __builtin_atomic_cas(
                &chld_wake[i],
                &held,
                0,
                false,
                MemoryOrder::AcqRel,
                MemoryOrder::Relaxed,
            ) {
                break
            }
        }

        while __builtin_atomic_load(const &chld_busy, MemoryOrder::Acquire) != 0 {
            arch_cpu::pause()
        }
    }
}
