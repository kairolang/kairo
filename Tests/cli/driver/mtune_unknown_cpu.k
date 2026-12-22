fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// --mtune names a CPU on every target, so an unknown one is P006E before the
// backend start (I006F), as for --march. A real CPU and native pass (native
// names the host's CPU, so it runs where the host is the target's arch).
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu --mtune=bogus 2>&1 || true; } | %FileCheck %s --implicit-check-not=I006F
// CHECK: error [P006E]: unknown target CPU 'bogus' given to --mtune for target 'x86_64-unknown-linux-gnu'
// CHECK: note [P006N]: run with --print-cpus --target=x86_64-unknown-linux-gnu to list valid values
// RUN: %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu --mtune=haswell
// RUN: %if host-x86_64 %{ %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu --mtune=native %}
