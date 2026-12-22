// A file that pins its own module path is reached by that path. A path
// anchored at its place, `self::` or `module::`, is an error that names the
// pin; an anchored path never looks where the module's other files are, so
// it could reach only part of the module. The path still binds the file,
// so its uses add no errors (inputs/module_pins_shared_errors).
//
//   anchored_import.k   import self::dup_a       dup_a.k pins `dup`
//   anchored_path.k     self::dup_a::X, no import
//   geometry/user.k     import module::parts     parts.k pins `geo::parts`

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo anchored_import.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=IMP
// RUN: cd %S/inputs/module_pins_shared_errors && not %kairo anchored_import.k --type-check-only > /dev/null 2>&1
// IMP: anchored_import.k:1:1: error [R001E]: 'self::dup_a' names 'dup_a.k', which pins module 'dup': a file that pins its module path is reached by that path, never by its place; write 'dup'
// IMP-NOT: error
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo anchored_path.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PATH
// PATH: anchored_path.k:2:12: error [R001E]: 'self::dup_a' names 'dup_a.k', which pins module 'dup': a file that pins its module path is reached by that path, never by its place; write 'dup'
// PATH-NOT: error
//
// RUN: cd %S/inputs/module_pins_shared_errors && { %kairo geometry/user.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=MOD
// MOD: user.k:1:1: error [R001E]: 'module::parts' names 'parts.k', which pins module 'geo::parts': a file that pins its module path is reached by that path, never by its place; write 'geo::parts'
// MOD-NOT: error
