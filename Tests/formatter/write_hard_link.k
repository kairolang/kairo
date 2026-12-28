// RUN: rm -rf %t.d && mkdir -p %t.d/other
// RUN: printf 'fn a()   {\n}\n' > %t.d/a.k && ln %t.d/a.k %t.d/other/b.k
// RUN: %kfmt --write %t.d/a.k
// RUN: [ %t.d/a.k -ef %t.d/other/b.k ]
// RUN: %FileCheck --strict-whitespace %s --input-file=%t.d/other/b.k
// RUN: ls %t.d %t.d/other | %FileCheck %s --check-prefix=LEFT
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// A file with two names is one file after a rewrite too.

// CHECK: fn a() {
// LEFT-NOT: tmp-
