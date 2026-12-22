// The environment macro of a versioned MSVC triple is the family's, as for
// every glibc spelling: `__kairo_env_msvc__`, with no version in its name.

eval if defined!(__kairo_env_msvc__) {
    pub fn family() -> i32 = 1
}

pub fn use_it() -> i32 = family()

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: %kairo %s --type-check-only --target=x86_64-pc-windows-msvc19.30.0 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: {{warning|error}}
