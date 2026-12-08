// The sys::net run tests built for x86_64-windows-gnu and run under Wine:
// TCP, UDP, the timeouts, a once value set before main, and sys::poll's
// socket operations on the completion port (AcceptEx, ConnectEx, WSARecv,
// WSASend). Wine's ws2_32 refuses AF_UNIX (WSAEAFNOSUPPORT), so the poll
// test's Unix part, which needs a path argument, is not given one here.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/net_tcp_run.k -o %t/tcp.exe --cache-dir %t/c
// RUN: %wine %t/tcp.exe | %FileCheck %s
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/net_udp_run.k -o %t/udp.exe --cache-dir %t/c
// RUN: %wine %t/udp.exe | %FileCheck %s
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/net_timeout_run.k -o %t/timeout.exe --cache-dir %t/c
// RUN: %wine %t/timeout.exe | %FileCheck %s
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu %S/net_once_init_run.k -o %t/once.exe --cache-dir %t/c
// RUN: %wine %t/once.exe | %FileCheck %s
// RUN: %kairo --sys-dir %t/sys --target=x86_64-windows-gnu -DKAIRO_SYS_TEST %S/net_poll_run.k -o %t/poll.exe --cache-dir %t/c
// RUN: %wine %t/poll.exe | %FileCheck --check-prefix=POLL %s
// CHECK: ok
// POLL: backend: os
// POLL-NEXT: ok
