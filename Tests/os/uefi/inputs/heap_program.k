// Shared by the UEFI heap and fault run tests (no RUN line). The global
// allocator of a UEFI image is StaticHeap: its static buffer, then pages
// from the firmware through the grow hook the start code installs, then,
// after exit_boot_services, the free ranges of the memory map. -D picks
// what the image does:
//   (none)  1 MiB, far more than the static buffer, from the grow hook
//   EBS     exit_boot_services, then 16 MiB from the memory map; the
//           console is gone, so the result goes out through crash!, which
//           then writes to the serial port
//   OOM     64 GiB, which neither the buffer nor the firmware has: the
//           default out-of-memory handler
//   DE      a divide by zero in C (../legacy/inputs/fault.c): #DE
//   UD      __builtin_trap, which is ud2: #UD
import os::uefi::image as uefi_image
import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE

ffi "c" {
    fn fault_divide(n: i32) -> i32
}

fn say(const s: string) {
    var unsafe *st = uefi_image::system_table()
    var w: [u16]
    for ch in s {
        w.push(ch as u16)
    }
    w.push(13)
    w.push(10)
    w.push(0)
    unsafe {
        st->ConOut->OutputString(st->ConOut, unsafe &w[0])
    }
}

ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
    eval if defined!(EBS) {
        if uefi_image::exit_boot_services() != EFI_SUCCESS {
            crash!("exit_boot_services failed")
        }

        var big: [u8]
        big.reserve(16 * 1024 * 1024)
        big.push(1)
        crash!(f"after exit_boot_services: 16 MiB {big.capacity() >= 16 * 1024 * 1024}, consistent {StaticHeap::check()}")
    }

    eval if defined!(OOM) {
        var huge: [u8]
        huge.reserve(1usize << 36)
        say("not reached")
    }

    eval if defined!(DE) {
        say(f"not reached: {unsafe fault_divide(1)}")
    }

    eval if defined!(UD) {
        __builtin_trap()
    }

    var v: [u8]
    v.reserve(1024 * 1024)
    v.push(7)
    say(f"grown: 1 MiB {v.capacity() >= 1024 * 1024}, from the heap {StaticHeap::live_blocks() >= 1}, consistent {StaticHeap::check()}")
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}
