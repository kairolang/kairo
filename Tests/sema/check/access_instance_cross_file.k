// A member named through a `: type` parameter is judged at each instance
// from the file the generic body is written in, whichever file makes the
// instance (classes.mdx, Visibility). inputs/access_instance_cross_file:
// use.k's Host derives base.k's Base and mix.k's Mix<Host>, whose body calls
// Base's `priv` method and reads its `priv` field: both SC242E, though
// neither name is written in use.k. open.k reaches a `pub` member, and
// own_main.k instantiates a body in the file that declares the `priv` field
// it reads: both clean.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/access_instance_cross_file && { %kairo use.k -fduck-generics --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: cd %S/inputs/access_instance_cross_file && %kairo open.k -fduck-generics --type-check-only 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// RUN: cd %S/inputs/access_instance_cross_file && %kairo own_main.k -fduck-generics --type-check-only 2>&1 | %FileCheck %s --check-prefix=CLEAN --allow-empty
// CHECK-DAG: mix.k:9:{{[0-9]+}}: error [SC242E]: method 'hidden' of 'Base' is private
// CHECK-DAG: mix.k:9:{{[0-9]+}}: error [SC242E]: field 'secret_' of 'Base' is private
// CHECK-DAG: note [I900N]: 'Mix<Host>' is instantiated here
// CLEAN-NOT: error [
