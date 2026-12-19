// Shared by the stack-overflow handler tests of the targets with no OS (no
// RUN line): a thread overruns its stack in a program with a @handler(crash),
// which must run with the overflow's message, as it does for any crash. -D
// picks the case:
//   (none)    a 64 KiB stack: its canary is found damaged at the thread's
//             next switch, and the handler runs on the runtime's crash
//             stack, not the damaged one
//   SMALL     (16-bit) a 1 KiB stack
//   GUARD     x86_64: the writes reach the guard page under the canary, and
//             the handler runs on the core's fault stack
//   EBS       (UEFI) ExitBootServices first, so the page tables are the
//             program's (with GUARD) and the cores are the scheduler's
//   VIRT      the handler ends the run through the board's power-off
// (../../uefi/inputs/canary_smp.c fills a frame)

import sys::osthread

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn canary_fill(p: unsafe *u8, n: usize, v: u32) -> u64
}

eval if defined!(VIRT) {
    ffi "c" fn os_virt_off(status: i32) -> !
}

fn say(s: *const u8, len: usize) {
    unsafe os_rt_say(s, len)
}

@handler(crash)
@no_warn(SC391W)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    var t = "overflow handler: "
    say(t.data(), t.size())
    say(msg, len)

    // the exit status 128 + SIGSEGV, as a CPU fault gives
    var c              = " code ???\n"
    var line: [u8; 11]
    for var i: usize = 0; i < 11; ++i {
        line[i] = c.data()[i]
    }

    line[6] = (0x30 + (code / 100) % 10) as u8
    line[7] = (0x30 + (code / 10) % 10) as u8
    line[8] = (0x30 + code % 10) as u8
    say(const &line[0], 10)
    eval if defined!(VIRT) {
        unsafe os_virt_off(0)
    } else {
        while true { }
    }
}

var sum: u64 = 0

// Frames of 512 filled bytes down to `stop`.
fn smash(stop: usize, n: u32) -> u64 {
    var          buf: [u8; 512]
    const unsafe *p             = unsafe &buf[0]
    var          s              = unsafe canary_fill(p, 512, n)
    if unsafe (p as usize) > stop {
        s += smash(stop, n + 1)
    }

    return s
}

fn overflow(arg: unsafe *void) {
    var   top: u8 = 0
    const at      = unsafe (&top as unsafe *u8) as usize
    eval if defined!(GUARD) {
        // 1 KiB under the canary: inside the guard page
        sum = smash(at - 65536 - 1024, 0)
        var m = "overflow: guard missed\n"
        say(m.data(), m.size())
    } else eval if defined!(SMALL) {
        sum = smash(at - 1024, 0)
    } else {
        sum = smash(at - 65536, 0)
    }

    osthread::yield_now()
    var n = "overflow: not reached\n"
    say(n.data(), n.size())
}

fn idle(arg: unsafe *void) { }

eval if defined!(__UEFI__) {
    import os::uefi::image as uefi_image
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

fn run() {
    try {
        eval if defined!(EBS) {
            // the scheduler and the lent cores first, then the exit
            osthread::join(
                unsafe osthread::create(idle, &null, osthread::Options {}),
            )

            eval if defined!(__UEFI__) {
                const st = uefi_image::exit_boot_services()
                var   m  = "overflow: ebs\n"
                say(m.data(), m.size())
            }
        }

        eval if defined!(SMALL) {
            var t = unsafe osthread::create(
                overflow,
                &null,
                osthread::Options { stack_size: 1024 },
            )

            osthread::join(t)
        } else {
            var t = unsafe osthread::create(
                overflow,
                &null,
                osthread::Options { stack_size: 65536 },
            )

            osthread::join(t)
        }

        var n = "overflow: joined\n"
        say(n.data(), n.size())
    } catch {
        crash!("overflow: create failed")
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
