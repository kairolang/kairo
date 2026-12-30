// Lib/std/env.h on macOS declares the one dyld call std::env makes, not
// <mach-o/dyld.h>, whose headers define Mach-O's constants as macros. A module
// that imports the header has none of them, so another header of the module can
// declare the same names, as LLVM's Mach-O headers do.

ffi "c" import "../../Lib/std/env.h"

import std::env

eval if defined!(MH_MAGIC) || defined!(SECTION_TYPE) || defined!(CPU_SUBTYPE_MASK) {
    compile_error!("Mach-O macros in scope")
}

fn main() -> i32 {
    return if env::exe_path().size() == 0 => 1 else => 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-arm64-macosx
// RUN: %kairo --type-check-only --target arm64-apple-macos %s 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
