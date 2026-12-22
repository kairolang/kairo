// RUN: rm -rf %t.exe %t.win.exe %t.d && mkdir -p %t.d
// RUN: %kairo %s -I %S -O0 --target=x86_64-windows-gnu --mcpu=baseline --cache-dir %t.d/win0 -o %t.win.exe
// RUN: %kairo %s -I %S -O2 --target=x86_64-windows-gnu --mcpu=baseline --cache-dir %t.d/win2 -o %t.win.exe
// RUN: %if wine %{ %wine %t.win.exe %}
// RUN: %kairo %s -I %S -O0 --target=x86_64-linux-musl --mcpu=baseline --emit=llvm-ir --cache-dir %t.d/ir
// RUN: cat %t.d/ir/line.companion.ll | %FileCheck %s --check-prefix=BASE
// RUN: cat %t.d/ir/line.companion-avx.ll | %FileCheck %s --check-prefix=KEYED
// RUN: %kairo %s -I %S -O2 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: %t.exe
// REQUIRES: host-x86_64, run-x86_64-linux-musl, sysroot-x86_64-windows-gnu, shell
//
// The companions of a line file see every body the program's headers hold,
// and define only what the line file reaches. A header body it does not reach
// may name a library the program does not link (lib.hh), and COFF reports
// that name even where nothing calls the body.

ffi "c++" import "lib.hh" as h

import self::line

// BASE-NOT: {{[sS]}}hape
// BASE: define weak_odr {{.*}}@_ZN4base4halfEi(
// BASE-NOT: {{[sS]}}hape

// KEYED-NOT: {{[sS]}}hape

fn main() -> i32 {
    // Nothing calls the line file: its code needs a CPU with its level.
    return (unsafe h::linked(2)) - 4
}
