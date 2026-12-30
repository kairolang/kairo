// Several functions, several variables or several constants share a section,
// generic functions included, and a constant written at start counts as
// writable data.

fn at_start() -> i32 { return 3 }

@link_section(".kt_fns")
fn one() -> i32 { return 1 }

@link_section(".kt_fns")
fn <T> same(v: T) -> T { return v }

@link_section(".kt_vars")
var a: i32 = 2

@link_section(".kt_vars")
var b: i32 = at_start()

@link_section(".kt_vars")
const C: i32 = at_start()

@link_section(".kt_consts")
const D: i32 = 4

@link_section(".kt_consts")
const E: i32 = D * 2

fn main() -> i32 {
    return one() + same(a) + b + C + D + E - 21
}

// --- lit wiring -----------------------------------------------------------
// The section names are ELF spellings; Mach-O names a segment and a section.
// UNSUPPORTED: system-darwin
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
