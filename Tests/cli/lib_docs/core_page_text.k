// Each core page's title and description name what the page holds: `Ordering` is declared in
// base/cmp.k, so the interfaces page claims it and the ranges page does not.
// This file is its own input library, under the names of two core files.

/// A comparison result.
pub enum Ordering { Less, Equal, Greater }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/builtin/base
// RUN: cp %s %t.d/Lib/builtin/base/cmp.k
// RUN: cp %s %t.d/Lib/builtin/base/range.k
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s --check-prefix=RANGE < %t.d/docs/library/core/ranges-ordering.mdx
// RUN: %FileCheck %s --check-prefix=IFACE < %t.d/docs/library/core/interfaces.mdx
// RANGE: title: "Ranges"
// RANGE-NEXT: description: "Range types, what a range steps through, and the interfaces a C++ string or array meets."
// IFACE: description: "The comparison, {{.*}} interfaces of the prelude, and the Ordering enum."
