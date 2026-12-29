// The place a C++ default asks for can be written by clang itself: the
// constructor of a class with such a member. No call in the Kairo text says so,
// and the object is not stored

ffi "c++" import "inputs/caller_place.hh"

class Holder {
    pub var stamp: Stamp
}

fn main() -> i32 {
    var h = Holder()
    by_line(h.stamp.line)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/inputs && cp %s %t.d/member.k && cp %S/inputs/caller_place.hh %t.d/inputs/
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/member.k -o %t.d/a.exe --cache-dir %t.d/c && %t.d/a.exe > %t.d/first
// RUN: echo > %t.d/member.k && cat %s >> %t.d/member.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/member.k -o %t.d/a.exe --cache-dir %t.d/c && %t.d/a.exe > %t.d/second
// RUN: env KAIRO_NO_CACHE=1 %kairo %t.d/member.k -o %t.d/b.exe && %t.d/b.exe > %t.d/clean
// RUN: cmp %t.d/second %t.d/clean
// RUN: not cmp %t.d/first %t.d/clean
