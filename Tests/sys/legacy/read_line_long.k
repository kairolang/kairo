// A typed line longer than the console keeps: characters past 1020 bytes are
// dropped and not echoed, Backspace still takes the last kept one back, and
// Enter still ends the line. The next line is whole. 1030 keys at the
// runner's pace take a minute. (inputs/read_pieces.k)

// 1020 kept, the last one ("j") replaced by "Z", and the newline
// CHECK:      kept 1021, reads 146, starts 97 ends 90 10
// CHECK:      [6f 6b 0a ] in 3
// CHECK-NEXT: pieces done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, qemu-system-x86, long-tests
// RUN: rm -rf %t.sys %t.elf
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/inputs/read_pieces.k -DLONG --target=i686-unknown-none-elf --image=multiboot2 -o %t.elf
// RUN: python3 %S/../../os/legacy/inputs/qemu_kernel.py %t.elf --timeout 300 --send "long> " "$(printf 'abcdefghij%.0s' $(seq 103))"'\x7fZ\r' --send "next> " 'ok\r' --until "pieces done" | %FileCheck %s
