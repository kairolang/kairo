// The boot sector of the run tests whose second stage has the prelude:
// reads the 40 sectors after itself to 0x7E00 with int 13h and jumps there.
// 20 KiB reach 0xCE00, inside track 0 and below 64 KiB.

import os::legacy::int13

fn main() -> i32 {
    var d = unsafe int13::boot_drive()
    if unsafe int13::read_chs(d, 0, 0, 2, 40, unsafe (0x7E00 as usize as unsafe *void)) == int13::STATUS_OK {
        unsafe int13::chain(0x7E00, d)
    }

    return 1
}
