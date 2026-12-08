/// --- The Kairo Project ------------ Sema/Foreign/MacroConst/Suggest.k --- ///
///
/// The fix-it on an unknown name that is a C macro: a bare `O_CREAT`
/// never reads a macro, `O_CREAT!` does.
///
///   \detail
///     Asked only on an error that is already being reported (R020E, R021E),
///     so the set's lock is taken on the error path alone. The answer is the
///     set's: a name some header of the set defines. A file whose own
///     headers do not define it gets the fix-it too, and `NAME!` then says
///     which header does. A predefined macro gets none: `NAME!` never reads
///     one.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Diagnostic::DiagBuilder::DiagBuilder
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceRange::SourceRange
import Sema::SemaContext::SemaContext

/// Adds "write 'NAME!'" to `b`, the error for the unknown name `name` at
/// `at`, when `name` is a macro of the file's C headers. True when it did:
/// the name exists, so no "did you mean" follows.
pub fn suggest_macro_use(sc:         *SemaContext,
                         b:          *DiagBuilder,
                         const name: string,
                         at:         SourceRange) -> bool {
    if sc->tu == &null || unwrap!(sc->tu)->header_set == &null || !at.is_valid() {
        return false
    }

    var unsafe *hs = unsafe (unwrap!(sc->tu)->header_set as unsafe *HeaderSet)
    if !hs->macros_known() || !hs->macro_defined(name) {
        return false
    }

    if sc->builtins != &null && unwrap!(sc->builtins)->macro_predefined(name) {
        return false
    }

    b->insert(
        at.end,
        "!",
        f"'{name}' is a C macro; write '{name}!' to use its value",
    )

    return true
}
