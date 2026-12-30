// Declarations only the compiler uses, private functions behind an operator, and the files of the
// engine behind f256 and f512, are on no library page. This file is its own input library, under
// the names of core files.

/// Compiler-facing.
pub struct AssertFail { var message: string }
/// Compiler-facing.
pub struct PanicCatch { var payload: unsafe *void }
/// Compiler-facing.
pub struct PanicRaise { var payload: unsafe *void }
/// Compiler-facing.
pub enum <T> Panic { Ok { value: T }, Err }
/// Compiler-facing.
pub fn unwrap_failed() {}

/// Behind `^^`.
priv fn pow(base: i32, exp: i32) -> i32 { return base }

/// Called by `crash!`.
pub fn crash_with() {}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/builtin/errors %t.d/Lib/builtin/num
// RUN: cp %s %t.d/Lib/builtin/errors/crash.k
// RUN: cp %s %t.d/Lib/builtin/num/bigint.k
// RUN: cp %s %t.d/Lib/builtin/num/softfloat.k
// RUN: cp %s %t.d/Lib/builtin/num/softfloat_text.k
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/core/errors-panics.mdx
// RUN: %FileCheck %s --check-prefix=NONE < %t.d/docs/library/core/errors-panics.mdx
// RUN: %FileCheck %s --check-prefix=NUM < %t.d/docs/library/core/numbers.mdx
// RUN: mkdir -p %t.d/op/Lib/builtin/base && cp %s %t.d/op/Lib/builtin/base/pow.k
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/op/Lib --docs %t.d/op/docs
// RUN: %FileCheck %s --check-prefix=POW --implicit-check-not='`pow`' --implicit-check-not='fn pow' < %t.d/op/docs/library/core/numbers.mdx
// CHECK: description: "The function behind crash! and the error of an array conversion."
// CHECK: ##{{.*}}`crash_with`
// NONE-NOT: AssertFail
// NONE-NOT: PanicCatch
// NONE-NOT: PanicRaise
// NONE-NOT: ##{{.*}}`Panic`
// NONE-NOT: unwrap_failed
// NUM: description: "The methods of the float types, big numbers,
// NUM: from Lib/builtin/num/bigint.k. Do not edit
// POW: ##{{.*}}`crash_with`
