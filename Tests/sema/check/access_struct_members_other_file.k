// A struct's members are `pub` when no visibility is written, wherever the
// struct is used: inputs/access_struct_members_other_file/main.k builds `P`
// with braces, reads its fields, calls its operator and `Q`'s constructor
// from another file with no SC242E. A member written `priv` is still
// private: `Kept.shut` is SC242E at both uses in main.k, and lib.k gets
// S114W for writing it.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/access_struct_members_other_file && { %kairo main.k --type-check-only -A S114W 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// RUN: cd %S/inputs/access_struct_members_other_file && { %kairo lib.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=OWN --implicit-check-not="error ["
// CHECK: main.k:11:29: error [SC242E]: field 'shut' of 'Kept' is private
// CHECK: main.k:12:40: error [SC242E]: field 'shut' of 'Kept' is private
// OWN: lib.k:14:5: warning [S114W]: 'priv' on a struct member
// OWN-NOT: warning [
