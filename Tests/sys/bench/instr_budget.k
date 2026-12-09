// sys::poll's submit and wait of one pipe read stay within an instruction
// budget per round (SYSGEN-4 R3), on io_uring where the kernel gives it and
// on epoll: perf's user-space count over 50000 and 100000 rounds. The round
// includes the write that makes the read ready. A poller that zeroes its
// event array on each wait or reports through the general reap is over it.

// REQUIRES: host-linux, host-x86_64, perf
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 -DKAIRO_SYS_TEST %S/hot.k -o %t/hot_t
// RUN: python3 %S/run.py --check-instr --exe %t/hot_t poll=260 poll_epoll=290 | %FileCheck %s
// CHECK: poll: within 260{{$}}
// CHECK: poll_epoll: within 290{{$}}

// fs::open_at, fs::metadata and rand::fill are @always_inline: an open and
// close, a metadata and a 16-byte fill each take exactly the measured count.
// Left out of line they take 125, 163 and 44 (baseline CPU, as %kairo builds).
// RUN: python3 %S/run.py --check-instr --exe %t/hot_t open_close=24 metadata=73 rand=24 | %FileCheck --check-prefix=INL %s
// INL: open_close: within 24{{$}}
// INL: metadata: within 73{{$}}
// INL: rand: within 24{{$}}
