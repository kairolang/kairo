// A read of the console may ask for less than was typed: the line is kept
// and handed out in pieces, its newline last, and the next line starts after
// it. Bytes of one character, or of one key in raw mode, stay for the next
// read. A NUL on the serial line is no key and does not end the input. In
// 16-bit code through the BIOS, in 32-bit and 64-bit code from COM1 and the
// PS/2 keyboard. Two threads that read share the line while a third
// writes. (inputs/read_pieces.k)

// CHECK:      nothing asked: 0
// CHECK:      [68 69 0a ] in 3
// CHECK:      [30 31 32 33 34 35 36 37 38 39 0a ] in 4
// CHECK:      [61 63 0a ] in 3
// CHECK:      [78 0a ] in 2
// CHECK:      [79 0a ] in 1
// WIDE:       [c3 a9 0a ] in 3
// CHECK:      [1b 5b 41 ] in 3
// CHECK-NEXT: pieces done

// PAIR:      written while they wait> abcde
// PAIR-NEXT: 6 bytes, all of the line: true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86
// RUN: rm -rf %t.sys %t.s1 %t.s2 %t.elf %t.x64 %t.pair
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo %S/../../os/legacy/inputs/stage1_big.k --target=i686-unknown-none-code16 --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs -Oz --image=boot-sector -o %t.s1
// RUN: %kairo --sys-dir %t.sys %S/inputs/read_pieces.k --target=i686-unknown-none-code16 -Oz --image=flat -o %t.s2
// RUN: %qemu_boot %t.disk %t.s1 %t.s2@1 --send "one> " 'hi\r' --send "three> " '0123456789\r' --send "back> " 'ab\x7fc\r' --send "two> " 'x\ry\r' --send "wide> " '\r' --send "raw> " '\x1b[A' --until "pieces done" | %FileCheck %s
// RUN: %kairo --sys-dir %t.sys %S/inputs/read_pieces.k --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --send "one> " 'h\x00i\r' --send "three> " '0123456789\r' --send "back> " 'ab\x7fc\r' --send "two> " 'x\ry\r' --send "wide> " '\xe9\r' --send "raw> " '\x01csendkey up\n\x01c' --until "pieces done" | %FileCheck %s --check-prefixes=CHECK,WIDE
// RUN: %kairo --sys-dir %t.sys %S/inputs/read_pieces.k --target=x86_64-unknown-none-elf --image=multiboot2 -o %t.x64
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.x64 --x86_64 --send "one> " 'h\x00i\r' --send "three> " '0123456789\r' --send "back> " 'ab\x7fc\r' --send "two> " 'x\ry\r' --send "wide> " '\xe9\r' --send "raw> " '\x01csendkey up\n\x01c' --until "pieces done" | %FileCheck %s --check-prefixes=CHECK,WIDE
// RUN: %kairo --sys-dir %t.sys %S/inputs/read_pieces.k -DTHREADS --target=i686-unknown-none-elf --image=multiboot2 -o %t.pair
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.pair --smp 2 --send "wait> " 'abcde\r' --until "pieces done" | %FileCheck %s --check-prefix=PAIR
