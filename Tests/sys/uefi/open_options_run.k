// ../legacy_fs/inputs/open_options.k on UEFI, over the File protocol of the
// volume the image was loaded from.

// CHECK:      nofollow ok
// CHECK-NEXT: directory ok
// CHECK-NEXT: refused ok
// CHECK-NEXT: handle ok
// CHECK-NEXT: open options done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy_fs/inputs/open_options.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --until "open options done" | %FileCheck %s %}
