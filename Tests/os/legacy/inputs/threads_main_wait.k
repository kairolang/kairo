// Shared by threads_main_wait_run.k and ../uefi/threads_main_wait_uefi.k (no
// RUN line): the main thread's timed wait runs out, then main creates and joins
// a thread, 8 times. A timed wait that runs out holds a reference on its thread
// while the scheduler readies it; main's record is static and must outlive every
// such reference, or the next create's reaping frees it.

import sys::error::*
import sys::osthread
import sys::sync

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var counter: u32 = 0
var word:    u32 = 0

fn add(arg: unsafe *void) {
    __builtin_atomic_fetch_add(&counter, 1, MemoryOrder::Relaxed)
}

fn run() panic(SpawnError!) {
    var timed_out: u32 = 0
    for var i: u32 = 0; i < 8; ++i {
        // the first create starts the scheduler, which times the waits
        var t = unsafe osthread::create(add, &null, osthread::Options {})
        osthread::join(t)
        if !sync::wait(const &word, 0, 1000000) {
            timed_out += 1
        }
    }

    say(f"main wait: {counter} threads ran, {timed_out} waits timed out")
}

fn report() {
    try {
        run()
    } catch e: OutOfMemory {
        say("main wait: create failed: out of memory")
    } catch {
        say("main wait: create failed")
    }

    say("main wait: done")
}

eval if defined!(__UEFI__) {
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        report()
        unsafe st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        report()
        return 0
    }
}