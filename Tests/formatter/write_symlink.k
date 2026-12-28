// RUN: rm -rf %t.d && mkdir -p %t.d/real %t.d/links
// RUN: printf 'fn a()   {\n}\n' > %t.d/real/a.k
// RUN: ln -s ../real/a.k %t.d/links/one.k && ln -s one.k %t.d/links/two.k
// RUN: %kfmt --write %t.d/links/two.k
// RUN: [ -L %t.d/links/two.k ] && [ -L %t.d/links/one.k ] && [ ! -L %t.d/real/a.k ]
// RUN: %FileCheck --strict-whitespace %s --input-file=%t.d/real/a.k
// RUN: ls %t.d/links %t.d/real | %FileCheck %s --check-prefix=LEFT
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// A link given to --write stays a link, and so does every link it goes
// through: the file at the end is the one rewritten.

// CHECK: fn a() {
// LEFT-NOT: tmp-
