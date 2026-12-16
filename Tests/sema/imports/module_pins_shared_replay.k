// A live check whose edit changes a file's own pin is a full check: the file
// is then another module, which other files import (inputs/
// module_pins_shared_incr, pin_moves.replay). An edit that leaves the pin
// alone is re-checked in place. Every step prints what a fresh run does.

// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/module_pins_shared_incr %t.d/p
// RUN: python3 %S/../../../Scripts/incr_replay_check.py --kairo %kairo_bin --root %t.d/p --entry main.k --flag=--threads=2 --flag=--incr-replay-in-place --overlay --script %S/inputs/module_pins_shared_incr/pin_moves.replay --scratch %t.d/scratch | %FileCheck %s --implicit-check-not=DIFFERS

// CHECK: step 0 initial: full (the first check) {{.*}} ok
// CHECK: step 1 body: refresh ({{[0-9]+}} of {{[0-9]+}} files) {{.*}} ok
// CHECK: step 2 pin_moves: full (the file's module path changed) {{.*}} ok
// CHECK: step 3 pin_back: full ({{.*}}) {{.*}} ok
