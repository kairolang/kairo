// RUN: cp %s %t.k
// RUN: env KFMT_DEDENT_LINE=14 not %kfmt --write %t.k 2>&1 | FileCheck %s
// RUN: diff %s %t.k
//
// refuse_ragged.k with tab indentation: a tab counts as --tab-size columns,
// so a tab-indented input is measured and output indented less than its
// blocks is refused here too.
//
// CHECK: refused, output line 14 is indented less than the blocks it is in; left unchanged

priv macro m!(T) {
	extend T {
		/// doc
		fn g() -> i32 {
			return 2
		}
	}
}
