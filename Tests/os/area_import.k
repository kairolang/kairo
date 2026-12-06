// os::<family>::<area>::<name>: the family's module.k is blank, and an import
// of the area's path reaches it, whole (`::*`), by name, or as a module.
// Only the area a file imports is read.

import os::posix::errno as posix_errno
import os::posix::fcntl::{O_RDONLY, O_CLOEXEC}
import os::posix::fcntl::AT_FDCWD
import os::linux::sys as linux_sys

fn main() -> i32 {
    if posix_errno::EBADF == 0 { return 1 }
    if (O_RDONLY | O_CLOEXEC) == -1 || AT_FDCWD == 12345 { return 2 }
    if unsafe linux_sys::close(-1) >= 0 { return 3 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-musl
// RUN: rm -f %t.exe
// RUN: %kairo %s --target x86_64-linux-musl -o %t.exe
