// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'fn a()   {\n}\n' > %t.d/a.k
// RUN: %kfmt --write %t.d/a.k %t.d/a.k
// RUN: %FileCheck --strict-whitespace %s --input-file=%t.d/a.k
//
// The second time the file holds what kfmt itself wrote: that is no edit made
// while it was being formatted.

// CHECK: fn a() {
