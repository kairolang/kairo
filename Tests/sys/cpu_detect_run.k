// sys::cpu on this machine agrees with the kernel: the level and each feature a program
// reads at run time match the flags /proc/cpuinfo lists. The program is built for the
// lowest x86-64 level, so every answer above it comes from detection.

import std::io
import sys::cpu

fn show(name: string, f: cpu::Feature) {
    io::println(f"{name} {cpu::has(f) as u8}")
}

fn main() -> i32 {
    show("sse2", .Sse2)
    show("sse3", .Sse3)
    show("ssse3", .Ssse3)
    show("sse41", .Sse41)
    show("sse42", .Sse42)
    show("popcnt", .Popcnt)
    show("avx", .Avx)
    show("avx2", .Avx2)
    show("bmi1", .Bmi1)
    show("bmi2", .Bmi2)
    show("fma", .Fma)
    show("lzcnt", .Lzcnt)
    show("movbe", .Movbe)
    show("avx512f", .Avx512f)
    show("avx512bw", .Avx512bw)
    show("avx512cd", .Avx512cd)
    show("avx512dq", .Avx512dq)
    show("avx512vl", .Avx512vl)
    show("aes", .Aes)
    show("pclmul", .Pclmul)
    show("sha", .Sha)
    show("rdrand", .Rdrand)
    show("rdseed", .Rdseed)
    show("invariant_tsc", .InvariantTsc)
    io::println(f"level {cpu::level() as u8}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, run-x86_64-linux-musl
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys --target x86_64-linux-musl --mcpu=x86-64 %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: python3 %S/cpu_lib/check_cpuinfo.py %t.out | %FileCheck %s
// CHECK: cpu agrees
