ffi "c" import "tag.h" as t
import fnmod

fn main() -> i32 {
    var v = t::make_hid(7)
    return unsafe fnmod::read(unsafe (&v as unsafe *fnmod::Hid))
}

// --- lit wiring -----------------------------------------------------------
// A tag hidden by a function of the same name (`struct hid` beside `int
// hid(struct hid *)`) is reachable only elaborated. Here the first header
// parse sees the tag alone (tag.h, as <sys/signal.h> declares `struct
// sigaction`); fnmod.k's parse sees the function too (fn.h, as <signal.h>
// declares `sigaction`). fnmod's signatures still spell the tag `struct`.
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=BUILD --allow-empty
// BUILD-NOT: {{error|warning}}
// RUN: %t.exe; test $? -eq 7
