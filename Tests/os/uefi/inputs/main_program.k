// Run by ../main_entry_x86_64.k: a UEFI program that starts at fn main, as
// on every other target. -DSTATUS returns 3 from main; -DBOTH also defines
// efi_main, which is the entry then and main does not run.
import os::uefi::image as uefi_image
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

fn main() -> i32 {
    var v: [i32]
    for var i: i32 = 0; i < 10; ++i {
        v.push(i * 3)
    }
    say(f"main: {v.size()} items, last {v[9]}")
    say(greeting)
    eval if defined!(STATUS) {
        return 3
    }
    return 0
}

eval if defined!(BOTH) {
    ffi "c" fn efi_main(image: EFI_HANDLE, st: unsafe *EFI_SYSTEM_TABLE) -> EFI_STATUS {
        say("efi_main runs")
        return EFI_SUCCESS
    }
}
