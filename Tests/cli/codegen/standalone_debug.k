// -f[no-]standalone-debug, a clang word of --cxx-flags, picks how much each of
// Kairo's own units says about the types it names, on every target: Apple's
// describe them all in full by default, the others leave a class to the object
// with its constructor. Without -g it asks for nothing.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-clang-args -g --target=arm64-apple-macos11 | %FileCheck %s --check-prefix=FULL
// RUN: %kairo %s --print-clang-args -g --target=arm64-apple-macos11 --cxx-flags=-fno-standalone-debug | %FileCheck %s --check-prefix=HOMED
// RUN: %kairo %s --print-clang-args -g --target=x86_64-linux-musl --cxx-flags=-fstandalone-debug | %FileCheck %s --check-prefix=FULL
// RUN: %kairo %s --print-clang-args -g --target=x86_64-linux-musl --cxx-flags=-fstandalone-debug --cxx-flags=-fno-standalone-debug | %FileCheck %s --check-prefix=HOMED
// RUN: %kairo %s --print-clang-args --cxx-flags=-fstandalone-debug | %FileCheck %s --check-prefix=NONE
// FULL: -debug-info-kind=standalone
// HOMED: -debug-info-kind=constructor
// NONE-NOT: -debug-info-kind
