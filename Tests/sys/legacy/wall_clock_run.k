// The date on a PC with no UEFI comes from its CMOS clock, in a 16-bit, a
// 32-bit and a 64-bit program: read once, on from there by the counter. A
// clock at an old date lost its battery, and the date is not known. A time
// the program states stands in for that clock. Two threads that ask first
// together get one date. (inputs/wall_clock.k)

// CHECK:      date: right
// CHECK-NEXT: goes on: true
// CHECK-NEXT: wall_ns: true
// CHECK-NEXT: at -300: right
// CHECK-NEXT: at 60: right
// CHECK-NEXT: wall clock done

// OLD:      date: not known
// OLD-NEXT: at -300: not known
// OLD-NEXT: at 60: not known
// OLD-NEXT: wall clock done

// ZONE:     set_wall_zone: a zone is at most 1440 minutes
// ZONE-NOT: wall clock done

// PAIR:      two threads: right and right, together true
// PAIR-NEXT: date: right

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2 %t.elf %t.x64 %t.stated %t.zone %t.pair
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo %S/../../os/legacy/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/wall_clock.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --rtc base=2027-03-04T05:06:07 --until "wall clock done" | %FileCheck %s
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --rtc base=2001-02-03T04:05:06 --until "wall clock done" | %FileCheck %s --check-prefix=OLD
// RUN: %kairo --sys-dir %t.sys %S/inputs/wall_clock.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --rtc base=2027-03-04T05:06:07 --until "wall clock done" | %FileCheck %s
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --rtc base=2001-02-03T04:05:06 --until "wall clock done" | %FileCheck %s --check-prefix=OLD
// RUN: %kairo --sys-dir %t.sys %S/inputs/wall_clock.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.x64
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.x64 --x86_64 --rtc base=2027-03-04T05:06:07 --until "wall clock done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/wall_clock.k -DSTATED --target=i686-unknown-none-elf --image=multiboot2 -o %t.stated
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.stated --rtc base=2001-02-03T04:05:06 --until "wall clock done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/wall_clock.k -DBADZONE --target=i686-unknown-none-elf --image=multiboot2 -o %t.zone
// RUN: { python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.zone --timeout 5 --rtc base=2027-03-04T05:06:07 --until "a zone is at most 1440 minutes" || true; } | %FileCheck %s --check-prefix=ZONE
// RUN: %kairo --sys-dir %t.sys %S/inputs/wall_clock.k -DTHREADS --target=i686-unknown-none-elf --image=multiboot2 -o %t.pair
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.pair --smp 2 --rtc base=2027-03-04T05:06:07 --until "wall clock done" | %FileCheck %s --check-prefix=PAIR
