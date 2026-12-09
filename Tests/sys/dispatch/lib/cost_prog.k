// The program of the dispatch cost bench: `cost_prog call <side> <n>` calls
// disp::step n times, each on the last one's result, through `cpu` selection
// (side `sys`) or straight into its v3 copy (side `direct`), which baseline
// code cannot inline.

import std::io
import sys::args
import sys::disp
import sys::disp_v3
import sys::os_str::*

fn number(s: OsStr) -> u64 {
    var n: u64 = 0
    for const c in s.bytes() {
        n = n * 10 + (c - 0x30) as u64
    }

    return n
}

fn main() -> i32 {
    const side? = args::get(2)
    const count? = args::get(3)
    if side == null || count == null {
        return 3
    }

    const n         = number(count)
    var   sink: u64 = 0
    if side.bytes() == OsStr::of("sys").bytes() {
        for var i: u64 = 0; i < n; ++i {
            sink = disp::step(sink)
        }
    } else {
        for var i: u64 = 0; i < n; ++i {
            sink = unsafe disp_v3::step_v3(sink)
        }
    }

    io::println(f"{sink}")
    return 0
}
