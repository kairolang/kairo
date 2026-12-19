// Shared by the crash-handler thread tests of the targets with no OS (no
// RUN line): two threads crash at once in a program with a @handler(crash).
// The handler counts its calls, spins long enough for the timer to switch
// threads several times, then prints the count and stops. With the crash
// taken before the handler runs, the count is 1. With -DYIELD the handler
// yields instead of spinning, so the other thread runs into its crash
// while the report is being written: it must stop without stopping the
// handler. With -DFWHOLD (UEFI, with inputs/threads_fwhold.c) one thread
// holds the firmware gate's lock, yielding inside a firmware call, when the
// other crashes: the handler's output (os_rt_say, through that gate on
// UEFI) must not wait for that lock. With -DFAULT (with inputs/fault.c)
// each thread crashes by dividing by zero, a CPU fault, so the handler runs
// on the core's fault stack.

import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
}

var calls: u32 = 0
var spin:  u32 = 0
var held:  u32 = 0

eval if defined!(FWHOLD) {
    ffi "c" {
        fn threads_fw_hold(flag: *u32)
    }

    fn holder(arg: unsafe *void) {
        unsafe threads_fw_hold(&held)
    }
}

fn say(s: *const u8, len: usize) {
    unsafe os_rt_say(s, len)
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    __builtin_atomic_fetch_add(&calls, 1, MemoryOrder::SeqCst)
    var t = "crash handler entered\n"
    say(t.data(), t.size())
    eval if defined!(YIELD) {
        for var i: u32 = 0; i < 200; ++i {
            osthread::yield_now()
        }
    } else {
        for var i: u32 = 0; i < 40000000; ++i {
            __builtin_atomic_fetch_add(&spin, 1, MemoryOrder::Relaxed)
        }
    }

    // the count before the runner's stop string, which ends the output
    var c = "crash handler calls ? end\n"
    var line: [u8; 26]
    for var i: usize = 0; i < 26; ++i {
        line[i] = c.data()[i]
    }

    line[20] = (0x30 + __builtin_atomic_load(const &calls, MemoryOrder::SeqCst) % 10) as u8
    say(&line[0], 26)
    while true {}
}

eval if defined!(FAULT) {
    ffi "c" fn fault_divide(n: i32) -> i32

    var quotient: i32 = 0

    fn crasher(arg: unsafe *void) {
        quotient = unsafe fault_divide(1)
        crash!("boom")
    }
} else {
    fn crasher(arg: unsafe *void) {
        crash!("boom")
    }
}

fn run() {
    try {
        eval if defined!(FWHOLD) {
            var h = unsafe osthread::create(holder, &null, osthread::Options {})
            while __builtin_atomic_load(const &held, MemoryOrder::Acquire) == 0 {
                osthread::yield_now()
            }

            var a = unsafe osthread::create(crasher, &null, osthread::Options {})
            osthread::join(a)
            osthread::join(h)
        } else {
            var a = unsafe osthread::create(crasher, &null, osthread::Options {})
            var b = unsafe osthread::create(crasher, &null, osthread::Options {})
            osthread::join(a)
            osthread::join(b)
        }
    } catch {
        var t = "create failed\n"
        say(t.data(), t.size())
    }
}

eval if defined!(__UEFI__) {
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        run()
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        run()
        return 0
    }
}
