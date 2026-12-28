// A file that pins its module path is reached by that path and never by its
// place, in every form that leads to it (module_pins_shared_anchored.k has the
// self:: and module:: forms). The refusal names the path to write, and is the
// one error of the import or path.
//
// inputs/module_pins_by_place: vec/dot.k pins `math::vec`.
//   plain.k   import vec::dot
//   item.k    import vec::dot::dot, a name in it
//   both.k    the pinned path and the place in one file
//   library.k import geo::round, where geo is a library and geo/round.k pins
//             `geo::shapes`: `round` is then a name of geo's module.k,
//             which has none
//   path.k    geo::round::area, the same path with no import
//   forms.k   the place as a glob, a name list, an alias, a `pub import` and
//             in an `eval if`
//
// The place of a pinned file is free for a file that has the path, with no
// error (legal.k, with -I other):
//   same::place   same/place.k, whose pin is its place
//   dir::part     dir/part/module.k; dir/part.k pins `dir::other`
//   taken::name   elsewhere.k, which pins it; taken/name.k pins another
//   vec::dot      other/vec/dot.k, which pins nothing

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_by_place && { %kairo plain.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PLAIN --implicit-check-not='error ['
// PLAIN: plain.k:1:1: error [R001E]: 'vec::dot' names 'dot.k', which pins module 'math::vec': a file that pins its module path is reached by that path, never by its place; write 'math::vec'
//
// RUN: cd %S/inputs/module_pins_by_place && { %kairo item.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ITEM --implicit-check-not='error ['
// ITEM: item.k:1:1: error [R001E]: 'vec::dot' names 'dot.k', which pins module 'math::vec': {{.*}}; write 'math::vec'
//
// RUN: cd %S/inputs/module_pins_by_place && { %kairo both.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH --implicit-check-not='error ['
// BOTH: both.k:2:1: error [R001E]: 'vec::dot' names 'dot.k', which pins module 'math::vec': {{.*}}; write 'math::vec'
//
// RUN: cd %S/inputs/module_pins_by_place && { %kairo path.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PATH --implicit-check-not='error ['
// PATH: path.k:1:32: error [R025E]: no member named 'round' in module 'geo'
//
// RUN: cd %S/inputs/module_pins_by_place && { %kairo library.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LIBRARY
// LIBRARY: library.k:1:13: error [R015E]: 'round' is not declared in module 'geo'
//
// RUN: cd %S/inputs/module_pins_by_place && { %kairo forms.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FORMS
// FORMS-DAG: forms.k:1:{{[0-9]+}}: error [R001E]: 'vec::dot' names 'dot.k', which pins module 'math::vec': {{.*}}; write 'math::vec'
// FORMS-DAG: forms.k:2:{{[0-9]+}}: error [R001E]: 'vec::dot' names 'dot.k', which pins module 'math::vec': {{.*}}; write 'math::vec'
// FORMS-DAG: forms.k:3:{{[0-9]+}}: error [R001E]: 'vec::dot' names 'dot.k', which pins module 'math::vec': {{.*}}; write 'math::vec'
// FORMS-DAG: forms.k:4:{{[0-9]+}}: error [R001E]: 'dir::fin' names 'fin.k', which pins module 'dir::right': {{.*}}; write 'dir::right'
// FORMS-DAG: forms.k:7:{{[0-9]+}}: error [R001E]: 'dir::wing' names 'wing.k', which pins module 'dir::left': {{.*}}; write 'dir::left'
//
// A name's declaration in a pinned file is offered by the pinned path.
// RUN: cd %S/inputs/module_pins_by_place && { %kairo hint.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=HINT
// HINT: hint.k:3:43: error [R020E]: use of undeclared identifier 'dot'
// HINT-NEXT: fix-it:{{.*}}import math::vec::dot"
//
// A file without a pin is offered by its place.
// RUN: cd %S/inputs/module_pins_by_place && { %kairo hint_unpinned.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=UNPINNED
// UNPINNED: hint_unpinned.k:3:27: error [R020E]: use of undeclared identifier 'six'
// UNPINNED-NEXT: fix-it:{{.*}}import self::helper::six"
//
// The pinned path, and the pinned file itself as the input, stay legal.
// RUN: cd %S/inputs/module_pins_by_place && %kairo pin.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=LEGAL --allow-empty
// RUN: cd %S/inputs/module_pins_by_place && %kairo vec/dot.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=LEGAL --allow-empty
// LEGAL-NOT: error [
//
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/module_pins_by_place && %kairo -I other legal.k -o %t.exe --cache-dir %t.d/cache
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 1 2 3 13
