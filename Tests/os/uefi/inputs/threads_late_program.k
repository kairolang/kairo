// Cores that arrive after the scheduler's start stopped waiting for them (no
// RUN line; the threads_late tests build it for each target, over a library
// with OS_LATE_CORES_MS set to 5000: every started core is held back 5
// seconds, the start waits a tenth of one). A UEFI image leaves boot services first, so
// the scheduler starts the cores itself. -D picks the case:
//   JOIN   the start goes on with the boot core alone; 6 threads then spin,
//          with no call in their loop, until threads ran on 4 cores
//   CRASH  the program crashes while the cores are on their way: one report
//   PAGE   with JOIN, on x86 with no firmware: the page the cores start from
//          holds what the program put there once every core is online
// (threads_cores.c names the core, ../../legacy/inputs/threads_late_page.c
// fills the page)

import sys::error::*
import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn cores_here() -> u32
    fn cores_online() -> u32
    fn late_page_fill()
    fn late_page_kept() -> u32
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var seen: [u32; 64]

fn cores_seen() -> u32 {
    var n: u32 = 0
    for var i: usize = 0; i < 64; ++i {
        n += __builtin_atomic_load(const &seen[i], MemoryOrder::Relaxed)
    }

    return n
}

fn until_four(arg: unsafe *void) {
    while cores_seen() < 4 {
        const id = unsafe cores_here()
        if id < 64 {
            __builtin_atomic_store(&seen[id as usize], 1, MemoryOrder::Relaxed)
        }
    }
}

fn run() panic(SpawnError!) {
    eval if defined!(PAGE) {
        unsafe late_page_fill()
    }

    var ts: [osthread::Thread]
    ts.push(unsafe osthread::create(until_four, &null, osthread::Options {}))
    say(f"late: {unsafe cores_online()} online after the start")
    eval if defined!(CRASH) {
        crash!("late: crashed with cores on their way")
    }

    for var k: usize = 1; k < 6; ++k {
        ts.push(unsafe osthread::create(until_four, &null, osthread::Options {}))
    }

    while ts.size() > 0 {
        var t? = ts.pop()
        if t != null {
            osthread::join(t)
        }
    }

    say(f"late: threads ran on {cores_seen()} cores, {unsafe cores_online()} online")
    eval if defined!(PAGE) {
        say(f"late: page kept {unsafe late_page_kept()}")
    }
}

fn report() {
    try {
        run()
    } catch {
        say("late: create failed")
    }

    say("late: done")
}

eval if defined!(__UEFI__) {
    import os::uefi::image as uefi_image
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE,
                        st:    unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        const s = uefi_image::exit_boot_services()
        say(f"late: boot services gone, status {s}")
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
