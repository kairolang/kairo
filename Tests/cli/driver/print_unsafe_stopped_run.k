// A run that stops before the type check has no list to print: the two flags
// together are an error that names both

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo %s --print-unsafe --syntax-only 2>&1 | %FileCheck %s --check-prefix=SYNTAX --implicit-check-not="unsafe uses"
// RUN: not %kairo %s --print-unsafe=all --preprocess 2>&1 | %FileCheck %s --check-prefix=PREPROCESS --implicit-check-not="unsafe uses"
// SYNTAX: error [U001E]: --print-unsafe and --syntax-only cannot be combined: the list needs the type check, and --syntax-only stops before it
// PREPROCESS: error [U001E]: --print-unsafe and --preprocess cannot be combined: the list needs the type check, and --preprocess stops before it
