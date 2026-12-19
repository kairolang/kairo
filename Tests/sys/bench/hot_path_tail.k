// The failure arm of read, send and recv ends in `return <fn>_retry(...)`, a
// call to a cold function that returns the same panic result. The arm returns
// that result as it is (ret-forward), so the backend jumps to the retry: no
// phi per word of the result, no moves after the call, and nothing the arm
// needs after the call is kept across it. check_shape_tail.py holds the three
// to the counts that gives; the other wrappers keep hot_path_shape.k's.

// REQUIRES: host-linux, host-x86_64, llvm-objdump
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 --mcpu baseline --emit-scope=inputs -c %S/shape.k -o %t/shape.o
// RUN: %kairo --sys-dir %t/sys -O2 --mcpu baseline --emit-scope=inputs -c --emit llvm-ir %S/shape.k -o %t/shape.ll
// RUN: python3 %S/check_shape_tail.py %objdump %t/shape.o %t/shape.ll | %FileCheck %s
// CHECK: read: hot path sys {{[0-9]+}} os {{[0-9]+}} delta {{[0-9]+}} (budget 9), result tested once, calls only cold code{{$}}
// CHECK: write: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: monotonic_ns: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: map: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: send: hot path sys {{[0-9]+}} os {{[0-9]+}} delta {{[0-9]+}} (budget 8), result tested once, calls only cold code{{$}}
// CHECK: recv: hot path sys {{[0-9]+}} os {{[0-9]+}} delta {{[0-9]+}} (budget 11), result tested once, calls only cold code{{$}}

// With the pass off the arm keeps its merge and the counts of hot_path_shape.k.
// RUN: %kairo --sys-dir %t/sys -O2 --mcpu baseline --emit-scope=inputs --disable-kairo-pass=ret-forward -c %S/shape.k -o %t/off.o
// RUN: %kairo --sys-dir %t/sys -O2 --mcpu baseline --emit-scope=inputs --disable-kairo-pass=ret-forward -c --emit llvm-ir %S/shape.k -o %t/off.ll
// RUN: not python3 %S/check_shape_tail.py %objdump %t/off.o %t/off.ll | %FileCheck --check-prefix=OFF %s
// OFF: send: hot path {{.*}}FAIL
// OFF: recv: hot path {{.*}}FAIL
