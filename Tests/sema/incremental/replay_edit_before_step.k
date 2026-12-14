// An --incr-replay script whose first line is an edit, not a `step`, is
// refused with its own code.

// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/plan %t.d/p/s
// RUN: printf 'replace s/util.k:::return y * 3:::return 3 * y\n' > %t.d/bad.replay
// RUN: cd %t.d/p && { %kairo_bin --incr-replay=%t.d/bad.replay s/main.k -I s --threads=2 2>&1 || true; } | %FileCheck %s

// CHECK: error [U038E]: --incr-replay: an edit before the first `step`
