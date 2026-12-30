// Which search directory answers for a module several files pin.
//
//   module_pins_shared_split  geo/circle.k and src/geo/square.k pin `shapes`;
//                             the working directory holds both, so they are
//                             the two halves of one module, also when -I src
//                             or -I geo reaches one of them a second time
//   module_pins_shared_cwd    the working directory is the library `proj`;
//                             its files are looked for at every depth, though
//                             the directory is a search directory as well

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_split && %kairo main.k -I src --type-check-only
//
// RUN: cd %S/inputs/module_pins_shared_split && %kairo main.k -I geo --type-check-only
//
// RUN: cd %S/inputs/module_pins_shared_cwd && %kairo main.k --type-check-only
//
// A file below -I src gets the same module as one in the working directory.
// RUN: rm -rf %t.u && cp -r %S/inputs/module_pins_shared_split %t.u && cp %t.u/main.k %t.u/src/user.k
// RUN: cd %t.u && %kairo src/user.k -I src --type-check-only
//
// Two search directories of which neither holds the other are still an error:
// a path in both has two answers, not two halves.
// RUN: rm -rf %t.d && mkdir -p %t.d/run && cp -r %S/inputs/module_pins_shared_split %t.d/s
// RUN: cp %t.d/s/main.k %t.d/run
// RUN: cd %t.d/run && { %kairo main.k -I ../s/geo -I ../s/src --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SPLIT
// RUN: cd %t.d/run && not %kairo main.k -I ../s/geo -I ../s/src --type-check-only > /dev/null 2>&1
// SPLIT: main.k:1:1: error [R017E]: ambiguous import 'shapes': it matches both '{{.*}}circle.k' and '{{.*}}square.k', in two search directories
