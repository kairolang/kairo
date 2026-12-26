// sys::rand on a UEFI machine, built by the rand_*_run.k tests. It prints what
// the machine has (the firmware's RNG protocol, a CPU source), then two
// fills of 16 random bytes and whether they differ. -DEBS ends boot services
// first, which takes the firmware's protocol away: the CPU source alone; the
// console is gone with it, so the result goes out through crash!, which writes
// to the serial port (x86 only). -DCPUWORD (aarch64) reads the processor's
// source directly, since a run with the protocol gone cannot print there.
import os::arch::cpu as arch_cpu
import os::uefi::misc::{EFI_RNG_PROTOCOL, EFI_RNG_PROTOCOL_GUID, EfiResetShutdown}
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE
import os::uefi::image as uefi_image
import sys::cpu
import sys::error::*
import sys::handle
import sys::os_str::*
import sys::rand

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    try {
        handle::write(handle::stdout(), OsStr::of(line).bytes())
    } catch {
    }
}

fn hex(b: [const u8;]) -> string {
    const digits = "0123456789abcdef"
    var s = string()
    for var i: usize = 0; i < b.size(); ++i {
        s.push(digits.data()[(b[i] >> 4) as usize])
        s.push(digits.data()[(b[i] & 15) as usize])
    }
    return s
}

// what sys::rand gives: two fills, as one line
fn draw() -> string {
    var a: [u8; 16]
    var b: [u8; 16]
    var va: [u8;] = a[0..16]
    var vb: [u8;] = b[0..16]
    try {
        rand::try_fill(&va)
        rand::try_fill(&vb)
    } catch e: Unsupported {
        return "rand: unsupported"
    } catch {
        return "rand: failed"
    }
    var same = true
    var nonzero: u8 = 0
    for var i: usize = 0; i < 16; ++i {
        if a[i] != b[i] { same = false }
        nonzero = nonzero | a[i]
    }
    return f"rand: {hex(va)} differ {!same} nonzero {nonzero != 0}"
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    eval if defined!(EBS) {
        if uefi_image::exit_boot_services() != EFI_SUCCESS {
            crash!("exit_boot_services failed")
        }
        crash!(f"after exit_boot_services: {draw()}")
    }

    eval if defined!(CPUWORD) {
        var w: u64 = 0
        var ok = false
        eval if defined!(__aarch64__) {
            if cpu::has(.Rndr) {
                // RNDR reports "nothing yet" now and then: a few tries
                for var i: usize = 0; i < 10 && !ok; ++i {
                    ok = unsafe arch_cpu::rndr(unsafe &w)
                }
            }
        }
        say(f"cpu word: {ok && w != 0}")
        say("rand done")
        unsafe {
            st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
        }
        return EFI_SUCCESS
    }

    var guid = EFI_RNG_PROTOCOL_GUID
    var rng: unsafe *EFI_RNG_PROTOCOL = &null
    var fw = false
    unsafe {
        fw = (st->BootServices->LocateProtocol(unsafe &guid, &null, (unsafe &rng) as unsafe *unsafe *void) as isize) >= 0
    }
    say(f"firmware rng: {fw}")
    say(f"cpu source: {cpu::has(.Rdrand) || cpu::has(.Rdseed) || cpu::has(.Rndr)}")
    say(draw())
    say("rand done")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}
