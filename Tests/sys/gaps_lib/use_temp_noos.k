// temp_dir on a target with no OS: each use is a compile error with the reason.

import sys::error::*
import sys::info

fn temp_size() panic(FsError!) -> usize {
    return info::temp_dir().size()
}

fn main() -> i32 {
    return 0
}
