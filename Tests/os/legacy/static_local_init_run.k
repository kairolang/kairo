// A function-local `static` with a run-time initialiser is built once, on the
// first call, on every tier: the same source as on a hosted target. One is a
// scalar built by a call, one a runtime array whose length is the first
// call's argument; a later call with another length sees the first array
// again. The image's start code and the compiler's one-time guard have to
// supply what a hosted C++ runtime would (__cxa_guard_acquire and
// __cxa_guard_release).

ffi "c" fn os_rt_say(msg: *const u8, len: usize)

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var calls: usize = 0

@no_inline
fn config_len(n: usize) -> usize {
    calls += 1
    return n
}

fn scalar() -> usize {
    static s: usize = config_len(3)
    s += 1
    return s
}

fn counter(n: usize) -> usize {
    static hits: [usize; n]
    for i in 0..hits.size() {
        hits[i] += 1
    }

    return hits[0] * 100 + hits.size()
}

fn main() -> i32 {
    var a = scalar()
    var b = scalar()
    say(f"scalar {a} {b}")
    say(f"initialiser ran {calls} time")
    var c = counter(4)
    var d = counter(9)
    say(f"array {c} {d}")
    say("static: done")
    return 0
}

// CHECK:      scalar 4 5
// CHECK-NEXT: initialiser ran 1 time
// CHECK-NEXT: array 104 204
// CHECK-NEXT: static: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --target=i686-unknown-none-elf --image=multiboot2 -o %t.d/os.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.d/os.elf --until "static: done" | %FileCheck %s
// RUN: %kairo %s --freestanding --target=i686-unknown-none-elf --image=multiboot2 -o %t.d/free.elf
// RUN: python3 %S/inputs/qemu_kernel.py %t.d/free.elf --until "static: done" | %FileCheck %s
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.d/stage
// RUN: %kairo %s --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.d/x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.d/stage --initrd %t.d/x64 --x86_64 --until "static: done" | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_long.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.d/s1
// RUN: %kairo %s --target=i686-unknown-none-code16 -Oz --image=flat -o %t.d/s2
// RUN: python3 %S/inputs/qemu_boot.py %S/inputs/kvm/qemu-system-i386 %t.d/disk %t.d/s1 %t.d/s2@1 --until "static: done" | %FileCheck %s
