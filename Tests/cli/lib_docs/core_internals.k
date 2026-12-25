// Declarations only the compiler uses, and the files of the engine behind f256 and f512, are on
// no library page. This file is its own input library, under the names of core files.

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

/// Called by `crash!`.
pub fn crash_with() {}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/builtin/errors %t.d/Lib/builtin/num
// RUN: cp %s %t.d/Lib/builtin/errors/crash.k
// RUN: cp %s %t.d/Lib/builtin/num/bigint.k
// RUN: cp %s %t.d/Lib/builtin/num/softfloat.k
// RUN: cp %s %t.d/Lib/builtin/num/softfloat_text.k
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/core/errors-panics.mdx
// RUN: %FileCheck %s --check-prefix=NONE < %t.d/docs/library/core/errors-panics.mdx
// RUN: %FileCheck %s --check-prefix=NUM < %t.d/docs/library/core/numbers.mdx
// CHECK: description: "The function behind crash! and the error of an array conversion."
// CHECK: ##{{.*}}`crash_with`
// NONE-NOT: AssertFail
// NONE-NOT: PanicCatch
// NONE-NOT: PanicRaise
// NONE-NOT: ##{{.*}}`Panic`
// NONE-NOT: unwrap_failed
// NUM: description: "The methods of the float types, big numbers,
// NUM: from Lib/builtin/num/bigint.k. Do not edit
