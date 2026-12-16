// Which search directory answers for a module several files pin.
//
//   module_pins_shared_split  geo/circle.k and src/geo/square.k pin `shapes`;
//                             with -I src each lies in a search directory of
//                             its own: one path in two of them is an error,
//                             not the first one's half of the module
//   module_pins_shared_cwd    the working directory is the library `proj`;
//                             its files are looked for at every depth, though
//                             the directory is a search directory as well

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_split && { %kairo main.k -I src --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SPLIT
// RUN: cd %S/inputs/module_pins_shared_split && not %kairo main.k -I src --type-check-only > /dev/null 2>&1
// SPLIT: main.k:1:1: error [R017E]: ambiguous import 'shapes': it matches both '{{.*}}circle.k' and '{{.*}}square.k', in two search directories
//
// RUN: cd %S/inputs/module_pins_shared_split && %kairo main.k -I geo --type-check-only
//
// RUN: cd %S/inputs/module_pins_shared_cwd && %kairo main.k --type-check-only
