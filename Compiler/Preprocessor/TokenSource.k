/// --- The Kairo Project ------------------- Preprocessor/TokenSource.k --- ///
///
///   TokenSource: the PP walk's stacked cursor; macro splices are frames.
///
///   Frame 0 is the streaming lexer. Frames above it are macro-expansion
///   splices. peek()/next() read the topmost live frame; exhausted splice
///   frames pop automatically. The frame stack IS the macro expansion
///   chain cycle detection is "is this name on the stack", and because
///   arguments are pre-expanded in the caller's context BEFORE a frame is
///   pushed, the quad!/square! false positive cannot occur.
///
///   Lookahead over frame 0 is buffered here (a small ring); the lexer is
///   strictly forward with no peek/rewind. Splice frames need no ring:
///   they are random-access buffers.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"

import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Lexer::Lexer::Lexer
import Location::SourceRange::SourceRange
import Preprocessor::PreprocessorSymbolTable::SymbolID // SymbolID
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenBuffer::TokenBuffer
import Token::TokenKind::TokenKind

/// one active splice frame's contribution to a token's macro-origin
/// chain: where that level was invoked, and which macro produced it.
/// OUTERMOST-first order (see TokenSource::next_with_origin).
pub struct InvokeHop {
    var loc:  SourceRange
    var name: SymbolID
}

pub class TokenSource {
    struct SpliceFrame {
        var tokens: *TokenBuffer<512> = unset_ptr<TokenBuffer<512>>() ///< NOT owned here; owner is the
        ///  PP's per-run splice scratch list
        var cursor:     usize
        var macro_name: SymbolID        ///< producer; identifies chain membership
        var invoke_loc: SourceRange
        var serial:     u64         = 0 ///< unique dynamic expansion instance

        /// full origin chain THROUGH this frame (ancestors, outermost first,
        /// then this frame's own hop last), captured once at push_splice time.
        /// MUST be captured then, not read live off `_frames` later: a parent
        /// frame commonly goes exhausted-and-gets-popped by an UNRELATED
        /// _pop_dead()-triggering call (e.g. _expand's own depth() check)
        /// before a token belonging to (deeper) child frames is ever emitted,
        /// so by read time the parent may already be gone from the stack.
        var chain: [InvokeHop]
    }

    priv var _lexer:       *Lexer
    priv var _ring:        [Token]                     ///< frame-0 lookahead
    priv var _frames:      [Self::SpliceFrame]
    priv var _next_serial: u64                 = 0
    priv var _eof_seen:    bool                = false ///< lexer has emitted its TkEof

    priv var _diag:            *DiagEngine? = null  ///< null = no budget enforced (DAG scan pass)
    priv var _max_token_count: i32          = 0     ///< 0 = unlimited; --cmax-token-count
    priv var _pulled_count:    usize        = 0     ///< frame-0 tokens pulled from the lexer
    priv var _budget_reported: bool         = false
    /// A toolchain library file: the budget trip is recorded, not reported, and
    /// the owner of the walk reports it once for every library file
    /// (PreProcessor::_report_library_caps). The file is read to its end: cut
    /// inside an import it would add errors of its own.
    priv var _library:        bool   = false
    priv var _budget_tripped: bool   = false
    priv var _file_name:      string = "" ///< named in S065E; the diagnostic has no location of its own

    /// Drop AtComment on the way out of the lexer, so nothing downstream ever
    /// sees one. Comments reach the AST as annotations (ASTParse::_stash_comment
    /// -> Decl::add_annotation) and the AST printer renders them, which means a
    /// file's OWN comments become nodes hanging off the next declaration; a
    /// FileCheck test's `// RUN:`/`// CHECK:` header lands in the tree it is
    /// asserting on. Default is to drop; `--preserve-comments` keeps them for
    /// tooling that wants the trivia.
    ///
    /// Here and not in the parser on purpose: this is the one funnel every
    /// frame-0 token passes through, so a dropped comment cannot reappear via
    /// peek(), a splice, or a cursor that forgot to skip it.
    priv var _drop_comments: bool = true

    /// Frame 0 read back from tokens the lexer already produced, instead of
    /// from the lexer (set_replay). Null: the lexer.
    priv var _replay:    unsafe *[Token] = &null
    priv var _replay_at: usize           = 0

    fn TokenSource(self, lexer: *Lexer) {
        self._lexer = lexer
        self._ring.reserve(4)
    }

    /// ### Parameters
    /// - `max_token_count`: 0 = unlimited.
    /// - `diag`: used to report S065E once,
    ///   past the cap; pass &null (the other ctor) to enforce nothing, as the
    ///   DAG scanner's scan-only pass does: its budget belongs to the real walk.
    fn TokenSource(self, lexer: *Lexer, max_token_count: i32, diag: *DiagEngine) {
        self._lexer           = lexer
        self._max_token_count = max_token_count
        self._diag            = diag
        self._ring.reserve(4)
    }

    /// The file this source lexes, for the S065E message. The budget trips with
    /// the lexer mid-file and no token to point at, so without a name the user
    /// cannot tell WHICH file (often a builtin/std one) blew a per-file limit.
    fn set_file_name(self, const name: string) {
        self._file_name = name.copy()
    }

    /// This source lexes a toolchain library file; see _library.
    fn set_library_file(self, on: bool) {
        self._library = on
    }

    /// This file has more tokens than the budget.
    fn budget_tripped(self) -> bool {
        return self._budget_tripped
    }

    /// Keep AtComment in the stream (--preserve-comments). Call before the
    /// first pull; the ring is empty then, so no comment has been dropped yet.
    fn set_preserve_comments(self, on: bool) {
        eval if !defined!(NDEBUG) {
            self._check_unpulled("set_preserve_comments")
        }

        self._drop_comments = !on
    }

    /// Read frame 0 from `toks` (every token the lexer produced for the
    /// file, its TkEof last) instead of from the lexer. A file on an import
    /// cycle is lexed once and walked twice (PreProcessor::_prelex_cycles):
    /// first for its macro definitions, then for real. Call before the first
    /// pull. Comments, the token budget and the end are handled as for the
    /// lexer, so the two walks see what one lexer pass would have shown.
    fn set_replay(self, toks: unsafe *[Token]) {
        eval if !defined!(NDEBUG) {
            self._check_unpulled("set_replay")
        }

        self._replay    = toks
        self._replay_at = 0
    }

    /// Debug builds: `what` changes how frame 0 is read, which only means
    /// something before its first token was pulled.
    priv fn _check_unpulled(self, const what: string) {
        if self._pulled_count != 0 || self._eof_seen {
            kairo::std::ice_fail(
                f"TokenSource::{what} after the first pull ({self._pulled_count} tokens read)",
            )
        }
    }

    /// # frame stack (== expansion chain)

    /// ### Parameters
    /// - `parent_chain`: the chain to inherit, captured by the CALLER at
    ///   invocation-DETECTION time (InvocationInfo.parent_chain), not
    ///   derived here from `self._frames`. By the time push_splice runs
    ///   (end of _expand, after its own depth()/budget checks), an
    ///   exhausted parent frame may already have been popped by one of
    ///   THOSE checks reading self._frames here would silently lose it.
    ///   See TokenSource::current_chain / PPWalker::_detect_invocation.
    fn push_splice(self,
                   tokens:             *(TokenBuffer<512>),
                   name:               SymbolID,
                   loc:                SourceRange,
                   const parent_chain: [InvokeHop]) {
        self._next_serial += 1

        var f = Self::SpliceFrame()
        f.tokens     = tokens
        f.cursor     = 0
        f.macro_name = name
        f.invoke_loc = loc
        f.serial     = self._next_serial

        for var i: usize = 0; i < parent_chain.size(); ++i {
            f.chain.push((parent_chain)[i])
        }

        // An invalid loc (e.g. _expand_buffer's synthetic argument-pre-expand
        // frame) contributes no hop of its own but still passes the parent
        // chain through transparently.
        if loc.is_valid() {
            var hop = InvokeHop()
            hop.loc  = loc
            hop.name = name
            f.chain.push(hop)
        }

        self._frames.push(f)
    }

    fn current_expansion_serial(self) -> u64 {
        if self._frames.size() == 0 {
            return 0
        }

        return self._frames[self._frames.size() - 1].serial
    }

    fn depth(self) -> usize {
        self._pop_dead()
        return self._frames.size()
    }

    fn in_splice(self) -> bool {
        self._pop_dead()
        return self._frames.size() > 0
    }

    fn in_active_chain(self, name: SymbolID) -> bool {
        if name == 0 {
            return false
        }

        for *f in self._frames {
            if f->macro_name != 0 && f->macro_name == name {
                return true
            }
        }

        return false
    }

    fn snapshot_chain(self, @inout out: [SymbolID]) {
        for *f in self._frames {
            if f->macro_name != 0 {
                out.push(f->macro_name)
            }
        }
    }

    fn top_invoke_loc(self) -> SourceRange {
        if self._frames.size() == 0 {
            return SourceRange::invalid()
        }

        return self._frames[self._frames.size() - 1].invoke_loc
    }

    fn bottom_invoke_loc(self) -> SourceRange {
        for var i: usize = 0; i < self._frames.size(); ++i {
            var *f = &self._frames[i]
            if f->invoke_loc.is_valid() {
                return f->invoke_loc
            }
        }

        return SourceRange::invalid()
    }

    /// the chain a NEW push_splice, called right now, should inherit as
    /// its parent: the current top frame's own already-resolved chain,
    /// or empty if no frame is active.
    ///
    ///        Deliberately does NOT call _pop_dead() first: this is meant to
    ///        be read at invocation-DETECTION time (PPWalker::_detect_invocation,
    ///        into InvocationInfo.parent_chain), which runs before that
    ///        invocation's own _expand has any chance to pop an
    ///        exhausted-but-not-yet-popped parent frame via its depth()/budget
    ///        checks. Reading `self._frames` directly at push_splice's OWN
    ///        (later) call time would frequently be too late.
    fn current_chain(self, @inout out: [InvokeHop]) {
        out.clear()
        if self._frames.size() == 0 {
            return
        }

        var *top = &self._frames[self._frames.size() - 1]
        for var i: usize = 0; i < top->chain.size(); ++i {
            out.push(top->chain[i])
        }
    }

    /// like next(), but ALSO returns the pulled token's full macro-origin
    /// chain (empty for a frame-0/non-macro token).
    ///
    ///        Reads the TOP frame's `chain` field, which push_splice already
    ///        resolved in full at push time, NOT a live walk of `_frames`.
    ///        A live walk would be wrong: a parent frame routinely goes
    ///        exhausted-and-gets-popped (via an unrelated _pop_dead()-triggering
    ///        call, e.g. _expand's own depth() check) before a token belonging
    ///        to a deeper child frame is ever pulled, so by the time this runs
    ///        the parent may already be gone from `_frames` even though it's
    ///        very much still part of this token's origin.
    ///
    ///        Order: OUTERMOST hop first (index 0), INNERMOST last. This is the
    ///        order PPWalker::_wrap_origin wants for building the expansion
    ///        chain attach_macro_expansion_chain (ASTParse.k) later walks
    ///        outward, ending on the true call site.
    fn next_with_origin(self, @inout out_chain: [InvokeHop]) -> Token {
        out_chain.clear()
        self._pop_dead()

        if self._frames.size() > 0 {
            var *top = &self._frames[self._frames.size() - 1]
            for var i: usize = 0; i < top->chain.size(); ++i {
                out_chain.push(top->chain[i])
            }
        }

        return self.next()
    }

    /// # internal: keep the topmost frame live

    priv fn _pop_dead(self) {
        while self._frames.size() > 0 {
            var *top = &self._frames[self._frames.size() - 1]
            if top->cursor < top->tokens->size() {
                return
            }

            self._frames.pop()
        }
    }

    /// pull one lexer token into the ring; returns false at true exhaustion.
    priv fn _pull_into_ring(self) -> bool {
        if self._eof_seen {
            return false
        }

        if self._max_token_count > 0 && self._pulled_count >= (self._max_token_count as usize) {
            if !self._budget_reported && self._diag != &null {
                self._budget_reported = true
                self._budget_tripped  = true
                if !self._library {
                    self._diag->report(
                        DiagID::S065E,
                        f"preprocessor token budget exceeded in '{self._file_name}' (limit {self._max_token_count}); "
                        "raise it with --cmax-token-count=N",
                    ).emit()
                }
            }

            if !self._library {
                self._eof_seen = true
                return false
            }
        }

        // A dropped comment is not a pull failure: the caller asked for ONE more
        // token in the ring, so keep pulling until a real one lands (or the
        // lexer runs out). A loop, not recursion: a file can open with an
        // arbitrarily long comment banner and this must not grow the stack.
        while true {
            var t = Token()
            // CONTRACT: fn Lexer::next(out: *Token) -> bool
            //   emits exactly one TkEof, returns true for it, false thereafter.
            if self._replay != &null {
                if self._replay_at >= self._replay->size() {
                    self._eof_seen = true
                    return false
                }

                t = (*self._replay)[self._replay_at]
                self._replay_at += 1
            } else if !self._lexer->next(&t) {
                self._eof_seen = true
                return false
            }

            self._pulled_count += 1
            if t.kind == TokenKind::TkEof {
                self._eof_seen = true
            }

            if self._drop_comments && t.kind == TokenKind::AtComment {
                continue
            }

            self._ring.push(t)
            return true
        }

        // unreachable; the loop only exits by return.
    }

    /// # cursor

    fn peek(self, n: usize = 0) -> Token {
        self._pop_dead()

        if self._frames.size() > 0 {
            var *top = &self._frames[self._frames.size() - 1]
            var idx  = top->cursor + n
            if idx < top->tokens->size() {
                return *top->tokens->get(idx)
            }

            // Cross-frame lookahead is refused by design: the import/macro
            // grammar needs at most peek(1) and legal input never splits a
            // construct across a splice boundary. Return a non-match token.
            var u = Token()
            u.kind = TokenKind::TkUnknown
            return u
        }

        // frame 0: fill ring to n
        while self._ring.size() <= n {
            if !self._pull_into_ring() {
                var e = Token()
                e.kind = TokenKind::TkEof
                return e
            }
        }

        return self._ring[n]
    }

    /// the index of the first token from `peek(n)` on that is neither a line
    /// break nor a comment: where the `{` of a header may stand.
    fn past_breaks(self, n: usize) -> usize {
        var at = n
        while self.peek(at).kind == TokenKind::TkNewLine
            || self.peek(at).kind == TokenKind::AtComment {
            at += 1
        }

        return at
    }

    /// true when the `{` of a header's body comes next, over line breaks or
    /// not; they are consumed, so peek(0) is the `{`.
    fn skip_to_brace(self) -> bool {
        var at = self.past_breaks(0)
        if self.peek(at).kind != TokenKind::OpLBrace {
            return false
        }

        for var i: usize = 0; i < at; ++i {
            self.next()
        }

        return true
    }

    /// true when `peek(n)` would look past the end of the active
    /// splice frame, where it answers TkUnknown forever.
    ///
    /// a scan that stops only on TkEof never ends inside a frame:
    /// an unclosed `m!(` in a macro body would make _detect_invocation spin.
    fn peek_leaves_frame(self, n: usize) -> bool {
        self._pop_dead()
        if self._frames.size() == 0 {
            return false
        }

        var *top = &self._frames[self._frames.size() - 1]
        return top->cursor + n >= top->tokens->size()
    }

    fn next(self) -> Token {
        self._pop_dead()

        if self._frames.size() > 0 {
            var *top = &self._frames[self._frames.size() - 1]
            var t    = *top->tokens->get(top->cursor)
            top->cursor += 1
            return t
        }

        if self._ring.size() > 0 {
            var t = self._ring[0]
            self._ring.remove(0) // small ring; fine
            return t
        }

        if !self._pull_into_ring() {
            var e = Token()
            e.kind = TokenKind::TkEof
            return e
        }

        var t = self._ring[0]
        self._ring.remove(0)
        return t
    }

    fn at_eof(self) -> bool {
        self._pop_dead()
        if self._frames.size() > 0 {
            return false
        }

        // exhausted when: lexer done, ring empty (or only a consumed TkEof)
        if self._ring.size() > 0 {
            if self._ring.size() == 1 && self._ring[0].kind == TokenKind::TkEof {
                return true
            }

            return false
        }

        return self._eof_seen
    }
}
