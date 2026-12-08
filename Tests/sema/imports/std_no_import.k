// rule: a full path reaches std with no import. There is no std prelude --
// builtin is the only one -- but `std::io::println` names its module, which
// the build loads for this file; a bare name from std still needs an import.

fn no_import() -> void {
    std::io::println("x")
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
//
// The graph holds builtin, this file and the std module the path names.
// RUN: { %kairo %s --type-check-only --print-imports 2>/dev/null || true; } | %FileCheck %s --check-prefix=IMP
// IMP: [qualified] std::io -> fid
