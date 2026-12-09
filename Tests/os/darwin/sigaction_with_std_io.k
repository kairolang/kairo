// std::io and os::posix::libc in one program on macOS. std::io's C
// headers reach <sys/signal.h>, which declares `struct sigaction` without
// the function of the same name; os's shim sees both (<signal.h>), so the
// type is spelled `struct ::sigaction` in os's signatures. The same program
// builds unchanged for Linux, where one header declares both.
import std::io
import os::posix::libc

fn main() -> i32 {
    io::println("hi")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-macosx, sysroot-arm64-macosx, sysroot-x86_64-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s --target x86_64-apple-macosx14 -c -o %t/x86_64.o 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target arm64-apple-macosx14 -c -o %t/arm64.o 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: %kairo %s --target x86_64-linux-musl -c -o %t/linux.o 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: test -s %t/x86_64.o && test -s %t/arm64.o && test -s %t/linux.o
// CLEAN-NOT: {{error|warning}}
