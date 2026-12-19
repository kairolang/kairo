// A member named through a `: type` parameter binds at no tree, so the
// access rule is the instance's: the body's own file and classes judge the
// member of the argument it names, as the same access written on that type
// would be (classes.mdx, Visibility). Under -fduck-generics the toolchain's
// mixins reach their deriving class this way (`self.dyn()->name`), and a
// duck function reaches a member of its argument (`x->name`).
//
// inputs/access_generic_receiver: fin.k's Fin derives mix.k's Mix<Fin>, whose
// body reads Fin's `priv` field (mix.k:7) and calls its `priv` method (mix.k:11);
// main.k's duck functions do the same (main.k:3, main.k:4). The `pub`
// members (g_, vis) are named from the same bodies and draw nothing. Each
// error says where the instance was made. access_generic_same_file.k is the
// side that must compile: a body in the file that declares the member.

// --- lit wiring -----------------------------------------------------------
// XFAIL until a duck parameter's member access is judged from the generic
// body's own file at each instance without refusing a CRTP base's calls into
// its derived class. When it XPASSes, delete the XFAIL.
// XFAIL: *
// RUN: cd %S/inputs/access_generic_receiver && { %kairo main.k -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: mix.k:7:{{[0-9]+}}: error [SC242E]: field 'f_' of 'Fin' is private
// CHECK-DAG: mix.k:11:{{[0-9]+}}: error [SC242E]: method 'hid' of 'Fin' is private
// CHECK-DAG: main.k:3:{{[0-9]+}}: error [SC242E]: field 'f_' of 'Fin' is private
// CHECK-DAG: main.k:4:{{[0-9]+}}: error [SC242E]: method 'hid' of 'Fin' is private
// CHECK-DAG: note [SC242N]: 'f_' is declared private here
// CHECK-DAG: note [SC242N]: 'hid' is declared private here
// CHECK-DAG: is instantiated here
