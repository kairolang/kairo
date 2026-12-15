// A per-file cap trips in every toolchain library file as well (the flag's help
// says so). Those trips are reported once, after the walks, and never ahead of
// the user's own file: a small --cmax-token-count does not spend the default
// --cmax-errors of 20 (or a limit of 1) on library files, and this file's error
// is always shown.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-token-count=5 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: error [S065E]: preprocessor token budget exceeded in '{{.*}}token_count_library_once.k' (limit 5); raise it with --cmax-token-count=N
// BOTH: error [S065E]: preprocessor token budget exceeded in {{[0-9]+}} toolchain library file(s), first '{{.*}}.k' (limit 5); raise it with --cmax-token-count=N

// One diagnostic for all of them.
// RUN: { %kairo %s --type-check-only --cmax-token-count=5 2>&1 || true; } | grep -c 'toolchain library file' | %FileCheck %s --check-prefix=ONCE
// ONCE: 1

// With room for one error, the user's file is the one shown.
// RUN: { %kairo %s --type-check-only --cmax-token-count=5 --cmax-errors=1 2>&1 || true; } | %FileCheck %s --check-prefix=FIRST
// FIRST: error [S065E]: preprocessor token budget exceeded in '{{.*}}token_count_library_once.k' (limit 5)
// FIRST-NOT: toolchain library file
