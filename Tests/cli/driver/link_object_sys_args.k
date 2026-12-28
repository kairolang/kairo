// A file that uses sys::args is compiled with -c and linked by a second command.
// The Kairo library lacks the module: it reads the argument record by weak
// symbols, for which a linker takes no object out of a library, so the link
// stops at the undefined symbol. The test passes when such a link has the record

import std::println
import sys::args

fn main() {
    println(f"{args::count()} arguments")
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// UNSUPPORTED: host-windows
// XFAIL: *
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %s -c -o %t.d/k.o
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c %kairo %t.d/k.o --kairo-lib -o %t.d/k.exe
// RUN: %t.d/k.exe one | %FileCheck %s
// CHECK: 2 arguments
