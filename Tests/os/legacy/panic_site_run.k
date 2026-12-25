// A panic's file, line and column on a target with no OS. No loader runs the
// image's constructors for a list of site tables there, and the objects have
// none: the first lookup lists the image's one table. A C++ file reads the
// place through the emitted header of inputs/panic_site_lib.k
// (inputs/panic_site_host.cc), in 16-bit code, in a 32-bit kernel and in a
// 64-bit one.

// CHECK: a result has no site
// CHECK: raised at {{.*}}panic_site_lib.k:5:9, done

// HOOKS-NOT: panic_sites_{{[cd]}}tor

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo -I %S/inputs %S/inputs/panic_site_program.k --target=i686-unknown-none-elf -fno-exceptions --type-check-only --emit-headers %t.d/h32
// RUN: %kairo -I %S/inputs %S/inputs/panic_site_program.k %S/inputs/panic_site_host.cc -I %t.d/h32 --target=i686-unknown-none-elf -fno-exceptions --image=multiboot2 -o %t.d/k32.elf
// RUN: %nm %t.d/k32.elf | %FileCheck %s --check-prefix=HOOKS --allow-empty
// RUN: python3 %S/inputs/qemu_kernel.py %t.d/k32.elf --until "done" | %FileCheck %s
// RUN: %kairo -I %S/inputs %S/inputs/panic_site_program.k --target=x86_64-unknown-none-elf -fno-exceptions --type-check-only --emit-headers %t.d/h64
// RUN: %kairo -I %S/inputs %S/inputs/panic_site_program.k %S/inputs/panic_site_host.cc -I %t.d/h64 --target=x86_64-unknown-none-elf -fno-exceptions --image=multiboot2 -o %t.d/k64.elf
// RUN: %nm %t.d/k64.elf | %FileCheck %s --check-prefix=HOOKS --allow-empty
// RUN: python3 %S/inputs/qemu_kernel.py %t.d/k64.elf --x86_64 --until "done" | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_long.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.d/s1
// RUN: %kairo -I %S/inputs %S/inputs/panic_site_program.k --target=i686-unknown-none-code16 -fno-exceptions --type-check-only --emit-headers %t.d/h16
// RUN: %kairo -I %S/inputs %S/inputs/panic_site_program.k %S/inputs/panic_site_host.cc -I %t.d/h16 --target=i686-unknown-none-code16 -fno-exceptions -Oz --image=flat -o %t.d/s2
// RUN: %qemu_boot %t.d/disk %t.d/s1 %t.d/s2@1 --until "done" | %FileCheck %s
