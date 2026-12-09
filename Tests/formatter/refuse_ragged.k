// RUN: cp %s %t.k
// RUN: env KFMT_DEDENT_LINE=15 not %kfmt --write %t.k 2>&1 | FileCheck %s
// RUN: diff %s %t.k
//
// Output whose indentation hides its nesting is refused and the file left
// untouched, even when its tokens and tree match the input's.
// $KFMT_DEDENT_LINE strips one output line's indentation before the checks,
// so the test does not depend on a layout bug.
//
// CHECK: refused, output line 15 is indented less than the blocks it is in; left unchanged

priv macro m!(T) {
    extend T {
        /// doc
        fn g() -> i32 {
            return 2
        }
    }
}
