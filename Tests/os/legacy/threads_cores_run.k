// Cores that cannot run threads like the boot core are left alone, on x86
// with no OS. A core the boot core's vector state does not fit (it has no
// XSAVE, or lacks an XCR0 bit the boot core turned on) is not started, so
// its CR4 and XSETBV writes fault with no handler to catch them; a core
// whose APIC id an xAPIC IPI cannot name (above 254) is not started either,
// where it would be reached as the core whose id is the low eight bits (the
// boot core itself). The threads run on the cores that fit. Each run has a
// control where the second core is like the boot core and runs threads too.
// (inputs/threads_cores.k, inputs/qemu_extra.py)

// FIT: cores: xsave 1
// FIT-NEXT: cores: ran on 2, work 1600000
// FIT-NEXT: cores: done
// NOXSAVE: cores: xsave 1
// NOXSAVE-NEXT: cores: ran on 1, work 1600000
// NOXSAVE-NEXT: cores: done
// XFIT: cores: ran on 2, work 1600000
// XFIT-NEXT: cores: done
// XAPIC: cores: x2apic was on 1
// XAPIC-NEXT: cores: ran on 1, work 1600000
// XAPIC-NEXT: cores: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.xs %t.xa %t.stage %t.x64
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores.k %S/inputs/threads_smp.c %S/inputs/threads_xsave.c -DXSAVE --target=i686-unknown-none-elf --image=multiboot2 -o %t.xs
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,maxcpus=2 -device max-i386-cpu,apic-id=1' %t.xs --cpu max --until "cores: done" | %FileCheck %s --check-prefix=FIT
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,maxcpus=2 -device max-i386-cpu,apic-id=1,xsave=off' %t.xs --cpu max --until "cores: done" | %FileCheck %s --check-prefix=NOXSAVE
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,maxcpus=2 -device max-i386-cpu,apic-id=1,avx=off' %t.xs --cpu max --until "cores: done" | %FileCheck %s --check-prefix=NOXSAVE
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores.k %S/inputs/threads_smp.c %S/inputs/threads_xsave.c -DXSAVE --target=x86_64-unknown-none-elf --image=flat --image-base 0x400000 -o %t.x64
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,maxcpus=2 -device max-x86_64-cpu,apic-id=1' %t.stage --initrd %t.x64 --x86_64 --cpu max --until "cores: done" | %FileCheck %s --check-prefix=FIT
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,maxcpus=2 -device max-x86_64-cpu,apic-id=1,xsave=off' %t.stage --initrd %t.x64 --x86_64 --cpu max --until "cores: done" | %FileCheck %s --check-prefix=NOXSAVE
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores.k %S/inputs/threads_smp.c %S/inputs/threads_x2apic.c -DXAPIC --target=i686-unknown-none-elf --image=multiboot2 -o %t.xa
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,sockets=2,cores=3,threads=33,maxcpus=198 -device max-i386-cpu,socket-id=1,core-id=0,thread-id=0' %t.xa --cpu max --until "cores: done" | %FileCheck %s --check-prefix=XAPIC
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_cores.k %S/inputs/threads_smp.c %S/inputs/threads_x2apic.c --target=i686-unknown-none-elf --image=multiboot2 -o %t.xa
// RUN: python3 %S/inputs/qemu_extra.py '-smp 1,sockets=2,cores=3,threads=33,maxcpus=198 -device max-i386-cpu,socket-id=1,core-id=0,thread-id=0' %t.xa --cpu max --until "cores: done" | %FileCheck %s --check-prefix=XFIT
