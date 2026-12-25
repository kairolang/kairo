// A library that `-l` finds settles the crash and signal handlers of the
// program, not the oom handler: code compiled without that handler's macro takes
// a failed allocation as the end of the program, so a builtin library that
// returns from one would run it on.

eval if defined!(__KAIRO_CRASH_HANDLER_SET__) {
    compile_error!("crash handler found")
}

eval if defined!(__KAIRO_SIGNAL_HANDLER_SET__) {
    compile_error!("signal handler found")
}

eval if defined!(__KAIRO_OOM_HANDLER_SET__) {
    compile_error!("oom handler found")
}

fn main() { }

// CHECK-DAG: "crash handler found"
// CHECK-DAG: "signal handler found"

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, llvm-ar, default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: echo 'void kairo_crash_handler(void) {} void kairo_signal_handler(void) {} void kairo_oom_handler(void) {}' > %t.d/def.c
// RUN: %kcc -c %t.d/def.c -o %t.d/def.o
// RUN: %llvm-ar rcs %t.d/libdef.a %t.d/def.o
// RUN: { %kairo %s -L %t.d -l def -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not='"oom handler found"'
