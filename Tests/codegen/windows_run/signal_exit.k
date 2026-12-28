// __builtin_signal on Windows ends with status 128 + the signal number, the
// status a POSIX shell shows (139 for SIGSEGV): the message reaches stderr,
// nothing after it runs, and no UCRT default action (status 3) intervenes.

import std::io::println

fn main() -> i32 {
    println("before")
    var m = "sig"
    __builtin_signal(m.data(), m.size(), SignalNumber::SIGSEGV)
}

// --- lit wiring ---
// REQUIRES: wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t.exe --cache-dir %t.d
// RUN: %wine %t.exe > %t.out 2> %t.err; test $? -eq 139
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR --match-full-lines < %t.err
// OUT:      before
// ERR:      sig
