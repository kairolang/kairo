// os::posix::realpath on the host: a path through "." and ".." comes
// back canonical, a symlink is resolved to its target, and a missing path
// fails with null and errno ENOENT.

// RUN: rm -rf %t && mkdir -p %t/dir && ln -s %t/dir %t/link
// RUN: %kairo %s -o %t/run
// RUN: %t/run %t
// REQUIRES: host-linux

import std::ctypes::c_char
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
}
fn same(a: unsafe *const c_char, b: unsafe *const c_char) -> bool {
    var i: usize = 0
    while true {
        if unsafe (a[i]) != unsafe (b[i]) {
            return false
        }

        if unsafe (a[i]) == 0 {
            return true
        }

        i += 1
    }
}

fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    if argc < 2 {
        return 1
    }

    var root                = string(unsafe (argv[1]))
    var buf: [c_char; 4096]
    var want                = root.copy()
    want.push_string("/dir")
    var via = root.copy()
    via.push_string("/dir/./../dir")
    if unsafe posix_libc::realpath(via.c_str(), unsafe &buf[0]) == &null {
        return 2
    }

    var canon: [c_char; 4096]
    if unsafe posix_libc::realpath(want.c_str(), unsafe &canon[0]) == &null {
        return 3
    }

    if !same(unsafe &buf[0], unsafe &canon[0]) {
        return 4
    }

    var link = root.copy()
    link.push_string("/link")
    if unsafe posix_libc::realpath(link.c_str(), unsafe &buf[0]) == &null {
        return 5
    }

    if !same(unsafe &buf[0], unsafe &canon[0]) {
        return 6
    }

    var missing = root.copy()
    missing.push_string("/no-such-file")
    if unsafe posix_libc::realpath(missing.c_str(), unsafe &buf[0]) != &null {
        return 7
    }

    if posix_libc::err() != posix_errno::ENOENT {
        return 8
    }

    return 0
}
