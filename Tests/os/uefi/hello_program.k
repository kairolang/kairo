// Shared by the hello_<arch>.k tests (no RUN line: lit.local.cfg excludes it).
// A UEFI application with the builtin library: static data is constructed
// before efi_main, a vector and a formatted string come from the heap the
// target supplies, the text goes out through ConOut->OutputString on the
// system table the start code kept, and ResetSystem powers the machine off.
import os::uefi::image as uefi_image
import os::uefi::misc::EfiResetShutdown
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS}
import os::uefi::uefispec::EFI_SYSTEM_TABLE

static greeting: string = "static data is ready"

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
    var v: [i32]
    for var i: i32 = 0; i < 100; ++i {
        v.push(i * 3)
    }
    say(f"hello from kairo: {v.size()} items, last {v[99]}")
    say(greeting)
    if uefi_image::image_handle() == image {
        say("image handle kept")
    }
    unsafe {
        st->RuntimeServices->ResetSystem(EfiResetShutdown, EFI_SUCCESS, 0, &null)
    }
    return EFI_SUCCESS
}
