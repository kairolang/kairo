// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: awk 'BEGIN { for (i = 0; i < 300; i++) print "fn go" i "()   {a();b();c()}" }' > %t.d/old.k
// RUN: cp %t.d/old.k %t.d/a.k && chmod 644 %t.d/a.k
// RUN: { (ulimit -c 0; ulimit -f 1; exec %kfmt --write %t.d/a.k) > /dev/null 2>&1 && echo survived || echo killed; } | %FileCheck %s
// RUN: cmp %t.d/a.k %t.d/old.k
// RUN: ls %t.d | %FileCheck %s --check-prefix=LEFT
// RUN: %kfmt --write %t.d/a.k
// RUN: %kfmt --check %t.d/a.k
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// SIGXFSZ, sent at the first byte past the file size limit, ends kfmt in the
// middle of its write. The source is whole and the temporary is gone, as after
// an interrupt.

// CHECK: killed
// LEFT-NOT: tmp-
