// An import in a branch a -D name drops is read like any other: the file is
// listed, so the last line does not count the import as not read

eval if defined!(KAIRO_TEST_HERE) {
    fn pick() -> i32 {
        return 0
    }
} else {
    import elsewhere

    fn pick() -> i32 {
        return 1
    }
}

fn main() -> i32 {
    return pick()
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on the count: it takes each import of a dropped branch as not read.
// When it XPASSes, delete the XFAIL
// RUN: %kairo %s -I %S/inputs/print_unsafe -D KAIRO_TEST_HERE --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}elsewhere.k:1:20: fn: pub fn elsewhere() unsafe -> i32 {
// CHECK-NEXT: 1 unsafe uses, 0 unchecked, 0 imports not read on this target
