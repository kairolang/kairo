/// --- The Kairo Project ----------------------------- Lib/sys/sync.k --- ///
///
///   sys::sync: waiting and waking on a 32-bit word, the one thing every
///   lock, condition and event above it needs from the OS. Each target
///   uses its own address wait (futex, __ulock, _umtx_op, WaitOnAddress,
///   memory.atomic.wait32); none keeps a table of waiters in the process.
///   A target whose os layer supplies the runtime (UEFI, x86 with no OS)
///   keeps the table of waiters in its scheduler (os::arch::thread) once a
///   thread exists. Before that, and on WASI without threads or a bare
///   machine, the wait spins on the word with a pause hint: with one thread
///   nothing else can change it, so only an interrupt handler or the
///   deadline ends the wait.
///
///   Written by hand: the generator's directives describe a call that
///   fails, and nothing here fails. A wait returns early on a signal and
///   for no reason at all; the caller reads the word again after every
///   return. Waits are private to the process: a word in memory shared
///   with another process is not woken.
///
///   The calls and their timeout handling follow Rust std's futex code
///   (library/std/src/sys/pal/unix/futex.rs, sys/pal/windows/futex.rs).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import os::arch::cpu as arch_cpu
import os::arch::thread as arch_thread
import module::time

eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}

eval if defined!(__APPLE__) {
    import os::darwin::libc as darwin_libc
    import os::darwin::shim as darwin_shim
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as freebsd_libc
    import os::freebsd::types as freebsd_types
    import os::freebsd::umtx as freebsd_umtx
}

eval if defined!(__NetBSD__) {
    import os::netbsd::libc as netbsd_libc
    import os::netbsd::misc as netbsd_misc
}

eval if defined!(_WIN32) && !defined!(__UEFI__) {
    import os::windows::sys as win
    import os::windows::winbase as win_base
    import os::windows::winerror_error as winerror
}

/// Sleeps while the word at `addr` holds `expected`, for at most
/// `timeout_ns` nanoseconds (null: no limit). Returns false only when the
/// time ran out; true when the word differed at the call, when a wake
/// came, and on a wake with no cause. A bad address stops the program.
pub inline fn wait(addr: *const u32, expected: u32, timeout_ns: u64?) -> bool {
    eval if defined!(__linux__) {
        // an absolute deadline on CLOCK_MONOTONIC, the clock FUTEX_WAIT_BITSET reads
        var ts: linux_types::KernelTimespec
        var at: unsafe *const linux_types::KernelTimespec = &null
        const deadline? = deadline_of(timeout_ns)
        if deadline != null {
            ts.tv_sec  = (deadline / 1000000000) as i64
            ts.tv_nsec = (deadline % 1000000000) as i64
            at         = unsafe &ts
        }

        const r = unsafe linux_sys::futex_wait_bitset(raw(addr), expected, at)
        if r == -(posix_errno::ETIMEDOUT as isize) {
            return false
        }

        if r == -(posix_errno::EFAULT as isize) {
            bad_address()
        }

        return true
    } else if defined!(__APPLE__) {
        const how = darwin_shim::UL_COMPARE_AND_WAIT | darwin_shim::ULF_NO_ERRNO
        eval if defined!(__aarch64__) {
            // __ulock_wait2 is macOS 11, the oldest arm64 release
            var ns: u64 = 0
            if timeout_ns != null {
                ns = max_u64(timeout_ns, 1)
            }

            const r = unsafe darwin_libc::ulock_wait2(
                how,
                unsafe (raw(addr) as unsafe *void),
                expected,
                ns,
                0,
            )

            if r == -posix_errno::ETIMEDOUT {
                return false
            }

            if r == -posix_errno::EFAULT {
                bad_address()
            }

            return true
        } else {
            // __ulock_wait counts in whole microseconds, 0 meaning no limit: a
            // longer timeout is cut, and its end reported as a wake, not a time-out
            var us: u32 = 0
            var cut     = false
            if timeout_ns != null {
                const want = (timeout_ns + 999) / 1000
                if want > 0xFFFFFFFF {
                    us  = 0xFFFFFFFF
                    cut = true
                } else {
                    us = max_u64(want, 1) as u32
                }
            }

            const r = unsafe darwin_libc::ulock_wait(
                how,
                unsafe (raw(addr) as unsafe *void),
                expected,
                us,
            )

            if r == -posix_errno::ETIMEDOUT {
                return cut
            }

            if r == -posix_errno::EFAULT {
                bad_address()
            }

            return true
        }
    } else if defined!(__FreeBSD__) {
        var   t:        freebsd_types::UmtxTime
        var   size:     usize                   = 0
        var   at:       unsafe *void            = &null
        const deadline?                         = deadline_of(timeout_ns)
        if deadline != null {
            t._timeout.tv_sec  = (deadline / 1000000000) as i64
            t._timeout.tv_nsec = (deadline % 1000000000) as i64
            t._flags           = freebsd_umtx::UMTX_ABSTIME as u32
            t._clockid         = posix_misc::CLOCK_MONOTONIC as u32
            size               = sizeof freebsd_types::UmtxTime
            at                 = unsafe (&t as unsafe *void)
        }

        // the timeout's size goes in uaddr, as an integer
        if unsafe freebsd_libc::umtx_op(
            unsafe (raw(addr) as unsafe *void),
            freebsd_umtx::UMTX_OP_WAIT_UINT_PRIVATE,
            expected,
            unsafe (size as unsafe *void),
            at,
        ) == -1 {
            const code = posix_libc::err()
            if code == posix_errno::ETIMEDOUT {
                return false
            }

            if code == posix_errno::EFAULT {
                bad_address()
            }
        }

        return true
    } else if defined!(__NetBSD__) {
        // FUTEX_WAIT's timeout is relative, on CLOCK_MONOTONIC
        var ts: posix_types::Timespec
        var at: unsafe *const posix_types::Timespec = &null
        if timeout_ns != null {
            ts.tv_sec  = (timeout_ns / 1000000000) as i64
            ts.tv_nsec = (timeout_ns % 1000000000) as i64
            at         = unsafe &ts
        }

        if unsafe netbsd_libc::futex(
            unsafe (raw(addr) as unsafe *i32),
            netbsd_misc::FUTEX_WAIT | netbsd_misc::FUTEX_PRIVATE_FLAG,
            expected as i32,
            at,
            &null,
            0,
            0,
        ) == -1 {
            const code = posix_libc::err()
            if code == posix_errno::ETIMEDOUT {
                return false
            }

            if code == posix_errno::EFAULT {
                bad_address()
            }
        }

        return true
    } else if defined!(__UEFI__) {
        return standin_wait(addr, expected, timeout_ns)
    } else if defined!(_WIN32) {
        // whole milliseconds, rounded up; past INFINITE - 1 there is no limit
        var ms = win_base::INFINITE
        if timeout_ns != null {
            const want = (timeout_ns + 999999) / 1000000
            if want < (win_base::INFINITE as u64) {
                ms = want as u32
            }
        }

        var seen = expected
        if unsafe win::WaitOnAddress(
            unsafe (raw(addr) as unsafe *void),
            unsafe (&seen as unsafe *void),
            4,
            ms,
        ) == 0 {
            return win::GetLastError() != winerror::ERROR_TIMEOUT
        }

        return true
    } else if defined!(__wasi__) && defined!(__wasm_atomics__) {
        var ns: i64 = -1
        if timeout_ns != null && timeout_ns < 0x7FFFFFFFFFFFFFFF {
            ns = timeout_ns as i64
        }

        return unsafe arch_cpu::wait32(raw(addr), expected, ns) != 2
    } else {
        return standin_wait(addr, expected, timeout_ns)
    }
}

/// Wakes one thread waiting on `addr`, if one is.
pub inline fn wake_one(addr: *const u32) {
    wake(addr, false)
}

/// Wakes every thread waiting on `addr`.
pub inline fn wake_all(addr: *const u32) {
    wake(addr, true)
}

// sys's own lock on one word: 0 free, 1 held, 2 held with a thread
// waiting. Rust std's futex mutex (library/std/src/sys/sync/mutex/
// futex.rs), after Drepper's "Futexes Are Tricky", mutex 2.
prot fn lock(word: *u32) {
    var free: u32 = 0
    if !__builtin_atomic_cas(
        word,
        &free,
        1,
        false,
        MemoryOrder::Acquire,
        MemoryOrder::Relaxed,
    ) {
        lock_contended(word)
    }
}

prot fn unlock(word: *u32) {
    if __builtin_atomic_exchange(word, 0, MemoryOrder::Release) == 2 {
        wake_one(word)
    }
}

/// Holds sync's lock on `word` from its making to its end, a panic
/// leaving the scope included: `var held = sync::Hold(&word)`. With `skip`
/// it takes no lock and releases none: for the owner of a crash, whose
/// output must not wait on a lock that a thread now parked for good may hold.
prot class Hold {
    priv var _word: unsafe *u32 = &null

    pub fn Hold(self, word: *u32) {
        self._word = unsafe raw(word)
        lock(word)
    }

    pub fn Hold(self, word: *u32, skip: bool) {
        if !skip {
            self._word = unsafe raw(word)
            lock(word)
        }
    }

    @copy fn Hold(self, const other: Self) = delete

    pub fn op finally(self) {
        if self._word != &null {
            unlock(unsafe (self._word as *u32))
        }
    }
}

// spins before a waiter sleeps: a holder keeps the lock briefly
priv eval LOCK_SPINS: u32 = 100

@cold_path @no_inline
priv fn lock_contended(word: *u32) {
    var state = lock_spin(word)
    if state == 0 {
        var free: u32 = 0
        if __builtin_atomic_cas(
            word,
            &free,
            1,
            false,
            MemoryOrder::Acquire,
            MemoryOrder::Relaxed,
        ) {
            return
        }

        state = free
    }

    loop {
        // 2, not 1: whoever lets go cannot tell whether anyone else waits
        if state != 2 && __builtin_atomic_exchange(word, 2, MemoryOrder::Acquire) == 0 {
            return
        }

        wait(word, 2, null)
        state = lock_spin(word)
    }
}

// the word once it is not 1, or after LOCK_SPINS reads of 1
priv fn lock_spin(word: *u32) -> u32 {
    var left = LOCK_SPINS
    loop {
        const state = __builtin_atomic_load(word, MemoryOrder::Relaxed)
        if state != 1 || left == 0 {
            return state
        }

        arch_cpu::pause()
        left -= 1
    }
}

// --- by hand ----------------------------------------------------------------

// the address as the OS calls take it; they only compare and read the word
priv inline fn raw(addr: *const u32) -> unsafe *u32 {
    const n: *const u32? = addr
    return unsafe (n as unsafe *const u32 as unsafe *u32)
}

priv inline fn max_u64(a: u64, b: u64) -> u64 {
    if a > b {
        return a
    }

    return b
}

@cold_path @no_inline
priv fn bad_address() {
    crash!("sys::sync: a wait was given an address outside the program")
}

// The monotonic time `timeout_ns` from now, or null for no limit; a sum
// past the clock's range is no limit too.
priv inline fn deadline_of(timeout_ns: u64?) -> u64? {
    if timeout_ns == null {
        return null
    }

    const now = time::monotonic_ns()
    if timeout_ns > 0xFFFFFFFFFFFFFFFF - now {
        return null
    }

    return now + timeout_ns
}

// The wait of a target where nothing else runs while this does: an
// interrupt handler is the only thing that can change the word.
priv fn spin_wait(addr: *const u32, expected: u32, timeout_ns: u64?) -> bool {
    const deadline? = deadline_of(timeout_ns)
    loop {
        if __builtin_atomic_load(addr, MemoryOrder::Acquire) != expected {
            return true
        }

        if deadline != null && time::monotonic_ns() >= deadline {
            return false
        }

        arch_cpu::pause()
    }
}

// The wait of a target with no OS: the scheduler's table of waiters once a
// thread exists (os::arch::thread), else the spin.
priv fn standin_wait(addr: *const u32, expected: u32, timeout_ns: u64?) -> bool {
    eval if arch_thread::PRESENT {
        if arch_thread::started() {
            var t: u64 = 0
            if timeout_ns != null {
                t = timeout_ns
            }

            return unsafe arch_thread::wait(
                raw(addr),
                expected,
                t,
                timeout_ns != null,
            )
        }
    }

    return spin_wait(addr, expected, timeout_ns)
}

// Its wake: a spinning waiter sees the word change by itself.
priv fn standin_wake(addr: *const u32, all: bool) {
    eval if arch_thread::PRESENT {
        unsafe arch_thread::wake(raw(addr), all)
    }
}

priv inline fn wake(addr: *const u32, all: bool) {
    eval if defined!(__linux__) {
        var count: i32 = 1
        if all {
            count = 0x7FFFFFFF
        }

        unsafe linux_sys::futex_wake(raw(addr), count)
    } else if defined!(__APPLE__) {
        var how = darwin_shim::UL_COMPARE_AND_WAIT | darwin_shim::ULF_NO_ERRNO
        if all {
            how = how | darwin_shim::ULF_WAKE_ALL
        }

        // -ENOENT: nobody waits; a wake cut short by a signal is made again
        while unsafe darwin_libc::ulock_wake(
            how,
            unsafe (raw(addr) as unsafe *void),
            0,
        ) == -posix_errno::EINTR { }
    } else if defined!(__FreeBSD__) {
        var count: u64 = 1
        if all {
            count = 0x7FFFFFFF
        }

        unsafe freebsd_libc::umtx_op(
            unsafe (raw(addr) as unsafe *void),
            freebsd_umtx::UMTX_OP_WAKE_PRIVATE,
            count,
            &null,
            &null,
        )
    } else if defined!(__NetBSD__) {
        var count: i32 = 1
        if all {
            count = 0x7FFFFFFF
        }

        unsafe netbsd_libc::futex(
            unsafe (raw(addr) as unsafe *i32),
            netbsd_misc::FUTEX_WAKE | netbsd_misc::FUTEX_PRIVATE_FLAG,
            count,
            &null,
            &null,
            0,
            0,
        )
    } else if defined!(__UEFI__) {
        standin_wake(addr, all)
    } else if defined!(_WIN32) {
        if all {
            unsafe win::WakeByAddressAll(unsafe (raw(addr) as unsafe *void))
        } else {
            unsafe win::WakeByAddressSingle(unsafe (raw(addr) as unsafe *void))
        }
    } else if defined!(__wasi__) && defined!(__wasm_atomics__) {
        var count: u32 = 1
        if all {
            count = 0xFFFFFFFF
        }

        unsafe arch_cpu::notify(raw(addr), count)
    } else {
        standin_wake(addr, all)
    }
}
