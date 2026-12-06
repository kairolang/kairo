// A file of this copy of std reaches the os library in the directory beside
// its own.

import os::probe

pub fn beside_marker() -> i32 {
    return probe::os_root_marker()
}
