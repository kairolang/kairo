/// --- The Kairo Project ----------------------- Lexer/BalanceTracker.k --- ///
///
///   BalanceTracker: checks that brackets in a token stream pair up.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/SmallVector.h"

import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Token::Token::Token
import Token::TokenBuffer::TokenBuffer
import Token::TokenKind::TokenKind

pub class BalanceTracker {
    struct Entry {
        var kind:     TokenKind              // 32
        var loc:      SourceLocation         // 32
        var is_macro: bool           = false // 1
    }

    enum BalanceErrorKind derives u8 {
        Unclosed,
        Unexpected,
        Mismatched
    }

    struct BalanceError {
        var loc:      SourceLocation
        var open_loc: SourceLocation
        var expected: TokenKind
        var found:    TokenKind
        var kind:     BalanceErrorKind
        var is_macro: bool             = false
    }

    var     stack:          [Self::Entry; 512] // a static const initialized in the class is not supported here
    pub var errors:         llvm::SmallVector<Self::BalanceError, 4>
    var     stack_size:     usize                                    = 0
    const   max_stack_size: usize                                    = 512

    inline fn push(self, kind: TokenKind, loc: SourceLocation, is_macro: bool = false) {
        if self.stack_size < self.max_stack_size {
            self.stack[self.stack_size] = Self::Entry { kind: kind, loc: loc, is_macro: is_macro }
            ++self.stack_size
        } else {
            // overflow = unrecoverable nesting
            self.errors.push_back(
                Self::BalanceError {
                    loc:      loc,
                    open_loc: loc,
                    expected: TokenKind::TkUnknown,
                    found:    TokenKind::TkUnknown,
                    kind:     Self::BalanceErrorKind::Unclosed,
                    is_macro: is_macro,
                },
            )
        }
    }

    /// Appends the recovery tokens that go BEFORE the closer to `buff`.
    /// f-string expressions are not balance-checked: the parser owns them.
    inline fn pop(self, closer: TokenKind, loc: SourceLocation, buff: *TokenBuffer<512>) {
        if self.stack_size == 0 {
            self.errors.push_back(
                Self::BalanceError {
                    loc:      loc,
                    open_loc: SourceLocation(),
                    expected: TokenKind::TkUnknown,
                    found:    closer,
                    kind:     Self::BalanceErrorKind::Unexpected,
                    is_macro: false,
                },
            )

            return
        }

        var top      = self.stack[self.stack_size - 1]
        var expected = BalanceTracker::get_closer(top.kind)

        if expected == closer {
            --self.stack_size
            return
        }

        // Find matching opener in stack (limit search depth to 8)
        var matching_opener       = BalanceTracker::get_opener(closer)
        var found_index:    isize = -1

        for var i: isize = (self.stack_size as isize) - 1;
            i >= 0 && (self.stack_size as isize) - 1 - i <= 8;
            --i {
            if self.stack[i as usize].kind == matching_opener {
                found_index = i
                break
            }
        }

        if found_index >= 0 {
            // Emit synthetic closers for everything between found_index and top
            // Go top-down (innermost first)
            for var i: isize = (self.stack_size as isize) - 1;
                i > found_index;
                --i {
                var unclosed        = self.stack[i as usize]
                var unclosed_closer = BalanceTracker::get_closer(unclosed.kind)

                self.errors.push_back(
                    Self::BalanceError {
                        loc:      loc,
                        open_loc: unclosed.loc,
                        expected: unclosed_closer,
                        found:    TokenKind::TkUnknown,
                        kind:     Self::BalanceErrorKind::Unclosed,
                        is_macro: unclosed.is_macro,
                    },
                )

                buff->append(
                    Token(
                        SourceRange::single(loc),
                        TokenKind::TkError,
                        unclosed_closer as u32,
                    ),
                )
            }

            // Consume everything including the matching opener
            self.stack_size = (found_index as usize)
        } else {
            // No matching opener found: a true mismatch
            self.errors.push_back(
                Self::BalanceError {
                    loc:      loc,
                    open_loc: top.loc,
                    expected: expected,
                    found:    closer,
                    kind:     Self::BalanceErrorKind::Mismatched,
                    is_macro: top.is_macro,
                },
            )

            // Emit synthetic closer for top, then pop it
            buff->append(
                Token(
                    SourceRange::single(loc),
                    TokenKind::TkError,
                    expected as u32,
                ),
            )

            --self.stack_size
        }

        return
    }

    /// Appends recovery tokens for all unclosed openers at EOF
    inline fn finalize(self, tokens: *TokenBuffer<512>, eof_loc: SourceLocation) {
        while self.stack_size > 0 {
            var top      = self.stack[self.stack_size - 1]
            var expected = BalanceTracker::get_closer(top.kind)

            self.errors.push_back(
                Self::BalanceError {
                    loc:      eof_loc,
                    open_loc: top.loc,
                    expected: expected,
                    found:    TokenKind::TkUnknown,
                    kind:     Self::BalanceErrorKind::Unclosed,
                    is_macro: top.is_macro,
                },
            )

            tokens->append(
                Token(
                    SourceRange::single(eof_loc),
                    TokenKind::TkError,
                    expected as u32,
                ),
            )

            --self.stack_size
        }
    }

    static fn get_opener(closer: TokenKind) -> TokenKind {
        match closer {
            case TokenKind::OpRBrace {
                return TokenKind::OpLBrace
            } case TokenKind::OpRParen {
                return TokenKind::OpLParen
            } case TokenKind::OpRSquare {
                return TokenKind::OpLSquare
            } default {
                return TokenKind::TkUnknown
            }
        }
    }

    inline static fn get_closer(opener: TokenKind) -> TokenKind {
        match opener {
            case TokenKind::OpLBrace {
                return TokenKind::OpRBrace
            } case TokenKind::OpLParen {
                return TokenKind::OpRParen
            } case TokenKind::OpLSquare {
                return TokenKind::OpRSquare
            } default {
                return TokenKind::TkUnknown
            }
        }
    }

    inline static fn is_opener(kind: TokenKind) -> bool {
        return kind == TokenKind::OpLBrace
            || kind == TokenKind::OpLParen
            || kind == TokenKind::OpLSquare
    }

    inline static fn is_closer(kind: TokenKind) -> bool {
        return kind == TokenKind::OpRBrace
            || kind == TokenKind::OpRParen
            || kind == TokenKind::OpRSquare
    }

    fn has_errors(self) -> bool {
        return !self.errors.empty()
    }

    inline fn clear(self) {
        self.stack_size = 0
        self.errors.clear()
    }
}


// /// \brief routes balance-tracker errors through the diagnostic engine
// /// \details call this after lex() to flush any unclosed/mismatched delimiter errors
// fn emit_errors(self) {
//     Logger::debug(Logger::Stage::Lexer, f"Lexer::emit_errors: balance_errors={self._balance.errors.size()}");

//     for var i: usize = 0; i < self._balance.errors.size(); ++i {
//         var err      = self._balance.errors[i];
//         var open_range = SourceRange::from_bounds(err.open_loc, err.open_loc);
//         var err_range  = SourceRange::from_bounds(err.loc, err.loc);

//         switch err.kind {
//             case BalanceTracker::BalanceErrorKind::Unclosed {
//                 var msg = (f"unclosed macro invocation delimiter; expected '{token_kind_to_readable_string(err.expected)}'")
//                     if err.is_macro
//                     else (f"unclosed delimiter; expected '{token_kind_to_readable_string(err.expected)}'");

//                 var code: DiagID;
//                 if      err.expected == TokenKind::OpRParen  { code = DiagID::S019E; }
//                 else if err.expected == TokenKind::OpRSquare { code = DiagID::S020E; }
//                 else                                          { code = DiagID::S021E; }

//                 self._diag->report(DiagCode(code), err.open_loc, msg)
//                     .first(open_range, "opened here").emit();

//             } case BalanceTracker::BalanceErrorKind::Unexpected {
//                 self._diag->report(DiagCode(DiagID::S034E), err.loc,
//                     f"unexpected '{token_kind_to_readable_string(err.found)}' with no matching opener")
//                     .first(err_range).emit();

//             } case BalanceTracker::BalanceErrorKind::Mismatched {
//                 var msg = (f"mismatched macro delimiter: expected '{token_kind_to_readable_string(err.expected)}' to close macro, found '{token_kind_to_readable_string(err.found)}\x27")
//                     if err.is_macro
//                     else (f"mismatched delimiter: expected '{token_kind_to_readable_string(err.expected)}', found '{token_kind_to_readable_string(err.found)}'");

//                 self._diag->report(DiagCode(DiagID::S035E), err.loc, msg)
//                     .first(err_range)
//                     .second(open_range, "opened here") // TODO: should this be a sub error or a second note?
//                     .emit();
//             }
//         }
//     }
// }
