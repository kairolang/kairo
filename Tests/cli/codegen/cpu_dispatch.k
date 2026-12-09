// --cpu-dispatch decides whether library code built per CPU level calls
// through a slot chosen from the running CPU (sys's `cpu` lines read it as
// `defined!(__kairo_cpu_dispatch__)`). auto, the default, dispatches only
// where the build does not target the host's CPU: a --target, --march or
// --mcpu names the baseline of a portable binary. static never dispatches,
// runtime always does, and kernel mode, which builds no vector code, is
// static under auto.

import std::io

fn main() -> i32 {
    eval if defined!(__kairo_cpu_dispatch__) {
        io::println("dispatch: on")
    } else {
        io::println("dispatch: off")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-x86_64, host-linux, run-x86_64-linux-musl
// RUN: rm -f %t.*.exe
// RUN: %kairo --target x86_64-linux-musl %s -o %t.t.exe && %t.t.exe | %FileCheck --check-prefix=ON %s
// RUN: %kairo --target x86_64-linux-musl --mcpu=x86-64-v3 %s -o %t.m.exe && %t.m.exe | %FileCheck --check-prefix=ON %s
// RUN: %kairo --target x86_64-linux-musl --cpu-dispatch=static %s -o %t.s.exe && %t.s.exe | %FileCheck --check-prefix=OFF %s
// RUN: %kairo --target x86_64-linux-musl --cpu-dispatch=runtime %s -o %t.r.exe && %t.r.exe | %FileCheck --check-prefix=ON %s
// RUN: %kairo --target x86_64-linux-musl --print-clang-args %s | %FileCheck --check-prefix=ARGS %s
// RUN: %kairo --target x86_64-linux-musl --kernel-mode --print-clang-args %s | %FileCheck --check-prefix=KM %s
// the host's own CPU (`--mcpu=` drops the suite's baseline): nothing above its level can run here
// RUN: %kairo --mcpu= --cpu-dispatch=auto %s -o %t.h.exe && %t.h.exe | %FileCheck --check-prefix=OFF %s
// RUN: %kairo --mcpu= --cpu-dispatch=runtime %s -o %t.hr.exe && %t.hr.exe | %FileCheck --check-prefix=ON %s
// RUN: %kairo --mcpu=baseline %s -o %t.b.exe && %t.b.exe | %FileCheck --check-prefix=ON %s
// RUN: not %kairo --cpu-dispatch=sometimes %s -o %t.x.exe 2>&1 | %FileCheck --check-prefix=BAD %s
// runtime asks for vector variants that kernel mode cannot run: an error, never a silent static build
// RUN: not %kairo --target x86_64-linux-musl --kernel-mode --cpu-dispatch=runtime --type-check-only %s 2>&1 | %FileCheck --check-prefix=KMRT %s
// RUN: %kairo --target x86_64-linux-musl --kernel-mode --cpu-dispatch=static --print-clang-args %s | %FileCheck --check-prefix=KM %s
// ON: dispatch: on
// OFF: dispatch: off
// BAD: sometimes
// KMRT: error [U001E]: --cpu-dispatch=runtime cannot be combined with --kernel-mode
// KMRT: note [U001N]: kernel mode builds no vector code
// ARGS: -D__kairo_env_musl__=1 -D__kairo_cpu_dispatch__=1
// KM-NOT: cpu_dispatch
// KM: -D__kairo_env_musl__=1
// KM-NOT: cpu_dispatch
