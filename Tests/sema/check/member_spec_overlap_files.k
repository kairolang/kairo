// Member specializations of one class in files that do not import each other:
// an overlap is an error of the check, reported in the file of the
// specialization it names, and one that a third file resolves is not. The
// same holds when the files are the inputs of one command, in any order. A
// file whose errors keep its specializations unknown may hold the one that
// resolves the overlap, so nothing is reported beside its errors.

// RUN: cd %S/inputs/member_spec_overlap && { %kairo main_overlap.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: cd %S/inputs/member_spec_overlap && { %kairo main_overlap.k --type-check-only --sema-threads=1 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: cd %S/inputs/member_spec_overlap && { %kairo args.k inst.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: inst.k:6:{{[0-9]+}}: error [SC333E]: two specializations of 'm' both apply to one instance and argument list
// CHECK: args.k:6:{{[0-9]+}}: note [SC333N]: the other specialization is here

// RUN: cd %S/inputs/member_spec_overlap && %kairo main_resolved.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: cd %S/inputs/member_spec_overlap && %kairo args.k inst.k both.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// RUN: cd %S/inputs/member_spec_overlap && %kairo both.k inst.k args.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: {{error|warning}}

// RUN: cd %S/inputs/member_spec_overlap && { %kairo main_alike.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ALIKE --implicit-check-not="error ["
// ALIKE: both_again.k:6:{{[0-9]+}}: error [SC333E]: two specializations of 'm' both apply to one instance and argument list
// ALIKE: both.k:6:{{[0-9]+}}: note [SC333N]: the other specialization is here

// RUN: cd %S/inputs/member_spec_overlap && { %kairo main_broken.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BROKEN --implicit-check-not=SC333E
// BROKEN: both_broken.k:5:{{[0-9]+}}: error [
