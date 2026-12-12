// Shared by the firmware-gate tests of UEFI images (no RUN line): the main
// thread makes a firmware call that stays open across thread switches (the
// way a preemption between two calls of one operation would leave it), and
// a second thread makes its own call meanwhile. The two calls must not run
// at the same time, whichever thread made them (inputs/threads_fw_main.c).

import sys::osthread
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_fw_main_call()
    fn threads_fw_other_call()
    fn threads_fw_overlapped() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn other(arg: unsafe *void) {
    unsafe threads_fw_other_call()
}

fn run() {
    try {
        var t = unsafe osthread::create(other, &null, osthread::Options {})
        unsafe threads_fw_main_call()
        osthread::join(t)
        if unsafe threads_fw_overlapped() == 0 {
            say("fw gate: calls did not overlap")
        } else {
            say("fw gate: calls overlapped")
        }
    } catch {
        say("fw gate: create failed")
    }

    say("fw gate: done")
}

ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                    st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
    run()
    return efi_base::EFI_SUCCESS
}
