// Each sys operation of hot.k makes no more syscalls than the os calls it
// stands for (SYSGEN-4 R7), counted with strace over 200 and 400 rounds. A
// tree whose read makes one call more must fail the count.

// REQUIRES: host-linux, host-x86_64, strace
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 %S/hot.k -o %t/hot
// RUN: python3 %S/run.py --check-calls --exe %t/hot | %FileCheck %s
// CHECK: read: sys 1 (read 1) os 1 (read 1){{$}}
// CHECK: write: sys 1 (write 1) os 1 (write 1){{$}}
// CHECK: open_close: sys 2 {{.*}}{{[)]$}}
// CHECK: metadata: sys 1 {{.*}}{{[)]$}}
// CHECK: rand: sys 1 (getrandom 1) os 1 (getrandom 1){{$}}
// CHECK: map: sys 2 (mmap 1 munmap 1) os 2 (mmap 1 munmap 1){{$}}
// CHECK: sync: sys 2 (futex 2) os 2 (futex 2){{$}}
// CHECK: net: sys 2 (recvfrom 1 sendto 1) os 2 (recvfrom 1 sendto 1){{$}}
// CHECK: thread: sys {{.*}}{{[)]$}}
// CHECK: poll: sys {{.*}}{{[)]$}}

// RUN: cp -r %t/sys %t/extra
// RUN: sed -i 's/^\( *\)const r = unsafe os_linux_sys::read(a0, a1, a1n)$/\1unsafe os_linux_sys::read(a0, a1, 0)\n&/' %t/extra/handle.k
// RUN: %kairo --sys-dir %t/extra -O2 %S/hot.k -o %t/hot.extra
// RUN: not python3 %S/run.py --check-calls --exe %t/hot.extra read | %FileCheck --check-prefix=EXTRA %s
// EXTRA: read: sys 2 (read 2) os 1 (read 1)  FAIL

// On musl, pthread_create blocks every signal across the clone itself, so a
// spawn through sys makes the same rt_sigprocmask calls as one through
// pthread_create alone; elsewhere sys adds the pair and the new thread's
// restore (run.py's EXTRA).
// RUN: %kairo --sys-dir %t/sys -O2 --target x86_64-linux-musl %S/hot.k -o %t/hot.musl
// RUN: python3 %S/run.py --check-calls --exe %t/hot.musl thread | %FileCheck --check-prefix=MUSL %s
// MUSL: thread: sys {{.*}} rt_sigprocmask 4) os {{.*}} rt_sigprocmask 4){{$}}
