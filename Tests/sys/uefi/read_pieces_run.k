// A read of the UEFI console may ask for less than was typed: the line is
// kept and handed out in pieces, its newline last, and the next line starts
// after it. A character of three bytes comes through a buffer of one; which
// character the firmware makes of the typed bytes is its own affair. Two
// threads that read share the line while a third writes.
// (../legacy/inputs/read_pieces.k)

// CHECK:      nothing asked: 0
// CHECK:      [68 69 0a ] in 3
// CHECK:      [30 31 32 33 34 35 36 37 38 39 0a ] in 4
// CHECK:      [61 63 0a ] in 3
// CHECK:      [78 0a ] in 2
// CHECK:      [79 0a ] in 1
// CHECK:      [{{e[0-9a-f] [89ab][0-9a-f] [89ab][0-9a-f]}} 0a ] in 4
// CHECK:      [1b 5b 41 ] in 3
// CHECK-NEXT: pieces done

// PAIR:      written while they wait> abcde
// PAIR-NEXT: 6 bytes, all of the line: true

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi %t.pair.efi
// RUN: python3 %S/../../../Scripts/gen.py sys gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/read_pieces.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %kairo --sys-dir %t.sys %S/../legacy/inputs/read_pieces.k -DTHREADS --target=x86_64-unknown-uefi -o %t.pair.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --send "one> " 'hi\r' --send "three> " '0123456789\r' --send "back> " 'ab\x7fc\r' --send "two> " 'x\ry\r' --send "wide> " '\xe2\x82\xac\r' --send "raw> " '\x1b[A' --until "pieces done" | %FileCheck %s %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.pair.efi "--qemu=-smp 2" --send "wait> " 'abcde\r' --until "pieces done" | %FileCheck %s --check-prefix=PAIR %}
