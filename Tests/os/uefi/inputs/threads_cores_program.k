// Shared by the multi-core thread run tests of aarch64 and riscv64, UEFI
// after ExitBootServices and QEMU's virt board with no firmware (no RUN
// line): sys::osthread and sys::sync on the os layer's scheduler over every
// core the machine has. A UEFI image leaves boot services first, so the
// scheduler owns the machine; every line goes through the runtime's console,
// the UART or the SBI console by then. -D picks the case; each prints its
// lines and "cores: done", then the machine powers off.
//   SPREAD   32 threads each do 50 rounds of work and note the core of each
//            round: every online core runs some, and all the work is done
//   MUTEX    a mutex and a condition variable built on sys::sync's wait and
//            wake: 4 producers and 4 consumers pass 20000 items through a
//            queue of 4, and 4 more threads add 20000 each to a counter
//   PREEMPT  8 threads spin on a flag with no call in their loop, more than
//            there are cores; a thread created after them sets it: only the
//            cores' timers let it run
//   CRASH    threads spin on every core while another moves to a core other
//            than the boot core and crashes: one report, then nothing

import sys::error::*
import sys::osthread
import sys::sync

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn cores_here() -> u32
    fn cores_online() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var seen:    [u32; 64]
var work:    [u32; 64]
var boot_id: u32       = 0

fn note_core() {
    const id = unsafe cores_here()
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

fn work_sum() -> u64 {
    var s: u64 = 0
    for var i: usize = 0; i < 64; ++i {
        s += __builtin_atomic_load(const &work[i], MemoryOrder::Relaxed)
    }

    return s
}

fn spread(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var r: u32 = 0; r < 50; ++r {
        note_core()
        for var j: u32 = 0; j < 2000; ++j {
            __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
        }

        osthread::yield_now()
    }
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

// --- PREEMPT and CRASH

var flag:  u32 = 0
var ended: u32 = 0

fn spinner(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    while __builtin_atomic_load(const &flag, MemoryOrder::Acquire) == 0 {
        __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
    }

    __builtin_atomic_fetch_add(&ended, 1, MemoryOrder::Relaxed)
}

fn setter(arg: unsafe *void) {
    __builtin_atomic_store(&flag, 1, MemoryOrder::Release)
}

fn crasher(arg: unsafe *void) {
    while unsafe cores_here() == boot_id {
        osthread::yield_now()
    }

    crash!("cores crash: crashed on a secondary core")
}

fn join_all(@inout ts: [osthread::Thread]) {
    while ts.size() > 0 {
        var t? = ts.pop()
        if t != null {
            osthread::join(t)
        }
    }
}

fn start(@inout ts: [osthread::Thread], f: unsafe fn(unsafe *void), k: usize) panic(SpawnError!) {
    ts.push(unsafe osthread::create(f, unsafe (k as unsafe *void), osthread::Options {}))
}

fn run() panic(SpawnError!) {
    boot_id = unsafe cores_here()
    var ts: [osthread::Thread]
    eval if defined!(SPREAD) {
        for var k: usize = 0; k < 32; ++k {
            start(&ts, spread, k)
        }

        join_all(&ts)
        say(f"cores spread: online {unsafe cores_online()}, seen {cores_seen()}, work {work_sum()}")
    }

    eval if defined!(MUTEX) {
        for var k: usize = 0; k < 4; ++k {
            start(&ts, producer, k)
            start(&ts, consumer, k)
            start(&ts, adder, k)
        }

        join_all(&ts)
        say(f"cores mutex: taken {taken}, sum {taken_sum}, counter {plain}")
    }

    eval if defined!(PREEMPT) {
        for var k: usize = 0; k < 8; ++k {
            start(&ts, spinner, k)
        }

        start(&ts, setter, 0)
        join_all(&ts)
        say(f"cores preempt: spinners ended {ended}")
    }

    eval if defined!(CRASH) {
        for var k: usize = 0; k < 6; ++k {
            start(&ts, spinner, k)
        }

        start(&ts, crasher, 0)
        join_all(&ts)
        say("cores crash: main went on")
    }
}

fn report() {
    try {
        run()
    } catch e: OutOfMemory {
        say("cores: create failed: out of memory")
    } catch {
        say("cores: create failed")
    }

    say("cores: done")
}

eval if defined!(__UEFI__) {
    import os::uefi::image as uefi_image
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                        st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        const s = uefi_image::exit_boot_services()
        say(f"cores: boot services gone, status {s}")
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
