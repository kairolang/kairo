// A UEFI program starts at fn main as on every other target: the start code
// calls efi_main, and the os layer's efi_main, linked only when the program
// has none, calls main. main's 0 is EFI_SUCCESS and any other value v is
// EFI_ERROR | v: booted, a main that returns 3 fails as EFI_UNSUPPORTED (the
// error bit over 3), and the shell, which drops the error bit for
// %lasterror%, shows the program's own 3. A program that also defines
// efi_main enters there and main does not run.
// (inputs/main_program.k)

// CHECK: FS0:\> main.efi
// CHECK-NEXT: main: 10 items, last 27
// CHECK-NEXT: static data is ready
// CHECK: status 0x0
// CHECK: FS0:\> status.efi
// CHECK-NEXT: main: 10 items, last 27
// CHECK-NEXT: static data is ready
// CHECK: status 0x3
// CHECK: FS0:\> both.efi
// CHECK-NEXT: efi_main runs
// CHECK-NOT: main:
// CHECK: status 0x0
// CHECK: shell done

// BOOT: main: 10 items, last 27
// BOOT: {{failed to start .*: Unsupported}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-uefi
// RUN: rm -rf %t.esp && mkdir -p %t.esp
// RUN: %kairo %S/inputs/main_program.k --target=x86_64-unknown-uefi -o %t.esp/main.efi
// RUN: %kairo %S/inputs/main_program.k -DSTATUS --target=x86_64-unknown-uefi -o %t.esp/status.efi
// RUN: %kairo %S/inputs/main_program.k -DBOTH --target=x86_64-unknown-uefi -o %t.esp/both.efi
// RUN: printf '%%s\r\n' fs0: main.efi 'echo status %%lasterror%%' status.efi 'echo status %%lasterror%%' both.efi 'echo status %%lasterror%%' 'echo shell done' 'reset -s' > %t.esp/startup.nsh
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.esp/both.efi --files %t.esp --until "shell done" --send "ESC to exit" '\x1b[B\x1b[B\r' | %FileCheck %s %}
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.esp/status.efi --until "Unsupported" | %FileCheck %s --check-prefix=BOOT %}
