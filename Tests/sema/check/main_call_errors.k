// A call of `main` is checked against its signature like any call: the
// arguments it takes, and the type it returns.

fn main(argc: i32) -> i32 {
    return argc
}

fn missing() -> i32 {
    return main()
}

fn wrong_type() -> string {
    return main(1)
}

fn too_many() -> i32 {
    return main(1, 2)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      main_call_errors.k:9:12: error [SC021E]: missing argument for parameter 'argc'
// DIAG:      main_call_errors.k:13:12: error [SC028E]: cannot convert 'i32' to 'string'
// DIAG:      main_call_errors.k:17:12: error [SC063E]: no matching overload for call to 'main'
// DIAG-NEXT: main_call_errors.k:4:1: note [I900N]: candidate not viable: expects 1 argument(s), 2 given
