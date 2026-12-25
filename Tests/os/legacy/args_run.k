// main's argv and sys::args on a BIOS machine: the Multiboot command line
// QEMU writes ("<kernel> <append>"), split by GRUB's rule, on 32-bit and
// 64-bit images and under --freestanding; the kernel's name alone without
// -append; and an empty argument 0 in 16-bit code, which has no command
// line. (../inputs/args_words.k, ../inputs/args_count.k)

// CHECK: argv 7: <{{[^>]*}}> <one> <two three> <> <caf\xc3\xa9> <a b> <"q>
// CHECK-SAME: | ends in null: true
// CHECK-SAME: | args 7: <{{[^>]*}}> <one> <two three> <> <caf\xc3\xa9> <a b> <"q> | done
// ALONE: argv 1: <{{[^>]+}}> | ends in null: true | args 1: <{{[^>]+}}> | done
// C16: args=1 bytes=0 done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: qemu-system-x86
// RUN: rm -f %t.i686 %t.x64 %t.free %t.s1 %t.c16
// RUN: %kairo %S/../inputs/args_words.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.i686
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" \
// RUN:   --append 'one "two three" "" café a\ b \"q' \
// RUN:   | %FileCheck %s
// RUN: python3 %S/inputs/qemu_kernel.py %t.i686 --until "done" | %FileCheck %s --check-prefix=ALONE
// RUN: %kairo %S/../inputs/args_words.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.x64
// RUN: python3 %S/inputs/qemu_kernel.py %t.x64 --x86_64 --until "done" \
// RUN:   --append 'one "two three" "" café a\ b \"q' \
// RUN:   | %FileCheck %s
// RUN: %kairo %S/../inputs/args_words.k --target=i686-unknown-none-elf --freestanding --image=multiboot2 -o %t.free
// RUN: python3 %S/inputs/qemu_kernel.py %t.free --until "done" \
// RUN:   --append 'one "two three" "" café a\ b \"q' \
// RUN:   | %FileCheck %s
// RUN: %kairo %S/inputs/stage1_long.k \
// RUN:   --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs \
// RUN:   -Oz --image=boot-sector -o %t.s1
// RUN: %kairo %S/../inputs/args_count.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.c16
// RUN: %qemu_boot %t.disk %t.s1 %t.c16@1 --until "done" | %FileCheck %s --check-prefix=C16
