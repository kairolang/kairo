// ktextract reaches what is in a folder without reading it, so a destination and
// a folder in it that may be written and searched but not read are extracted
// into.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: non-root
// UNSUPPORTED: host-windows
// RUN: chmod -R u+rwx %t.d 2>/dev/null || true
// RUN: rm -rf %t.d
// RUN: mkdir -p %t.d/in/sub %t.d/dest/sub && echo top > %t.d/in/f && echo deep > %t.d/in/sub/g
// RUN: chmod 0300 %t.d/dest/sub %t.d/dest
// RUN: %kairo %S/../../../Extras/KaTAR/KTCompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktcompress
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: %t.d/ktcompress %t.d/in %t.d/a.ktar
// RUN: { %t.d/ktextract %t.d/a.ktar %t.d/dest 2>&1; echo "exit $?"; \
// RUN:   chmod 0755 %t.d/dest %t.d/dest/sub; cat %t.d/dest/f %t.d/dest/sub/g; } | %FileCheck %s
// CHECK-NOT: Error
// CHECK: exit 0
// CHECK-NEXT: top
// CHECK-NEXT: deep

// a folder that may be written but not searched fails as the step does: it is
// no unsafe entry
// RUN: mkdir %t.d/shut && chmod 0200 %t.d/shut
// RUN: { %t.d/ktextract %t.d/a.ktar %t.d/shut 2>&1; chmod 0755 %t.d/shut; } | %FileCheck --check-prefix=SHUT %s
// SHUT-NOT: unsafe
// SHUT: Error: cannot

// a link that leads out to where nothing may be looked up is still an unsafe
// entry, and nothing is written through it
// RUN: mkdir -p %t.d/out %t.d/locked/x && ln -s %t.d/locked/x %t.d/out/sub && chmod 0000 %t.d/locked
// RUN: { %t.d/ktextract %t.d/a.ktar %t.d/out 2>&1; chmod 0755 %t.d/locked; ls -A %t.d/locked/x; echo end; } | %FileCheck --check-prefix=LINK %s
// LINK: Error: refusing unsafe entry 'sub/g': path passes through a symbolic link
// LINK-NOT: {{^}}g
// LINK: {{^}}end
