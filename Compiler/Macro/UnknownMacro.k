/// --- The Kairo Project ------------------------- Macro/UnknownMacro.k --- ///
///
///   R013E for an unknown `name!`: its one message and its one label shape,
///   shared by the preprocessor (at the miss, or at the end of the walk)
///   and by EvalIfFolding (a miss in an `eval if` branch Sema keeps).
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
import Location::SourceRange::SourceRange

/// The message of R013E for `name!` (`name` without its `!`).
pub fn unknown_macro_message(const name: string) -> string {
    return f"unknown macro '{name}!' (macros must be defined or imported before use)"
}

/// Labels an R013E reported at `site.start`. `site` is the outermost
/// invocation this file wrote; when the miss is inside an expansion,
/// `written` (the `name!` itself, in a macro body or an argument) differs
/// and gets the note, so the user sees both where they wrote the call and
/// which name inside it is unknown.
pub fn label_unknown_macro(b: *DiagBuilder, site: SourceRange, written: SourceRange) {
    b->first(site)
    if site.start.id != written.start.id {
        b->note(written.start, "expanded from here")->child_first(written)
    }
}
