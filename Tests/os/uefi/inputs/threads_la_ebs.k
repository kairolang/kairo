// loongarch64 UEFI after ExitBootServices (no RUN line; used by
// ../threads_preempt_loongarch64_uefi.k and ../crash_ebs_loongarch64.k).
// The firmware's console is gone: the runtime's console is the board's
// 16550. -D picks the case:
//   (none)  the stable timer is sys's own: a thread spins with no call in
//           its loop until a thread created after it sets the flag, which
//           only the tick lets run; then main sleeps 20 ms, which ends only
//           on the tick too
//   CRASH   a thread crashes: the report goes to the serial port
//   FAULT   a thread raises a CPU exception (break, threads_la_trap.c): the
//           report names it
//   FWFAULT  main raises the same before ExitBootServices, on the boot core
//           while the firmware has its interrupts: the report is the
//           runtime's, then the image exits to the firmware

import sys::error::*
import sys::osthread
import sys::time
import os::uefi::image as uefi_image
import os::uefi::misc as efi_misc
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_la_trap()
}

var flag:    u32 = 0
var counter: u32 = 0

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn spinner(arg: unsafe *void) {
    while __builtin_atomic_load(const &flag, MemoryOrder::Acquire) == 0 { }
    __builtin_atomic_store(&counter, 1, MemoryOrder::Release)
}

fn setter(arg: unsafe *void) {
    __builtin_atomic_store(&flag, 1, MemoryOrder::Release)
}

fn crasher(arg: unsafe *void) {
    crash!("threads la ebs: a crash after ExitBootServices")
}

fn faulter(arg: unsafe *void) {
    unsafe threads_la_trap()
}

fn run() panic(SpawnError!) {
    eval if defined!(CRASH) {
        var c = unsafe osthread::create(crasher, &null, osthread::Options {})
        osthread::join(c)
    }

    eval if defined!(FAULT) {
        var f = unsafe osthread::create(faulter, &null, osthread::Options {})
        osthread::join(f)
    }

    var s = unsafe osthread::create(spinner, &null, osthread::Options {})
    var t = unsafe osthread::create(setter, &null, osthread::Options {})
    osthread::join(s)
    osthread::join(t)
    const t0 = time::monotonic_ns()
    time::sleep_ns(20000000)
    const slept = time::monotonic_ns() - t0 >= 20000000
    say(f"threads la ebs: the spinner ended, counter {counter}, slept 20 ms {slept}")
}

ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
    eval if defined!(FWFAULT) {
        unsafe threads_la_trap()
    }

    if uefi_image::exit_boot_services() != 0 {
        return efi_base::EFI_SUCCESS
    }

    try {
        run()
    } catch {
        say("threads la ebs: create failed")
    }

    unsafe st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
    return efi_base::EFI_SUCCESS
}
