// A file only an untaken import names is never read, so its uses cannot be
// listed: the last line counts the import. Read on another target, or under
// the name that takes the branch, the file is listed

eval if defined!(KAIRO_TEST_ELSEWHERE) {
    import elsewhere
}

@unchecked
eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import no_such_module
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -I %S/inputs/print_unsafe --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// RUN: %kairo %s -I %S/inputs/print_unsafe -D KAIRO_TEST_ELSEWHERE --print-unsafe | %FileCheck %s --check-prefix=TAKEN --match-full-lines

// CHECK: 0 unsafe uses, 0 unchecked, 2 imports not read on this target
// TAKEN: {{.*[/]}}elsewhere.k:1:20: fn: pub fn elsewhere() unsafe -> i32 {
// TAKEN-NEXT: 1 unsafe uses, 0 unchecked, 1 imports not read on this target
