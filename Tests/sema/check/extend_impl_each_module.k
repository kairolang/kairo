// One type made to conform to one interface by an `extend X impl I` in a
// module that declares neither (inputs/extend_impl_each_module: shape.k has
// Point and Draw, ma.k and mb.k each conform Point to Draw). A program that
// reaches only one of the two compiles and runs on that one's members,
// through a direct call and through a generic bound. Two such blocks in one
// file that both declare the requirement are one member declared twice.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.a.exe %t.b.exe
// RUN: cd %S/inputs/extend_impl_each_module && %kairo a_only.k -o %t.a.exe
// RUN: %t.a.exe | %FileCheck %s --check-prefix=A
// RUN: cd %S/inputs/extend_impl_each_module && %kairo b_only.k -o %t.b.exe
// RUN: %t.b.exe | %FileCheck %s --check-prefix=B
// RUN: cd %S/inputs/extend_impl_each_module && { %kairo same_file.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=SAME --implicit-check-not="error ["
// A: 10 10 10
// B: 20 20 20
// SAME: same_file.k:3:{{[0-9]+}}: error [R041E]: class member 'draw' cannot be redeclared
// SAME: same_file.k:2:{{[0-9]+}}: note [R041N]: previous declaration is here
