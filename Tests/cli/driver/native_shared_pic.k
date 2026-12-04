// A C/C++ input of a --shared link is compiled PIC on ELF, as the Kairo
// objects of the link are: under the driver's PIE default its globals take
// PC32 relocations and the shared object does not link. A PIC model the
// user chose (-fno-pic, --pic-level, --cxx-flags) still decides, and an
// executable keeps the driver's PIE.

pub fn kairo_side() -> i32 { return 3 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d

// The shared object links.
// RUN: %kairo --target=x86_64-linux-gnu --shared %s %S/inputs/native_shared_pic.cc -o %t.d/libpic.so --cache-dir %t.d/c
// RUN: test -s %t.d/libpic.so

// The C++ compile is PIC, not PIE.
// RUN: %kairo --target=x86_64-linux-gnu --shared %s %S/inputs/native_shared_pic.cc --print-jobs 2>&1 | grep -e '-main-file-name native_shared_pic.cc' | %FileCheck %s --check-prefix=SHARED --implicit-check-not=-pic-is-pie
// SHARED: -mrelocation-model pic -pic-level 2

// kcc -shared with mixed inputs takes the same decision.
// RUN: %if kcc %{ %kcc --target=x86_64-linux-gnu -### -shared %s %S/inputs/native_shared_pic.cc -o %t.d/libk.so 2>&1 | grep -e '-main-file-name native_shared_pic.cc' | %FileCheck %s --check-prefix=SHARED --implicit-check-not=-pic-is-pie %}

// An executable keeps the driver's PIE.
// RUN: %kairo --target=x86_64-linux-gnu %s %S/inputs/native_shared_pic.cc --print-jobs 2>&1 | grep -e '-main-file-name native_shared_pic.cc' | %FileCheck %s --check-prefix=EXE
// EXE: -mrelocation-model pic -pic-level 2 -pic-is-pie

// The user's model wins.
// RUN: %kairo --target=x86_64-linux-gnu --shared --cxx-flags=-fno-pic %s %S/inputs/native_shared_pic.cc --print-jobs 2>&1 | grep -e '-main-file-name native_shared_pic.cc' | %FileCheck %s --check-prefix=USER
// USER: -mrelocation-model static
