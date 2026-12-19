// A crash in the compiler prints its stack frames. A static musl build has no
// backtrace(), so it needs the unwinder fallback in the LLVM support library:
// without it the dump ends after "Program arguments" and a bug report carries
// no frames. inputs/crash_backtrace_frames/segv.py starts the compiler on an
// input it waits for, sends SIGSEGV and reports what stderr holds. Frames are
// matched raw (#0), so no symbolizer is needed.
//
// Red until the fork's Signals.inc keeps _Unwind_Backtrace on musl and the
// installed compiler is rebuilt with it.

// --- lit wiring ---
// REQUIRES: host-linux
// RUN: python3 %S/inputs/crash_backtrace_frames/segv.py %kairo_bin | %FileCheck %s
// CHECK: signal: 11
// CHECK-NEXT: stack dump: yes
// CHECK-NEXT: frame: yes
