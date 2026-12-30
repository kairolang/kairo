// Threads on four cores in x86_64 images built with -Oz: at 4 MiB; at 64 KiB,
// where the cores start from the page after the image; and at 64 KiB with an
// end past 0x9E000, the last page a SIPI can name, where they start from
// 0x8000 under it
// (inputs/threads_low_program.k, inputs/threads_low.c)

// CHECK: low: threads ran on 4 cores

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86, shell
// RUN: rm -rf %t.sys %t.4m %t.64k %t.end %t.stage %t.stage.64k
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: sed 's/0x400000/0x10000/' %S/inputs/long_stage.c > %t.stage.c
// RUN: %kairo %S/inputs/long_stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage
// RUN: %kairo %t.stage.c --target=i686-unknown-none-elf --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --image=multiboot2 --entry stage_main -o %t.stage.64k
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_low_program.k %S/inputs/threads_low.c --target=x86_64-unknown-none-elf -Oz --image=flat --image-base 0x400000 -o %t.4m
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage --initrd %t.4m --x86_64 --smp 4 --until "on 4 cores" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_low_program.k %S/inputs/threads_low.c --target=x86_64-unknown-none-elf -Oz --image=flat --image-base 0x10000 --map-file %t.map -o %t.64k
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage.64k --initrd %t.64k --x86_64 --smp 4 --until "on 4 cores" | %FileCheck %s
// RUN: python3 -c "import re, sys; e = int(re.search(r'^ *([0-9a-f]+) .*PROVIDE\(_end = ', open(sys.argv[1]).read(), re.M).group(1), 16); print('#define PAD', 0x9F000 - e); print('#include \"%S/inputs/threads_low.c\"')" %t.map > %t.pad.c
// RUN: %kairo --sys-dir %t.sys %S/inputs/threads_low_program.k %t.pad.c --target=x86_64-unknown-none-elf -Oz --image=flat --image-base 0x10000 -o %t.end
// RUN: python3 %S/inputs/qemu_kernel.py %t.stage.64k --initrd %t.end --x86_64 --smp 4 --until "on 4 cores" | %FileCheck %s
