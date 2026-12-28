// RUN: chmod -Rf u+w %t.d || true; rm -rf %t.d && mkdir -p %t.d/dir
// RUN: printf 'fn a()   {\n}\n' > %t.d/dir/a.k && cp %t.d/dir/a.k %t.d/ro.k && cp %t.d/ro.k %t.d/old.k
// RUN: chmod 555 %t.d/dir && chmod 444 %t.d/ro.k
// RUN: %kfmt --write %t.d/dir/a.k; e=$?; chmod 755 %t.d/dir; exit $e
// RUN: %FileCheck --strict-whitespace %s --input-file=%t.d/dir/a.k
// RUN: ls %t.d/dir | %FileCheck %s --check-prefix=LEFT
// RUN: [ -w %t.d/ro.k ] || { { %kfmt --write %t.d/ro.k 2>&1 || true; } | %FileCheck %s --check-prefix=RO && cmp %t.d/ro.k %t.d/old.k; }
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// A file is rewritten in a directory that takes no new file. A read-only file
// is not, though its directory would let a rename replace it.

// CHECK: fn a() {
// LEFT-NOT: tmp-
// RO: ro.k: cannot write: {{[Pp]}}ermission denied
