// A public declaration without a doc comment is one line, its signature, under the anchor of its name; a default stays
// with the parameter's name. A return type written with braces does not end the reading of the file. A public
// declaration that no page holds stops the script.

// RUN: rm -rf %t.d && mkdir -p %t.d/docs %t.d/lost
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/one_line/Lib --docs %t.d/docs --allow-undocumented
// RUN: %FileCheck %s < %t.d/docs/library/std/pool.mdx
// RUN: not python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/one_line/lost/Lib --docs %t.d/lost --allow-undocumented 2>&1 | %FileCheck %s --check-prefix=LOST
// RUN: test ! -e %t.d/lost/library

// CHECK: | [`Pool`](#pool) | A pool. |
// CHECK: | [Other declarations](#other-declarations) | 1 without a description. |
// CHECK: ## `Pool`
// CHECK: ### `Pool.size`
// CHECK: ### Other members of `Pool`
// CHECK: - <span id="poolcounts" /> `fn counts(self) -> {i32: usize}`
// CHECK-NEXT: - <span id="pooldrain" /> `fn drain(self)`
// CHECK: ## Other declarations
// CHECK: - <span id="open" /> `fn open(domain: i32, kind: i32 = 1) -> i32`

// LOST: public declarations on no page and not in LEFT_OUT:
// LOST-NEXT: module.k:1: lost
