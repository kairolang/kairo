/// --- The Kairo Project ------------------------- Lib/sys/osthread.k --- ///
///
///   sys::osthread: OS threads, for the runtime's scheduler. Programs do
///   not name this module: it is what the runtime's own threads run on,
///   not the language's concurrency.
///
///   A thread starts with every signal its creator had blocked still
///   blocked, and nothing else: signals are blocked across the create call
///   and the creator's mask is restored on the new thread before its entry
///   runs, so no signal reaches a thread that has not started. The record
///   that carries the entry across is one small allocation, freed by the
///   new thread before the entry runs.
///
///   POSIX targets use pthreads, Windows CreateThread. UEFI, x86 with no OS
///   and aarch64 and riscv64 on QEMU's virt board use the os layer's
///   scheduler (os::arch::thread). Where the scheduler owns the machine (no
///   firmware, or UEFI after ExitBootServices) threads run on every core
///   (loongarch64 UEFI: the boot core), preempted by each core's 1 kHz
///   timer; before ExitBootServices x86_64 and loongarch64 preempt the boot
///   core through the firmware's timer, and aarch64 and riscv64 switch there
///   when a thread waits, sleeps or yields. Where the scheduler has no switch
///   routine yet (16-bit x86 code) the module is a compile error.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::ctypes::c_char
import builtin::ctypes::c_wchar
import module::cold
import module::error::*
import module::mem
import os::arch::thread as arch_thread
import module::os_str::*

eval if arch_thread::PRESENT {
    import module::standin::clock as standin_clock
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::confname as posix_confname
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::libc as linux_libc
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
}

eval if defined!(__APPLE__) {
    import os::darwin::libc as darwin_libc
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as freebsd_libc
}

eval if defined!(__NetBSD__) {
    import os::netbsd::libc as netbsd_libc
}

eval if defined!(_WIN32) {
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as win_base
}

// A target with no OS whose os layer has no scheduler for its architecture
// yet, or a build without the os layer's runtime; on WASI TIERS's guard
// says why.
eval if !arch_thread::PRESENT
     && !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__wasi__) {
    compile_error!("osthread does not exist here yet: the no-OS scheduler has no switch routine for this architecture with no OS, and needs the os layer's runtime (not --freestanding)")
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32)
     || arch_thread::PRESENT {
    /// A new thread's entry: called once, on the new thread, with `arg`.
    pub type Entry = unsafe fn(unsafe *void)

    // Calls a new thread's entry. No exception may leave it: the caller is the
    // C library's or the system's. A call that may unwind would make every
    // program with a thread link the C++ exception runtime. A compiler that
    // refuses `@unwind(never)` on a type takes the plain call.
    eval if defined!(__kairo_unwind_fn_types__) {
        priv inline fn run_entry(entry: Entry, arg: unsafe *void) unsafe {
            const quiet = entry as @unwind(never) unsafe fn(unsafe *void)
            quiet(arg)
        }
    } else {
        priv inline fn run_entry(entry: Entry, arg: unsafe *void) unsafe {
            entry(arg)
        }
    }

    pub struct Options {
        /// 0: `mem::STACK_SIZE` on a hosted OS (8 MiB), so every thread has
        /// the stack the main thread has whatever the C library's default is;
        /// with no OS, the scheduler's default. Else rounded up to the page
        /// size and to at least `min_stack()` (with no OS, to the runtime's
        /// own grain: 16 bytes in 16-bit code).
        pub var stack_size: usize = 0
    }

    /// A started thread. Moves, never copies. `join` or `detach` consumes it;
    /// one dropped without either is detached.
    pub class Thread {
        // pthread_t or the thread HANDLE, as bits; 0 once consumed
        priv var _value: usize = 0

        priv fn Thread(self, value: usize) {
            self._value = value
        }

        @move
        pub fn Thread(self, other: Self) {
            self._value  = other._value
            other._value = 0
        }

        pub fn op finally(self) {
            if self._value != 0 {
                detach_value(self._value)
            }
        }
    }

    /// Starts a thread that runs `entry(arg)`. Unsafe: `arg` must stay valid
    /// for as long as the entry reads it. OutOfMemory or IoError
    /// ResourceLimit: no memory or no thread left.
    pub fn create(entry: Entry, arg: unsafe *void, opts: Options) unsafe panic(SpawnError!) -> Thread {
        var size = opts.stack_size
        // with no OS the runtime rounds and raises the size itself: 16-bit
        // code's stacks share the 64 KiB under its image, a page each would
        // be four times the smallest
        eval if !arch_thread::PRESENT {
            if size == 0 {
                size = mem::STACK_SIZE
            }

            const page = mem::page_size()
            if size < min_stack() {
                size = min_stack()
            }

            size = (size + page - 1) & ~(page - 1)
        }

        return Thread(create_value(entry, arg, size))
    }

    /// Waits for `t` to end, then frees it. Joining the calling thread is a
    /// bug in the caller and stops the program.
    pub fn join(@move t: Thread) {
        const v = t._value
        t._value = 0
        join_value(v)
    }

    /// Lets `t` run on; it frees itself when it ends.
    pub fn detach(@move t: Thread) {
        const v = t._value
        t._value = 0
        detach_value(v)
    }

    /// The calling thread's id, the number debuggers and `ps` show. Reused
    /// after the thread ends.
    pub fn current_id() -> u64 {
        eval if defined!(__linux__) {
            return unsafe linux_sys::gettid() as u64
        } else if defined!(__APPLE__) {
            var id: u64 = 0
            unsafe darwin_libc::pthread_threadid_np(
                posix_libc::pthread_self(),
                unsafe &id,
            )

            return id
        } else if defined!(__FreeBSD__) {
            return freebsd_libc::thr_self() as u64
        } else if defined!(__NetBSD__) {
            return netbsd_libc::lwp_self() as u64
        } else if defined!(_WIN32) {
            return win::GetCurrentThreadId()
        } else {
            return arch_thread::id()
        }
    }

    /// Gives the CPU to another thread that is ready to run, if any. With no
    /// OS a thread that is alone stays on its core: it does not move to an
    /// idle one.
    pub fn yield_now() {
        eval if defined!(__linux__) {
            unsafe linux_sys::sched_yield()
        } else if defined!(_WIN32) {
            win::SwitchToThread()
        } else if arch_thread::PRESENT {
            arch_thread::yield_now()
        } else {
            posix_libc::sched_yield()
        }
    }

    /// Names the calling thread for debuggers, cut to the OS's limit (15
    /// bytes on Linux, 63 on macOS, 19 on FreeBSD, 31 on NetBSD and with no
    /// OS, where a crash message is all that reads it). A failure is
    /// ignored: the name is a hint.
    pub fn set_name(name: [const u8;]) {
        eval if arch_thread::PRESENT {
            unsafe arch_thread::set_name(
                unsafe (name.data() as unsafe *const u8),
                name.size(),
            )
        } else if defined!(_WIN32) {
            var w = WPath(OsStr::from_bytes(name), true)
            if !w.invalid() {
                // GetCurrentThread's pseudo handle
                unsafe win::SetThreadDescription(
                    unsafe (-2 as isize as usize as win_types::HANDLE),
                    unsafe w.c_ptr(),
                )
            }
        } else {
            var limit: usize = 15
            eval if defined!(__APPLE__) {
                limit = 63
            } else if defined!(__FreeBSD__) {
                limit = 19
            } else if defined!(__NetBSD__) {
                limit = 31
            }

            var cut = name
            if cut.size() > limit {
                cut = name[0..limit]
            }

            var p = CPath(OsStr::from_bytes(cut))
            if p.invalid() {
                return
            }

            eval if defined!(__linux__) {
                unsafe linux_libc::pthread_setname_np(
                    posix_libc::pthread_self(),
                    p.c_ptr(),
                )
            } else if defined!(__APPLE__) {
                unsafe darwin_libc::pthread_setname_np(p.c_ptr())
            } else if defined!(__FreeBSD__) {
                unsafe freebsd_libc::pthread_setname_np(
                    posix_libc::pthread_self(),
                    p.c_ptr(),
                )
            } else if defined!(__NetBSD__) {
                unsafe netbsd_libc::pthread_setname_np(
                    posix_libc::pthread_self(),
                    "%s".c_str(),
                    unsafe (p.c_ptr() as unsafe *void),
                )
            }
        }
    }

    /// The smallest stack `create` gives a thread: the OS's minimum
    /// (PTHREAD_STACK_MIN), at least 64 KiB, rounded up to the page size.
    /// With no OS, the runtime's: 1 KiB in 16-bit code, 64 KiB elsewhere.
    pub fn min_stack() -> usize {
        eval if arch_thread::PRESENT {
            return arch_thread::min_stack()
        } else {
            var least: usize = 65536
            eval if !defined!(_WIN32) {
                const os = posix_libc::sysconf(
                    posix_confname::SC_THREAD_STACK_MIN,
                )

                if os > 0 && os as usize > least {
                    least = os as usize
                }
            }

            const page = mem::page_size()
            return (least + page - 1) & ~(page - 1)
        }
    }

    // --- by hand ----------------------------------------------------------------

    // Whether pthread_create itself blocks every signal across the clone and
    // the new thread puts the creator's mask back before its entry runs: musl
    // does, and glibc from 2.32. glibc's release is the headers' the program
    // is built against: it never runs on an older one. macOS and the BSDs are
    // not known to. Where it is false sys does it itself, so no handler runs
    // on a thread before the thread's own entry.
    eval if defined!(__kairo_env_musl__) || defined!(__kairo_env_musleabi__) || defined!(__kairo_env_musleabihf__)
            || defined!(__kairo_env_muslx32__) || defined!(__kairo_env_muslabin32__) || defined!(__kairo_env_muslabi64__)
            || defined!(__kairo_env_muslf32__) || defined!(__kairo_env_muslsf__) || defined!(__kairo_env_muslwali__) {
        priv eval LIBC_MASKS_CREATE: bool = true
    } else if defined!(__linux__) && (defined!(__kairo_env_gnu__) || defined!(__kairo_env_gnueabi__)
            || defined!(__kairo_env_gnueabihf__) || defined!(__kairo_env_gnux32__) || defined!(__kairo_env_gnuabin32__)
            || defined!(__kairo_env_gnuabi64__) || defined!(__kairo_env_gnuf32__) || defined!(__kairo_env_gnuf64__)
            || defined!(__kairo_env_gnusf__) || defined!(__kairo_env_gnuilp32__) || defined!(__kairo_env_gnut64__)
            || defined!(__kairo_env_gnueabit64__) || defined!(__kairo_env_gnueabihft64__)) {
        priv eval LIBC_MASKS_CREATE: bool = linux_misc::GLIBC > 2
            || (linux_misc::GLIBC == 2 && linux_misc::GLIBC_MINOR >= 32)
    } else {
        priv eval LIBC_MASKS_CREATE: bool = false
    }

    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        // What the new thread reads first: the entry, its argument, and the
        // creator's signal mask to put back where sys blocked it.
        priv struct Start {
            pub var entry: Entry
            pub var arg:   unsafe *void        = &null
            pub var mask:  posix_types::SigSet
        }

        priv fn trampoline(p: unsafe *void) -> unsafe *void {
            var          *s    = unsafe (p as unsafe *Start as *Start)
            const        entry = s->entry
            const unsafe *arg  = s->arg
            eval if !LIBC_MASKS_CREATE {
                var mask = s->mask
                unsafe posix_libc::sigprocmask(
                    posix_misc::SIG_SETMASK,
                    unsafe &mask,
                    &null,
                )
            }

            @destroy s
            unsafe run_entry(entry, arg)
            return &null
        }

        priv fn create_value(entry: Entry, arg: unsafe *void, size: usize) panic(SpawnError!) -> usize {
            var attr: posix_types::PthreadAttr
            unsafe posix_libc::pthread_attr_init(unsafe &attr)
            if size != 0 {
                unsafe posix_libc::pthread_attr_setstacksize(unsafe &attr, size)
            }

            var *s                        = @create Start { entry: entry, arg: arg }
            var th: posix_types::PthreadT
            // pthread_create returns the error number; errno is not set
            var r: i32 = 0
            eval if LIBC_MASKS_CREATE {
                r = unsafe posix_libc::pthread_create(
                    unsafe &th,
                    unsafe &attr,
                    trampoline,
                    unsafe (s as unsafe *Start as unsafe *void),
                )
            } else {
                var all:  posix_types::SigSet
                var prev: posix_types::SigSet
                unsafe posix_libc::sigfillset(unsafe &all)
                unsafe posix_libc::sigprocmask(
                    posix_misc::SIG_SETMASK,
                    unsafe &all,
                    unsafe &prev,
                )

                s->mask = prev
                r = unsafe posix_libc::pthread_create(
                    unsafe &th,
                    unsafe &attr,
                    trampoline,
                    unsafe (s as unsafe *Start as unsafe *void),
                )

                unsafe posix_libc::sigprocmask(
                    posix_misc::SIG_SETMASK,
                    unsafe &prev,
                    &null,
                )
            }

            unsafe posix_libc::pthread_attr_destroy(unsafe &attr)
            if r != 0 {
                @destroy s
                cold::fail_spawn(r)
            }

            return to_bits(th)
        }

        priv fn join_value(v: usize) {
            if unsafe posix_libc::pthread_join(from_bits(v), &null) != 0 {
                crash!("sys::osthread: join failed: the thread is the caller, or was joined or detached already")
            }
        }

        priv fn detach_value(v: usize) {
            posix_libc::pthread_detach(from_bits(v))
        }

        // pthread_t is an integer on Linux and a pointer on the others
        eval if defined!(__linux__) {
            priv inline fn to_bits(th: posix_types::PthreadT) -> usize {
                return th as usize
            }

            priv inline fn from_bits(v: usize) -> posix_types::PthreadT {
                return v as posix_types::PthreadT
            }
        } else {
            priv inline fn to_bits(th: posix_types::PthreadT) -> usize {
                return unsafe (th as usize)
            }

            priv inline fn from_bits(v: usize) -> posix_types::PthreadT {
                return unsafe (v as posix_types::PthreadT)
            }
        }
    }

    eval if arch_thread::PRESENT {
        // The scheduler's thread record, as bits. Its own rounding of the size
        // agrees with create's.
        priv fn create_value(entry: Entry, arg: unsafe *void, size: usize) panic(SpawnError!) -> usize {
            // the scheduler times sleeps and waits on the counter
            standin_clock::require_rate()

            // the firmware left shadow stacks on: a thread's stack has none, so
            // its first return would fault (a state of this machine)
            if arch_thread::shadow_stack() {
                panic Unsupported { code: 0 }
            }

            const unsafe *t = unsafe arch_thread::create(entry, arg, size)
            if t == &null {
                panic OutOfMemory { code: 0 }
            }

            return unsafe (t as usize)
        }

        priv fn join_value(v: usize) {
            unsafe arch_thread::join(unsafe (v as unsafe *void))
        }

        priv fn detach_value(v: usize) {
            unsafe arch_thread::detach(unsafe (v as unsafe *void))
        }
    }

    eval if defined!(_WIN32) {
        // CreateThread's context and the entry. The shim's trampoline reads
        // `ts` before it calls `win_start`, which frees the record first.
        priv struct Start {
            pub var ts:    win_types::THREAD_START
            pub var entry: Entry
            pub var arg:   unsafe *void            = &null
        }

        priv fn win_start(p: unsafe *void) -> u32 {
            var          *s    = unsafe (p as unsafe *Start as *Start)
            const        entry = s->entry
            const unsafe *arg  = s->arg
            @destroy s
            unsafe run_entry(entry, arg)
            return 0
        }

        priv fn create_value(entry: Entry, arg: unsafe *void, size: usize) panic(SpawnError!) -> usize {
            var *s = @create Start { entry: entry, arg: arg }
            s->ts.start = win_start
            s->ts.arg   = unsafe (s as unsafe *Start as unsafe *void)
            var flags: u32 = 0
            if size != 0 {
                flags = win_base::STACK_SIZE_PARAM_IS_A_RESERVATION
            }

            var tid: win_types::DWORD = 0
            const unsafe *h = unsafe win::CreateThread(
                &null,
                size as win_types::SIZE_T,
                unsafe &s->ts,
                flags,
                unsafe &tid,
            )

            if h == &null {
                const code = cold::win_code()
                @destroy s
                cold::fail_spawn(code)
            }

            return unsafe (h as usize)
        }

        priv fn join_value(v: usize) {
            const unsafe *h = unsafe (v as win_types::HANDLE)
            if win::WaitForSingleObject(h, win_base::INFINITE) != win_base::WAIT_OBJECT_0 {
                crash!("sys::osthread: join failed: the handle is not a thread's")
            }

            win::CloseHandle(h)
        }

        priv fn detach_value(v: usize) {
            win::CloseHandle(unsafe (v as win_types::HANDLE))
        }
    }
}
