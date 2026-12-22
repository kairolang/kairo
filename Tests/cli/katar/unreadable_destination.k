// ktextract opens the destination to reach what is in it, so a folder that can
// be written and searched but not read is refused, and the message says why.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: non-root
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/in %t.d/dest && echo x > %t.d/in/f && chmod 0300 %t.d/dest
// RUN: %kairo %S/../../../Extras/KaTAR/KTCompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktcompress
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: %t.d/ktcompress %t.d/in %t.d/a.ktar
// RUN: { %t.d/ktextract %t.d/a.ktar %t.d/dest; echo "exit $?"; \
// RUN:   chmod 0755 %t.d/dest; ls -A %t.d/dest; echo end; } | %FileCheck %s
// CHECK: Error: cannot open '{{.*}}dest': reading the folder is not permitted
// CHECK-NEXT: exit 1
// CHECK-NEXT: end
