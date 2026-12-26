// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'fn a()   {\n}\n' > %t.d/a.k && cp %t.d/a.k %t.d/b.k && cp %t.d/a.k %t.d/c.k
// RUN: chmod 755 %t.d/a.k && chmod 600 %t.d/b.k && chmod 666 %t.d/c.k
// RUN: %kfmt --write %t.d
// RUN: %kfmt --check %t.d
// RUN: ls -l %t.d | %FileCheck %s
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// A rewritten file keeps its permissions, whatever the umask: an executable
// file stays one and a private file stays private.

// CHECK: -rwxr-xr-x{{.*}} a.k
// CHECK-NEXT: -rw-------{{.*}} b.k
// CHECK-NEXT: -rw-rw-rw-{{.*}} c.k
// CHECK-NOT: tmp-
