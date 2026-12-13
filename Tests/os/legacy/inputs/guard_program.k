// A thread runs past the end of its 64 KiB stack where the os layer owns
// the page tables (no RUN line; ../threads_guard_run.k and
// ../../uefi/threads_guard_uefi.k build it). The page under the stack's
// canary is not mapped: the first write past the canary faults at once, on
// the core's fault stack, and the report names the thread before the
// thread's next line ("guard: missed", which a canary alone lets through,
// since it is checked only at the thread's next switch). -D picks the case:
//   AP   the thread yields until it runs on a core other than the boot
//        core; main spins there, never calling the scheduler
//   EBS  (UEFI) main runs a thread, then calls ExitBootServices, so the
//        cores are the scheduler's and sys owns the tables
//   PRE  (with EBS) the overflowing thread is created before the exit and
//        waits for it: its guard page is unmapped when sys takes the tables
// (threads_smp.c names the core, ../../uefi/inputs/canary_smp.c fills a
// frame)

import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
    fn canary_fill(p: unsafe *u8, n: usize, v: u32) -> u64
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var boot_id: u32 = 0
var spun:    u64 = 0
var sum:     u64 = 0
var exited:  u32 = 0

// Frames of 512 filled bytes down to `stop`.
fn smash(stop: usize, n: u32) -> u64 {
    var buf: [u8; 512]
    const unsafe *p = unsafe &buf[0]
    var s = unsafe canary_fill(p, 512, n)
    if unsafe (p as usize) > stop {
        s += smash(stop, n + 1)
    }

    return s
}

fn overflow(arg: unsafe *void) {
    eval if defined!(PRE) {
        while __builtin_atomic_load(const &exited, MemoryOrder::Acquire) == 0 {
            osthread::yield_now()
        }
    }

    eval if defined!(AP) {
        while unsafe threads_apic_id() == boot_id {
            osthread::yield_now()
        }
    }

    // 1 KiB under the canary, which sits 64 KiB under the first frame less
    // what the entry used: inside the guard page
    var top: u8 = 0
    const at = unsafe (&top as unsafe *u8) as usize
    sum = smash(at - 65536 - 1024, 0)
    say("guard: missed")
    osthread::yield_now()
}

fn idle(arg: unsafe *void) { }

eval if defined!(__UEFI__) {
    import os::uefi::image as uefi_image
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

fn run() {
    boot_id = unsafe threads_apic_id()
    try {
        eval if defined!(EBS) {
            eval if defined!(__UEFI__) {
                // the scheduler and the lent cores first, as a program
                // that runs threads before the exit has them
                osthread::join(unsafe osthread::create(idle, &null, osthread::Options {}))
            }
        }

        var ts: [osthread::Thread]
        eval if defined!(PRE) {
            ts.push(unsafe osthread::create(overflow, &null, osthread::Options { stack_size: 65536 }))
        }

        eval if defined!(EBS) {
            eval if defined!(__UEFI__) {
                const st = uefi_image::exit_boot_services()
                say(f"guard: ebs {st}")
                __builtin_atomic_store(&exited, 1, MemoryOrder::Release)
            }
        }

        eval if !defined!(PRE) {
            ts.push(unsafe osthread::create(overflow, &null, osthread::Options { stack_size: 65536 }))
        }

        eval if defined!(AP) {
            while true {
                __builtin_atomic_fetch_add(&spun, 1, MemoryOrder::Relaxed)
            }
        }

        var a? = ts.pop()
        if a != null {
            osthread::join(a)
        }
    } catch {
        crash!("guard: create failed")
    }
}

eval if defined!(__UEFI__) {
    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                        st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        run()
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        run()
        return 0
    }
}
