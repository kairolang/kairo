// RUN: cp %s %t.k
// RUN: env KFMT_DEDENT_LINE=17 not %kfmt --write %t.k 2>&1 | FileCheck %s
// RUN: diff %s %t.k
// RUN: %kfmt --check %s
//
// Check 6: output with a line indented less than the blocks it is in is
// refused and the file left untouched, even when its tokens and tree match
// the input's. $KFMT_DEDENT_LINE strips one output line's indentation
// before the checks, so the test does not depend on a layout bug. Without
// it the file is already formatted.
//
// CHECK: refused, output line 17 is indented less than the blocks it is in; left unchanged

fn f() -> i32 {
    var x = 1
    if x == 1 {
        return 2
    }

    return x
}
