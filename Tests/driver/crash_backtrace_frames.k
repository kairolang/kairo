// A crash in the compiler prints its stack frames. A static musl build has no
// backtrace(), so it needs the unwinder fallback in the LLVM support library:
// without it the dump ends after "Program arguments" and a bug report carries
// no frames. inputs/crash_backtrace_frames/segv.py starts the compiler on an
// input it waits for, sends SIGSEGV and reports what stderr holds. Frames are
// matched raw (#0), so no symbolizer is needed.
//
// A static build fails it until the LLVM it is built with has two fixes for
// crash reports: names are looked up where the C library has no backtrace(),
// and libunwind steps over a signal frame on x86_64 Linux. A glibc build has
// backtrace(). The LLVM update that brings the fixes removes the XFAIL line.

// --- lit wiring ---
// REQUIRES: host-linux
// XFAIL: kairo-static
// RUN: python3 %S/inputs/crash_backtrace_frames/segv.py %kairo_bin | %FileCheck %s
// CHECK: signal: 11
// CHECK-NEXT: stack dump: yes
// CHECK-NEXT: frame: yes
