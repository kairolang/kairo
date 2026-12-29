// Every `__builtin_*` declaration is on the intrinsics page. An anchor that a release has on another page is
// forwarded by that page, which has no heading and no line for it.
// This file is its own input library, under the name of a core file

/// A C type
pub type c_thing = __builtin_c_thing

/// The compiler's type for it
pub type __builtin_c_thing = u8

/// Stops
pub fn __builtin_trap_thing() {}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/builtin/base && cp %s %t.d/Lib/builtin/base/prim.k
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s --check-prefix=HOME < %t.d/docs/library/core/intrinsics.mdx
// HOME: C types:
// HOME: Traps and panics:
// HOME: ## `__builtin_c_thing`
// HOME: ## `__builtin_trap_thing`
// A release whose numbers page had the heading
// RUN: mkdir -p %t.d/docs/versions/0.3.4 && cp -r %t.d/docs/library %t.d/docs/versions/0.3.4/
// RUN: printf '\n## `__builtin_c_thing`\n' >> %t.d/docs/versions/0.3.4/library/core/numbers.mdx
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --docs %t.d/docs --record-anchors
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s --implicit-check-not='# `__builtin' < %t.d/docs/library/core/numbers.mdx
// CHECK: ## `c_thing`
// CHECK: <AnchorForward to="/docs/library/core/intrinsics/" anchors={["__builtin_c_thing"]} />
