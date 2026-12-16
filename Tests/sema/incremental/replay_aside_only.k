// A replay step of asides alone checks nothing that is kept, so its line
// names its own mode (`aside`), not the label of the step before it.
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/p && cp -r %S/inputs/aside %t.d/p/s
// RUN: { python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry s/main.k --flag=-I --flag=s --flag=--threads=2 --flag=--incr-replay-in-place --two-tier --overlay --script %S/inputs/aside_only.replay --scratch %t.d/scratch || true; } | %FileCheck %s

// CHECK: step 1 kept_first: refresh {{.*}} ok
// CHECK: step 2 only_aside: aside (asides only, nothing kept) {{.*}} aside lib.k refresh {{.*}}
