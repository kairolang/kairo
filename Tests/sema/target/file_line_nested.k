// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Inside a module block or a function the file-scope target line is no
// first item of the file.

module inner {
    // CHECK: file_line_nested.k:[[@LINE+2]]:5: error [SC001E]: '@set_file_target' is the first item of a file
    // CHECK: file_line_nested.k:[[@LINE+1]]:5: note [I900N]: only comments and blank lines may stand before it
    @set_file_target("avx2")
    fn g() { }
}

fn main() -> i32 {
    // CHECK: file_line_nested.k:[[@LINE+1]]:5: error [SC001E]: '@set_file_target' is the first item of a file
    @set_file_target("avx2")
    return 0
}
