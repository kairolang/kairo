// Calls every public name of sys::cpu, so a type check of this file checks the
// module's detection for the target named on the command line.

import sys::cpu

fn main() -> i32 {
    var n: u32 = cpu::level() as u8 as u32 + cpu::baseline() as u8 as u32 + cpu::BASELINE_LEVEL as u32
    if cpu::has(.Aes) && cpu::has(.Sha) && cpu::has(.Crc32) && cpu::has(.Lse) && cpu::has(.InvariantTsc) {
        n += 1
    }
    if (cpu::BASELINE_FEATURES & 1) != 0 {
        n += 1
    }
    return n as i32
}
