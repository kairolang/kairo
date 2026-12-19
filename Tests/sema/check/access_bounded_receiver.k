// A member named through a bounded parameter (`T derives Base`) binds at the
// template, to the bound's member, so its access is judged once there: a
// `priv` member of a base in another file is SC242E at the member
// (main.k:3, main.k:4), as when written on a `Base`. The `pub` member draws
// nothing. access_generic_receiver.k is the `: type` side, judged per
// instance.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/access_bounded_receiver && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: main.k:3:{{[0-9]+}}: error [SC242E]: field 'secret' of 'Base' is private
// CHECK: main.k:4:{{[0-9]+}}: error [SC242E]: method 'hid' of 'Base' is private
