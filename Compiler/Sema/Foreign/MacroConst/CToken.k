/// --- The Kairo Project ------------- Sema/Foreign/MacroConst/CToken.k --- ///
///
/// One token of a C macro body as the macro-constant evaluator reads it: a
/// kind and the spelling, with nothing tied to a clang buffer, so the
/// flattener and the evaluator run on plain data.
///
///   \detail
///     A keyword is an Ident: the evaluator decides by spelling, because
///     which words are keywords depends on the header's language options
///     (`__int64` is one only with Microsoft extensions), and those come in
///     through the target description, not through the token.
///
///     `no_expand` marks an identifier that named a macro already being
///     expanded when the flattener reached it. C never re-expands such a
///     name (C11 6.10.3.4p2), so it stays an identifier for the evaluator's
///     name callback: `enum { S = 3 }` with `#define S S` is 3 through the
///     enum constant. When the callback does not know the name either, the
///     macro is a cycle, and the mark is what lets the evaluator say so.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

pub enum CTokenKind derives u8 {
    Number = 0, ///< a pp-number: an integer or floating literal, prefix and suffix included
    Char,       ///< a character literal, quotes and any encoding prefix included
    Ident,      ///< an identifier or a keyword
    Punct,      ///< a punctuator
    String,     ///< a string literal
    Other,      ///< anything else clang lexed (`@`, a stray backslash)
}

pub struct CToken {
    pub var kind:      CTokenKind = CTokenKind::Other
    pub var text:      string
    pub var no_expand: bool       = false
}

pub fn c_token(kind: CTokenKind, const text: string) -> CToken {
    var t = CToken{}
    t.kind = kind
    t.text = text.copy()
    return t
}

extend CToken impl Copyable {
    pub fn copy(const self) -> CToken {
        return CToken { kind: self.kind, text: self.text.copy(), no_expand: self.no_expand }
    }
}
