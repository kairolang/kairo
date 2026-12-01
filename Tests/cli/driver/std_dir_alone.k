// --std-dir given alone, with no --builtins-dir, is the root `import std::...`
// resolves under, whatever the directory is called: `io` comes from the
// named tree, not the installed one.

import std::io

fn main() -> i32 {
    return io::std_dir_marker()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t/std2
// RUN: echo 'pub fn std_dir_marker() -> i32 { return 0 }' > %t/std2/io.k
// RUN: %kairo_bin --error-format=basic %s --type-check-only --std-dir=%t/std2
// RUN: { %kairo_bin --error-format=basic %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=INSTALLED
// INSTALLED: error [R025E]: no member named 'std_dir_marker' in module 'io'
