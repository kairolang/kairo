// A file's own function shares its name with a function the glob imports
// (os::posix::libc::ioctl), and is called with a constant the other glob
// import brings in (TIOCGWINSZ): the call binds to the file's own function and
// the program compiles and runs.

// UNSUPPORTED: system-windows
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

import os::posix::libc::*
import os::posix::misc::*

fn ioctl(fd: i32, req: u64, p: usize) unsafe -> i32 {
    return 7
}

fn main() -> i32 {
    var r = unsafe ioctl(0, TIOCGWINSZ, 0)
    return r - 7
}
