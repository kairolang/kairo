// RUN: cp %s %t.k
// RUN: not %kfmt --write %t.k 2>&1 | FileCheck %s
// RUN: diff %s %t.k
//
// Output whose indentation hides its nesting is refused and the file left
// untouched, even when its tokens and tree match the input's. The input is
// the smallest one known to make kfmt lay a block out at the wrong depth: a
// doc comment on the first member of an extend inside a macro body. An input
// kfmt lays out at the right depth does not reach the check.
//
// CHECK: refused, output line 16 is indented less than the blocks it is in; left unchanged

priv macro m!(T) {
    extend T {
        /// doc
        fn g() -> i32 {
            return 2
        }
    }
}
