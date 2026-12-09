// RUN: cp %s %t.k
// RUN: env KFMT_DEDENT_LINE=15 not %kfmt --write --indent=tabs %t.k 2>&1 | FileCheck %s
// RUN: diff %s %t.k
// RUN: %kfmt --check --indent=tabs %s
//
// refuse_dedent.k with tab indentation: a tab counts as --tab-size columns,
// so a tab-indented file is measured and output indented less than its
// blocks is refused here too.
//
// CHECK: refused, output line 15 is indented less than the blocks it is in; left unchanged

fn f() -> i32 {
	var x = 1
	if x == 1 {
		return 2
	}

	return x
}
