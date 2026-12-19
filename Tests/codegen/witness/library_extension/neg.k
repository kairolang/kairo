// The extension of u8 is the library's: this file imports the generics and the
// interface but not the extension, so a bound met by a u8 here is refused, as
// it is when the extension sits in any other file.

import self::gen::*

fn main() -> i32 {
    var b: u8 = 5
    return mixed(b)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: neg.k:9:12: error [SC162E]: 'u8' does not conform to 'Show' here
