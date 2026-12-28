// A file ktextract replaces keeps its permission bits although the umask would
// cut them; a new file gets the umask's.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/in %t.d/dest
// RUN: echo new > %t.d/in/shared && echo new > %t.d/in/fresh
// RUN: echo old > %t.d/dest/shared && chmod 0775 %t.d/dest/shared
// RUN: %kairo %S/../../../Extras/KaTAR/KTCompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktcompress
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: %t.d/ktcompress %t.d/in %t.d/a.ktar
// RUN: umask 022 && %t.d/ktextract %t.d/a.ktar %t.d/dest
// RUN: cat %t.d/dest/shared | %FileCheck %s --check-prefix=TEXT
// RUN: python3 -c "import os, sys; print([oct(os.stat(sys.argv[1] + n).st_mode & 0o7777) for n in ('/shared', '/fresh')])" %t.d/dest | %FileCheck %s
// TEXT: new
// CHECK: ['0o775', '0o644']
