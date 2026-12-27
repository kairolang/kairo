/// --- The Kairo Project ----------------------------- Lib/sys/time.k --- ///
///
///   sys::time: the monotonic clock, the wall clock, and sleeping. Nothing
///   here raises: a clock that cannot be read stops the program, since a
///   correct program on a working host never sees it.
///
///   Whether the monotonic clock advances while the machine sleeps differs
///   by OS: it stops on Linux and macOS and keeps counting on Windows.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as bsd_libc
    import os::freebsd::misc as bsd_misc
}

eval if defined!(__NetBSD__) {
    import os::netbsd::libc as bsd_libc
    import os::netbsd::misc as bsd_misc
}

eval if defined!(_WIN32) {
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winnt_misc as winnt
}

eval if defined!(__wasi__) {
    import os::wasi::api as wasi
    import os::wasi::wasip1 as wasip1
}

/// Nanoseconds on the monotonic clock since an arbitrary start. Never goes
/// backwards.
//@ darwin:  clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
//@ posix:   clock_gettime(CLOCK_MONOTONIC, out ts) => timespec_ns(ts.tv_sec, ts.tv_nsec) as u64
//@ windows: QueryPerformanceCounter(out c) => qpc_ns(c.QuadPart)
//@ wasi:    clock_time_get(CLOCKID_MONOTONIC, 1, out)
//@ else:    counter_ns()
//@ on any => crash
pub inline fn monotonic_ns() -> u64

/// Nanoseconds since 1970-01-01 UTC on the wall clock, which can be set
/// and so can go backwards. With no OS the machine's clock is read once, at
/// the first use, and the monotonic clock goes on from there: the firmware's
/// clock on UEFI, the CMOS clock on a PC without it. Any other board states
/// the time with `sys::standin::clock::set_wall_ns`, and a clock that keeps
/// local time its zone with `set_wall_zone`. The result is null where the
/// date is not known: the machine has no clock, or its battery was flat, and
/// the program did not state the time. With an OS (Linux, macOS, Windows,
/// FreeBSD, NetBSD) and on WASI it is never null
//@ posix:   clock_gettime(CLOCK_REALTIME, out ts) => timespec_ns(ts.tv_sec, ts.tv_nsec)
//@ windows: GetSystemTimePreciseAsFileTime(out ft) => filetime_ns(ft.dwLowDateTime, ft.dwHighDateTime)
//@ wasi:    clock_time_get(CLOCKID_REALTIME, 1, out t) => t as i64
//@ else:    hand
//@ on any => crash
pub inline fn wall_ns() -> i64?

/// Returns once `monotonic_ns()` has reached `deadline`. An interrupted
/// sleep goes back to sleep. With no OS the thread sleeps in the os layer's
/// scheduler once threads exist, and spins before that.
//@ posix, windows, wasi: hand
//@ else:    wait_until(deadline)
pub fn sleep_until(deadline: u64)

/// Sleeps for at least `ns` nanoseconds.
pub fn sleep_ns(ns: u64) {
    sleep_until(monotonic_ns() + ns)
}

// --- by hand ----------------------------------------------------------------

// A timespec as nanoseconds. Its fields are narrower than 64 bits on some targets:
// passing them here widens them.
priv inline fn timespec_ns(sec: i64, nsec: i64) -> i64 {
    return sec * 1000000000 + nsec
}

eval if backend!(uefi, legacy16, legacy, freestanding) {
    priv inline fn wall_ns_else() -> i64? {
        return standin_clock::wall_clock_ns()
    }
}

eval if defined!(__linux__) {
    priv fn sleep_until_posix(deadline: u64) {
        var ts: linux_types::KernelTimespec
        ts.tv_sec  = (deadline / 1000000000) as i64
        ts.tv_nsec = (deadline % 1000000000) as i64
        loop {
            // an absolute deadline: an interrupted call is simply made again
            const r = unsafe linux_sys::clock_nanosleep(
                posix_misc::CLOCK_MONOTONIC,
                linux_misc::TIMER_ABSTIME,
                unsafe &ts,
                &null,
            )

            if (r as usize) < cold::ERR_MIN {
                return
            }

            if !cold::interrupted_neg(r) {
                crash!(f"time::sleep_until: clock_nanosleep failed ({-r})")
            }
        }
    }
} else if defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn sleep_until_posix(deadline: u64) {
        var ts: posix_types::Timespec
        ts.tv_sec  = (deadline / 1000000000) as i64
        ts.tv_nsec = (deadline % 1000000000) as i64
        loop {
            const r = unsafe bsd_libc::clock_nanosleep(
                posix_misc::CLOCK_MONOTONIC,
                bsd_misc::TIMER_ABSTIME,
                unsafe &ts,
                &null,
            )

            if r == 0 {
                return
            }

            if r != posix_errno::EINTR {
                crash!(f"time::sleep_until: clock_nanosleep failed ({r})")
            }
        }
    }
} else if defined!(__APPLE__) {
    // macOS has no absolute sleep on its monotonic clock: sleep for what is
    // left, and look at the clock again after each wake.
    priv fn sleep_until_posix(deadline: u64) {
        loop {
            const now = monotonic_ns()
            if now >= deadline {
                return
            }

            const left                       = deadline - now
            var   ts:  posix_types::Timespec
            ts.tv_sec  = (left / 1000000000) as i64
            ts.tv_nsec = (left % 1000000000) as i64
            unsafe posix_libc::nanosleep(unsafe &ts, &null)
        }
    }
}

eval if defined!(_WIN32) {
    // ticks per second of the performance counter; fixed from boot, read once
    priv static qpc_hz: u64 = 0

    priv fn qpc_ns(ticks: i64) -> u64 {
        @unlikely
        if qpc_hz == 0 {
            var f: win_types::LARGE_INTEGER
            unsafe win::QueryPerformanceFrequency(unsafe &f)
            qpc_hz = f.QuadPart as u64
        }

        const t = ticks as u64
        // whole seconds and the rest apart: t * 1e9 overflows 64 bits within hours
        return (t / qpc_hz) * 1000000000 + ((t % qpc_hz) * 1000000000) / qpc_hz
    }

    // A FILETIME counts 100 ns steps from 1601-01-01.
    priv fn filetime_ns(lo: u32, hi: u32) -> i64 {
        const steps = (((hi as u64) << 32) | (lo as u64)) as i64
        return (steps - 116444736000000000) * 100
    }

    priv fn sleep_until_windows(deadline: u64) {
        loop {
            const now = monotonic_ns()
            if now >= deadline {
                return
            }

            const left = deadline - now
            // a high-resolution timer where Windows has one (10 1803); else whole milliseconds
            const unsafe *timer = unsafe win::CreateWaitableTimerExW(
                &null,
                &null,
                win_misc::CREATE_WAITABLE_TIMER_HIGH_RESOLUTION,
                winnt::TIMER_ALL_ACCESS,
            )

            if timer != &null {
                var due: win_types::LARGE_INTEGER
                // negative: relative, in 100 ns steps, rounded up
                due.QuadPart = -(((left + 99) / 100) as i64)
                if unsafe win::SetWaitableTimer(timer, unsafe &due, 0, 0) != 0 {
                    unsafe win::WaitForSingleObject(timer, winbase::INFINITE)
                }

                unsafe win::CloseHandle(timer)
            } else {
                unsafe win::Sleep(((left + 999999) / 1000000) as u32)
            }
        }
    }
}

eval if defined!(__wasi__) {
    priv fn sleep_until_wasi(deadline: u64) {
        loop {
            if monotonic_ns() >= deadline {
                return
            }

            var sub: wasi::Subscription
            var ev:  wasi::Event
            var n:   u32                = 0
            sub.userdata            = 0
            sub.u.tag               = wasip1::EVENTTYPE_CLOCK as u8
            sub.u.u.clock.id        = wasip1::CLOCKID_MONOTONIC
            sub.u.u.clock.timeout   = deadline
            sub.u.u.clock.precision = 1
            sub.u.u.clock.flags     = wasip1::SUBCLOCKFLAGS_SUBSCRIPTION_CLOCK_ABSTIME as u16
            const r = unsafe wasi::poll_oneoff(
                unsafe &sub,
                unsafe &ev,
                1,
                unsafe &n,
            )

            if r != 0 && !cold::interrupted_ret(r) {
                crash!(f"time::sleep_until: poll_oneoff failed ({r})")
            }
        }
    }
}
