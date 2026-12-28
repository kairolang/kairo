// main's argv and sys::args on UEFI, from a loader that is not the Shell
// (inputs/args_loader.c): LoadOptions split by the Shell's rule behind the
// image's path, and nothing for data that is not text; then from the Shell,
// whose arguments come split. (../inputs/args_words.k)

// CHECK: case text
// CHECK-NEXT: argv 8: <\args.efi> <one> <two three> <> <caf\xc3\xa9> <a"b> <^x> <\xf0\x9f\x98\x80>
// CHECK-NEXT: ends in null: true
// CHECK-NEXT: args 8: <\args.efi> <one> <two three> <> <caf\xc3\xa9> <a"b> <^x> <\xf0\x9f\x98\x80>
// CHECK: case none
// CHECK-NEXT: argv 1: <\args.efi>{{$}}
// CHECK: case empty
// CHECK-NEXT: argv 1: <\args.efi>{{$}}
// CHECK: case binary
// CHECK-NEXT: argv 1: <\args.efi>{{$}}
// CHECK: case odd
// CHECK-NEXT: argv 1: <\args.efi>{{$}}
// CHECK: case unterminated
// CHECK-NEXT: argv 2: <\args.efi> <seen>{{$}}
// CHECK: case surrogate
// CHECK-NEXT: argv 2: <\args.efi> <a\xed\xa0\x80b>{{$}}
// CHECK: case line end
// CHECK-NEXT: argv 3: <\args.efi> <x> <y>{{$}}
// CHECK: case two lines
// CHECK-NEXT: argv 1: <\args.efi>{{$}}

// The Shell: argument 0 is the name it was run by.
// CHECK: argv 8: <{{[^>]*}}args.efi> <one> <two three> <> <caf\xc3\xa9> <a"b> <^x> <q "r>
// CHECK-NEXT: ends in null: true
// CHECK-NEXT: args 8: <{{[^>]*}}args.efi> <one> <two three> <> <caf\xc3\xa9> <a"b> <^x> <q "r>
// CHECK: argv 1: <{{[^>]*}}args.efi>{{$}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi, shell
// RUN: rm -rf %t.esp && mkdir -p %t.esp
// RUN: %kairo %S/../inputs/args_words.k --target=x86_64-unknown-uefi -o %t.esp/args.efi
// RUN: %kairo %S/inputs/args_loader.k %S/inputs/args_loader.c --target=x86_64-unknown-uefi -o %t.esp/load.efi
// RUN: iconv -f UTF-8 -t UTF-16 %S/inputs/args_startup.nsh > %t.esp/startup.nsh
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.esp/load.efi --files %t.esp \
// RUN:   --send "ESC to exit" '\x1b[B\x1b[B\r' | %FileCheck %s %}
