/// --- The Kairo Project ----------------------- Lib/os/arch/thread.k --- ///
///
///   os::arch::thread: the scheduler of a target whose os layer supplies the
///   runtime (UEFI, x86 with no OS, 16-bit code included;
///   include/thread_rt.c), which sys::osthread, sys::sync and sys::time stand
///   on there. Threads share the boot core: on x86 with no firmware a 1 kHz
///   timer preempts them (16-bit code: the BIOS's 18.2 Hz one), under UEFI a
///   thread runs until it waits, sleeps, yields or ends (x86_64 and
///   loongarch64 UEFI preempt it through the firmware's timer). `PRESENT`
///   says whether the target has it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__KAIRO_SYSTEM_STATIC_HEAP__)
     && (defined!(__x86_64__) || defined!(__i386__) || defined!(__aarch64__) || defined!(__riscv)
         || (defined!(__loongarch64) && defined!(__UEFI__))) {
    ffi "c++" import "../include/thread.hh" as c

    /// The scheduler is linked on this target.
    pub eval PRESENT: bool = true

    /// Starts `entry(arg)` on a new thread with a stack of at least `stack`
    /// bytes (0: the default, 128 KiB; else at least `min_stack()`, rounded
    /// to 4 KiB; in 16-bit code 2 KiB, 1 KiB and 16 bytes). Null when the
    /// thread's memory cannot be had. The first call starts the scheduler.
    pub inline fn create(entry: unsafe fn(unsafe *void),
                         arg:   unsafe *void,
                         stack: usize) unsafe -> unsafe *void {
        return c::os_thread_create(entry, arg, stack)
    }

    /// Waits for the thread to end, then drops the handle. Joining the
    /// calling thread stops the program.
    pub inline fn join(t: unsafe *void) unsafe {
        c::os_thread_join(t)
    }

    /// Drops the handle; the thread's memory is freed when it ends.
    pub inline fn detach(t: unsafe *void) unsafe {
        c::os_thread_detach(t)
    }

    /// The calling thread's id: 1 for the main thread, never reused.
    pub inline fn id() -> u64 {
        return c::os_thread_id()
    }

    /// Runs another ready thread, if there is one. A thread that is alone
    /// stays on its core: it does not move to an idle one.
    pub inline fn yield_now() {
        c::os_thread_yield()
    }

    /// Keeps up to 31 bytes of `name` for the calling thread.
    pub inline fn set_name(name: unsafe *const u8, len: usize) unsafe {
        c::os_thread_set_name(name, len)
    }

    /// The smallest stack `create` gives: 64 KiB.
    pub inline fn min_stack() -> usize {
        return c::os_thread_min_stack()
    }

    /// Blocks the calling thread for at least `ns` nanoseconds. In 16-bit
    /// code before the first `create` there is no scheduler to block in and
    /// it returns at once: sys::time spins on the counter there.
    pub inline fn sleep_ns(ns: u64) {
        c::os_thread_sleep_ns(ns)
    }

    /// Blocks while `*addr == expected`, at most `timeout_ns` when
    /// `has_timeout`. False when the timeout passed; it may also return for
    /// no reason, and the caller reads the word again.
    pub inline fn wait(addr:        unsafe *const u32,
                       expected:    u32,
                       timeout_ns:  u64,
                       has_timeout: bool) unsafe -> bool {
        return c::os_thread_wait(addr, expected, timeout_ns, has_timeout as i32) != 0
    }

    /// Wakes one thread waiting on `addr`, or all of them.
    pub inline fn wake(addr: unsafe *const u32, all: bool) unsafe {
        c::os_thread_wake(addr, all as i32)
    }

    /// Whether a thread was ever created: before that, nothing but an
    /// interrupt handler can change a word a wait reads.
    pub inline fn started() -> bool {
        return c::os_thread_started() != 0
    }

    /// Whether the calling thread owns a crash in progress. Its output must
    /// not wait on a lock: the thread that holds one may be parked for good.
    pub inline fn crash_mine() -> bool {
        return c::os_crash_mine() != 0
    }

    /// Whether the boot core runs with shadow stacks, which a thread's own
    /// stack does not have: `create` cannot be used then.
    pub inline fn shadow_stack() -> bool {
        return c::os_thread_shadow_stack() != 0
    }

    /// Measures the processor counter's rate in Hz over 10 ms, against PIT
    /// channel 2 on x86 (after ExitBootServices too) or the firmware's Stall;
    /// aarch64 reads CNTFRQ_EL0. 0 when nothing can time it.
    pub inline fn measure_hz() -> u64 {
        return c::os_thread_measure_hz()
    }

    /// Hands the scheduler the counter's rate; sys::standin::clock is the
    /// one source of it, and the first create needs it.
    pub inline fn set_counter_hz(hz: u64) {
        c::os_thread_set_counter_hz(hz)
    }

    /// `measure_hz` is there.
    pub eval MEASURES_HZ: bool = true
} else if (defined!(__x86_64__) || defined!(__i386__)) && (defined!(__UEFI__) || !(defined!(__unix__) || defined!(_WIN32) || defined!(__APPLE__))) {
    // x86 with no OS and no scheduler (16-bit code, --freestanding): the os
    // layer's runtime still times the counter
    ffi "c++" import "../include/thread.hh" as c

    /// The scheduler is not linked on this target.
    pub eval PRESENT: bool = false

    /// `measure_hz` is there.
    pub eval MEASURES_HZ: bool = true

    /// The processor counter's rate in Hz: what CPUID reports, else measured
    /// over 10 ms against PIT channel 2, then with no firmware the HPET and
    /// the ACPI PM timer. 0 when nothing can time it.
    pub inline fn measure_hz() -> u64 {
        return c::os_x86_measure_hz()
    }

    /// Without the scheduler one thread runs: no other holds a lock
    pub inline fn crash_mine() -> bool {
        return false
    }
} else {
    /// The scheduler is not linked on this target.
    pub eval PRESENT: bool = false

    /// `measure_hz` is not there.
    pub eval MEASURES_HZ: bool = false

    /// Without the scheduler one thread runs: no other holds a lock.
    pub inline fn crash_mine() -> bool {
        return false
    }
}
