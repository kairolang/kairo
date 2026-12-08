// The boot sector of the two-stage run tests: reads the eight sectors after
// itself to 0x7E00 with int 13h and jumps there. A flat image linked at
// 0x7E00 (the --image=flat default for 16-bit code) is the second stage.

import os::legacy::int13

fn main() -> i32 {
    var d = unsafe int13::boot_drive()
    if unsafe int13::read_chs(d, 0, 0, 2, 8, unsafe (0x7E00 as usize as unsafe *void)) == int13::STATUS_OK {
        unsafe int13::chain(0x7E00, d)
    }

    return 1
}
