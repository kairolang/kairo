/// --- The Kairo Project ----------------------------- Macro/Sentinel.k --- ///
///
///   MacroSentinel: reserved immediate values that mark builtin macros.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Token::TokenKind::TokenKind

pub enum MacroSentinel derives u32 {
    NoParent             = u32::MAX,
    Todo                 = u32::MAX - 1,
    Unreachable          = u32::MAX - 2,
    Include              = u32::MAX - 3,
    EmbedStr             = u32::MAX - 4,
    Embed                = u32::MAX - 5,
    Poison               = u32::MAX - 6,
    UnreachableUnchecked = u32::MAX - 7,
    Crash                = u32::MAX - 8,

    /// any imm >= Threshold is a sentinel, not an imm table index
    Threshold = u32::MAX - 15,
}

/// a poisoned macro use (`kind`/`imm` of a resolved token): the preprocessor
/// already reported why the use has no expansion, so a parse that fails on it
/// must stay silent or the one mistake reports twice
pub fn is_poison_sentinel(kind: TokenKind, imm: u32) -> bool {
    return (kind as u32) == (TokenKind::TkMacroExpand as u32)
        && imm == (MacroSentinel::Poison as u32)
}
