// os::linux::libc::realpath on the host: a path through "." and ".." comes
// back canonical, a symlink is resolved to its target, and a missing path
// fails with null and errno ENOENT.

// RUN: rm -rf %t && mkdir -p %t/dir && ln -s %t/dir %t/link
// RUN: %kairo %s -o %t/run
// RUN: %t/run %t

import std::ctypes::c_char
import std::os::linux::libc as l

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
    want.push_str("/dir")
    var via = root.copy()
    via.push_str("/dir/./../dir")
    if l::realpath(via.c_str(), unsafe &buf[0]) == &null {
        return 2
    }

    var canon: [c_char; 4096]
    if l::realpath(want.c_str(), unsafe &canon[0]) == &null {
        return 3
    }

    if !same(unsafe &buf[0], unsafe &canon[0]) {
        return 4
    }

    var link = root.copy()
    link.push_str("/link")
    if l::realpath(link.c_str(), unsafe &buf[0]) == &null {
        return 5
    }

    if !same(unsafe &buf[0], unsafe &canon[0]) {
        return 6
    }

    var missing = root.copy()
    missing.push_str("/no-such-file")
    if l::realpath(missing.c_str(), unsafe &buf[0]) != &null {
        return 7
    }

    if l::err() != l::ENOENT {
        return 8
    }

    return 0
}
