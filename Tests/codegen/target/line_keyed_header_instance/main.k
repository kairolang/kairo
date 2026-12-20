// RUN: rm -rf %t.exe %t.win.exe %t.d && mkdir -p %t.d
// RUN: %kairo %s -I %S -O1 --target=x86_64-linux-musl --mcpu=baseline --emit=llvm-ir --cache-dir %t.d/ir
// RUN: cat %t.d/ir/line.companion-avx.ll | %FileCheck %s --check-prefix=KEYED
// RUN: %kairo %s -I %S -O1 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: %t.exe
// RUN: %kairo %s -I %S -O1 --target=x86_64-windows-gnu --mcpu=baseline -o %t.win.exe
// RUN: %if wine %{ %wine %t.win.exe %}
// REQUIRES: host-x86_64, run-x86_64-linux-musl, sysroot-x86_64-windows-gnu, shell
//
// A keyed companion compiles the header set at its key's level, where a
// header can instantiate bodies no baseline object does (lanes.hh). The
// tagged copy it keeps of lanes_first<8> calls a lambda whose signature has
// no key: the companion defines that lambda itself, as a local copy, so the
// link never misses it (COFF reports the miss even where nothing calls the
// copy).

ffi "c++" import "lanes.hh" as h

import self::line

// KEYED: define weak_odr hidden {{.*}}@_Z11lanes_firstILi8EEiDvT__i.kl.avx(
// KEYED-NOT: declare {{.*}}@_ZZ11lanes_firstILi8EEiDvT__iENKUlhE_clEh

fn main() -> i32 {
    var a: [i32; 8] = [1, 2, 3, 4, 5, 6, 7, 8]
    return unsafe h::lanes_finder()->find(unsafe &a[0], 3) - 2
}
