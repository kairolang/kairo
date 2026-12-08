// The success path of a generated sys function is the os call, one test of
// its result and one branch; everything else is out of line and cold
// (SYSGEN-4 R3). check_shape.py compares the sys wrappers of shape.k with its
// os wrappers on x86-64 baseline. Two broken trees must fail the check: one
// whose ERR_MIN is a variable the hot path loads, and one whose cold
// functions lost their cold marker.

// REQUIRES: host-linux, host-x86_64, llvm-objdump
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys -O2 --mcpu baseline --emit-scope=inputs -c %S/shape.k -o %t/shape.o
// RUN: %kairo --sys-dir %t/sys -O2 --mcpu baseline --emit-scope=inputs -c --emit llvm-ir %S/shape.k -o %t/shape.ll
// RUN: python3 %S/check_shape.py %objdump %t/shape.o %t/shape.ll | %FileCheck %s
// CHECK: read: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: write: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: monotonic_ns: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: map: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: send: hot path {{.*}} result tested once, calls only cold code{{$}}
// CHECK: recv: hot path {{.*}} result tested once, calls only cold code{{$}}

// RUN: cp -r %t/sys %t/var && sed -i 's/^pub eval ERR_MIN: usize/pub const ERR_MIN: usize/' %t/var/cold.k
// RUN: %kairo --sys-dir %t/var -O2 --mcpu baseline --emit-scope=inputs -c %S/shape.k -o %t/var.o
// RUN: %kairo --sys-dir %t/var -O2 --mcpu baseline --emit-scope=inputs -c --emit llvm-ir %S/shape.k -o %t/var.ll
// RUN: not python3 %S/check_shape.py %objdump %t/var.o %t/var.ll | %FileCheck --check-prefix=VAR %s
// VAR: read: hot path {{.*}}FAIL

// RUN: cp -r %t/sys %t/warm && sed -i 's/@cold_path//' %t/warm/*.k
// RUN: %kairo --sys-dir %t/warm -O2 --mcpu baseline --emit-scope=inputs -c %S/shape.k -o %t/warm.o
// RUN: %kairo --sys-dir %t/warm -O2 --mcpu baseline --emit-scope=inputs -c --emit llvm-ir %S/shape.k -o %t/warm.ll
// RUN: not python3 %S/check_shape.py %objdump %t/warm.o %t/warm.ll | %FileCheck --check-prefix=WARM %s
// WARM: read: {{.*}}calls non-cold {{.*}}FAIL
