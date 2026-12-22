// ../legacy_fs/inputs/create_dir_at.k on UEFI, over the File protocol of the
// volume the image was loaded from.

// CHECK:      under ok
// CHECK-NEXT: taken ok
// CHECK-NEXT: paths ok
// CHECK-NEXT: no directory ok
// CHECK-NEXT: open_at ok
// CHECK-NEXT: metadata_at ok
// CHECK-NEXT: remove_at ok
// CHECK-NEXT: rename_at ok
// CHECK-NEXT: empty name ok
// CHECK-NEXT: create dir at done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-uefi
// RUN: rm -rf %t.sys %t.efi
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %S/../legacy_fs/inputs/create_dir_at.k --target=x86_64-unknown-uefi -o %t.efi
// RUN: %if uefi-run-x86_64 %{ %uefi_run x86_64 %t.efi --scratch --until "create dir at done" | %FileCheck %s %}
