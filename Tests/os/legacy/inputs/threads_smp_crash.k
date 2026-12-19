// Shared by the multi-core crash run tests of Tests/os/legacy and
// Tests/os/uefi (no RUN line): 4 threads spin adding to one counter while
// another waits until it runs on a core other than the boot core, then
// crashes. The @handler(crash) runs once; the counter stands still while it
// waits, since the crash stopped every other core; the handler then prints
// the count of its calls and stops. inputs/threads_smp.c names the core.

import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
}

var calls:   u32 = 0
var spun:    u32 = 0
var busy:    u32 = 0
var boot_id: u32 = 0

fn say(s: *const u8, len: usize) {
    unsafe os_rt_say(s, len)
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    __builtin_atomic_fetch_add(&calls, 1, MemoryOrder::SeqCst)
    var t = "smp crash: handler entered\n"
    say(t.data(), t.size())
    say(msg, len)
    var nl = "\n"
    say(nl.data(), nl.size())
    const before = __builtin_atomic_load(const &spun, MemoryOrder::SeqCst)
    for var i: u32 = 0; i < 20000000; ++i {
        __builtin_atomic_fetch_add(&busy, 1, MemoryOrder::Relaxed)
    }

    if __builtin_atomic_load(const &spun, MemoryOrder::SeqCst) == before {
        var s = "smp crash: others stopped\n"
        say(s.data(), s.size())
    } else {
        var s = "smp crash: others still run\n"
        say(s.data(), s.size())
    }

    if __builtin_atomic_load(const &calls, MemoryOrder::SeqCst) == 1 {
        var e = "smp crash: one report end\n"
        say(e.data(), e.size())
    } else {
        var e = "smp crash: more reports end\n"
        say(e.data(), e.size())
    }

    while true { }
}

fn spinner(arg: unsafe *void) {
    while true {
        __builtin_atomic_fetch_add(&spun, 1, MemoryOrder::Relaxed)
    }
}

fn crasher(arg: unsafe *void) {
    while unsafe threads_apic_id() == boot_id {
        osthread::yield_now()
    }

    crash!("smp crash: on a secondary core")
}

fn run() {
    boot_id = unsafe threads_apic_id()
    try {
        var a = unsafe osthread::create(spinner, &null, osthread::Options {})
        var b = unsafe osthread::create(spinner, &null, osthread::Options {})
        var c = unsafe osthread::create(spinner, &null, osthread::Options {})
        var d = unsafe osthread::create(spinner, &null, osthread::Options {})
        var e = unsafe osthread::create(crasher, &null, osthread::Options {})
        osthread::join(e)
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
        osthread::join(d)
    } catch {
        var t = "create failed\n"
        say(t.data(), t.size())
    }
}

eval if defined!(__UEFI__) {
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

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
