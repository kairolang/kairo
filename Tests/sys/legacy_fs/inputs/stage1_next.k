// The boot sector of boot_drive_run.k: a chain loader, as a boot manager
// is. It reads the second stage from the next hard disk (0x81), the 48
// sectors after its first, to 0x7E00, and enters it with that drive in DL,
// so the program's boot drive is not the one the BIOS started.

import os::legacy::int13

fn main() -> i32 {
    if unsafe int13::read_chs(0x81, 0, 0, 2, 48, unsafe (0x7E00 as usize as unsafe *void)) == int13::STATUS_OK {
        unsafe int13::chain(0x7E00, 0x81)
    }

    return 1
}
