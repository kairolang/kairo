// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The file-scope target line is the file's level, not an attribute of the
// statement after it: written last in a block, with nothing after it, it is
// as misplaced as in front of a statement (error 30), and no other error
// follows it.

fn last_in_fn() -> i32 {
    var a = 1
    // CHECK: file_line_block_end.k:[[@LINE+2]]:5: error [S116E]: '@set_file_target' is the first item of a file
    // CHECK: file_line_block_end.k:[[@LINE+1]]:5: note [I900N]: only comments and blank lines may stand before it
    @set_file_target("avx2")
}

fn in_branch(c: bool) -> i32 {
    if c {
        // CHECK: file_line_block_end.k:[[@LINE+1]]:9: error [S116E]: '@set_file_target' is the first item of a file
        @set_file_target("avx2,fma")
    }

    return 0
}

fn before_fn() -> i32 {
    // CHECK: file_line_block_end.k:[[@LINE+1]]:5: error [S116E]: '@set_file_target' is the first item of a file
    @set_file_target("avx2")
    fn inner() -> i32 { return 1 }
    return inner()
}

fn main() -> i32 { return 0 }
