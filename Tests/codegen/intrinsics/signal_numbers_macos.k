// SignalNumber on macOS (arm64 and x86_64) has the numbers of its sys/signal.h: SIGUSR1 is 30, SIGCHLD 20 and
// SIGBUS 10, and SIGSTKFLT and SIGPWR do not exist. signal_numbers/bsd.k holds the table.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-arm64-macosx, sysroot-x86_64-macosx
// RUN: rm -f %t.o
// RUN: %kairo -c --target arm64-apple-macosx11.0 %S/signal_numbers/bsd.k -o %t.o 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo -c --target x86_64-apple-macosx10.15 %S/signal_numbers/bsd.k -o %t.o 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: not %kairo --type-check-only --target arm64-apple-macosx11.0 %S/signal_numbers/bsd_absent.k 2>&1 | %FileCheck --check-prefix=ABSENT %s
// RUN: not %kairo --type-check-only --target x86_64-apple-macosx10.15 %S/signal_numbers/bsd_absent.k 2>&1 | %FileCheck --check-prefix=ABSENT %s
// CLEAN-NOT: error
// ABSENT: bsd_absent.k:4:{{[0-9]+}}: error [R025E]: no member named 'SIGSTKFLT' in 'SignalNumber'
// ABSENT: bsd_absent.k:5:{{[0-9]+}}: error [R025E]: no member named 'SIGPWR' in 'SignalNumber'
