// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=PLEASE --implicit-check-not=runtime
// A binary operator cut off by the end of the file, inside an open block:
// the operand read lands on the end-of-input token, and both reports anchor
// on the last token read. The input stays last, with no trailing newline.
// CHECK: :[[@LINE+2]]:15: error [S057E]: expected '}' to close block
// CHECK: :[[@LINE+2]]:14: error [S052E]: expected expression after '+'
fn f() -> i32 {
    return 1 +