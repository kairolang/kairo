// cpu::has and cpu::level fold to constants where the build's level already answers,
// and are one load of the detected value where it does not.

import sys::cpu

pub fn want_avx2() -> bool {
    return cpu::has(.Avx2)
}

pub fn want_avx512() -> bool {
    return cpu::has(.Avx512f)
}

pub fn want_level() -> u8 {
    return cpu::level() as u8
}

fn main() -> i32 {
    return (want_avx2() as u8 + want_avx512() as u8 + want_level()) as i32
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v4 -O2 %s --emit llvm-ir --emit-scope inputs -o %t.v4.ll
// RUN: %FileCheck --check-prefix=TOP --input-file %t.v4.ll %s
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64-v3 -O2 %s --emit llvm-ir --emit-scope inputs -o %t.v3.ll
// RUN: %FileCheck --check-prefix=MID --input-file %t.v3.ll %s
// TOP-LABEL: define {{.*}}want_avx2
// TOP-NEXT: entry:
// TOP-NEXT: ret i1 true
// TOP-LABEL: define {{.*}}want_avx512
// TOP-NEXT: entry:
// TOP-NEXT: ret i1 true
// TOP-LABEL: define {{.*}}want_level
// TOP-NEXT: entry:
// TOP-NEXT: ret i8 3
// MID-LABEL: define {{.*}}want_avx2
// MID-NEXT: entry:
// MID-NEXT: ret i1 true
// MID-LABEL: define {{.*}}want_avx512
// MID-NEXT: entry:
// MID-NEXT: load i64, ptr @{{.*}}detected_once
// MID-LABEL: define {{.*}}want_level
// MID-NEXT: entry:
// MID-NEXT: load i64, ptr @{{.*}}detected_once
