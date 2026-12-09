// The modules WASI preview 2 does not have: each import fails the build
// with the tier's reason (Lib/sys/TIERS).

import sys::dl
import sys::osthread
import sys::pipe
import sys::process
import sys::signal

fn main() -> i32 {
    return 0
}
