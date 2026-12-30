// A pin after a comment longer than the part of a file read first is found, and
// so is one that the end of that part cuts.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'import long::one\nimport long::two\n\nfn main() -> i32 { return one::a() + two::b() }\n' > %t.d/main.k
// RUN: { printf '// %%09000d\n' 0; printf 'module long::one\n\npub fn a() -> i32 { return 1 }\n'; } > %t.d/x.k
// RUN: { printf '// %%04083d\n' 0; printf 'module long::two\n\npub fn b() -> i32 { return 2 }\n'; } > %t.d/y.k
// RUN: cd %t.d && %kairo main.k --type-check-only
