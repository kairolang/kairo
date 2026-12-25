// Shared by the argument run tests (no RUN line), small enough for the 20 KiB
// the 16-bit boot sector reads: how many arguments sys::args has and their
// bytes, where there is no command line.

import sys::args

fn main() -> i32 {
    var bytes: usize = 0
    for var i: usize = 0; i < args::count(); ++i {
        const a = args::get(i)
        if a != null {
            bytes += a.size()
        }
    }

    crash!(f"args={args::count()} bytes={bytes} done")
}
