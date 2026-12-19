// The first thread is created after ExitBootServices, on x86_64 UEFI (no
// RUN line; threads_late_ebs_uefi.k builds it): the scheduler starts in the
// phase it owns at once, with its own interrupt table and timer, and starts
// the cores MP Services listed before the exit by INIT-SIPI.
//   (default) 16 threads count and note the core of each round: every core
//             runs some; a thread that spins without yielding is preempted
//             on the boot core, so main gets the core back and stops it
//   CRASH     4 threads spin while another crashes: the @handler(crash) runs
//             once and the spinners stand still while it runs
// ../legacy/inputs/threads_smp.c names the core.

import sys::osthread
import os::uefi::image as uefi_image
import os::uefi::misc as efi_misc
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
}

// the handler's own: a @handler(crash) must not allocate
fn put(s: *const u8, len: usize) {
    unsafe os_rt_say(s, len)
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var seen:  [u32; 64]
var work:  [u32; 64]
var spun:  u32       = 0
var stop:  u32       = 0
var calls: u32       = 0
var busy:  u32       = 0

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

fn counter(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var r: u32 = 0; r < 50; ++r {
        note_core()
        for var j: u32 = 0; j < 20000; ++j {
            __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
        }
    }
}

fn work_sum() -> u64 {
    var s: u64 = 0
    for var i: usize = 0; i < 64; ++i {
        s += __builtin_atomic_load(const &work[i], MemoryOrder::Relaxed)
    }

    return s
}

// never yields: on one core main runs again only through preemption
fn spinner(arg: unsafe *void) {
    while __builtin_atomic_load(const &stop, MemoryOrder::Acquire) == 0 {
        __builtin_atomic_fetch_add(&spun, 1, MemoryOrder::Relaxed)
    }
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    __builtin_atomic_fetch_add(&calls, 1, MemoryOrder::SeqCst)
    {
        var t = "late crash: handler entered\n"
        put(t.data(), t.size())
    }
    const before = __builtin_atomic_load(const &spun, MemoryOrder::SeqCst)
    for var i: u32 = 0; i < 20000000; ++i {
        __builtin_atomic_fetch_add(&busy, 1, MemoryOrder::Relaxed)
    }

    if __builtin_atomic_load(const &spun, MemoryOrder::SeqCst) == before {
        {
        var t = "late crash: others stopped\n"
        put(t.data(), t.size())
    }
    } else {
        {
        var t = "late crash: others still run\n"
        put(t.data(), t.size())
    }
    }

    if __builtin_atomic_load(const &calls, MemoryOrder::SeqCst) == 1 {
        {
        var t = "late crash: one report end\n"
        put(t.data(), t.size())
    }
    } else {
        {
        var t = "late crash: more reports end\n"
        put(t.data(), t.size())
    }
    }

    while true { }
}

fn crasher(arg: unsafe *void) {
    while __builtin_atomic_load(const &spun, MemoryOrder::Relaxed) == 0 {
        osthread::yield_now()
    }

    crash!("late crash")
}

fn run() {
    try {
        eval if defined!(CRASH) {
            var ts: [osthread::Thread]
            for var k: usize = 0; k < 4; ++k {
                ts.push(unsafe osthread::create(spinner, &null, osthread::Options {}))
            }

            var e = unsafe osthread::create(crasher, &null, osthread::Options {})
            osthread::join(e)
        } else {
            var ts: [osthread::Thread]
            for var k: usize = 0; k < 16; ++k {
                ts.push(unsafe osthread::create(counter, unsafe (k as unsafe *void), osthread::Options {}))
            }

            while ts.size() > 0 {
                var t? = ts.pop()
                if t != null {
                    osthread::join(t)
                }
            }

            say(f"late: cores {cores_seen()}, work {work_sum()}")
            var s = unsafe osthread::create(spinner, &null, osthread::Options {})
            while __builtin_atomic_load(const &spun, MemoryOrder::Relaxed) == 0 {
                osthread::yield_now()
            }

            __builtin_atomic_store(&stop, 1, MemoryOrder::Release)
            osthread::join(s)
            say("late: spinner preempted and stopped")
        }
    } catch {
        say("late: create failed")
    }
}

ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                    st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
    say(f"late: exit_boot_services {uefi_image::exit_boot_services()}")
    run()
    say("late: done")
    unsafe st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
    return efi_base::EFI_SUCCESS
}
