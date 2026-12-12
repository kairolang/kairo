// The boot sector of the 16-bit run tests whose second stage passes 64 KiB:
// reads a flat image of any size, from the sector after itself, to 0x7E00
// and jumps there. The image's first sector says how many bytes it has
// (the u32 at offset 3), and no read goes past them: one sector a call
// (AH=42h), each into the segment 512 bytes on, since a buffer is a segment
// and a 16-bit offset. The fewest bytes of code: a boot sector has 446.

import os::legacy::int13

fn main() -> i32 {
    var d = unsafe int13::boot_drive()
    var p = unsafe int13::packet(1, 1, unsafe (0x7E00 as usize as unsafe *void))

    while unsafe int13::read_ext(d, unsafe &p) == int13::STATUS_OK {
        p.lba += 1
        p.buffer_segment += 32
        if (p.lba as u32 - 1) * 512 >= unsafe *(0x7E03 as usize as unsafe *u32) {
            unsafe int13::chain(0x7E00, d)
        }
    }

    return 1
}
