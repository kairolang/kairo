// -fduck-generics is hidden from --help. Its --help-hidden line says that a
// call in a `<T: type>` body whose receiver or an argument depends on the
// parameter is checked only per instance, at code generation, so a script
// that stops at --type-check-only knows it cannot rely on it for those calls.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --help-hidden | %FileCheck %s --check-prefix=HELP
// RUN: %kairo --help | %FileCheck %s --check-prefix=PLAIN
// PLAIN-NOT: duck-generics
// HELP: duck-generics
// HELP-SAME: checked per instance at code generation
// HELP-SAME: --type-check-only does not report its errors
