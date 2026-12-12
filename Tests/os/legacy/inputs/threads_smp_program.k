// Shared by the multi-core thread run tests of Tests/os/legacy and
// Tests/os/uefi (no RUN line): sys::osthread and sys::sync on the os layer's
// scheduler over every core the machine has. inputs/threads_smp.c names the
// core a thread runs on as the processor reports it. -D picks the case; each
// prints its lines through the runtime's console and "smp: done", then a
// UEFI image powers the machine off and a BIOS one halts.
//   SPREAD   32 threads each do 50 rounds of work and note the core of each
//            round: every core runs some, and all the work is done
//   MUTEX    a mutex and a condition variable built on sys::sync's wait and
//            wake: 4 producers and 4 consumers pass 20000 items through a
//            queue of 4, and 4 more threads add 20000 each to a counter
//            under the mutex
//   FWCALL   (UEFI) threads on every core print through the runtime's
//            console, a firmware call, which runs on the boot core
//   ABORT    (UEFI) 4 threads spin while another waits until it runs on a core other than the
//            boot core and crashes, with the default handler: the report
//            comes from the boot core, the image exits with EFI_ABORTED
//            and the firmware, its cores back, goes on to its next boot
//            option
//   EBS      (UEFI) threads count on every core while main calls
//            ExitBootServices; every thread finishes, the cores started
//            again count after it

import sys::error::*
import sys::osthread
import sys::sync

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var seen:    [u32; 64]
var work:    [u32; 64]
var boot_id: u32       = 0

fn note_core() {
    const id = unsafe threads_apic_id()
    if id < 64 {
        __builtin_atomic_fetch_add(&seen[id as usize], 1, MemoryOrder::Relaxed)
    }
}

fn cores_seen() -> u32 {
    var n: u32 = 0
    for var i: usize = 0; i < 64; ++i {
        if __builtin_atomic_load(const &seen[i], MemoryOrder::Relaxed) != 0 {
            n += 1
        }
    }

    return n
}

fn spread(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var r: u32 = 0; r < 50; ++r {
        note_core()
        for var j: u32 = 0; j < 2000; ++j {
            __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
        }
    }
}

fn work_sum() -> u64 {
    var s: u64 = 0
    for var i: usize = 0; i < 64; ++i {
        s += __builtin_atomic_load(const &work[i], MemoryOrder::Relaxed) as u64
    }

    return s
}

// --- MUTEX: Drepper's three-state mutex and a sequence condition variable

var lock_word: u32      = 0
var cv_seq:    u32      = 0
var plain:     u64      = 0
var ring:      [u64; 4]
var head:      u32      = 0
var count:     u32      = 0
var taken:     u32      = 0
var taken_sum: u64      = 0

fn lock() {
    var c: u32 = 0
    if __builtin_atomic_cas(
        &lock_word,
        &c,
        1,
        false,
        MemoryOrder::Acquire,
        MemoryOrder::Relaxed,
    ) {
        return
    }

    if c != 2 {
        c = __builtin_atomic_exchange(&lock_word, 2, MemoryOrder::Acquire)
    }

    while c != 0 {
        sync::wait(const &lock_word, 2, null)
        c = __builtin_atomic_exchange(&lock_word, 2, MemoryOrder::Acquire)
    }
}

fn unlock() {
    if __builtin_atomic_fetch_sub(&lock_word, 1, MemoryOrder::Release) != 1 {
        __builtin_atomic_store(&lock_word, 0, MemoryOrder::Release)
        sync::wake_one(const &lock_word)
    }
}

// with the mutex held: releases it, waits for a notify, takes it again
fn cv_wait() {
    const s = __builtin_atomic_load(const &cv_seq, MemoryOrder::Relaxed)
    unlock()
    sync::wait(const &cv_seq, s, null)
    lock()
}

fn cv_notify_all() {
    __builtin_atomic_fetch_add(&cv_seq, 1, MemoryOrder::Release)
    sync::wake_all(const &cv_seq)
}

fn producer(arg: unsafe *void) {
    const k = unsafe (arg as usize) as u64
    for var i: u64 = 0; i < 5000; ++i {
        lock()
        while count == 4 {
            cv_wait()
        }

        ring[((head + count) % 4) as usize] = k * 100000 + i
        count += 1
        plain += 1
        cv_notify_all()
        unlock()
    }
}

fn consumer(arg: unsafe *void) {
    while true {
        lock()
        while count == 0 && taken < 20000 {
            cv_wait()
        }

        if count == 0 {
            unlock()
            return
        }

        taken_sum += ring[head as usize]
        head = (head + 1) % 4
        count -= 1
        taken += 1
        plain += 1
        cv_notify_all()
        unlock()
    }
}

fn adder(arg: unsafe *void) {
    for var i: u32 = 0; i < 20000; ++i {
        lock()
        plain += 1
        unlock()
    }
}

// --- FWCALL

fn printer(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var r: u32 = 0; r < 4; ++r {
        note_core()
        say(f"smp fwcall: thread {k} line {r}")
        for var j: u32 = 0; j < 20000; ++j {
            __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
        }
    }
}

// --- ABORT

fn spinner(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    while true {
        __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
    }
}

fn crasher(arg: unsafe *void) {
    while unsafe threads_apic_id() == boot_id {
        osthread::yield_now()
    }

    crash!("smp abort: crashed on a secondary core")
}

// --- EBS

var ebs_done: u32       = 0
var after:    [u32; 64]

fn counter(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var r: u32 = 0; r < 400; ++r {
        if __builtin_atomic_load(const &ebs_done, MemoryOrder::Acquire) != 0 {
            const id = unsafe threads_apic_id()
            if id < 64 {
                __builtin_atomic_fetch_add(
                    &after[id as usize],
                    1,
                    MemoryOrder::Relaxed,
                )
            }
        } else {
            note_core()
        }

        for var j: u32 = 0; j < 2000; ++j {
            __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
        }

        osthread::yield_now()
    }
}

eval if defined!(__UEFI__) {
    import os::uefi::image as uefi_image
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

fn join_all(@inout ts: [osthread::Thread]) {
    while ts.size() > 0 {
        var t? = ts.pop()
        if t != null {
            osthread::join(t)
        }
    }
}

fn run() panic(SpawnError!) {
    boot_id = unsafe threads_apic_id()
    eval if defined!(SPREAD) {
        var ts: [osthread::Thread]
        for var k: usize = 0; k < 32; ++k {
            ts.push(
                unsafe osthread::create(
                    spread,
                    unsafe (k as unsafe *void),
                    osthread::Options {},
                ),
            )
        }

        join_all(&ts)

        say(f"smp spread: cores {cores_seen()}, work {work_sum()}")
    }

    eval if defined!(MUTEX) {
        var ts: [osthread::Thread]
        for var k: usize = 0; k < 4; ++k {
            ts.push(
                unsafe osthread::create(
                    producer,
                    unsafe (k as unsafe *void),
                    osthread::Options {},
                ),
            )

            ts.push(
                unsafe osthread::create(consumer, &null, osthread::Options {}),
            )

            ts.push(unsafe osthread::create(adder, &null, osthread::Options {}))
        }

        join_all(&ts)

        say(f"smp mutex: taken {taken}, sum {taken_sum}, counter {plain}")
    }

    eval if defined!(FWCALL) {
        var ts: [osthread::Thread]
        for var k: usize = 0; k < 8; ++k {
            ts.push(
                unsafe osthread::create(
                    printer,
                    unsafe (k as unsafe *void),
                    osthread::Options {},
                ),
            )
        }

        join_all(&ts)

        say(f"smp fwcall: cores {cores_seen()}, work {work_sum()}")
    }

    eval if defined!(ABORT) {
        var ts: [osthread::Thread]
        for var k: usize = 0; k < 4; ++k {
            ts.push(
                unsafe osthread::create(
                    spinner,
                    unsafe (k as unsafe *void),
                    osthread::Options {},
                ),
            )
        }

        ts.push(unsafe osthread::create(crasher, &null, osthread::Options {}))
        join_all(&ts)
    }

    eval if defined!(EBS) {
        eval if defined!(__UEFI__) {
            var ts: [osthread::Thread]
            for var k: usize = 0; k < 8; ++k {
                ts.push(
                    unsafe osthread::create(
                        counter,
                        unsafe (k as unsafe *void),
                        osthread::Options {},
                    ),
                )
            }

            // the threads have run on the lent cores before the exit
            while work_sum() < 8 * 2000 * 20 {
                osthread::yield_now()
            }

            const before = cores_seen()
            const st     = uefi_image::exit_boot_services()
            __builtin_atomic_store(&ebs_done, 1, MemoryOrder::Release)
            join_all(&ts)

            var n: u32 = 0
            for var i: usize = 0; i < 64; ++i {
                if __builtin_atomic_load(const &after[i], MemoryOrder::Relaxed) != 0 {
                    n += 1
                }
            }

            say(
                f"smp ebs: status {st}, work {work_sum()}, cores before {before}, after {n}",
            )
        }
    }
}

fn report() {
    try {
        run()
    } catch e: OutOfMemory {
        say("smp: create failed: out of memory")
    } catch {
        say("smp: create failed")
    }

    say("smp: done")
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                        st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        report()
        unsafe st->RuntimeServices->ResetSystem(
            efi_misc::EfiResetShutdown,
            efi_base::EFI_SUCCESS,
            0,
            &null,
        )

        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        report()
        return 0
    }
}
