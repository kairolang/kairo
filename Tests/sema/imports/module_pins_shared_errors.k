// Where a file's own `module a::b` pin is wrong (inputs/module_pins_shared_errors):
//
//   geometry/stray.k  inside library `geo`, pins a path not under `geo`
//   late.k            the pin is not the file's first declaration
//   twice.k           a second pin
//   dup_main.k        `import dup` loads dup_a.k and dup_b.k, which both
//                     define `X` in one namespace (the overloads of `same`
//                     stand)
//   twin_main.k       `import twin` reaches twin.k by its place and
//                     twin_pin.k by its pin: only one of them pins `twin`
//   same_main.k       one/part.k and two/part.k both pin `same_name`, and
//                     would write one header

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo geometry/stray.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=GEO
// RUN: cd %S/inputs/module_pins_shared_errors && not %kairo geometry/stray.k --type-check-only > /dev/null 2>&1
// GEO: stray.k:1:1: error [R064E]: `module shapes` is not under library 'geo', which holds this file; inside a library a file pins a path that starts with the library's name
// GEO-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo late.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LATE
// LATE: late.k:3:1: error [R064E]: `module late_path` is not the first declaration of this file, so it is not the file's module path; a pin is read from the first declaration only
// LATE-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo twice.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TWICE
// TWICE: twice.k:2:1: error [R064E]: a second bare `module` declaration; a file has one module path, from its first declaration
// TWICE-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo dup_main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DUP
// RUN: cd %S/inputs/module_pins_shared_errors && not %kairo dup_main.k --type-check-only > /dev/null 2>&1
// DUP: dup_main.k:1:1: error [R029E]: 'X' is defined in two files of module 'dup', which share one namespace
// DUP: dup_a.k:{{[0-9]+}}:{{[0-9]+}}: note [R029N]: 'X' is defined here
// DUP: dup_b.k:{{[0-9]+}}:{{[0-9]+}}: note [R029N]: and here
// DUP-NOT: 'same'
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo twin_main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TWIN
// TWIN: error [R018E]: '{{.*}}twin.k' and '{{.*}}twin_pin.k' are both module 'twin', and only one of them pins it
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo same_main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SAME
// SAME: error [R018E]: '{{.*}}one/part.k' and '{{.*}}two/part.k' both pin module 'same_name' and have one file name, so they would write one C++ header: rename one
