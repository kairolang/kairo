// One program, built once for x86-64's baseline, runs the copy of a function
// for the level of the CPU it runs on: a dispatch slot filled from sys::cpu's
// detected level. QEMU's CPU models give the levels below the machine's. A
// build whose level is the best one calls it directly (no slot), and
// --cpu-dispatch=static never dispatches.

import std::io
import sys::disp

fn main() -> i32 {
    io::println(f"variant {disp::variant()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, host-x86_64, run-x86_64-linux-musl, qemu-x86_64-user
// RUN: rm -rf %t.src %t.sys %t.*.exe
// RUN: cp -r %S/../../../Lib/sys %t.src
// RUN: cp %S/lib/disp.k %S/lib/disp_levels.k %t.src/
// RUN: python3 %S/../../../Scripts/sys_gen.py --sys %t.src gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 %s -o %t.base.exe
// RUN: qemu-x86_64 -cpu qemu64 %t.base.exe | %FileCheck --check-prefix=V1 %s
// RUN: qemu-x86_64 -cpu Nehalem %t.base.exe | %FileCheck --check-prefix=V2 %s
// RUN: qemu-x86_64 -cpu Haswell %t.base.exe | %FileCheck --check-prefix=V3 %s
// the machine itself: its own level, as /proc/cpuinfo gives it
// RUN: %t.base.exe > %t.host.out
// RUN: python3 %S/lib/host_level.py | diff - %t.host.out
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 %s -o %t.v3.exe
// RUN: qemu-x86_64 -cpu Haswell %t.v3.exe | %FileCheck --check-prefix=V3 %s
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 --cpu-dispatch=static %s -o %t.static.exe
// RUN: %t.static.exe | %FileCheck --check-prefix=V3 %s
// a build for the host's CPU has nothing above its level: auto is static there
// RUN: %kairo --sys-dir %t.sys %s -o %t.host.exe
// RUN: %t.host.exe > %t.host2.out
// RUN: python3 %S/lib/host_level.py | diff - %t.host2.out
// V1: variant 1
// V2: variant 2
// V3: variant 3
