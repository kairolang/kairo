// The program of the from_wide bench: `wide_prog <what> sys <n>` converts a
// 64-unit UTF-16 name to WTF-8 n times: `ascii` (all ASCII), `mixed` (ASCII
// with a non-ASCII letter every eight units) or `cjk` (all three-byte
// characters).

import std::io
import sys::args
import sys::os_str::*

fn number(s: OsStr) -> u64 {
    var n: u64 = 0
    for const c in s.bytes() {
        n = n * 10 + (c - 0x30) as u64
    }

    return n
}

fn main() -> i32 {
    const what?  = args::get(1)
    const count? = args::get(3)
    if what == null || count == null {
        return 3
    }

    const w = what.bytes()[0]
    var units: [u16; 64]
    for var i: usize = 0; i < 64; ++i {
        units[i] = (0x61 + i % 26) as u16
        if w == 0x63 || (w == 0x6D && i % 8 == 7) {
            units[i] = (0x4E00 + i) as u16
        }
    }

    const n         = number(count)
    var   sink: u64 = 0
    for var k: u64 = 0; k < n; ++k {
        sink += OsString::from_wide(units[0..64]).as_os_str().size() as u64
    }

    io::println(f"{sink}")
    return 0
}
