// ktextract opens the destination to reach what is in it. That takes search
// permission on the folders above it: without it the destination is refused,
// and the message says why.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: non-root
// UNSUPPORTED: host-windows
// RUN: test ! -d %t.d/p || chmod 0755 %t.d/p
// RUN: rm -rf %t.d && mkdir -p %t.d/in %t.d/p/dest && echo x > %t.d/in/f && chmod 0600 %t.d/p
// RUN: %kairo %S/../../../Extras/KaTAR/KTCompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktcompress
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: %t.d/ktcompress %t.d/in %t.d/a.ktar
// RUN: { %t.d/ktextract %t.d/a.ktar %t.d/p/dest 2>&1; echo "exit $?"; \
// RUN:   chmod 0755 %t.d/p; ls -A %t.d/p/dest; echo end; } | %FileCheck %s
// CHECK: Error: cannot open '{{.*}}dest': permission denied
// CHECK-NEXT: exit 1
// CHECK-NEXT: end
