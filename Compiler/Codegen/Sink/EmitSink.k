/// --- The Kairo Project ---------------------- Codegen/Sink/EmitSink.k --- ///
///
/// The surface every emitter writes through. Two sinks derive it:
/// TokenSink (located clang tokens, the per-TU preamble + bodies)
/// and TextSink (bytes, the interop header and --print-cxx).
///
///   \par Why a base class and not two emitters
///     The interface emitter produces the SAME declaration text for a
///     TU's preamble and for the module's C++ header (Compiler/Spec/Codegen.md#plan-modes,
///     invariant 12). Two emitters would be two spellers, and two spellers
///     drift into a silent link error. One emitter, one string per
///     declaration, two ways to land it.
///
///   \par spell()
///     A declaration is built as C++ text and handed to spell() with the
///     Kairo range it stands for. spell() tokenizes: identifiers (and
///     every C++ keyword: TokenSink resolves the kind through
///     IdentifierInfo, TextSink does not care), punctuators, integer
///     literals. It never sees a Kairo keyword token and never sees a
///     string literal; those still go through the typed accumulators.
///
///   Import law: this file and the two sinks may import clang. Emitters
///   see clang::tok transitively and import nothing.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Basic/TokenKinds.h"

import AST::Context::ASTContext::ASTContext
import Codegen::CodegenICE::codegen_ice
import Location::SourceRange::SourceRange
import Support::Ascii::{
    is_digit,
    is_ident_char,
    is_ident_start,
}
import Token::Token::Token

pub class EmitSink {
    @move
    fn EmitSink(self, other: Self) = default
    fn EmitSink(self) = default
    virtual fn op finally(self) { }
    /// The context an ICE reports through (CodegenICE). Bound by the
    /// CodegenContext that adopts the sink; null before that, which only
    /// costs the ICE its source location.
    pub var ice_ctx: *ASTContext? = null

    /// ICE naming the Kairo source at `at` (CodegenICE).
    fn ice_at(self, at: SourceRange, const msg: string) {
        codegen_ice(unwrap!(self.ice_ctx), at, msg)
    }

    /// # Primitives: every sink implements these

    /// Kind AND spelling from a Kairo token (identifiers, punctuators).
    virtual fn create(self, t: Token) -> bool {
        self.ice_at(t.range, "EmitSink::create: abstract")
        return false
    }

    /// An identifier whose spelling comes from elsewhere (a foreign TU's imm
    /// table, a builtin's C++ name). TokenSink interns it; a C++ keyword
    /// spelling resolves to its keyword kind through the IdentifierInfo.
    virtual fn create_ident(self, at: SourceRange, const spelling: string) -> bool {
        self.ice_at(at, "EmitSink::create_ident: abstract")
        return false
    }

    virtual fn punct(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        self.ice_at(at, "EmitSink::punct: abstract")
        return false
    }

    virtual fn keyword(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        self.ice_at(at, "EmitSink::keyword: abstract")
        return false
    }

    /// A BORROWED literal: the range's bytes ARE the spelling.
    virtual fn literal(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        self.ice_at(at, "EmitSink::literal: abstract")
        return false
    }

    /// DIVERGENT literals: the C++ spelling differs from the Kairo bytes.
    virtual fn create_int(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self.ice_at(at, "EmitSink::create_int: abstract")
        return false
    }

    virtual fn create_str(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self.ice_at(at, "EmitSink::create_str: abstract")
        return false
    }

    virtual fn create_char(self, at: SourceRange, @inout cxx_v: string) -> bool {
        self.ice_at(at, "EmitSink::create_char: abstract")
        return false
    }

    /// A preprocessor line (`#pragma once`, `#include "..."`). Text sinks
    /// only; a token stream has no line to put it on.
    virtual fn directive(self, at: SourceRange, const text: string) -> bool {
        self.ice_at(
            at,
            "EmitSink::directive: this sink is a token stream and cannot carry a preprocessor line",
        )

        return false
    }

    /// `#include <name>`: a system header the emitted C++ needs (<new>, for
    /// a derived `op =` that rebuilds in place). TextSink writes the line;
    /// TokenSink records it, and KairoInject enters it ahead of the stream.
    virtual fn system_header(self, at: SourceRange, const name: string) -> bool {
        self.ice_at(at, "EmitSink::system_header: abstract")
        return false
    }

    /// Layout hint. TextSink breaks the line; TokenSink ignores it.
    virtual fn brk(self) { }

    /// The token just written closes the call at `at`, which Sema bound to
    /// the declaration written at `decl` and named by `name`. TokenSink
    /// keeps it for the Sema agreement pass (Compiler/Spec/SemaAgreement.md);
    /// a sink with no clang behind it has nothing to compare.
    virtual fn agree_call(self, at: SourceRange, decl: SourceRange, name: SourceRange) { }
    /// The declaration of the last agree_call is declared more than once:
    /// `name` is the name token of another of its declarations.
    virtual fn agree_alt(self, name: SourceRange) { }
    /// Sema found the declaration of the last agree_call by
    /// argument-dependent lookup (CallExpr::via_adl).
    virtual fn agree_adl(self) { }
    /// The declaration of the last agree_call shares its position with
    /// other functions (one macro invocation made them): its C++ `name`
    /// and, when `ord` is not u32::MAX, that it is the `ord`th of the `n`
    /// functions of that name in its scope.
    virtual fn agree_ident(self, const name: string, ord: u32, n: u32) { }
    /// The token just written closes a call that leaves clang an argument
    /// which is the call's place (Native/ClangPlaceUse.hh): the object holds
    /// a line of a Kairo file, with or without debug information
    virtual fn ask_place(self) { }
    /// Whether agree_call records: an emitter asks before it works out what
    /// to say. Set by the owner of a sink that has clang behind it.
    pub var agree_on: bool = false

    /// Tokens until the next unanchored(false) have no Kairo bytes of their
    /// own (the lowering helpers): TokenSink gives them arena locations, so
    /// they take none of the file's bytes from the tokens that do. TextSink
    /// has no locations.
    virtual fn unanchored(self, on: bool) { }
    /// Whether unanchored(true) is in force: spell() leaves an emitter's
    /// own unanchored span alone rather than ending it after an attribute.
    virtual fn is_unanchored(self) -> bool {
        return false
    }

    /// What is written until the next in_order(false) is a forward
    /// declaration that needs what precedes it complete: TextSink's layout
    /// mode, which collects the others ahead of the header, leaves it in
    /// place. The other sinks keep every token in order.
    virtual fn in_order(self, on: bool) { }

    /// The anchor for a TU's tokens with no Kairo bytes of their own (its
    /// helpers, a directive), given `byte0`, the first byte of its file.
    /// TokenSink makes it zero-length under debug info, which marks those
    /// tokens as code no source line implements (TokenSink::debug_lines).
    virtual fn tu_anchor(self, byte0: SourceRange) -> SourceRange {
        return byte0
    }

    /// # Sugar (non-virtual)

    /// Kind supplied, span borrowed. Literal kinds borrow their bytes;
    /// keyword kinds go through keyword(); everything else is a punctuator.
    fn synth(self, at: SourceRange, k: clang::tok::TokenKind) -> bool {
        if clang::tok::isLiteral(k) {
            return self.literal(at, k)
        }

        var unsafe *kws = clang::tok::getKeywordSpelling(k)
        if kws != &null {
            return self.keyword(at, k)
        }

        return self.punct(at, k)
    }

    fn synth(self, t: Token, k: clang::tok::TokenKind) -> bool {
        return self.synth(t.range, k)
    }

    /// `<<` (`left`) or `>>` as one shift token. spell() reads `>>` as two
    /// angle brackets unless spaces are around it.
    fn shift(self, at: SourceRange, left: bool) -> bool {
        return self.punct(
            at,
            if (left) => (clang::tok::lessless) else => clang::tok::greatergreater,
        )
    }

    fn synth_at_start(self, r: SourceRange, k: clang::tok::TokenKind) -> bool {
        return self.synth(SourceRange::from_bounds(r.start, 1 as u32), k)
    }

    /// A token put in front of what stands at `r`, expanded at its first
    /// byte and claiming none of the file's. What follows starts on a token
    /// that takes that byte back, and a claim would walk on, into a comment
    /// whose line it would then report.
    fn prefix(self, r: SourceRange, k: clang::tok::TokenKind) {
        var was = self.is_unanchored()
        self.unanchored(true)
        self.synth_at_start(r, k)
        self.unanchored(was)
    }

    /// The `{` of the block at `r`. A block Sema made has none of its own and
    /// starts on the token of its first statement: TokenSink tells the two
    /// apart.
    virtual fn open_block(self, r: SourceRange) {
        self.synth_at_start(r, clang::tok::l_brace)
    }

    fn synth_at_end(self, r: SourceRange, k: clang::tok::TokenKind) -> bool {
        var n    = r.size()
        var last = r.start
        if n > 1 {
            last = last.advance((n - 1) as usize)
        }

        return self.synth(SourceRange::from_bounds(last, 1 as u32), k)
    }

    fn create_int(self, t: Token, @inout cxx_v: string) -> bool {
        return self.create_int(t.range, &cxx_v)
    }

    fn create_str(self, t: Token, @inout cxx_v: string) -> bool {
        return self.create_str(t.range, &cxx_v)
    }

    fn kw_auto(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_auto)
    }

    fn kw_return(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_return)
    }

    fn kw_const(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_const)
    }

    fn kw_static(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_static)
    }

    fn kw_thread_local(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_thread_local)
    }

    fn kw_constexpr(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_constexpr)
    }

    fn kw_if(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_if)
    }

    fn kw_else(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_else)
    }

    fn kw_while(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_while)
    }

    fn kw_for(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_for)
    }

    fn kw_break(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_break)
    }

    fn kw_continue(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_continue)
    }

    fn kw_switch(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_switch)
    }

    fn kw_case(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_case)
    }

    fn kw_default(self, t: Token) -> bool {
        return self.synth(t, clang::tok::kw_default)
    }

    /// # spell(): C++ text -> tokens

    /// Tokenize `text` and emit every token anchored at `at`. Accepts
    /// identifiers/keywords, integer and string literals, and the punctuators a
    /// declaration can contain. Anything else is an emitter bug.
    ///
    /// Punctuators are matched longest-first. `>>` and `>>=` are one token
    /// only directly after the word `operator` or between two spaces, so
    /// `Box<Box<int>>` and `operator>>` both come out right.
    ///
    /// An attribute (`__attribute__((...))`, `[[...]]`) is spelled
    /// unanchored: it has no Kairo bytes of its own, and on the declaration's
    /// anchor its tokens took the bytes ahead of the ones that do.
    /// Every token of a declaration claims the next free byte from one
    /// anchor, so the six of an inferred `__attribute__((const))` pushed each
    /// parameter six columns on, and clang's "passing argument to parameter
    /// 'a' here" landed on `b`'s type. Unanchored, they go to the arena and
    /// the real tokens keep the bytes they have without the attribute.
    fn spell(self, at: SourceRange, const text: string) -> bool {
        var n                    = text.size()
        var i:             usize = 0
        var after_operator       = false
        var any                  = false
        // The attribute this spell() made unanchored: the kind that opens
        // and closes it, and how deep in it the stream is. Its own brackets
        // end it, so `[[nodiscard]] int f(...)` goes back to the anchor at
        // `int`.
        var attr_open         = false
        var attr_l            = clang::tok::l_paren
        var attr_r            = clang::tok::r_paren
        var attr_depth: usize = 0
        while i < n {
            var c = text.data()[i]

            if c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) {
                i += 1
                continue
            }

            // An emitter's own unanchored span is left alone: ending it here
            // would anchor the rest of it.
            if !attr_open && !self.is_unanchored() {
                var gnu = is_ident_start(c) && self._attr_word_at(text, i)
                var square = c == ('[' as u8) && i + 1 < n && text.data()[i + 1] == ('[' as u8)
                if gnu || square {
                    self.unanchored(true)
                    attr_open  = true
                    attr_depth = 0
                    attr_l     = (if (square) => (clang::tok::l_square) else => clang::tok::l_paren)
                    attr_r     = (if (square) => (clang::tok::r_square) else => clang::tok::r_paren)
                }
            }

            if is_ident_start(c) {
                var j = i + 1
                while j < n && is_ident_char(text.data()[j]) {
                    j += 1
                }

                const word = text[i..j]
                self.create_ident(at, word)
                after_operator = word == "operator"
                any            = true
                i              = j
                continue
            }

            if is_digit(c) {
                var j = i + 1
                // A float's exponent sign is the literal's own: `0x1p-126f`,
                // `1e+5`. Hex reads only `p`, since its `e` is a digit.
                var hex = j < n
                    && (text.data()[j] == ('x' as u8) || text.data()[j] == ('X' as u8))
                    && c == ('0' as u8)
                while j < n {
                    var cj = text.data()[j]
                    if is_ident_char(cj) || cj == ('.' as u8) {
                        j += 1
                        continue
                    }

                    if (cj == ('+' as u8) || cj == ('-' as u8))
                        && j + 1 < n
                        && is_digit(text.data()[j + 1]) {
                        var pc = text.data()[j - 1]
                        var expo = pc == ('p' as u8)
                            || pc == ('P' as u8)
                            || !hex && (pc == ('e' as u8) || pc == ('E' as u8))
                        if expo {
                            j += 1
                            continue
                        }
                    }

                    break
                }

                var lit = text[i..j].copy()
                self.create_int(at, &lit)
                after_operator = false
                any            = true
                i              = j
                continue
            }

            // A string literal, quotes and escapes kept verbatim: the
            // language-linkage `extern "C"` is the one a declaration needs.
            if c == ('\x22' as u8) {
                var j = i + 1
                while j < n && text.data()[j] != ('\x22' as u8) {
                    if text.data()[j] == ('\\' as u8) {
                        j += 1
                    }

                    j += 1
                }

                if j >= n {
                    self.ice_at(
                        at,
                        f"EmitSink::spell: unterminated string literal in C++ fragment: {text}",
                    )
                }

                // `operator""_len`: the suffix is part of the literal token,
                // as the C++ lexer reads it. Split into `""` and `_len` the
                // tokens were C++23's deprecated `operator "" _len`, and
                // clang warned C271W at every literal-operator call.
                var end = j + 1
                if after_operator && end < n && is_ident_start(text.data()[end]) {
                    while end < n && is_ident_char(text.data()[end]) {
                        end += 1
                    }
                }

                var lit = text[i..end].copy()
                self.create_str(at, &lit)
                after_operator = false
                any            = true
                i              = end
                continue
            }

            // A character literal, quotes and escapes kept verbatim: clang
            // prints a `char` / `unsigned char` template argument as one, so
            // an imported instance's spelling can hold it (`Narrow<'\xff'>`).
            if c == ('\x27' as u8) {
                var j = i + 1
                while j < n && text.data()[j] != ('\x27' as u8) {
                    if text.data()[j] == ('\\' as u8) {
                        j += 1
                    }

                    j += 1
                }

                if j >= n {
                    self.ice_at(
                        at,
                        f"EmitSink::spell: unterminated character literal in C++ fragment: {text}",
                    )
                }

                var lit = text[i..j + 1].copy()
                self.create_char(at, &lit)
                after_operator = false
                any            = true
                i              = j + 1
                continue
            }

            var k          = clang::tok::unknown
            var len: usize = 1
            var c1         = (' ' as u8)
            var c2         = (' ' as u8)
            if i + 1 < n {
                c1 = text.data()[i + 1]
            }

            if i + 2 < n {
                c2 = text.data()[i + 2]
            }

            // Longest match: every 3-char punctuator before any 2-char one,
            // every 2-char before the 1-char fallback. A compound operator
            // split in two (`operator + =`) is a declarator clang cannot
            // recover from: it eats the rest of the file hunting for `}`.
            //
            // In a type `Box<Box<int>>` ends in two `>`, and a type is most
            // of what this tokenizes: `>>` shifts directly after `operator`,
            // and between spaces, as Speller::value writes an operator, and
            // so does `>>=`. No type has a `<<`.
            if c == ('<' as u8) && c1 == ('<' as u8) && c2 == ('=' as u8) {
                k   = clang::tok::lesslessequal
                len = 3
            } else if c == ('>' as u8)
                && c1 == ('>' as u8)
                && c2 == ('=' as u8)
                && (after_operator
                    || (i > 0
                        && text.data()[i - 1] == (' ' as u8)
                        && i + 3 < n
                        && text.data()[i + 3] == (' ' as u8))) {
                k   = clang::tok::greatergreaterequal
                len = 3
            } else if c == ('-' as u8) && c1 == ('>' as u8) && c2 == ('*' as u8) {
                k   = clang::tok::arrowstar
                len = 3
            } else if c == ('.' as u8) && c1 == ('.' as u8) && c2 == ('.' as u8) {
                k   = clang::tok::ellipsis
                len = 3
            } else if c == ('<' as u8) && c1 == ('=' as u8) && c2 == ('>' as u8) {
                k   = clang::tok::spaceship
                len = 3
            } else if c == ('<' as u8) && c1 == ('<' as u8) {
                k   = clang::tok::lessless
                len = 2
            } else if c == ('>' as u8)
                && c1 == ('>' as u8)
                && (after_operator
                    || (i > 0 && text.data()[i - 1] == (' ' as u8) && c2 == (' ' as u8))) {
                k   = clang::tok::greatergreater
                len = 2
            } else if c == (':' as u8) && c1 == (':' as u8) {
                k   = clang::tok::coloncolon
                len = 2
            } else if c == ('-' as u8) && c1 == ('>' as u8) {
                k   = clang::tok::arrow
                len = 2
            } else if c == ('.' as u8) && c1 == ('*' as u8) {
                k   = clang::tok::periodstar
                len = 2
            } else if c == ('&' as u8) && c1 == ('&' as u8) {
                k   = clang::tok::ampamp
                len = 2
            } else if c == ('|' as u8) && c1 == ('|' as u8) {
                k   = clang::tok::pipepipe
                len = 2
            } else if c == ('=' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::equalequal
                len = 2
            } else if c == ('!' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::exclaimequal
                len = 2
            } else if c == ('<' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::lessequal
                len = 2
            } else if c == ('>' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::greaterequal
                len = 2
            } else if c == ('+' as u8) && c1 == ('+' as u8) {
                k   = clang::tok::plusplus
                len = 2
            } else if c == ('-' as u8) && c1 == ('-' as u8) {
                k   = clang::tok::minusminus
                len = 2
            } else if c == ('+' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::plusequal
                len = 2
            } else if c == ('-' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::minusequal
                len = 2
            } else if c == ('*' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::starequal
                len = 2
            } else if c == ('/' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::slashequal
                len = 2
            } else if c == ('%' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::percentequal
                len = 2
            } else if c == ('&' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::ampequal
                len = 2
            } else if c == ('|' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::pipeequal
                len = 2
            } else if c == ('^' as u8) && c1 == ('=' as u8) {
                k   = clang::tok::caretequal
                len = 2
            } else {
                k = self._punct_kind(c)
            }

            if k == clang::tok::unknown {
                self.ice_at(
                    at,
                    f"EmitSink::spell: unexpected byte {self._byte(c)} at offset {i} in C++ fragment ({n} bytes): [{self._bytes(text.copy())}]",
                )
            }

            self.punct(at, k)
            if attr_open {
                if k == attr_l {
                    attr_depth += 1
                }

                if k == attr_r && attr_depth > 0 {
                    attr_depth -= 1
                    if attr_depth == 0 {
                        self.unanchored(false)
                        attr_open = false
                    }
                }
            }

            after_operator = false
            any            = true
            i += len
        }

        // A fragment that ends inside an attribute leaves no span open for
        // the next one.
        if attr_open {
            self.unanchored(false)
        }

        return any
    }

    /// `__attribute__` / `__attribute` starts at `i` of `text`, as a
    /// whole word.
    ///
    /// spell() asks this at every word it reads, so `text` is borrowed and
    /// a word that cannot be one (too short, or not `__a...`) is answered
    /// before the word is cut out.
    priv fn _attr_word_at(self, const text: string, i: usize) -> bool {
        if i + 11 > text.size()
            || text.data()[i] != ('_' as u8)
            || text.data()[i + 1] != ('_' as u8)
            || text.data()[i + 2] != ('a' as u8) {
            return false
        }

        var j = i
        while j < text.size() && is_ident_char(text.data()[j]) {
            j += 1
        }

        var w = text[i..j].copy()
        return w == "__attribute__" || w == "__attribute"
    }

    priv fn _byte(self, c: u8) -> u32 {
        return c
    }

    priv fn _bytes(self, text: string) -> string {
        var out: string = ""
        for var i: usize = 0; i < text.size(); ++i {
            if i != 0 {
                out += " "
            }

            out += f"{self._byte(text.data()[i])}"
        }

        return out
    }

    priv fn _punct_kind(self, c: u8) -> clang::tok::TokenKind {
        if c == ('{' as u8) {
            return clang::tok::l_brace
        }

        if c == ('}' as u8) {
            return clang::tok::r_brace
        }

        if c == ('(' as u8) {
            return clang::tok::l_paren
        }

        if c == (')' as u8) {
            return clang::tok::r_paren
        }

        if c == ('[' as u8) {
            return clang::tok::l_square
        }

        if c == (']' as u8) {
            return clang::tok::r_square
        }

        if c == (';' as u8) {
            return clang::tok::semi
        }

        if c == (',' as u8) {
            return clang::tok::comma
        }

        if c == (':' as u8) {
            return clang::tok::colon
        }

        if c == ('<' as u8) {
            return clang::tok::less
        }

        if c == ('>' as u8) {
            return clang::tok::greater
        }

        if c == ('*' as u8) {
            return clang::tok::star
        }

        if c == ('&' as u8) {
            return clang::tok::amp
        }

        if c == ('=' as u8) {
            return clang::tok::equal
        }

        if c == ('~' as u8) {
            return clang::tok::tilde
        }

        if c == ('!' as u8) {
            return clang::tok::exclaim
        }

        if c == ('+' as u8) {
            return clang::tok::plus
        }

        if c == ('-' as u8) {
            return clang::tok::minus
        }

        if c == ('/' as u8) {
            return clang::tok::slash
        }

        if c == ('%' as u8) {
            return clang::tok::percent
        }

        if c == ('^' as u8) {
            return clang::tok::caret
        }

        if c == ('|' as u8) {
            return clang::tok::pipe
        }

        if c == ('.' as u8) {
            return clang::tok::period
        }

        if c == ('?' as u8) {
            return clang::tok::question
        }

        return clang::tok::unknown
    }
}
