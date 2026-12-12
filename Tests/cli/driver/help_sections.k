// --help lists every flag under one of eight headings, in the order a user
// reaches for them, and --help-hidden groups its flags under the same
// headings. A flag with no heading would print under "Other options:". The
// positional line says what the inputs are.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo --help | %FileCheck %s
// CHECK: USAGE:
// CHECK: Build and output:
// CHECK-NEXT: -o, --output
// CHECK: Inputs, paths and caches:
// CHECK-NEXT: -I, --include
// CHECK: Language and checks:
// CHECK: Code generation and optimisation:
// CHECK-NEXT: -O <value>
// CHECK: Target and CPU:
// CHECK-NEXT: --target <value>
// CHECK: Linking and libraries:
// CHECK: Diagnostics and progress:
// CHECK: Information and tools:
// CHECK: -h, --help
// CHECK: <files...>
// CHECK-SAME: input source, object, or library files (required)
// RUN: %kairo --help | %FileCheck %s --check-prefix=PLAIN
// PLAIN-NOT: Other options:
// PLAIN-NOT: OPTIONS:
// RUN: %kairo --help-hidden | %FileCheck %s --check-prefix=HIDDEN
// HIDDEN: Language and checks:
// HIDDEN-NOT: Other options:
// HIDDEN: <files...>
// HIDDEN-SAME: input source, object, or library files (required)
