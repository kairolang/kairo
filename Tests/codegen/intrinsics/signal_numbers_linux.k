// SignalNumber on Linux has the Linux numbering: SIGUSR1 is 10, SIGCHLD 17 and SIGBUS 7. signal_numbers/linux.k holds
// the table.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-aarch64-linux-musl
// RUN: rm -f %t.o
// RUN: %kairo -c --target x86_64-linux-musl %S/signal_numbers/linux.k -o %t.o 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo -c --target aarch64-linux-musl %S/signal_numbers/linux.k -o %t.o 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// CLEAN-NOT: error
