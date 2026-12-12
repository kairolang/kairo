// sys::watch on FreeBSD carries two engines: inotify, chosen at open on
// FreeBSD 15 and later and reached through syscall(2) and __specialfd (the
// 14.4 floor's libc has no inotify symbol), and kqueue below 15. The watch
// object of each FreeBSD arch calls both engines' kernel interfaces, and the
// program links against the 14.4 floor's libc, which has timerfd and syscall.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, llvm-nm, sysroot-x86_64-freebsd, sysroot-aarch64-freebsd
// RUN: rm -rf %t.sys %t.x86_64 %t.aarch64 %t.x86_64.exe %t.aarch64.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo -c --sys-dir %t.sys --target x86_64-unknown-freebsd --cache-dir %t.x86_64 %S/watch_lib/use_watch.k
// RUN: %nm %t.x86_64/kairo/sys/watch.o | %FileCheck --check-prefix=BOTH %s
// RUN: %kairo --sys-dir %t.sys --target x86_64-unknown-freebsd %S/watch_lib/use_watch.k -o %t.x86_64.exe
// RUN: %nm %t.x86_64.exe | %FileCheck --check-prefix=LINKED %s
// RUN: %kairo -c --sys-dir %t.sys --target aarch64-unknown-freebsd --cache-dir %t.aarch64 %S/watch_lib/use_watch.k
// RUN: %nm %t.aarch64/kairo/sys/watch.o | %FileCheck --check-prefix=BOTH %s
// RUN: %kairo --sys-dir %t.sys --target aarch64-unknown-freebsd %S/watch_lib/use_watch.k -o %t.aarch64.exe
// RUN: %nm %t.aarch64.exe | %FileCheck --check-prefix=LINKED %s
// BOTH-DAG: U kqueue
// BOTH-DAG: U syscall
// BOTH-DAG: U timerfd_create
// BOTH-DAG: U timerfd_settime
// LINKED-DAG: {{[TW]}} syscall
// LINKED-DAG: {{[TW]}} timerfd_create
// LINKED-DAG: {{[TW]}} timerfd_settime
// LINKED-DAG: {{[TW]}} kqueue
