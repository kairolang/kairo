// Imports the two modules WASI does not have: the build fails with each
// module's reason.

import sys::osthread
import sys::process

fn main() -> i32 {
    return 0
}
