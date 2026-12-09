// Shared by the cross-free tests of the targets with no OS (no RUN line):
// blocks taken with C's malloc are freed through Kairo's global heap and
// the other way round, on a machine where StaticHeap serves the heap, then
// a batch of blocks from both is filled and checked: a free that put a
// block back wrong shows as two blocks that overlap.

import builtin::base::alloc::*

ffi "c" {
    fn malloc(n: usize) -> unsafe *void
    fn free(p: unsafe *void)
    fn os_rt_say(msg: *const u8, len: usize)
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

fn main() -> i32 {
    for var i: usize = 0; i < 50; ++i {
        const unsafe *a = unsafe (malloc(100 + i) as unsafe *u8)
        const unsafe *b = unsafe alloc_raw(100 + i, 16)
        if a == &null || b == &null {
            say("cross free: out of memory")
            return 1
        }

        unsafe free_raw(a, 100 + i, 16)
        unsafe free(b as unsafe *void)
    }

    var blocks: [unsafe *u8; 64]
    for var k: usize = 0; k < 64; ++k {
        const n = 24 + k * 13
        blocks[k] = if k % 2 == 0 => unsafe (malloc(n) as unsafe *u8) else => unsafe alloc_raw(n, 16)
        for var j: usize = 0; j < n; ++j {
            unsafe { blocks[k][j] = k as u8 }
        }
    }

    var bad: usize = 0
    for var k: usize = 0; k < 64; ++k {
        const n = 24 + k * 13
        for var j: usize = 0; j < n; ++j {
            if unsafe blocks[k][j] != k as u8 {
                bad += 1
            }
        }
    }

    for var k: usize = 0; k < 64; ++k {
        if k % 2 == 0 {
            unsafe free(blocks[k] as unsafe *void)
        } else {
            unsafe free_raw(blocks[k], 24 + k * 13, 16)
        }
    }

    say(f"cross free: {bad} bytes overwritten")
    return 0
}
