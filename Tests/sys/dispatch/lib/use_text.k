// What the kernel-mode test compiles: sys::os_str, whose scans and
// conversions run sys::text's kernels.

import sys::os_str::*

fn main() -> i32 {
    const s = OsStr::of("a path")
    const o = OsString::from_bytes(s.bytes())
    return o.as_os_str().size() as i32
}
