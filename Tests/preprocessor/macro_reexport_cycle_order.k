// A file on an import cycle reaches a macro through a cycle-mate's
// `pub import`, and the walk order cannot hide it from that file, at any
// thread count. Both shapes once failed every run with R013E in b.k.
//
// far: rx/module.k re-exports a.k and b.k, and b.k imports rx back and uses
// a.k's amac!. a.k is off the cycle and imports z.k, so it sits a wave
// later than b.k unless the cycle's files wait for what the cycle imports
// from outside it.
//
// cross: rx/module.k re-exports b.k and c.k, b.k imports rx back and uses
// c.k's cmac!, and c.k imports b.k. c.k closes no cycle the scan meets
// (b.k is finished when c.k imports it), but it is on one all the same
// (module.k, c.k, b.k), so its macros are collected before any walk.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/macro_reexport_cycle_order/far && %kairo main.k --threads=1 -o %t.d/far1 --cache-dir %t.d/c1
// RUN: %t.d/far1; test $? -eq 47
// RUN: cd %S/inputs/macro_reexport_cycle_order/far && %kairo main.k --threads=4 -o %t.d/far4 --cache-dir %t.d/c2
// RUN: %t.d/far4; test $? -eq 47
// RUN: cd %S/inputs/macro_reexport_cycle_order/cross && %kairo main.k --threads=1 -o %t.d/cross1 --cache-dir %t.d/c3
// RUN: %t.d/cross1; test $? -eq 46
// RUN: cd %S/inputs/macro_reexport_cycle_order/cross && %kairo main.k --threads=4 -o %t.d/cross4 --cache-dir %t.d/c4
// RUN: %t.d/cross4; test $? -eq 46
