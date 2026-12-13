// loongarch64 UEFI on every core (no RUN line; used by
// ../threads_smp_loongarch64_uefi.k). -DC2 or -DC4 names the cores.
//   (none)   8 threads run until every core has run one, then main returns
//            EFI_SUCCESS: every core goes back to the firmware's wait first,
//            and the firmware goes on to its next boot option
//   PREEMPT  first, one thread per core spins with no call in its loop
//            until threads that yield have run on every core: each core
//            gets one only when its own timer preempts its spinner

import sys::error::*
import sys::osthread

import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var seen: [u32; 64]

fn cores_seen() -> u32 {
    var n: u32 = 0
    for var i: usize = 0; i < 64; ++i {
        if __builtin_atomic_load(const &seen[i], MemoryOrder::Relaxed) != 0 {
            n += 1
        }
    }

    return n
}

var want: u32 = 1

fn runner(arg: unsafe *void) {
    while cores_seen() < want {
        const id = unsafe threads_apic_id()
        if id < 64 {
            __builtin_atomic_fetch_add(&seen[id as usize], 1, MemoryOrder::Relaxed)
        }

        osthread::yield_now()
    }
}

var stop: u32 = 0

fn hog(arg: unsafe *void) {
    while __builtin_atomic_load(const &stop, MemoryOrder::Acquire) == 0 {}
}

fn yielder(arg: unsafe *void) {
    runner(arg)
    __builtin_atomic_store(&stop, 1, MemoryOrder::Release)
}

fn run() panic(SpawnError!) {
    eval if defined!(C2) {
        want = 2
    }

    eval if defined!(C4) {
        want = 4
    }

    var ts: [osthread::Thread]
    eval if defined!(PREEMPT) {
        for var k: u32 = 0; k < want; ++k {
            ts.push(unsafe osthread::create(hog, &null, osthread::Options {}))
        }

        for var k: u32 = 0; k < want; ++k {
            ts.push(unsafe osthread::create(yielder, &null, osthread::Options {}))
        }

        while ts.size() > 0 {
            var t? = ts.pop()
            if t != null {
                osthread::join(t)
            }
        }

        say(f"threads la smp: preempted on cores {cores_seen()}")
        for var i: usize = 0; i < 64; ++i {
            seen[i] = 0
        }
    }

    for var k: usize = 0; k < 8; ++k {
        ts.push(unsafe osthread::create(runner, &null, osthread::Options {}))
    }

    while ts.size() > 0 {
        var t? = ts.pop()
        if t != null {
            osthread::join(t)
        }
    }
}

ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                    st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
    try {
        run()
    } catch {
        say("threads la smp: create failed")
    }

    say(f"threads la smp: cores {cores_seen()}, returning")
    return efi_base::EFI_SUCCESS
}
