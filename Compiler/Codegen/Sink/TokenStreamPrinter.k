/// --- The Kairo Project ------------ Codegen/Sink/TokenStreamPrinter.k --- ///
///
/// --print-cg: show what codegen handed clang.
///
///   Two views over the same TokenSink:
///
///     code    (default)  the token stream rendered as readable C++, with
///                        the TextSink's spacing rules and brace indentation.
///                        This is the view for "why did clang say that":
///                        every clang diagnostic against an emitted TU is
///                        answered by reading this.
///     tokens             one line per token: kind, family, Kairo span,
///                        spelling. The location instrument; the goldens
///                        that pin provenance key on it.
///
///   Neither view consults the source buffer: identifiers carry their
///   IdentifierInfo, literals their LiteralData, punctuators and keywords
///   their canonical spelling (moved to the arena or not), divergent
///   literals their arena spelling. What
///   prints is what clang lexed, not what Kairo wrote.
///
///   Both views append to a string. PrintedStreams puts the TUs' text on
///   stdout in TU order, whichever worker fills a TU first.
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
ffi "c++" import "clang/Lex/Token.h"
ffi "c++" import "Native/Types.hh"

import Codegen::Sink::TokenSink::TokenSink
import std
import std::io

pub class TokenStreamPrinter {
    /// # Shared: one token's spelling

    /// The text clang will see for token `i`.
    static fn spelling(sink: *TokenSink, i: usize) -> string {
        var unsafe *t = sink->get_token(i)
        // Only a literal's arena bytes are its spelling. A name, keyword or
        // punctuator went to the arena for a location alone (TokenSink::
        // _claim, or an unanchored attribute: EmitSink::spell), so it prints
        // as it would on a file byte: `__attribute__` is kw___attribute
        // either way, and the view must not depend on which it got.
        if t->isLiteral() && sink->is_divergent(i) {
            return sink->divergent_spelling(i)
        }

        if t->getKind() == clang::tok::identifier {
            var unsafe *ii = t->getIdentifierInfo()
            if ii != &null {
                return string(
                    unsafe ((ii->getName().str().c_str() as unsafe *const u8) as *const u8),
                )
            }

            return ""
        }

        if t->isLiteral() {
            if t->getLiteralData() != &null {
                return string(
                    unsafe (((t->getLiteralData()) as unsafe *const u8) as *const u8),
                    t->getLength() as usize,
                )
            }

            return ""
        }

        var unsafe *p = clang::tok::getPunctuatorSpelling(t->getKind())
        if p != &null {
            return string(unsafe ((p as unsafe *const u8) as *const u8))
        }

        var unsafe *k = clang::tok::getKeywordSpelling(t->getKind())
        if k != &null {
            return string(unsafe ((k as unsafe *const u8) as *const u8))
        }

        return ""
    }

    /// # code view

    /// No space BEFORE these.
    priv static fn _tight_before(k: clang::tok::TokenKind) -> bool {
        return k == clang::tok::coloncolon
            || k == clang::tok::less
            || k == clang::tok::greater
            || k == clang::tok::l_paren
            || k == clang::tok::r_paren
            || k == clang::tok::l_square
            || k == clang::tok::r_square
            || k == clang::tok::comma
            || k == clang::tok::semi
            || k == clang::tok::period
            || k == clang::tok::arrow
            || k == clang::tok::colon
            || k == clang::tok::plusplus
            || k == clang::tok::minusminus
    }

    /// No space AFTER these.
    priv static fn _tight_after(k: clang::tok::TokenKind) -> bool {
        return k == clang::tok::coloncolon
            || k == clang::tok::less
            || k == clang::tok::l_paren
            || k == clang::tok::l_square
            || k == clang::tok::tilde
            || k == clang::tok::exclaim
            || k == clang::tok::period
            || k == clang::tok::arrow
    }

    priv static fn _is_word(sink: *TokenSink, i: usize) -> bool {
        var unsafe *t = sink->get_token(i)
        // A divergent literal or name is a word; a punctuator moved to the
        // arena for its location (TokenSink::_claim) is still punctuation,
        // or `< ::ns::T` prints as `<::ns::T`.
        if sink->is_divergent(i) && clang::tok::getPunctuatorSpelling(t->getKind()) == &null {
            return true
        }

        return t->getKind() == clang::tok::identifier
            || t->isLiteral()
            || clang::tok::getKeywordSpelling(t->getKind()) != &null
    }

    /// The token stream as C++ text, appended to `to`. Statements and
    /// declarations break after `;`, blocks indent, `};` stays on one line.
    /// Not a formatter: good enough to read, never fed back to a compiler.
    static fn print(sink: *TokenSink, const path: string, to: *string) {
        *to += f"// ============== CODEGEN C++: {path} ==============\n"

        var line                = ""
        var indent:       usize = 0
        var n                   = sink->token_count()
        var prev_k              = clang::tok::unknown
        var prev_word           = false
        var at_line_start       = true

        for var i: usize = 0; i < n; ++i {
            var unsafe *t = sink->get_token(i)
            var        k  = t->getKind()
            if k == clang::tok::eof {
                break
            }

            var s    = TokenStreamPrinter::spelling(sink, i)
            var word = TokenStreamPrinter::_is_word(sink, i)

            // `}` closes a block: dedent, own line. `};` is glued below.
            if k == clang::tok::r_brace {
                if line.size() > 0 {
                    *to += line + "\n"
                    line = ""
                }

                if indent > 0 {
                    indent -= 1
                }

                line = TokenStreamPrinter::_pad(indent) + "}"
                // A following `;` (record definition) joins this line.
                if i + 1 < n && sink->get_token(i + 1)->getKind() == clang::tok::semi {
                    line += ";"
                    i += 1
                }

                *to += line + "\n"
                line          = ""
                at_line_start = true
                prev_k        = clang::tok::r_brace
                prev_word     = false
                continue
            }

            // spacing
            if at_line_start {
                line          = TokenStreamPrinter::_pad(indent)
                at_line_start = false
            } else {
                var tight = TokenStreamPrinter::_tight_after(prev_k)
                    || TokenStreamPrinter::_tight_before(k)
                // `::` glues to a preceding word only (`a, ::ns::f` stays spaced).
                if k == clang::tok::coloncolon && !prev_word {
                    tight = false
                }

                // `>` followed by a word: `Slice<int> x`, not `Slice<int>x`.
                if !tight {
                    line += " "
                }
            }

            line += s

            if k == clang::tok::l_brace {
                *to += line + "\n"
                line = ""
                indent += 1
                at_line_start = true
            } else if k == clang::tok::semi {
                *to += line + "\n"
                line          = ""
                at_line_start = true
            }

            prev_k = k
            prev_word = word
                || k == clang::tok::greater
                || k == clang::tok::r_paren
                || k == clang::tok::r_square
        }

        if line.size() > 0 {
            *to += line + "\n"
        }

        *to += "\n// =========================================================\n"
    }

    priv static fn _pad(indent: usize) -> string {
        var s = ""
        for var i: usize = 0; i < indent; ++i {
            s += "    "
        }

        return s
    }

    /// # tokens view

    /// One line per token:
    ///
    ///   0006  numeric_constant  DIVERGENT  [0:30, 3)  "42"
    ///
    /// Columns: index, clang kind, family, Kairo span [fid:off, len), text.
    /// Appended to `to`.
    static fn print_tokens(sink: *TokenSink, const path: string, to: *string) {
        *to += f"============== CODEGEN TOKEN STREAM: {path} ==============\n"
        *to += f"-- {sink->token_count()} token(s), {sink->pending_count()} divergent --\n"

        var n = sink->token_count()
        for var i: usize = 0; i < n; ++i {
            var unsafe *t = sink->get_token(i)
            var kind_name = string(
                unsafe ((clang::tok::getTokenName(t->getKind()) as unsafe *const u8) as *const u8),
            )

            var family: string = if (sink->is_divergent(i)) => ("DIVERGENT") else => "borrowed "
            var spell = TokenStreamPrinter::spelling(sink, i)

            var koff: u32 = sink->kairo_offset(i)
            var klen: u32 = (t->getLength())
            var at        = sink->pending_slot(i)
            if at != usize::MAX {
                klen = sink->get_pending(at)->kro_len
            }

            var kf            = sink->kairo_fid(i)
            var off_s: string = if (koff == u32::MAX) => ("     ?") else => f"{koff}"
            *to += f"{i}  {kind_name}  {family}  [{kf}:{off_s}, {klen})  \"{spell}\"\n"
        }

        *to += "=========================================================\n"
    }
}

/// The --print-cg / --print-ir text of one fan-out's TUs, on stdout in TU
/// order whichever worker fills a TU first.
///
/// The first TU that is not done is the head: its text goes out as it is
/// added. Any other TU's text is held until every TU before it is done. So
/// with one worker each TU's text is out before clang reads its stream, and
/// a crash in clang still shows the stream it was given; with several, the
/// bytes on stdout are the same ones in the same order.
pub class PrintedStreams {
    priv var _mu:   kairo::std::Mutex
    priv var _text: [string]          ///< one per TU: what it added and is not out yet
    /// u8, not bool: vector<bool> hands back bit references.
    priv var _done: [u8]
    priv var _head: usize = 0
    /// One thread at a time writes, outside the lock: a write to a full pipe
    /// or a terminal blocks, and the other workers only leave their text.
    priv var _writing: bool = false

    /// `n` TUs, none done. Driver thread, before the fan-out.
    pub fn reserve(self, n: usize) {
        for var i: usize = 0; i < n; ++i {
            self._text.push("")
            self._done.push(0 as u8)
        }
    }

    /// TU `slot` printed `text`. Any thread.
    pub fn add(self, slot: usize, const text: string) {
        self._put(slot, text, false)
    }

    /// TU `slot` prints nothing more, whether or not it compiled. Any thread.
    pub fn done(self, slot: usize) {
        self._put(slot, "", true)
    }

    /// Every TU is done: whatever is still held goes out, in TU order.
    /// Driver thread, after the fan-out.
    pub fn finish(self) {
        for var i: usize = 0; i < self._done.size(); ++i {
            self.done(i)
        }
    }

    priv fn _put(self, slot: usize, const text: string, done: bool) {
        {
            var lock = kairo::std::LockGuard(self._mu)
            self._text[slot] += text
            if done {
                self._done[slot] = 1
            }

            // the writing thread looks again before it stops
            if self._writing {
                return
            }

            self._writing = true
        }

        while true {
            var out = ""
            {
                var lock = kairo::std::LockGuard(self._mu)
                while self._head < self._text.size()
                    && self._text[self._head].is_empty()
                    && self._done[self._head] != (0 as u8) {
                    self._head += 1
                }

                if self._head == self._text.size() || self._text[self._head].is_empty() {
                    self._writing = false
                    return
                }

                var *held = &self._text[self._head]
                out   = std::move(*held)
                *held = ""
            }

            io::print(out)
        }
    }
}
