/// --- The Kairo Project -------------------- Extras/Formatter/Format.k --- ///
///
///   kfmt's printer: AST + raw tokens -> Doc IR (README is the spec).
///
///   The AST decides layout: blocks, statement / member / item lists, call,
///   parameter, tuple, list and initializer lists (4.1), `&&` / `||` chains
///   (4.6), control-flow conditions (8.2), alignment runs (section 11).
///   Everything the AST cannot reproduce exactly is printed as the source
///   bytes, re-indented: leaves, types, patterns, closure heads, macro
///   invocations (1.7, section 15). Comments, blank lines, imports and
///   anything else the parser keeps out of the lists come from a second, raw
///   lex of the file. Code found between list elements is printed as written.
///
///   No token is printed through the interner. get_spelling rewrites `0xFF`
///   as `255` and `and` as `&&`; every token here is its own source bytes.
///
///   Semicolons (section 13) are decided at layout time, not when an element
///   is built: whether a `;` is redundant depends on what the next line
///   starts with, which only the list knows.
///
///   This file never decides whether its output is safe to write. The
///   driver's checks (Driver/kfmt.k) do: the output must parse, re-lex to the
///   same code and comments, give the same tree, and format to itself.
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
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::LinkFS
import AST::ASTSupport::*
import AST::Context::ASTContext::*
import AST::Context::DeclContext::*
import AST::Kind::ExprKind::*
import AST::Mixin::Annotation::*
import AST::Node::Base::*
import AST::Node::Casting::*
import AST::Node::Declarations::*
import AST::Node::Expressions::*
import AST::Node::PrimaryExpressions::*
import AST::Node::Program::*
import AST::Node::Statements::*
import AST::Node::Types::*
import DocIR::*
import Driver::CompilerInstance::*
import Lexer::Immediate::*
import Lexer::Lexer::*
import Location::SourceLocation::*
import Location::SourceManager::*
import Location::SourceRange::*
import Options::*
import Renderer::*
import Support::FileIO::Path::*
import Support::NullAddr::is_null_addr
import Token::Token::*
import Token::TokenKind::*

/// One raw token: what the AST does not keep.
pub struct RawTok {
    var kind:  TokenKind
    var start: u32
    var end:   u32
}

/// Section 11 row kinds: rows join a run only with rows of their kind.
pub fn row_none()   -> u8 {
    return 0
}

pub fn row_assign() -> u8 { ///< `lhs = rhs`
    return 1
}

pub fn row_decl()   -> u8 { ///< `kw name: Type = init`
    return 2
}

pub fn row_enum()   -> u8 { ///< `Name = value,`
    return 3
}

pub fn row_untyped() -> u8 { ///< `kw name = init`; joins ROW_DECL under Rules.decl_eq_column
    return 4
}

/// Row columns: keyword, name, type, value. A row of any kind fills them
/// (an assignment uses keyword and value only), so one Table layout serves
/// every run.
pub fn row_cols() -> usize {
    return 4
}

/// One element of a list, before layout.
pub struct Entry {
    var doc:        Doc ///< the element, without its `;` or trailing comment
    var cells:      [Doc] ///< ROW_COLS cells when row != ROW_NONE
    var row:        u8        = 0
    var capped:     bool      = false ///< holds a call: its row must end by call_width (4.1)
    var semi:       bool      = false ///< written with a `;`
    var sep:        string    = "" ///< a `,` written after it (enum variants)
    var next_kind:  TokenKind = TokenKind::TkEof ///< first code token after it
    var cmt:        string    = "" ///< trailing comment (12.4)
    var cmt_first:  bool      = false ///< put the comment on its first line
    var first:      usize     = 0 ///< source line of its first byte
    var last:       usize     = 0 ///< source line of its last byte
    var is_comment: bool      = false
    var imp:        i32       = -1 ///< index into Formatter::imps
    var member:     bool      = false ///< a field or variant rule 7.5 may join on one line
    var variant:    bool      = false ///< an enum variant (its `,` is in its doc)
    var chain_from: bool      = false ///< ends in a broken block a clause may chain onto (8.4)
    var chain_to:   bool      = false ///< a clause that chains onto it: a block `case` / `default`
    var folded:     bool      = false ///< a block arm kept on one line (8.4): no blank line before it
}

/// One thing a list holds, as the AST names it. Exactly one pointer is set.
pub struct Elem {
    var start:   u32               = 0
    var end:     u32               = 0
    var decl:    *Decl?            = null
    var stmt:    *Stmt?            = null
    var expr:    *Expr?            = null
    var variant: *EnumVariantDecl? = null
    var mcase:   *MatchCase?       = null
    var arm:     i32               = -1 ///< a match arm's padding before its `{` / `=>`, or -1 (_plan_arms)
}

pub struct ListOut {
    var head:        Doc ///< a comment on the opener's line, as a line suffix
    var body:        Doc
    var empty:       bool = true
    var oneline:     Doc ///< the members joined on one line (7.5), when every one allows it
    var can_oneline: bool = false
}

/// One import statement as written (section 5). Kairo imports are read into
/// parts so they can be restyled and sorted; anything not understood is
/// `raw`: copied as written and never moved.
pub struct ImportInfo {
    var start:  u32      = 0     ///< first token
    var end:    u32      = 0     ///< past the last token, its `;` included
    var core:   u32      = 0     ///< past the last token before the `;`
    var semi:   bool     = false
    var is_ffi: bool     = false
    var raw:    bool     = false
    var vis:    string   = ""    ///< `pub` / `prot` / `priv`, or empty
    var anchor: string   = ""    ///< `self` / `module`, or empty
    var path:   string   = ""    ///< the segments before the tail, `::`-joined
    var braced: bool     = false
    var star:   bool     = false
    var alias:  string   = ""
    var items:  [string]         ///< braced items, each as `name`, `a::B` or `x as y`
}

/// Lexes `fid` on its own, comments and newlines included.
pub fn lex_file(ci: *CompilerInstance, fid: u32, out: *[RawTok]) -> bool {
    var *imm = @create ImmediateTable()
    imm->initialize(ci->sm())
    // No thread pool: a whole-file lex of one file needs none (the pool only
    // serves sub-lexers of nested inputs, which kfmt never opens).
    var *lx = @create Lexer(ci->sm(), &null, ci->diag(), imm)
    finally {
        @destroy lx
        @destroy imm
    }

    if !lx->open(fid) {
        return false
    }

    var t = Token()
    while lx->next(&t) {
        if t.kind == TokenKind::TkEof {
            break
        }

        // A string chain's later segments stay in the gap after its head,
        // where _chain_end finds them: the head at its own length.
        var end = t.range.start.raw() + chain_head_len(imm, t, t.range.size())
        out->push(RawTok { kind: t.kind, start: t.range.start.raw(), end: end })
    }

    lx->close()
    return true
}

/// Binary precedence (Compiler/Parser/ExprParse.k,
/// _infix_precedence); 0 when `k` is not an infix operator. Rule 9.5 needs
/// it to tell a redundant pair of parens from a needed one.
pub fn infix_prec(k: TokenKind) -> i32 {
    if k == TokenKind::OpEqual
        || k == TokenKind::OpPlusEqual
        || k == TokenKind::OpMinusEqual
        || k == TokenKind::OpStarEqual
        || k == TokenKind::OpSlashEqual
        || k == TokenKind::OpPercentEqual
        || k == TokenKind::OpAmpEqual
        || k == TokenKind::OpPipeEqual
        || k == TokenKind::OpCaretEqual
        || k == TokenKind::OpLessLessEqual
        || k == TokenKind::OpGreaterGreaterEqual {
        return 1
    }

    if k == TokenKind::OpQuestionQuestion {
        return 2
    }

    if k == TokenKind::OpRange || k == TokenKind::OpRangeEqual {
        return 3
    }

    if k == TokenKind::OpPipePipe || k == TokenKind::KwOr {
        return 4
    }

    if k == TokenKind::OpAmpAmp || k == TokenKind::KwAnd {
        return 5
    }

    if k == TokenKind::OpPipe || k == TokenKind::KwBitor {
        return 6
    }

    if k == TokenKind::OpCaret || k == TokenKind::KwXor {
        return 7
    }

    if k == TokenKind::OpAmp || k == TokenKind::KwBitand {
        return 8
    }

    if k == TokenKind::OpEqualEqual
        || k == TokenKind::OpExclaimEqual
        || k == TokenKind::OpEqualEqualEqual
        || k == TokenKind::KwNotEq {
        return 9
    }

    if k == TokenKind::OpLess
        || k == TokenKind::OpGreater
        || k == TokenKind::OpLessEqual
        || k == TokenKind::OpGreaterEqual
        || k == TokenKind::OpLessEqualGreater
        || k == TokenKind::KwIn
        || k == TokenKind::KwImpl
        || k == TokenKind::KwDerives {
        return 10
    }

    if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
        return 11
    }

    if k == TokenKind::OpPlus || k == TokenKind::OpMinus {
        return 12
    }

    if k == TokenKind::OpStar || k == TokenKind::OpSlash || k == TokenKind::OpPercent {
        return 13
    }

    if k == TokenKind::OpCaretCaret {
        return 14
    }

    if k == TokenKind::OpDotStar
        || k == TokenKind::OpArrowStar
        || k == TokenKind::OpQuestionDotStar
        || k == TokenKind::OpQuestionArrowStar {
        return 15
    }

    return 0
}

/// Right-associative levels: assignment, `??`, `^^`.
pub fn prec_right_assoc(p: i32) -> bool {
    return p == 1 || p == 2 || p == 14
}

/// Rule 4.4 / 13.1: a line starting with `k` continues the statement on the
/// line before it, so a `;` ending that line is not redundant. The parser's
/// own sets: the member-access family (_parse_postfix_expr), any infix
/// operator that cannot also open a statement (_parse_expr_prec), the
/// keywords that continue a head or an expression, and the `{` that is the
/// body of a head on the line before it.
pub fn continues_statement(k: TokenKind) -> bool {
    if k == TokenKind::OpDot
        || k == TokenKind::OpArrow
        || k == TokenKind::OpQuestionDot
        || k == TokenKind::OpQuestionArrow {
        return true
    }

    if !is_unary_operator(k) && infix_prec(k) != 0 {
        return true
    }

    return k == TokenKind::OpLBrace
        || k == TokenKind::KwElse
        || k == TokenKind::KwCatch
        || k == TokenKind::OpFatArrow
        || k == TokenKind::KwWhere
        || k == TokenKind::KwRequires
        || k == TokenKind::KwDerives
        || k == TokenKind::KwImpl
}

/// Operand context for rule 9.5: where an expression sits decides whether a
/// pair of parens around it is needed.
pub struct PCtx {
    var kind:  u8   = 0 ///< 0 value, 1 binary operand, 2 prefix operand, 3 postfix operand, 4 never touch
    var prec:  i32  = 0 ///< the parent operator's precedence (kind 1)
    var right: bool = false ///< right-hand operand (kind 1)
}

pub class Formatter {
    pub var ctx:      *ASTContext
    pub var ci:       *CompilerInstance
    pub var sm:       *SourceManager
    pub var fid:      u32               = 0
    pub var base:     u32               = 0  ///< raw location of byte 0
    pub var size:     u32               = 0  ///< file size in bytes
    pub var set:      Settings
    pub var file_dir: string            = "" ///< for the 5.1 module-collision test
    pub var roots:    [string]               ///< search roots, likewise

    pub var  toks:          [RawTok] ///< every token, comments and newlines included
    pub var  imps:          [ImportInfo]
    var      cm_lo:         [u32] ///< comment starts, ascending
    var      ms_lo:         [u32] ///< macro invocation sites, ascending, disjoint
    var      ms_hi:         [u32]
    var      cb_lo:         [u32] ///< closure block bodies `{`..`}`, ascending by start; may nest
    var      cb_hi:         [u32]
    var      lstart:        [u32] ///< line start offsets, line 1 first
    var      code_line:     usize        = 0 ///< line of the file's first code token (in_header)
    var      top_first:     usize        = 0 ///< lead comment lines the import sort put on top of the file
    var      top_last:      usize        = 0 ///< (in_header); 0: none
    var      src:           string       = "" ///< the file's bytes
    priv var _depth:        i32          = 0 ///< block nesting, for alignment fits
    priv var _calls:        usize        = 0 ///< calls built so far (Entry::capped)
    priv var _ungroup_next: bool         = false ///< the next _block leaves its one-line group to its chain
    priv var _blk_broken:   bool         = false ///< the last _block ended in a `}` line of its own
    priv var _folded:       bool         = false ///< the last _case kept its block on the arm's line
    priv var _braced_empty: bool         = false ///< the last _braced was `{ }`

    fn Formatter(self, ctx: *ASTContext, ci: *CompilerInstance, fid: u32, set: Settings) {
        self.ctx = ctx
        self.ci  = ci
        self.sm  = ci->sm()
        self.fid = fid
        self.set = set
    }

    // ----------------------------------------------------------------------
    //  Setup
    // ----------------------------------------------------------------------

    fn prepare(self) -> bool {
        self.base = self.sm->get_loc(self.fid, 0).raw()
        self.size = self.sm->get_file_size(self.fid) as u32

        // The bytes, once. SourceManager::get_text decodes to code points and
        // narrows each to a byte (it is a debugging aid), which would turn
        // every non-ASCII comment into garbage.
        if self.size > 0 {
            var view = self.sm->get_view(
                SourceRange::from_bounds(
                    SourceLocation::from_raw(self.base),
                    SourceLocation::from_raw(self.base + self.size),
                ),
            )

            var unsafe *p = view.data()
            self.src = string::from_bytes_unchecked(
                unsafe ((p as unsafe *const u8) as *const u8),
                view.size(),
            )
        }

        // Our own line table: the source manager's is not part of its API,
        // and a virtual buffer (the output being checked) needs one too.
        var src = self.src.copy()
        self.lstart.push(0)
        for var i: usize = 0; i < src.size(); ++i {
            if src.data()[i] == ('\n' as u8) {
                self.lstart.push((i + 1) as u32)
            }
        }

        if !lex_file(self.ci, self.fid, &self.toks) {
            return false
        }

        var n = self.toks.size()
        for var i: usize = 0; i < n; ++i {
            if self.toks[i].kind == TokenKind::AtComment {
                self.cm_lo.push(self.toks[i].start)
            }
        }

        // `name!` glued, plus a bracket group glued to the `!`
        var i: usize = 0
        while i + 1 < n {
            var a = self.toks[i]
            var b = self.toks[i + 1]
            if a.kind != TokenKind::LitIdentifier
                || b.kind != TokenKind::OpExclaim
                || b.start != a.end {
                i += 1
                continue
            }

            var end = b.end
            var j   = i + 2
            if j < n && self.toks[j].start == end && Formatter::_is_open(self.toks[j].kind) {
                var depth: i32 = 0
                while j < n {
                    if Formatter::_is_open(self.toks[j].kind) {
                        depth += 1
                    }

                    if Formatter::_is_close(self.toks[j].kind) {
                        depth -= 1
                    }

                    end = self.toks[j].end
                    j += 1
                    if depth == 0 {
                        break
                    }
                }
            }

            self.ms_lo.push(a.start)
            self.ms_hi.push(end)
            i = j
        }

        self._scan_closures()
        self._scan_imports()

        self.code_line = self.lstart.size() + 1
        for var i: usize = 0; i < n; ++i {
            if !Formatter::trivia(self.toks[i].kind) {
                self.code_line = self._line(self.toks[i].start)
                break
            }
        }

        return true
    }

    /// A comment ending on `line` is part of the file's header: every comment
    /// above the first code token. The header stays on top: no import takes it
    /// as a lead comment, neither the import sort nor the check that compares
    /// imports before and after, which must agree on this. After run(), also
    /// the lead comments of the import the sort printed first in the file:
    /// they are the output's header, so the check reads them as one here too.
    pub fn in_header(self, line: usize) -> bool {
        return line < self.code_line || (line >= self.top_first && line <= self.top_last)
    }

    /// Every closure's block body, from the tokens: `fn` then `(` (or a
    /// `<...>` and `(`), the parameter list, a head with nothing at depth 0
    /// that ends an expression, then `{`. A `fn` type (`cb: fn(u32) -> bool`)
    /// reaches `)` / `,` / `=` / the line's end first and is not one. A
    /// body missed here keeps its source layout.
    priv fn _scan_closures(self) {
        var n = self.toks.size()
        for var i: usize = 0; i < n; ++i {
            if self.toks[i].kind != TokenKind::KwFn {
                continue
            }

            var j = self._sig_after(self.toks[i].end)
            if self._kind_at(j) == TokenKind::OpLess {
                var ad: i32 = 0
                while j < n {
                    var k = self.toks[j].kind
                    if k == TokenKind::OpLess {
                        ad += 1
                    } else if k == TokenKind::OpGreater {
                        ad -= 1
                    } else if k == TokenKind::OpLBrace || k == TokenKind::OpSemicolon {
                        break
                    }

                    j += 1
                    if ad == 0 {
                        break
                    }
                }

                j = if j < n => self._sig_after(self.toks[j - 1].end) else => n
            }

            if self._kind_at(j) != TokenKind::OpLParen {
                continue
            }

            var c = self._match_close(j)
            if c >= n {
                continue
            }

            // the head after the parameters: captures, `-> T`, `panic(E)`
            var o          = n
            var depth: i32 = 0
            var cap        = false
            var k          = c + 1
            while k < n {
                var t = self.toks[k].kind
                if t == TokenKind::TkWhitespace || t == TokenKind::AtComment {
                    k += 1
                    continue
                }

                // the capture list `|a, b|`: its commas end nothing
                if t == TokenKind::OpPipe {
                    cap = !cap
                    k += 1
                    continue
                }

                if depth == 0 && !cap {
                    if t == TokenKind::OpLBrace {
                        o = k
                        break
                    }

                    if (t == TokenKind::TkNewLine
                        && self._kind_at(self._sig_after(self.toks[k].end)) != TokenKind::OpLBrace)
                        || Formatter::_is_close(t)
                        || t == TokenKind::OpComma
                        || t == TokenKind::OpSemicolon
                        || t == TokenKind::OpEqual
                        || t == TokenKind::OpFatArrow {
                        break
                    }
                }

                if t == TokenKind::OpLParen || t == TokenKind::OpLSquare {
                    depth += 1
                } else if t == TokenKind::OpRParen || t == TokenKind::OpRSquare {
                    depth -= 1
                }

                k += 1
            }

            if o >= n {
                continue
            }

            var bd: i32 = 0
            var z       = o
            while z < n {
                var t = self.toks[z].kind
                if t == TokenKind::OpLBrace {
                    bd += 1
                } else if t == TokenKind::OpRBrace {
                    bd -= 1
                    if bd == 0 {
                        break
                    }
                }

                z += 1
            }

            if z >= n {
                continue
            }

            self.cb_lo.push(self.toks[o].start)
            self.cb_hi.push(self.toks[z].end)
        }
    }

    /// `p` lies in a closure body that [a, b) holds whole. A comment or a
    /// macro use there belongs to that body's own statement list, which
    /// keeps it; it does not make the call or statement around the closure
    /// copied as written.
    priv fn _in_held_closure(self, p: u32, a: u32, b: u32) -> bool {
        var lo: usize = 0
        var hi        = self.cb_lo.size()
        while lo < hi {
            var mid = lo + (hi - lo) / 2
            if self.cb_lo[mid] < a {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        for var k = lo; k < self.cb_lo.size() && self.cb_lo[k] <= p; ++k {
            if self.cb_hi[k] <= b && p < self.cb_hi[k] {
                return true
            }
        }

        return false
    }

    /// The file as it is on disk.
    fn source(self) -> string {
        return self._text(self.base, self.base + self.size)
    }

    fn run(self, prog: *Program) -> string {
        var els: [Elem]
        for var i: usize = 0; i < prog->items.size(); ++i {
            var *item = prog->items.get(i)
            if is_null_addr(item) {
                continue
            }

            match item->get_kind() {
                case TopLevelKind::Decl {
                    self._push_decl(item->as_decl(), &els)
                } case TopLevelKind::Stmt {
                    self._push_stmt(item->as_stmt(), &els)
                } case TopLevelKind::Expr {
                    var *e = item->as_expr()
                    if !is_null_addr(e) {
                        els.push(
                            Elem { start: e->range.start.raw(), end: e->range.end.raw(), expr: e },
                        )
                    }
                }
            }
        }

        var l   = self._list(self.base, self.base + self.size, 0, &els)
        var out = Renderer::render(&l.body, self.set)
        // 3.5: the renderer writes LF; with the rule off a CRLF file keeps CRLF
        if !rules().crlf_to_lf && find_str(self.src, "\r\n") < self.src.size() {
            var crlf: string = ""
            var run:  usize  = 0  // start of the line being copied
            for var i: usize = 0; i < out.size(); ++i {
                if out.data()[i] == ('\n' as u8) {
                    crlf += out[run..i]
                    crlf += "\r\n"
                    run = i + 1
                }
            }

            crlf += out[run..]
            return crlf
        }

        return out
    }

    // ----------------------------------------------------------------------
    //  Source text and lines
    // ----------------------------------------------------------------------

    priv fn _text(self, a: u32, b: u32) -> string {
        if b <= a || a < self.base {
            return ""
        }

        return self.src[(a - self.base) as usize..(a - self.base) as usize + (b - a) as usize].copy()
    }

    priv fn _tok(self, t: Token) -> string {
        return self._text(t.range.start.raw(), t.range.end.raw())
    }

    fn tok_text(self, i: usize) -> string {
        return self._text(self.toks[i].start, self.toks[i].end)
    }

    priv static fn _ws(c: u8) -> bool {
        return c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) || c == ('\r' as u8)
    }

    /// `b` moved back over trailing whitespace (all of it, or only line
    /// breaks). Whitespace is ASCII, so characters dropped are bytes dropped.
    priv fn _trim_back(self, a: u32, b: u32, spaces_too: bool) -> u32 {
        var t        = self._text(a, b)
        var n        = t.size()
        var k: usize = 0
        while k < n {
            var c = t.data()[n - 1 - k]
            var drop = c == ('\n' as u8)
                || c == ('\r' as u8)
                || spaces_too && (c == (' ' as u8) || c == ('\t' as u8))
            if !drop {
                break
            }

            k += 1
        }

        return b - (k as u32)
    }

    fn _trimmed(self, a: u32, b: u32) -> string {
        var t        = self._text(a, b)
        var n        = t.size()
        var l: usize = 0
        while l < n && Formatter::_ws(t.data()[l]) {
            l += 1
        }

        if l == n {
            return ""
        }

        var r: usize = 0
        while r < n && Formatter::_ws(t.data()[n - 1 - r]) {
            r += 1
        }

        return self._text(a + (l as u32), b - (r as u32))
    }

    /// 1-based source line of the byte at raw location `a`.
    fn _line(self, a: u32) -> usize {
        var off       = a - self.base
        var lo: usize = 0
        var hi        = self.lstart.size()
        while lo + 1 < hi {
            var mid = lo + (hi - lo) / 2
            if self.lstart[mid] <= off {
                lo = mid
            } else {
                hi = mid
            }
        }

        return lo + 1
    }

    priv fn _line_start(self, l: usize) -> u32 {
        return self.base + self.lstart[l - 1]
    }

    /// End of line `l`, its line break excluded.
    priv fn _line_end(self, l: usize) -> u32 {
        var a = self._line_start(l)
        var b = if l < self.lstart.size() => self.base + self.lstart[l]
                else => self.base + self.size
        return self._trim_back(a, b, false)
    }

    /// Bytes of indentation at the start of [a, b).
    priv fn _lead_ws(self, a: u32, b: u32) -> u32 {
        var t        = self._text(a, b)
        var k: usize = 0
        while k < t.size() && (t.data()[k] == (' ' as u8) || t.data()[k] == ('\t' as u8)) {
            k += 1
        }

        return k as u32
    }

    // ----------------------------------------------------------------------
    //  Token index
    // ----------------------------------------------------------------------

    priv static fn _is_open(k: TokenKind) -> bool {
        return k == TokenKind::OpLParen || k == TokenKind::OpLSquare || k == TokenKind::OpLBrace
    }

    priv static fn _is_close(k: TokenKind) -> bool {
        return k == TokenKind::OpRParen || k == TokenKind::OpRSquare || k == TokenKind::OpRBrace
    }

    static fn trivia(k: TokenKind) -> bool {
        return k == TokenKind::TkNewLine
            || k == TokenKind::TkWhitespace
            || k == TokenKind::AtComment
    }

    /// Index of the first token starting at or after `a`.
    fn _lb(self, a: u32) -> usize {
        var lo: usize = 0
        var hi        = self.toks.size()
        while lo < hi {
            var mid = lo + (hi - lo) / 2
            if self.toks[mid].start < a {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        return lo
    }

    /// First code token starting at or after `a`; toks.size() if none.
    fn _sig_after(self, a: u32) -> usize {
        var n = self.toks.size()
        for var i = self._lb(a); i < n; ++i {
            if !Formatter::trivia(self.toks[i].kind) {
                return i
            }
        }

        return n
    }

    /// Last code token ending at or before `b`; toks.size() if none.
    priv fn _sig_before(self, b: u32) -> usize {
        var i = self._lb(b)
        while i > 0 {
            i -= 1
            if self.toks[i].end <= b && !Formatter::trivia(self.toks[i].kind) {
                return i
            }
        }

        return self.toks.size()
    }

    /// `a` moved back to a keyword `k` written right before it on the same
    /// line, for a construct whose range starts after its own leading keyword.
    priv fn _lead_kw(self, a: u32, k: TokenKind) -> u32 {
        var p = self._sig_before(a)
        if self._kind_at(p) == k && self._line(self.toks[p].start) == self._line(a) {
            return self.toks[p].start
        }

        return a
    }

    priv fn _comment_in(self, a: u32, b: u32) -> bool {
        var lo: usize = 0
        var hi        = self.cm_lo.size()
        while lo < hi {
            var mid = lo + (hi - lo) / 2
            if self.cm_lo[mid] < a {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        while lo < self.cm_lo.size() && self.cm_lo[lo] < b {
            if !self._in_held_closure(self.cm_lo[lo], a, b) {
                return true
            }

            lo += 1
        }

        return false
    }

    /// The macro site overlapping [a, b), or ms_lo.size().
    priv fn _macro_at(self, a: u32, b: u32) -> usize {
        var lo: usize = 0
        var hi        = self.ms_hi.size()
        while lo < hi {
            var mid = lo + (hi - lo) / 2
            if self.ms_hi[mid] <= a {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        if lo < self.ms_lo.size() && self.ms_lo[lo] < b {
            return lo
        }

        return self.ms_lo.size()
    }

    priv fn _macro_in(self, a: u32, b: u32) -> bool {
        var m = self._macro_at(a, b)
        while m < self.ms_lo.size() && self.ms_lo[m] < b {
            if !self._in_held_closure(self.ms_lo[m], a, b) {
                return true
            }

            m += 1
        }

        return false
    }

    /// `a` moved back over the `(` tokens right before it. An operator
    /// expression's range starts at its first operand's, inside that
    /// operand's parens (`(a * b) + c` starts at `a`); where the grammar puts
    /// nothing but the expression after a keyword or `=`, those parens are
    /// the expression's own.
    priv fn _lead_start(self, a: u32) -> u32 {
        var s = a
        var p = self._sig_before(s)
        while self._kind_at(p) == TokenKind::OpLParen {
            s = self.toks[p].start
            p = self._sig_before(s)
        }

        return s
    }

    /// Any code token in [a, b).
    priv fn _has_sig(self, a: u32, b: u32) -> bool {
        var i = self._sig_after(a)
        return i < self.toks.size() && self.toks[i].start < b
    }

    fn _kind_at(self, i: usize) -> TokenKind {
        if i >= self.toks.size() {
            return TokenKind::TkUnknown
        }

        return self.toks[i].kind
    }

    /// The last code token in [a, b) is `k`, or the first one after it is.
    priv fn _has_sep(self, a: u32, b: u32, k: TokenKind) -> bool {
        var l = self._sig_before(b)
        if l < self.toks.size() && self.toks[l].start >= a && self.toks[l].kind == k {
            return true
        }

        return self._kind_at(self._sig_after(b)) == k
    }

    /// `b` moved back before a trailing `;` or `,` that sits inside [a, b).
    priv fn _core_end(self, a: u32, b: u32) -> u32 {
        var l = self._sig_before(b)
        if l >= self.toks.size() || self.toks[l].start < a {
            return b
        }

        var k = self.toks[l].kind
        if k != TokenKind::OpSemicolon && k != TokenKind::OpComma {
            return b
        }

        var p = self._sig_before(self.toks[l].start)
        if p >= self.toks.size() || self.toks[p].start < a {
            return b
        }

        return self.toks[p].end
    }

    /// Past the `;` / `,` glued to the end of an element.
    priv fn _skip_seps(self, b: u32) -> u32 {
        var cur = b
        var i   = self._lb(b)
        while i < self.toks.size() {
            var k = self.toks[i].kind
            if k == TokenKind::TkWhitespace {
                i += 1
                continue
            }

            if k != TokenKind::OpSemicolon && k != TokenKind::OpComma {
                break
            }

            cur = self.toks[i].end
            i += 1
        }

        return cur
    }

    // ----------------------------------------------------------------------
    //  Source text as Docs
    // ----------------------------------------------------------------------

    /// [a, b) as written. Continuation lines keep their indentation relative
    /// to the first line's and follow the output indent. A multi-line string
    /// or char literal in the range pins every line to column 0 instead:
    /// re-indenting it would change its value.
    priv fn _v(self, a: u32, b: u32) -> Doc {
        if b <= a {
            return Doc::nothing()
        }

        var l1 = self._line(a)
        var l2 = self._line(b - 1)
        if l1 == l2 {
            return Doc::text(self._text(a, b))
        }

        var exact = self._has_ml_literal(a, b)
        var base = self._lead_ws(self._line_start(l1), self._line_end(l1))
        var parts: [Doc]

        var e1 = self._line_end(l1)
        if !exact {
            e1 = self._trim_back(a, e1, true)
        }

        parts.push(Doc::text(self._text(a, e1)))

        for var l = l1 + 1; l <= l2; ++l {
            var ls = self._line_start(l)
            var le = if l == l2 => b else => self._line_end(l)

            if exact {
                parts.push(Doc::literal_line())
                parts.push(Doc::text(self._text(ls, le)))
                continue
            }

            le = self._trim_back(ls, le, true)
            var ws = self._lead_ws(ls, le)
            parts.push(Doc::hardline())
            if ls + ws >= le { // blank: no indent written
                continue
            }

            var cut = if ws < base => ws else => base
            parts.push(Doc::text(self._text(ls + cut, le)))
        }

        return Doc::concat(parts)
    }

    priv fn _has_ml_literal(self, a: u32, b: u32) -> bool {
        for var i = self._lb(a); i < self.toks.size(); ++i {
            var t = self.toks[i]
            if t.start >= b {
                break
            }

            if t.kind != TokenKind::LitString && t.kind != TokenKind::LitChar {
                continue
            }

            if self._line(t.start) != self._line(t.end - 1) {
                return true
            }
        }

        return false
    }

    /// The tokens in [a, b) as written, whitespace at both ends dropped.
    priv fn _span(self, a: u32, b: u32) -> Doc {
        return self._span_glued(a, b, [])
    }

    /// `_span(a, b)` with each `:` token in `cols` glued to the code before
    /// it and followed by one space (rule 6.1's `name: Type`).
    ///
    /// Only a span on one line is rewritten, and a `:` with a comment beside
    /// it keeps its spacing: a multi-line span is re-indented by `_v`, which
    /// works on whole lines.
    priv fn _span_glued(self, a: u32, b: u32, const cols: [usize]) -> Doc {
        var n = self.toks.size()
        var i = self._lb(a)
        while i < n
            && (self.toks[i].kind == TokenKind::TkNewLine
                || self.toks[i].kind == TokenKind::TkWhitespace) {
            i += 1
        }

        if i >= n || self.toks[i].start >= b {
            return Doc::nothing()
        }

        var j = self._lb(b)
        while j > i {
            var t = self.toks[j - 1]
            if t.kind != TokenKind::TkNewLine && t.kind != TokenKind::TkWhitespace && t.end <= b {
                break
            }

            j -= 1
        }

        var s0 = self._prefix_start(self.toks[i].start)
        if s0 < a {
            s0 = self.toks[i].start
        }

        var lt = if j <= i => i else => j - 1
        var e1 = self.toks[lt].end
        if self.toks[lt].kind == TokenKind::LitString {
            var c = self._chain_end(lt)
            if c <= b {
                e1 = c
            }
        }

        if cols.is_empty() || self._line(s0) != self._line(e1 - 1) {
            return self._v(s0, e1)
        }

        var out = ""
        var pos = s0
        for var k: usize = 0; k < cols.size(); ++k {
            var c = cols[k]
            if self.toks[c].start < pos || self.toks[c].end > e1 {
                continue
            }

            var q = c
            while q > 0 && self.toks[q - 1].kind == TokenKind::TkWhitespace {
                q -= 1
            }

            var r = c + 1
            while r < n && self.toks[r].kind == TokenKind::TkWhitespace {
                r += 1
            }

            if q == 0
                || Formatter::trivia(self.toks[q - 1].kind)
                || self.toks[q - 1].end < pos
                || r >= n
                || Formatter::trivia(self.toks[r].kind)
                || self.toks[r].start >= e1 {
                continue
            }

            out = out + self._text(pos, self.toks[q - 1].end) + ": "
            pos = self.toks[r].start
        }

        out = out + self._text(pos, e1)
        return Doc::text(out)
    }

    /// The `:` tokens directly inside the bracket list that opens at token
    /// `o` (a `(` or a generic list's `<`), ascending, appended to `out`.
    ///
    /// Returns the index of the token that closes the list, or toks.size()
    /// when the list does not close (a `<` list ended by `>>` counts as
    /// unclosed: its colons are still collected).
    priv fn _list_colons(self, o: usize, out: *[usize]) -> usize {
        var n          = self.toks.size()
        var angle      = self.toks[o].kind == TokenKind::OpLess
        var depth: i32 = 0
        for var i = o + 1; i < n; ++i {
            var k = self.toks[i].kind
            if Formatter::_is_open(k) || angle && k == TokenKind::OpLess {
                depth += 1
            } else if Formatter::_is_close(k) || angle && k == TokenKind::OpGreater {
                if depth == 0 {
                    return i
                }

                depth -= 1
            } else if angle && k == TokenKind::OpGreaterGreater {
                return n
            } else if k == TokenKind::OpColon && depth == 0 {
                out->push(i)
            }
        }

        return n
    }

    /// The `:` of each generic parameter of the `fn` head in [a, b)
    /// (`fn <eval N: usize>`), and with `params` those of its parameter list
    /// (a closure's `fn (u: i32)`).
    priv fn _head_colons(self, a: u32, b: u32, params: bool) -> [usize] {
        var out: [usize]
        var n            = self.toks.size()
        var i            = self._sig_after(a)
        while i < n && self.toks[i].start < b && self.toks[i].kind != TokenKind::KwFn {
            i += 1
        }

        if i >= n || self.toks[i].start >= b {
            return out
        }

        var j = self._sig_after(self.toks[i].end)
        if j < n && self.toks[j].start < b && self.toks[j].kind == TokenKind::OpLess {
            var z = self._list_colons(j, &out)
            if z >= n {
                return out
            }

            j = self._sig_after(self.toks[z].end)
        }

        if params && j < n && self.toks[j].start < b && self.toks[j].kind == TokenKind::OpLParen {
            self._list_colons(j, &out)
        }

        return out
    }

    // ----------------------------------------------------------------------
    //  Imports (section 5)
    // ----------------------------------------------------------------------

    /// True when token `i` is the first code token on its line.
    priv fn _line_head(self, i: usize) -> bool {
        var j = i
        while j > 0 {
            j -= 1
            var k = self.toks[j].kind
            if k == TokenKind::TkWhitespace {
                continue
            }

            return k == TokenKind::TkNewLine
                || k == TokenKind::AtComment
                    && self._line(self.toks[j].start) != self._line(
                        self.toks[i].start,
                    )
        }

        return true
    }

    /// A word token: an identifier or a keyword, usable as a path segment.
    priv fn _wordlike(self, i: usize) -> bool {
        if i >= self.toks.size() {
            return false
        }

        var k = self.toks[i].kind
        if k == TokenKind::LitIdentifier {
            return true
        }

        var t = self.tok_text(i)
        if t.size() == 0 {
            return false
        }

        var c = t.data()[0]
        return c >= ('a' as u8) && c <= ('z' as u8)
            || c >= ('A' as u8) && c <= ('Z' as u8)
            || c == ('_' as u8)
    }

    /// Next token index after `i` that is not whitespace (newlines count).
    priv fn _next_tok(self, i: usize) -> usize {
        var j = i + 1
        while j < self.toks.size() && self.toks[j].kind == TokenKind::TkWhitespace {
            j += 1
        }

        return j
    }

    /// Next code token after `i`, skipping newlines and comments too.
    priv fn _next_code(self, i: usize) -> usize {
        var j = i + 1
        while j < self.toks.size() && Formatter::trivia(self.toks[j].kind) {
            j += 1
        }

        return j
    }

    /// Every import statement that starts a line, in source order.
    priv fn _scan_imports(self) {
        var n = self.toks.size()
        for var i: usize = 0; i < n; ++i {
            var k      = self.toks[i].kind
            var is_vis = k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt
            if k != TokenKind::KwImport && k != TokenKind::KwFfi && !is_vis {
                continue
            }

            if !self._line_head(i) {
                continue
            }

            var im = ImportInfo{}
            im.start = self.toks[i].start
            var j = i

            if k == TokenKind::KwFfi {
                var s = self._next_tok(j)
                if self._kind_at(s) != TokenKind::LitString {
                    continue
                }

                var m = self._next_tok(s)
                if self._kind_at(m) != TokenKind::KwImport {
                    continue
                }

                var h = self._next_tok(m)
                if self._kind_at(h) != TokenKind::LitString {
                    continue
                }

                im.is_ffi = true
                j         = h
                var a = self._next_tok(j)
                if self._kind_at(a) == TokenKind::KwAs && self._wordlike(self._next_tok(a)) {
                    j = self._next_tok(a)
                }
            } else {
                if is_vis {
                    im.vis = self.tok_text(i)
                    j      = self._next_tok(i)
                    if self._kind_at(j) != TokenKind::KwImport {
                        continue
                    }
                }

                if !self._read_kairo_import(j, &im, &j) {
                    continue
                }
            }

            im.core = self.toks[j].end
            im.end  = im.core
            var s = self._next_tok(j)
            if self._kind_at(s) == TokenKind::OpSemicolon {
                im.semi = true
                im.end  = self.toks[s].end
                s       = self._next_tok(s)
            }

            // the statement must end its line; anything else is not ours to touch
            var tail = self._kind_at(s)
            if tail != TokenKind::TkNewLine && tail != TokenKind::AtComment && s < n {
                continue
            }

            if self._comment_in(im.start, im.core) {
                im.raw = true
            }

            self.imps.push(im)
            i = s
        }
    }

    /// `import [anchor::]a::b[::{x, y} | ::* | as z]`, from the `import` at
    /// `i`. `last` gets the index of its last token.
    priv fn _read_kairo_import(self, i: usize, im: *ImportInfo, last: *usize) -> bool {
        var j  = self._next_tok(i)
        var k0 = self._kind_at(j)
        if (k0 == TokenKind::KwSelf || k0 == TokenKind::KwModule)
            && self._kind_at(self._next_tok(j)) == TokenKind::OpColonColon {
            im->anchor = self.tok_text(j)
            j          = self._next_tok(self._next_tok(j))
        }

        if !self._wordlike(j) {
            return false
        }

        var path: string = self.tok_text(j)
        var end          = j
        while true {
            var c = self._next_tok(end)
            if self._kind_at(c) != TokenKind::OpColonColon {
                break
            }

            var nx = self._next_tok(c)
            var kn = self._kind_at(nx)
            if kn == TokenKind::OpStar {
                im->star = true
                end      = nx
                break
            }

            if kn == TokenKind::OpLBrace {
                im->braced = true
                if !self._read_items(nx, im, &end) {
                    return false
                }

                break
            }

            if !self._wordlike(nx) {
                return false
            }

            path += "::"
            path += self.tok_text(nx)
            end = nx
        }

        im->path = path.copy()

        if !im->braced && !im->star {
            var a = self._next_tok(end)
            if self._kind_at(a) == TokenKind::KwAs {
                var nm = self._next_tok(a)
                if !self._wordlike(nm) {
                    return false
                }

                im->alias = self.tok_text(nm)
                end       = nm
            }
        }

        *last = end
        return true
    }

    /// The items of `{ ... }` opening at `open`; `last` gets the `}`.
    priv fn _read_items(self, open: usize, im: *ImportInfo, last: *usize) -> bool {
        var j           = self._next_code(open)
        var cur: string = ""
        while j < self.toks.size() {
            var k = self.toks[j].kind
            if k == TokenKind::OpRBrace {
                if cur.size() > 0 {
                    im->items.push(cur)
                }

                *last = j
                return im->items.size() > 0
            }

            if k == TokenKind::OpComma {
                if cur.size() == 0 {
                    return false
                }

                im->items.push(cur)
                cur = ""
            } else if k == TokenKind::KwAs {
                cur += " as "
            } else if k == TokenKind::OpColonColon || k == TokenKind::OpStar || self._wordlike(j) {
                cur += self.tok_text(j)
            } else {
                return false
            }

            j = self._next_code(j)
        }

        return false
    }

    /// Import index starting at `a`, or -1.
    priv fn _import_at(self, a: u32) -> i32 {
        var lo: usize = 0
        var hi        = self.imps.size()
        while lo < hi {
            var mid = lo + (hi - lo) / 2
            if self.imps[mid].start < a {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        if lo < self.imps.size() && self.imps[lo].start == a {
            return lo as i32
        }

        return -1
    }

    /// 5.1's exception (Scripts/check/imports.py, module_exists): `import
    /// P::{x}` without braces names the MODULE `P/x` when that file exists,
    /// so the braces stay. Checked against the file's directory, every
    /// directory above it (the tree roots are among them), their `Lib/`, and
    /// the -I roots: more places checked only keeps more braces. A file can
    /// also be a module by its pin, wherever it lies, so a `plain` import
    /// (no `self::` or `module::`, which a pin never answers) asks the
    /// compiler's resolver too, over the checkout that holds the file. The home
    /// directory is never walked: as a checkout (dotfiles) it is no project,
    /// and reading it whole takes unbounded time.
    priv fn _module_exists(self, const segs: string, plain: bool) -> bool {
        var parts: [string]
        var rel:   string   = ""
        var i:     usize    = 0
        var run:   usize    = 0  // start of the segment being copied
        while i < segs.size() {
            if i + 1 < segs.size()
                && segs.data()[i] == (':' as u8)
                && segs.data()[i + 1] == (':' as u8) {
                parts.push(segs[run..i].copy())
                rel += segs[run..i]
                rel += "/"
                i += 2
                run = i
                continue
            }

            i += 1
        }

        parts.push(segs[run..].copy())
        rel += segs[run..]

        var bases:   [string]
        var d                 = self.file_dir.copy()
        var project: string   = self.file_dir.copy()
        var home     = Path::real_path_of(LinkFS::env(EnvNames::home()))
        var checkout = false
        while d.size() > 0 {
            if !checkout && Path::exists_at(Path::join_str(d, ".git")) {
                checkout = true
                if Path::real_path_of(d.copy()) != home {
                    project = d.copy()
                }
            }

            bases.push(d.copy())
            bases.push(Path::join_str(d, "Lib"))
            var p = Path::parent_of(d)
            if p == d || p.size() == 0 {
                break
            }

            d = p.copy()
        }

        for var r: usize = 0; r < self.roots.size(); ++r {
            bases.push(self.roots[r].copy())
        }

        for var b: usize = 0; b < bases.size(); ++b {
            var f = Path::join_str(bases[b], rel.copy())
            if Path::exists_at(f.copy() + ".k") || Path::exists_at(Path::join_str(f, "module.k")) {
                return true
            }
        }

        if Path::real_path_of(project.copy()) == home {
            project = ""
        }

        var *resolver? = self.ci->imp()
        return plain && resolver != null
            && unwrap!(resolver)->may_name_module(parts, Path(self.file_dir), project)
    }

    /// The import's text as kfmt prints it (rules 5.1, 5.2, 5.5), without
    /// the list for a braced import of two or more names: see _import_doc.
    fn import_head(self, const im: ImportInfo) -> string {
        var s: string = ""
        if im.vis.size() > 0 {
            s += im.vis.copy() + " "
        }

        s += "import "
        if im.anchor.size() > 0 {
            s += im.anchor.copy() + "::"
        }

        s += im.path
        return s
    }

    /// The braced items in print order (5.2: sorted like 5.4).
    fn import_items(self, const im: ImportInfo) -> [string] {
        var xs = im.items.copy()
        if rules().import_sort_items {
            sort_strings(&xs)
        }

        return xs
    }

    /// One item that loses its braces under 5.1, or "" when the braces stay.
    fn unbraced_item(self, const im: ImportInfo) -> string {
        if !im.braced || im.items.size() != 1 {
            return ""
        }

        var it = im.items[0].copy()
        if it == "*" {
            return if rules().import_unbrace_more => it else => ""
        }

        var base = it.copy()
        var cut  = find_str(it, " as ")
        if cut < it.size() {
            base = it[0..cut].copy()
        }

        var nested = find_str(base, "::") < base.size()
        if nested && !rules().import_unbrace_more {
            return ""
        }

        // an unbraced path names the longest prefix of it that is a module,
        // so a module at any prefix past the braces' base takes over the name
        var path = im.path.copy()
        var rest = base.copy()
        while rest.size() > 0 {
            var sep = find_str(rest, "::")
            path += "::" + rest[0..sep].copy()
            if self._module_exists(path, im.anchor.size() == 0) {
                return ""
            }

            rest = if (sep < rest.size()) => rest[sep + 2..].copy() else => ""
        }

        return it
    }

    /// 5.4's sort key: the path as printed, then the tail, the visibility and
    /// the anchor (Scripts/check/imports.py, Import.sort_key). The parts are
    /// joined by \x01, below every printable byte, so comparing the joined
    /// strings is comparing the tuples.
    fn import_key(self, const im: ImportInfo) -> string {
        var path         = im.path.copy()
        var tail: string = ""
        var one          = self.unbraced_item(im)
        if one.size() > 0 {
            var cut = find_str(one, " as ")
            if cut < one.size() {
                path += "::" + one[0..cut].copy()
                tail = "as " + one[cut + 4..].copy()
            } else {
                path += "::" + one
            }
        } else if im.braced {
            var xs = self.import_items(im)
            tail = "::{"
            for var i: usize = 0; i < xs.size(); ++i {
                if i > 0 {
                    tail += ", "
                }

                tail += xs[i]
            }

            tail += "}"
        } else if im.star {
            tail = "::*"
        } else if im.alias.size() > 0 {
            tail = "as " + im.alias
        }

        return path.copy() + "\x01" + tail + "\x01" + im.vis + "\x01" + im.anchor
    }

    priv fn _import_doc(self, idx: usize) -> Doc {
        var *im = &self.imps[idx]
        if im->is_ffi || im->raw {
            return self._v(im->start, im->core)
        }

        var head = self.import_head(*im)
        if im->star {
            return Doc::text(head.copy() + "::*")
        }

        if !im->braced {
            if im->alias.size() > 0 {
                return Doc::text(head.copy() + " as " + im->alias)
            }

            return Doc::text(head)
        }

        var one = self.unbraced_item(*im)
        if one.size() > 0 {
            return Doc::text(head.copy() + "::" + one)
        }

        if im->items.size() == 1 {
            return Doc::text(head.copy() + "::{" + im->items[0] + "}")
        }

        // 5.2: two or more names are always broken, one per line (a grid
        // would pad a column to its widest name)
        var xs          = self.import_items(*im)
        var keys: [Doc]
        var vals: [Doc]
        for var i: usize = 0; i < xs.size(); ++i {
            keys.push(Doc::nothing())
            vals.push(Doc::text(xs[i]))
        }

        return Doc::concat2(
            Doc::text(head.copy() + "::"),
            Doc::list("{", "}", keys, vals, Doc::nothing(), list_force()),
        )
    }

    // ----------------------------------------------------------------------
    //  Lists: statements, members, items, enum variants, match cases
    // ----------------------------------------------------------------------

    priv fn _push_decl(self, d: *Decl?, els: *[Elem]) {
        if d == &null || d->range.is_invalid() {
            return
        }

        els->push(
            Elem { start: self._decl_start(d), end: d->range.end.raw(), decl: d },
        )
    }

    priv fn _push_stmt(self, s: *Stmt?, els: *[Elem]) {
        if s == &null || s->range.is_invalid() {
            return
        }

        // a declaration statement's range starts after its `pub` / attributes
        // (`eval if c { pub eval N: usize = 1 }` at file scope); left out,
        // the `pub` is uncovered code and lands on a line of its own
        var a = s->range.start.raw()
        if isa<DeclStmt>(s) && !is_null_addr(cast<DeclStmt>(s)->decl) {
            var d = self._decl_start(cast<DeclStmt>(s)->decl)
            if d < a {
                a = d
            }
        }

        els->push(Elem { start: a, end: s->range.end.raw(), stmt: s })
    }

    priv fn _push_dc(self, dc: *DeclContext, els: *[Elem]) {
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._push_decl(*dc->dc_decls.get(i), els)
        }
    }

    /// Where a decl's text starts: its visibility keyword or first attribute.
    /// Comment annotations are not counted; the token stream owns comments.
    priv fn _decl_start(self, d: *Decl) -> u32 {
        var a = d->range.start.raw()
        if d->has_visibility() {
            var v = d->_visibility_range.start.raw()
            if v != 0 && v < a {
                a = v
            }
        }

        for var i: usize = 0; i < d->annotations.size(); ++i {
            var *ae = d->annotations.get(i)
            if ae->kind != AnnotationKind::Attribute {
                continue
            }

            var r = ae->range.start.raw()
            if r != 0 && r < a {
                a = r
            }
        }

        // `ffi "c" fn f() { }`: the declaration's range starts after its
        // `ffi "lang"`, which must stay on its line (S064E). Only the single
        // form: a member of an `ffi "c" { }` block has the `{` before it.
        var s = self._sig_before(a)
        if self._kind_at(s) == TokenKind::LitString {
            var f = self._sig_before(self.toks[s].start)
            if self._kind_at(f) == TokenKind::KwFfi {
                a = self.toks[f].start
            }
        }

        return a
    }

    priv fn _sort(self, els: *[Elem]) {
        for var i: usize = 1; i < els->size(); ++i {
            var j = i
            while j > 0 && (*els)[j - 1].start > (*els)[j].start {
                var t = (*els)[j]
                (*els)[j]     = (*els)[j - 1]
                (*els)[j - 1] = t
                j -= 1
            }
        }
    }

    /// Lays out the elements of the region [lo, hi), with everything between
    /// them: comments, blank lines (rule 14.1), imports, and code no element
    /// covers. `opener` is the line of the region's `{`, or 0 at file scope.
    priv fn _list(self,
                  lo:       u32,
                  hi:       u32,
                  opener:   usize,
                  els:      *[Elem],
                  head_end: u32 = 0) -> ListOut {
        self._sort(els)

        var r            = ListOut{}
        var es:  [Entry]
        var cur          = lo
        var done         = lo

        // the comments between a header and its `{` (which ends at `lo`),
        // ahead of the block's own; the `{` they stood above is no blank line
        if head_end != 0 {
            self._between(head_end, lo - 1, self._line(head_end - 1), &es, &r)
            if !es.is_empty() {
                var *last = &es[es.size() - 1]
                last->last = self._line(lo - 1)
            }
        }

        for var i: usize = 0; i < els->size(); ++i {
            var el = (*els)[i]

            // a duplicate, or inside something already printed
            if el.start < done || el.end <= el.start || el.start < lo || el.end > hi {
                continue
            }

            var st   = el.start
            var en   = el.end
            var verb = false

            // expanded macros: everything they made shares the invocation's
            // range, so an element that STARTS inside a macro site is the
            // macro's output and is copied as written. An element that merely
            // contains a macro use (`var x = f!(y)`, a fn or class whose body
            // has an `eval if defined!(X)`) is not: it is laid out like any
            // other and the use is copied where it sits. Taking any
            // overlap here copied every declaration holding a macro verbatim.
            var m = self._macro_at(st, en)
            if m < self.ms_lo.size() && self.ms_lo[m] <= st && st < self.ms_hi[m] {
                if self.ms_lo[m] < st {
                    st = self.ms_lo[m]
                }

                if self.ms_hi[m] > en {
                    en = self.ms_hi[m]
                }

                verb = true
            }

            // a range can start or end inside its own first / last operand's
            // parens (`return (x);` ends at `x`); those parens are the element's
            // `eval if` / `eval for`: the statement's range starts at its
            // second keyword
            var xs = self._lead_kw(self._grow_start(st, en), TokenKind::KwEval)
            en = self._grow_end(xs, self._code_end(xs, en))
            st = xs
            if st < cur {
                continue
            }

            // an import the parser kept as a node: _between prints it (section 5)
            if self._import_at(st) >= 0 {
                continue
            }

            self._between(cur, st, opener, &es, &r)

            var e    = Entry{}
            var core = self._core_end(st, en)
            e.semi = self._has_sep(st, en, TokenKind::OpSemicolon)
            if verb {
                e.doc = self._v(st, core)
            } else {
                self._entry(el, st, en, core, &e)
            }

            e.first = self._line(st)
            e.last  = self._line(en - 1)

            cur         = self._skip_seps(en)
            cur         = self._trailing(cur, hi, &e)
            e.next_kind = self._kind_at(self._sig_after(cur))

            es.push(e)
            done = en
        }

        self._between(cur, hi, opener, &es, &r)
        r.empty = es.is_empty()
        r.body  = self._layout(&es)
        self._oneline_members(&es, &r)
        return r
    }

    /// A comment on the element's last line trails it (rule 12.4). Returns
    /// the position past it, or `cur`.
    priv fn _trailing(self, cur: u32, hi: u32, e: *Entry) -> u32 {
        var j = self._lb(cur)
        while j < self.toks.size() && self.toks[j].kind == TokenKind::TkWhitespace {
            j += 1
        }

        if j >= self.toks.size() || self.toks[j].kind != TokenKind::AtComment {
            return cur
        }

        var c = self.toks[j]
        if self._line(c.start) != e->last || self._line(c.end - 1) != e->last || c.end > hi {
            return cur
        }

        e->cmt = self._text(c.start, c.end)
        // one line in the source: on its first line whatever it becomes
        e->cmt_first = e->first == e->last
        return c.end
    }

    /// Comments, imports and uncovered code in [a, b).
    priv fn _between(self, a: u32, b: u32, opener: usize, es: *[Entry], r: *ListOut) {
        var n       = self.toks.size()
        var i       = self._lb(a)
        var on      = false
        var g0: u32 = 0
        var g1: u32 = 0
        // brackets the gap opened and has not closed
        var gd: u32 = 0

        while i < n && self.toks[i].start < b {
            var t = self.toks[i]
            i += 1

            if t.kind == TokenKind::TkNewLine || t.kind == TokenKind::TkWhitespace {
                continue
            }

            if t.kind == TokenKind::AtComment {
                var cl = self._line(t.start)
                var ce = self._line(t.end - 1)

                // inside a bracket the gap opened (a token macro's body, which
                // has no node): the comment is the gap's text. Split there, each
                // piece would be re-based on its own first line and the rest of
                // the body would lose its indentation.
                if on && gd > 0 {
                    g1 = t.end
                    continue
                }

                if on {
                    // on the gap's last line: trails the gap
                    if cl == self._line(g1 - 1) && cl == ce {
                        self._gap(g0, g1, es, self._text(t.start, t.end))
                        on = false
                        continue
                    }

                    self._gap(g0, g1, es, "")
                    on = false
                }

                if es->is_empty() && opener != 0 && cl == opener && cl == ce && r->head.is_empty() {
                    r->head = Doc::line_suffix(
                        Doc::text(" " + self._text(t.start, t.end)),
                    )

                    continue
                }

                var e = Entry{}
                e.doc        = self._v(t.start, t.end)
                e.first      = cl
                e.last       = ce
                e.is_comment = true
                es->push(e)
                continue
            }

            // an import statement: an element of its own (section 5)
            var ix = self._import_at(t.start)
            if ix >= 0 && self.imps[ix as usize].end <= b {
                if on {
                    self._gap(g0, g1, es, "")
                    on = false
                }

                {
                    var *im = &self.imps[ix as usize]
                    var e   = Entry{}
                    e.doc   = self._import_doc(ix as usize)
                    e.imp   = ix
                    e.semi  = im->semi
                    e.first = self._line(im->start)
                    e.last  = self._line(im->end - 1)
                    var cur = self._trailing(im->end, b, &e)
                    e.cmt_first = false // after the import's last line, as check.py imports writes it
                    e.next_kind = self._kind_at(self._sig_after(cur))
                    es->push(e)
                    i = self._lb(cur)
                    continue
                }
            }

            if !on && (t.kind == TokenKind::OpSemicolon || t.kind == TokenKind::OpComma) {
                continue
            }

            if !on {
                g0 = self._prefix_start(t.start)
                if g0 < a {
                    g0 = t.start
                }

                on = true
                gd = 0
            }

            if Formatter::_is_open(t.kind) {
                gd += 1
            } else if Formatter::_is_close(t.kind) && gd > 0 {
                gd -= 1
            }

            g1 = t.end
        }

        if on {
            self._gap(g0, g1, es, "")
        }
    }

    priv fn _gap(self, a: u32, b: u32, es: *[Entry], const cmt: string) {
        var e = Entry{}
        e.doc       = self._v(a, b)
        e.first     = self._line(a)
        e.last      = self._line(b - 1)
        e.cmt       = cmt.copy()
        e.next_kind = self._kind_at(self._sig_after(b))
        es->push(e)
    }

    /// The `;` an entry keeps (rule 13.1): only when the next line would
    /// otherwise continue its statement.
    priv fn _semi_of(self, e: *Entry) -> string {
        if e->semi && continues_statement(e->next_kind) {
            return ";"
        }

        return ""
    }

    /// An entry printed on its own: its doc, its kept `;`, its comment.
    priv fn _entry_doc(self, e: *Entry) -> Doc {
        var d = Doc::concat2(e->doc.copy(), Doc::text(self._semi_of(e)))
        if e->cmt.size() == 0 {
            return d
        }

        var s = Doc::line_suffix(Doc::text(" " + e->cmt))
        if e->cmt_first {
            return Doc::concat2(s, d)
        }

        return Doc::concat2(d, s)
    }

    priv fn _blank_lines(self, parts: *[Doc], prev: usize, next: usize) {
        if next <= prev + 1 {
            return
        }

        var blank = next - prev - 1
        if blank > max_blank_lines() {
            blank = max_blank_lines()
        }

        for var b: usize = 0; b < blank; ++b {
            parts->push(Doc::hardline())
        }
    }

    priv fn _layout(self, es: *[Entry]) -> Doc {
        var parts: [Doc]
        var n            = es->size()
        var i:     usize = 0

        while i < n {
            if i > 0 {
                var *p = &(*es)[i - 1]
                var *q = &(*es)[i]
                // rule 3: the clause goes on the `}` line before it
                // (a trailing comment on the arm's first line stays there; one
                // on its `}` line would end up after the chained clause)
                if rules().chain_clauses
                    && p->chain_from
                    && q->chain_to
                    && (p->cmt.size() == 0 || p->cmt_first)
                    && !p->is_comment
                    && self._semi_of(p).size() == 0 {
                    parts.push(Doc::text(" "))
                    parts.push(self._entry_doc(q))
                    i += 1
                    continue
                }

                if rules().blank_after_closer && !q->folded && q->first <= p->last + 1 {
                    // rule 14.4: the renderer adds the blank
                    // line when the line this ends holds only closers
                    parts.push(Doc::gap_line())
                } else {
                    parts.push(Doc::hardline())
                    self._blank_lines(&parts, p->last, q->first)
                }
            }

            var j = self._import_run(es, i)
            if j > i {
                parts.push(self._import_block(es, i, j))
                i = j
                continue
            }

            j = self._run(es, i)
            if j > i + 1 {
                parts.push(self._row_table(es, i, j))
                i = j
                continue
            }

            j = self._comment_run(es, i)
            if j > i + 1 {
                parts.push(self._comment_table(es, i, j))
                i = j
                continue
            }

            parts.push(self._entry_doc(&(*es)[i]))
            i += 1
        }

        return Doc::concat(parts)
    }

    // ----------------------------------------------------------------------
    //  Import runs (5.3, 5.4)
    // ----------------------------------------------------------------------

    /// Past the import run starting at `i`, or `i`. A run is imports with
    /// only blank lines and comments between them; a comment belongs to the
    /// run only when it sits directly above an import of it (no blank line),
    /// so a comment the run would carry off is never orphaned: it ends the
    /// run instead.
    priv fn _import_run(self, es: *[Entry], i: usize) -> usize {
        // the file's header is never carried off by the import sorted under it
        if (*es)[i].is_comment && self.in_header((*es)[i].last) {
            return i
        }

        var n   = es->size()
        var j   = i
        var end = i
        while j < n {
            var *e = &(*es)[j]
            if e->imp >= 0 {
                if self.imps[e->imp as usize].raw {
                    break
                }

                if j > i && rules().import_blank_barrier && e->first > (*es)[j - 1].last + 1 {
                    break
                }

                j += 1
                end = j
                continue
            }

            if !e->is_comment {
                break
            }

            // a comment chain directly above an import, or the run ends
            var k = j
            while k < n
                && (*es)[k].is_comment
                && (k == j || (*es)[k].first <= (*es)[k - 1].last + 1) {
                k += 1
            }

            if k >= n || ((*es)[k].imp < 0) || (*es)[k].first > (*es)[k - 1].last + 1 {
                break
            }

            if j > i && rules().import_blank_barrier && (*es)[j].first > (*es)[j - 1].last + 1 {
                break
            }

            j = k
        }

        // a run must hold an import, and start at one or at its lead comments
        if end == i {
            return i
        }

        return end
    }

    /// The run [i, j) rebuilt: ffi imports first in their order, one blank
    /// line, then the Kairo imports sorted (Scripts/check.py imports' layout).
    /// Comment lines directly above an import travel with it.
    priv fn _import_block(self, es: *[Entry], i: usize, j: usize) -> Doc {
        var ffis: [usize] // import entry indices
        var kai:  [usize]
        var lead: [usize] // per entry: index of its first lead comment
        for var k = i; k < j; ++k {
            lead.push(k)
        }

        var k = i
        while k < j {
            var s = k
            while (*es)[k].imp < 0 {
                k += 1
            }

            lead[k - i] = s
            if self.imps[(*es)[k].imp as usize].is_ffi {
                ffis.push(k)
            } else {
                kai.push(k)
            }

            k += 1
        }

        // stable sort of the Kairo imports by key
        var keys: [string]
        for var x: usize = 0; x < kai.size(); ++x {
            keys.push(self.import_key(self.imps[(*es)[kai[x]].imp as usize]))
        }

        for var x: usize = 1; x < kai.size(); ++x {
            var y = x
            while y > 0 && keys[y] < keys[y - 1] {
                var tk = keys[y].copy()
                keys[y]     = keys[y - 1].copy()
                keys[y - 1] = tk.copy()
                var ti = kai[y]
                kai[y]     = kai[y - 1]
                kai[y - 1] = ti
                y -= 1
            }
        }

        // a run at the file's first code token: the first unit's lead comments
        // land above every code token, the output's header
        var top = if ffis.is_empty() => kai[0] else => ffis[0]
        if (*es)[i].imp >= 0 && (*es)[i].first == self.code_line && lead[top - i] < top {
            self.top_first = (*es)[lead[top - i]].first
            self.top_last  = (*es)[top - 1].last
        }

        var parts: [Doc]
        var first        = true
        for var x: usize = 0; x < ffis.size(); ++x {
            self._import_unit(es, lead[ffis[x] - i], ffis[x], &parts, first)

            first = false
        }

        if !ffis.is_empty() && !kai.is_empty() {
            parts.push(Doc::hardline())
        }

        for var x: usize = 0; x < kai.size(); ++x {
            self._import_unit(es, lead[kai[x] - i], kai[x], &parts, first)

            first = false
        }

        return Doc::concat(parts)
    }

    priv fn _import_unit(self, es: *[Entry], from: usize, at: usize, parts: *[Doc], first: bool) {
        for var k = from; k <= at; ++k {
            if !first || k > from {
                parts->push(Doc::hardline())
            }

            parts->push(self._entry_doc(&(*es)[k]))
        }
    }

    // ----------------------------------------------------------------------
    //  Alignment runs (section 11)
    // ----------------------------------------------------------------------

    priv fn _row_kind(self, e: *Entry) -> u8 {
        if e->row == row_untyped() && rules().decl_eq_column {
            return row_decl()
        }

        return e->row
    }

    /// Width of an entry's row unpadded: its cells, separators and `;`.
    priv fn _row_width(self, e: *Entry) -> i32 {
        var w:   i32 = 0
        var seps     = Formatter::_row_seps()
        for var k: usize = 0; k < row_cols(); ++k {
            var *c = &e->cells[k]
            if c->is_empty() {
                continue
            }

            if w > 0 {
                w += width_of(seps[k])
            }

            w += Renderer::flat_width(c)
        }

        return w + width_of(self._semi_of(e))
    }

    priv static fn _row_seps() -> [string] {
        var s: [string]
        s.push("")
        s.push(" ")
        s.push(" ")
        s.push(" = ")
        s.push(" ") // a trailing comment (11.4)
        return s
    }

    priv fn _room(self) -> i32 {
        return line_width() - self._depth * indent_cols(self.set)
    }

    /// Past the end of the alignment run starting at `i` (rules 11.1, 11.2,
    /// 7.4). A run is one-line rows of one kind on consecutive source lines,
    /// each of which fits flat; then trimmed so every row also fits padded.
    priv fn _run(self, es: *[Entry], i: usize) -> usize {
        if !self.set.align {
            return i
        }

        var n    = es->size()
        var kind = self._row_kind(&(*es)[i])
        if kind == row_none() {
            return i
        }

        var room = self._room()
        var j    = i
        while j < n {
            var *e = &(*es)[j]
            if e->is_comment || self._row_kind(e) != kind {
                break
            }

            if j > i && e->first > (*es)[j - 1].last + 1 {
                break
            }

            if self._row_width(e) > room {
                break
            }

            // a call row over the call limit is printed broken, ending in a
            // `)` line that rule 14.4 follows with a blank line: the run
            // must end before it, or the next pass, which sees that blank
            // line, would cut the run elsewhere
            if e->capped && self._row_width(e) > self.set.call_width - (line_width() - room) {
                break
            }

            j += 1
        }

        // every row padded must still fit, a call row by call_width (4.1)
        while j > i + 1 {
            var w   = self._col_widths(es, i, j)
            var bad = j
            for var r = i; r < j; ++r {
                var *e  = &(*es)[r]
                var lim = room
                if e->capped {
                    lim = self.set.call_width - (line_width() - room)
                }

                if self._padded_width(e, &w) > lim {
                    bad = r
                    break
                }
            }

            if bad == j {
                break
            }

            if bad <= i + 1 {
                return i
            }

            j = bad
        }

        return j
    }

    priv fn _col_widths(self, es: *[Entry], i: usize, j: usize) -> [i32] {
        var w: [i32]
        for var k: usize = 0; k < row_cols(); ++k {
            w.push(0)
        }

        for var r = i; r < j; ++r {
            for var k: usize = 0; k < row_cols(); ++k {
                var cw = Renderer::flat_width(&(*es)[r].cells[k])
                if cw > w[k] {
                    w[k] = cw
                }
            }
        }

        return w
    }

    /// The row's width once its columns are padded to `w`, up to its value.
    priv fn _padded_width(self, e: *Entry, w: *[i32]) -> i32 {
        var seps        = Formatter::_row_seps()
        var last: usize = 0
        for var k: usize = 0; k < row_cols(); ++k {
            if !e->cells[k].is_empty() {
                last = k
            }
        }

        var t: i32 = 0
        for var k: usize = 0; k <= last; ++k {
            if k > 0 && (*w)[k] > 0 {
                t += width_of(seps[k])
            }

            if k < last {
                t += (*w)[k]
            } else {
                t += Renderer::flat_width(&e->cells[k])
            }
        }

        return t + width_of(self._semi_of(e))
    }

    priv fn _row_table(self, es: *[Entry], i: usize, j: usize) -> Doc {
        var cells: [Doc]
        var cmts         = self._aligned_comments(es, i, j)
        for var r = i; r < j; ++r {
            var *e          = &(*es)[r]
            var semi        = self._semi_of(e)
            var last: usize = 0
            for var k: usize = 0; k < row_cols(); ++k {
                if !e->cells[k].is_empty() {
                    last = k
                }
            }

            for var k: usize = 0; k < row_cols(); ++k {
                var c = e->cells[k].copy()
                if k == last {
                    c = Doc::concat2(c, Doc::text(semi))
                    if !cmts && e->cmt.size() > 0 {
                        c = Doc::concat2(
                            c,
                            Doc::line_suffix(Doc::text(" " + e->cmt)),
                        )
                    }
                }

                cells.push(c)
            }

            if cmts && e->cmt.size() > 0 {
                cells.push(Doc::text(e->cmt))
            } else {
                cells.push(Doc::nothing())
            }
        }

        return Doc::table(
            cells,
            (row_cols() + 1) as i32,
            Formatter::_row_seps(),
        )
    }

    /// Rule 11.4 inside a row run: align the trailing comments when every
    /// row with one still fits the width with it.
    priv fn _aligned_comments(self, es: *[Entry], i: usize, j: usize) -> bool {
        if !rules().align_trailing_comments {
            return false
        }

        var any         = false
        var w           = self._col_widths(es, i, j)
        var widest: i32 = 0
        for var r = i; r < j; ++r {
            var pw = self._padded_width(&(*es)[r], &w)
            if pw > widest {
                widest = pw
            }

            if (*es)[r].cmt.size() > 0 {
                any = true
            }
        }

        if !any {
            return false
        }

        for var r = i; r < j; ++r {
            var c = (*es)[r].cmt.copy()
            if c.size() > 0 && widest + 1 + width_of(c) > self._room() {
                return false
            }
        }

        return true
    }

    /// Rule 11.4 outside row runs: past the end of a run of one-line entries
    /// on consecutive lines, each ending with a trailing comment.
    priv fn _comment_run(self, es: *[Entry], i: usize) -> usize {
        if !self.set.align || !rules().align_trailing_comments {
            return i
        }

        var n           = es->size()
        var room        = self._room()
        var widest: i32 = 0
        var j           = i
        while j < n {
            var *e = &(*es)[j]
            if e->is_comment || e->imp >= 0 || e->cmt.size() == 0 {
                break
            }

            if j > i && e->first > (*es)[j - 1].last + 1 {
                break
            }

            var w = Renderer::flat_width(&e->doc) + width_of(self._semi_of(e))

            if w >= Renderer::unfittable() || w > room {
                break
            }

            if e->capped && w > self.set.call_width - (line_width() - room) {
                break
            }

            if w > widest {
                widest = w
            }

            j += 1
        }

        if j <= i + 1 {
            return i
        }

        for var r = i; r < j; ++r {
            if widest + 1 + width_of((*es)[r].cmt) > room {
                return i
            }
        }

        return j
    }

    priv fn _comment_table(self, es: *[Entry], i: usize, j: usize) -> Doc {
        var cells: [Doc]
        for var r = i; r < j; ++r {
            var *e = &(*es)[r]
            cells.push(Doc::concat2(e->doc.copy(), Doc::text(self._semi_of(e))))

            cells.push(Doc::text(e->cmt))
        }

        var seps: [string]
        seps.push("")
        seps.push(" ")
        return Doc::table(cells, 2, seps)
    }

    // ----------------------------------------------------------------------
    //  One-line type bodies (7.5)
    // ----------------------------------------------------------------------

    /// The members of a body written on one line, joined on one line, when
    /// every member is a one-line field or variant with no comment.
    priv fn _oneline_members(self, es: *[Entry], r: *ListOut) {
        if es->is_empty() {
            return
        }

        var parts: [Doc]
        for var i: usize = 0; i < es->size(); ++i {
            var *e = &(*es)[i]
            if !e->member || e->cmt.size() > 0 || e->doc.hard {
                return
            }

            if i > 0 {
                // fields on one line are separated by `;` (13.2: required there);
                // enum variants carry their own `,`, as written
                if !(*es)[i - 1].variant {
                    parts.push(Doc::text(";"))
                }

                parts.push(Doc::text(" "))
            }

            parts.push(e->doc.copy())
        }

        r->oneline     = Doc::concat(parts)
        r->can_oneline = true
    }

    priv fn _entry(self, el: Elem, st: u32, en: u32, core: u32, e: *Entry) {
        if el.decl != &null {
            e->doc = self._decl(el.decl, st, core, e)
            e->member = (isa<FieldDecl>(el.decl) || isa<VariableDecl>(el.decl))
                && (e->row == row_decl() || e->row == row_untyped())
            return
        }

        if el.stmt != &null {
            e->doc = self._stmt(el.stmt, st, core, e)
            return
        }

        if el.expr != &null {
            e->doc = self.fx(el.expr, true)
            return
        }

        if el.variant != &null {
            e->semi    = false
            e->member  = true
            e->variant = true
            if self._has_sep(st, en, TokenKind::OpComma) {
                e->sep = ","
            }

            e->doc = self._variant(el.variant, st, core, e)
            return
        }

        if el.mcase != &null {
            self._blk_broken = false
            e->doc           = self._case(el.mcase, st, core, el.arm)
            // rule 8.4: `} case B {` / `} default {`; an arm kept on one line
            // neither chains onto the arm before it nor takes one after it
            e->folded     = self._folded
            e->chain_from = el.mcase->body != &null && !self._folded && self._blk_broken
            e->chain_to   = el.mcase->body != &null && !self._folded
            return
        }

        e->doc = self._v(st, core)
    }

    // ----------------------------------------------------------------------
    //  Blocks
    // ----------------------------------------------------------------------

    /// `{ ... }`. A block written on one line holding one simple statement
    /// stays on one line while it fits (rule 8.1).
    /// Where the header that runs to the `{` at `b` ends. A comment between
    /// the two would swallow a brace joined to it, so it moves into the
    /// block, and the header ends at its last code token. `b` otherwise.
    priv fn _head_end(self, b: u32) -> u32 {
        var p = self._sig_before(b)
        if p >= self.toks.size() {
            return b
        }

        var e = self.toks[p].end
        if self._line(e - 1) == self._line(b) || !self._comment_in(e, b) {
            return b
        }

        return e
    }

    /// `head_end` is _head_end of a header's `{`; 0 for a block with none.
    priv fn _block(self, b: *CompoundStmt, head_end: u32 = 0) -> Doc {
        return self._block_as(b, false, head_end)
    }

    /// `_block`; `oneline_only` asks for the one-line forms alone (`{ }`, or
    /// `{ stmt }` as a group that fits flat or breaks), and gives nothing
    /// for a block that must break (a match arm's choice, 8.4).
    priv fn _block_as(self, b: *CompoundStmt, oneline_only: bool, head_end: u32 = 0) -> Doc {
        var ungroup = false
        if !oneline_only {
            ungroup            = self._ungroup_next
            self._ungroup_next = false
        }

        var a = b->range.start.raw()
        var z = b->range.end.raw()
        var o = self._sig_after(a)
        var c = self._sig_before(z)
        self._blk_broken = false
        if self._kind_at(o) != TokenKind::OpLBrace
            || self._kind_at(c) != TokenKind::OpRBrace
            || o >= c {
            if oneline_only {
                return Doc::nothing()
            }

            return self._v(a, z)
        }

        var lo   = self.toks[o].end
        var hi   = self.toks[c].start
        var from = if head_end == 0 => lo else => head_end

        if b->body.is_empty() && !self._comment_in(from, hi) && !self._has_sig(lo, hi) {
            return Doc::text("{ }")
        }

        // rule 8.1: under blocks_always_break no block stays
        // on one line
        if (oneline_only || !rules().blocks_always_break)
            && self._line(a) == self._line(z - 1)
            && b->body.size() == 1
            && !self._comment_in(from, hi)
            && !self._is_block_stmt(b->body[0])
            && !self._macro_in(lo, hi) {
            var *s0 = b->body[0]
            var sa  = s0->range.start.raw()
            var se  = s0->range.end.raw()
            // the one statement's `;` is redundant before the `}` (13.1)
            var sd = self._stmt(s0, sa, self._core_end(sa, se), null)
            var one = Doc::concat3(
                Doc::text("{"),
                Doc::indent(Doc::concat2(Doc::line(), sd)),
                Doc::concat2(Doc::line(), Doc::text("}")),
            )

            if ungroup {
                return one
            }

            return Doc::group(one)
        }

        if oneline_only {
            return Doc::nothing()
        }

        var els: [Elem]
        for var i: usize = 0; i < b->body.size(); ++i {
            self._push_stmt(b->body[i], &els)
        }

        var d = self._braced(
            Doc::nothing(),
            lo,
            hi,
            self._line(self.toks[o].start),
            &els,
            false,
            head_end,
        )

        // read after _braced: the blocks nested in it set the flag too
        self._blk_broken = !self._braced_empty
        return d
    }

    /// `head` ` {` members `}`. `oneline`: a type body written on one line
    /// (7.5), which stays on one line while it fits.
    priv fn _braced(self,
                    head:     Doc,
                    lo:       u32,
                    hi:       u32,
                    opener:   usize,
                    els:      *[Elem],
                    oneline:  bool,
                    head_end: u32    = 0) -> Doc {
        self._depth += 1
        var l = self._list(lo, hi, opener, els, head_end)
        self._depth -= 1

        var open = if head.is_empty() => Doc::text("{") else => Doc::concat2(head, Doc::text(" {"))
        self._braced_empty = l.empty && l.head.is_empty()
        if self._braced_empty {
            return Doc::concat2(open, Doc::text(" }"))
        }

        var broken = Doc::concat5(
            open.copy(),
            l.head.copy(),
            Doc::indent(Doc::concat2(Doc::hardline(), l.body)),
            Doc::hardline(),
            Doc::text("}"),
        )

        if oneline && l.can_oneline && l.head.is_empty() && rules().oneline_type_bodies {
            var flat = Doc::concat3(
                open,
                Doc::text(" "),
                Doc::concat2(l.oneline, Doc::text(" }")),
            )

            // the one-line form, unless it overflows: then the broken one
            if !flat.hard {
                return Doc::choice(flat, broken)
            }
        }

        return broken
    }

    /// Header as written, then a formatted block.
    priv fn _hb(self, a: u32, blk: *CompoundStmt?) -> Doc {
        if blk == &null {
            return Doc::nothing()
        }

        var he = self._head_end(blk->range.start.raw())
        var h  = self._span(a, he)
        if h.is_empty() {
            return self._block(blk, he)
        }

        return Doc::concat3(h, Doc::text(" "), self._block(blk, he))
    }

    /// `kw cond {` with the condition laid out from the tree (rules 3.3,
    /// 8.2), when the header is exactly the keyword(s) and the condition;
    /// otherwise as written. `a` is where the header's text starts (after
    /// a previous block, for `else if`).
    priv fn _cond_hb(self, a: u32, const kw: string, cond: *Expr?, blk: *CompoundStmt?) -> Doc {
        if blk == &null {
            return Doc::nothing()
        }

        var bs = blk->range.start.raw()
        if !rules().respace_headers
            || cond == &null
            || self._comment_in(a, bs)
            || self._macro_in(a, bs) {
            return self._hb(a, blk)
        }

        var cs = self._es(cond)
        var ce = self._ee(cond)
        // the keywords, then the condition (its glued parens included), then `{`
        var lead = self._ext_parens(cs, ce)
        var p    = self._sig_before(self._lead_start(cs))
        var q    = self._sig_after(ce)
        for var x: u32 = 0; x < lead; ++x {
            q = self._sig_after(self.toks[q].end)
        }

        if q != self._sig_after(bs) || self._kind_at(q) != TokenKind::OpLBrace {
            return self._hb(a, blk)
        }

        var written = self._trimmed(
            a,
            if p < self.toks.size() => self.toks[p].end else => cs,
        )

        if !Formatter::_same_words(written.copy(), kw) {
            return self._hb(a, blk)
        }

        var c = self.fxc(cond, true, PCtx { kind: 4, prec: 0, right: false })
        return Doc::concat4(
            Doc::text(kw.copy() + " "),
            c,
            Doc::text(" "),
            self._block(blk),
        )
    }

    /// `a` equals `b` once runs of whitespace are one space.
    priv static fn _same_words(const a: string, const b: string) -> bool {
        var s:   string = ""
        var run: usize  = 0  // start of the word being read
        for var i: usize = 0; i <= a.size(); ++i {
            if i < a.size() && !Formatter::_ws(a.data()[i]) {
                continue
            }

            if i > run {
                if s.size() > 0 {
                    s += " "
                }

                s += a[run..i]
            }

            run = i + 1
        }

        return s == b
    }

    priv fn _is_block_stmt(self, s: *Stmt?) -> bool {
        if s == &null {
            return false
        }

        if isa<DeclStmt>(s) {
            var *d = cast<DeclStmt>(s)->decl
            return !is_null_addr(d) && !isa<VariableDecl>(d)
        }

        return isa<CompoundStmt>(s)
            || isa<ConditionalStmt>(s)
            || isa<WhileLoopStmt>(s)
            || isa<LoopStmt>(s)
            || isa<RangedForStmt>(s)
            || isa<IndexedForStmt>(s)
            || isa<MatchStmt>(s)
            || isa<LabeledStmt>(s)
            || isa<TryCatchStmt>(s)
            || isa<FinallyStmt>(s)
            || isa<UnsafeBlockStmt>(s)
            || isa<ContextBindingStmt>(s)
    }

    // ----------------------------------------------------------------------
    //  Statements
    // ----------------------------------------------------------------------

    /// `e`, when given, is filled for alignment (section 11).
    priv fn _stmt(self, s: *Stmt, st: u32, en: u32, e: *Entry?) -> Doc {
        if isa<CompoundStmt>(s) {
            var *c = cast<CompoundStmt>(s)
            // `try .. catch .. finally ..` is parsed as `{ finally ..; try .. catch .. }`
            if c->is_try_finally() {
                return self._try(
                    cast<TryCatchStmt>(c->body[1]),
                    st,
                    en,
                    c->body[0],
                )
            }

            return self._block(c)
        }

        if isa<ExpressionStmt>(s) {
            var *x = cast<ExpressionStmt>(s)->expr
            if e != null
                && !is_null_addr(x)
                && isa<AssignOperatorExpr>(x)
                && !self._comment_in(st, en)
                && !self._macro_in(st, en)
                && !self._wrapped(x) {
                var *a = cast<AssignOperatorExpr>(x)
                if self._tok(a->op_token) == "=" {
                    var c0 = self._calls
                    var lhs = self.fxc(
                        a->lhs,
                        true,
                        PCtx { kind: 1, prec: 1, right: false },
                    )

                    var rhs = self.fxc(
                        a->rhs,
                        true,
                        PCtx { kind: 1, prec: 1, right: true },
                    )

                    self._fill_row(
                        e,
                        row_assign(),
                        lhs.copy(),
                        Doc::nothing(),
                        Doc::nothing(),
                        rhs.copy(),
                    )

                    e->capped = self._calls != c0
                    return Doc::concat3(lhs, Doc::text(" = "), rhs)
                }
            }

            if is_null_addr(x) {
                return self._v(st, en)
            }

            return self.fx(x, true)
        }

        if isa<DeclStmt>(s) {
            return self._decl(cast<DeclStmt>(s)->decl, st, en, e)
        }

        if isa<ReturnStmt>(s) {
            var *v? = cast<ReturnStmt>(s)->value
            if v == &null {
                return Doc::text("return")
            }

            if self._comment_in(st, v->range.start.raw()) {
                return self._v(st, en)
            }

            return Doc::concat2(Doc::text("return "), self.fx(v, true))
        }

        if isa<BreakStmt>(s) {
            var *b = cast<BreakStmt>(s)
            if !b->has_label {
                return Doc::text("break")
            }

            return Doc::text("break " + self._tok(b->label))
        }

        if isa<ContinueStmt>(s) {
            var *c = cast<ContinueStmt>(s)
            if !c->has_label {
                return Doc::text("continue")
            }

            return Doc::text("continue " + self._tok(c->label))
        }

        if isa<PanicStmt>(s) {
            var *p = cast<PanicStmt>(s)->payload
            if is_null_addr(p) || self._comment_in(st, p->range.start.raw()) {
                return self._v(st, en)
            }

            return Doc::concat2(Doc::text("panic "), self.fx(p, true))
        }

        if isa<YieldStmt>(s) {
            var *y = cast<YieldStmt>(s)->value
            if is_null_addr(y) || self._comment_in(st, y->range.start.raw()) {
                return self._v(st, en)
            }

            return Doc::concat2(Doc::text("yield "), self.fx(y, true))
        }

        if isa<ConditionalStmt>(s) {
            return self._if(cast<ConditionalStmt>(s), st, en)
        }

        if isa<WhileLoopStmt>(s) {
            var *w = cast<WhileLoopStmt>(s)
            return self._cond_hb(st, "while", w->cond, w->body)
        }

        if isa<LoopStmt>(s) {
            return self._hb(st, cast<LoopStmt>(s)->body)
        }

        if isa<RangedForStmt>(s) {
            return self._hb(st, cast<RangedForStmt>(s)->body)
        }

        if isa<IndexedForStmt>(s) {
            return self._hb(st, cast<IndexedForStmt>(s)->body)
        }

        if isa<FinallyStmt>(s) {
            return self._hb(st, cast<FinallyStmt>(s)->body)
        }

        if isa<UnsafeBlockStmt>(s) {
            return self._hb(st, cast<UnsafeBlockStmt>(s)->body)
        }

        if isa<ContextBindingStmt>(s) {
            return self._hb(st, cast<ContextBindingStmt>(s)->body)
        }

        if isa<MatchStmt>(s) {
            return self._match(cast<MatchStmt>(s), st, en)
        }

        if isa<TryCatchStmt>(s) {
            return self._try(cast<TryCatchStmt>(s), st, en, null)
        }

        if isa<LabeledStmt>(s) {
            var *l   = cast<LabeledStmt>(s)
            var *_in = l->inner
            if is_null_addr(_in) {
                return self._v(st, en)
            }

            var ia = _in->range.start.raw()
            var ie = _in->range.end.raw()
            if self._comment_in(st, ia) {
                return self._v(st, en)
            }

            return Doc::concat2(
                Doc::text(self._tok(l->label) + ": "),
                self._stmt(_in, ia, self._core_end(ia, ie), null),
            )
        }

        if isa<DestructuringDeclStmt>(s) {
            var *v = cast<DestructuringDeclStmt>(s)->value
            if is_null_addr(v) || self._comment_in(st, v->range.start.raw()) {
                return self._v(st, en)
            }

            return Doc::concat3(
                self._span(st, self._lead_start(v->range.start.raw())),
                Doc::text(" "),
                self.fx(v, true),
            )
        }

        // asserts, label!/jump!, inline blocks (copied exactly), eval blocks, the rest
        return self._v(st, en)
    }

    /// `if`/`else if`/`else` chain. Each header is laid out from the tree
    /// when it is exactly `if cond` / `else if cond` (_cond_hb), else copied
    /// from the end of the previous block, so `eval` and attributes stay as
    /// written.
    priv fn _if(self, s: *ConditionalStmt, st: u32, en: u32) -> Doc {
        if is_null_addr(s->then_) {
            return self._v(st, en)
        }

        // an `if` with an `else` is laid out as one: every block on one line
        // while the whole chain fits, else every block broken (8.1, 8.2)
        var chain = s->else_ != &null && rules().if_chain_together

        self._ungroup_next = chain
        var d = if s->is_eval => self._hb(st, s->then_)
                else => self._cond_hb(st, "if", s->cond, s->then_)
        var *cur = s
        while cur->else_ != &null {
            var prev = cur->then_->range.end.raw()
            var *el? = cur->else_

            if isa_and_present<ConditionalStmt>(el) {
                var *ec = cast<ConditionalStmt>(unwrap!(el))
                if is_null_addr(ec->then_) {
                    return self._v(st, en)
                }

                self._ungroup_next = chain
                var h = if ec->is_eval => self._hb(prev, ec->then_)
                        else => self._cond_hb(
                            prev,
                            "else if",
                            ec->cond,
                            ec->then_,
                        )

                d   = Doc::concat3(d, Doc::text(" "), h)
                cur = ec
                continue
            }

            if isa_and_present<CompoundStmt>(el) {
                self._ungroup_next = chain
                d = Doc::concat3(
                    d,
                    Doc::text(" "),
                    self._hb(prev, cast<CompoundStmt>(unwrap!(el))),
                )

                break
            }

            self._ungroup_next = false
            return self._v(st, en)
        }

        self._ungroup_next = false
        if chain {
            return Doc::group(d)
        }

        return d
    }

    /// `fin`: the `finally` written after the last arm, chained like an arm (8.11).
    priv fn _try(self, s: *TryCatchStmt, st: u32, en: u32, fin: *Stmt?) -> Doc {
        if is_null_addr(s->try_body) {
            return self._v(st, en)
        }

        var d    = self._hb(st, s->try_body)
        var prev = s->try_body->range.end.raw()
        for var i: usize = 0; i < s->arms.size(); ++i {
            var *arm = s->arms.get(i)
            if arm->body == &null {
                self._blk_broken = false
                return self._v(st, en)
            }

            d = Doc::concat3(d, Doc::text(" "), self._hb(prev, arm->body))
            prev = unwrap!(arm->body)->range.end.raw()
        }

        if fin != &null {
            d = Doc::concat3(d, Doc::text(" "), self._hb(prev, cast<FinallyStmt>(unwrap!(fin))->body))
        }

        return d
    }

    priv fn _match(self, s: *MatchStmt, st: u32, en: u32) -> Doc {
        if is_null_addr(s->scrutinee) {
            return self._v(st, en)
        }

        var o = self._sig_after(s->scrutinee->range.end.raw())
        var c = self._sig_before(en)
        if self._kind_at(o) != TokenKind::OpLBrace
            || self._kind_at(c) != TokenKind::OpRBrace
            || o >= c {
            return self._v(st, en)
        }

        var els: [Elem]
        var plan        = self._plan_arms(&(s->cases))
        for var i: usize = 0; i < s->cases.size(); ++i {
            var *mc = s->cases.get(i)
            if mc->range.is_invalid() {
                continue
            }

            els.push(
                Elem {
                    start: mc->range.start.raw(),
                    end:   mc->range.end.raw(),
                    mcase: mc,
                    arm:   plan[i],
                },
            )
        }

        var he   = self._head_end(self.toks[o].start)
        var head = self._span(st, he)
        var *sc  = s->scrutinee
        if rules().respace_headers
            && !self._comment_in(st, self.toks[o].start)
            && !self._macro_in(st, self.toks[o].start)
            && self._kind_at(self._sig_after(st)) == TokenKind::KwMatch
            && self._sig_after(self.toks[self._sig_after(st)].end) == self._sig_after(
                self._lead_start(sc->range.start.raw()),
            )
            && self._sig_after(sc->range.end.raw()) == o {
            head = Doc::concat2(
                Doc::text("match "),
                self.fxc(sc, false, PCtx { kind: 4, prec: 0, right: false }),
            )
        }

        return self._braced(
            head,
            self.toks[o].end,
            self.toks[c].start,
            self._line(self.toks[o].start),
            &els,
            false,
            he,
        )
    }

    /// `pad` is the arm's plan (_plan_arms): spaces before its `{` or `=>`,
    /// or -1 for the arm as the rules above lay it out alone.
    priv fn _case(self, mc: *MatchCase, st: u32, en: u32, pad: i32) -> Doc {
        self._folded = false
        if mc->body == &null {
            if mc->expression != &null && (pad >= 0 || self._case_grid_applies(mc)) {
                var v = self._case_value(mc, st, pad)
                if !v.is_empty() {
                    return v
                }
            }

            return self._v(st, en)
        }

        if pad >= 0 {
            var he  = self._head_end(unwrap!(mc->body)->range.start.raw())
            var one = self._block_as(unwrap!(mc->body), true, he)
            var h   = self._span(st, he)
            if !one.is_empty() && !h.is_empty() && !h.hard {
                self._folded = true
                return Doc::concat4(
                    h,
                    Doc::text(Formatter::_blanks(pad)),
                    Doc::text(" "),
                    one,
                )
            }
        }

        if self._case_grid_applies(mc) {
            var h = self._case_head(mc, st, unwrap!(mc->body)->range.start.raw())
            if !h.is_empty() {
                return Doc::concat3(h, Doc::text(" "), self._block(unwrap!(mc->body)))
            }
        }

        return self._hb(st, mc->body)
    }

    priv fn _case_grid_applies(self, mc: *MatchCase) -> bool {
        return rules().case_grid && !mc->is_default && mc->patterns.size() > case_grid_min()
    }

    /// Rule 8.4: `case` and its alternatives as a grid
    /// aligned under the first one, then whatever follows the last one up to
    /// `b` (a `where` guard) as written. Nothing when the header is not
    /// exactly `case p, p, ...`: a comment, a macro, a multi-line pattern, or
    /// anything but one `,` between two patterns.
    priv fn _case_head(self, mc: *MatchCase, st: u32, b: u32) -> Doc {
        var kc = self._sig_after(st)
        if self._kind_at(kc) != TokenKind::KwCase
            || self._comment_in(st, b)
            || self._macro_in(st, b) {
            return Doc::nothing()
        }

        var n           = mc->patterns.size()
        var keys: [Doc]
        var vals: [Doc]
        var prev        = self.toks[kc].end
        var first       = true
        for var i: usize = 0; i < n; ++i {
            var *p = mc->patterns[i]
            if is_null_addr(p) || p->range.is_invalid() {
                return Doc::nothing()
            }

            var ps = p->range.start.raw()
            var pe = self._code_end(ps, p->range.end.raw())
            if pe <= ps || self._line(ps) != self._line(pe - 1) || ps < prev {
                return Doc::nothing()
            }

            // between the previous part and this pattern: nothing, or one `,`
            var f = self._sig_after(prev)
            if !first {
                if self._kind_at(f) != TokenKind::OpComma {
                    return Doc::nothing()
                }

                f = self._sig_after(self.toks[f].end)
            }

            if f >= self.toks.size() || self.toks[f].start != ps {
                return Doc::nothing()
            }

            keys.push(Doc::nothing())
            vals.push(self._v(ps, pe))
            prev  = pe
            first = false
        }

        var tail         = self._span(prev, b)
        var parts: [Doc]
        parts.push(Doc::text("case "))
        parts.push(
            Doc::list(
                "",
                "",
                keys,
                vals,
                Doc::nothing(),
                list_casegrid() | list_force(),
            ),
        )

        if !tail.is_empty() {
            parts.push(Doc::text(" "))
            parts.push(tail)
        }

        return Doc::concat(parts)
    }

    /// The head of a value arm `case p => v`, up to its `=>`: a grid under
    /// rule 8.4 or as written. Nothing when the arm is not exactly that.
    priv fn _case_value_head(self, mc: *MatchCase, st: u32) -> Doc {
        var *v? = mc->expression
        if v == &null {
            return Doc::nothing()
        }

        var ar = self._sig_before(self._gs(v))

        if self._kind_at(ar) != TokenKind::OpFatArrow || self.toks[ar].start <= st {
            return Doc::nothing()
        }

        var head = Doc::nothing()
        if self._case_grid_applies(mc) {
            head = self._case_head(mc, st, self.toks[ar].start)
        }

        if head.is_empty() {
            if self._comment_in(st, self.toks[ar].start) {
                return Doc::nothing()
            }

            head = self._span(st, self.toks[ar].start)
        }

        return head
    }

    /// A value arm `case p => v` laid out: the head, `pad` spaces so the `=>`
    /// joins its match's column, then the value from the tree. Nothing when
    /// the arm is not exactly that.
    priv fn _case_value(self, mc: *MatchCase, st: u32, pad: i32) -> Doc {
        var head = self._case_value_head(mc, st)
        if head.is_empty() {
            return Doc::nothing()
        }

        var *v? = mc->expression
        if v == &null {
            return Doc::nothing()
        }

        return Doc::concat4(
            head,
            Doc::text(Formatter::_blanks(pad)),
            Doc::text(" => "),
            self.fxc(v, true, PCtx { kind: 4, prec: 0, right: false }),
        )
    }

    priv static fn _blanks(n: i32) -> string {
        var s: string = ""
        for var i: i32 = 0; i < n; ++i {
            s += " "
        }

        return s
    }

    /// Rule 8.4: the padding that puts the `{` of a match's block arms, or
    /// the `=>` of its value arms, in one column. One entry per arm.
    /// A block arm gets `>= 0` when it stays on one line (`case X { stmt }`:
    /// written on one line, one statement, no comment, fits with its
    /// padding) and -1 when it breaks. A value arm gets `>= 0` when it joins
    /// the column and -1 when it is left unpadded. While the widest and the
    /// narrowest head differ by more than arm_align_max_gap(), the arm
    /// whose head is farthest from the median leaves (a tie: the wider one).
    /// A broken arm is no candidate when the output is formatted again, so
    /// the second pass plans the same arms. Under `--no-align` nothing is
    /// padded and no arm leaves for its distance.
    priv fn _plan_arms(self, cases: *FrozenList<MatchCase>) -> [i32] {
        var n            = cases->size()
        var pads: [i32]
        var wid:  [i32]
        var blk:  [i32]
        var cap:  [bool]
        for var i: usize = 0; i < n; ++i {
            pads.push(-1)
            wid.push(0)
            blk.push(0)
            cap.push(false)
        }

        if !rules().oneline_match_arms {
            return pads
        }

        var room = line_width() - (self._depth + 1) * indent_cols(self.set)
        var live: [usize]
        var value         = false
        for var i: usize = 0; i < n; ++i {
            var *mc = cases->get(i)
            if mc->range.is_invalid() {
                continue
            }

            // a match holds block arms or value arms, not both
            if live.is_empty() {
                value = mc->body == &null
            } else if (mc->body == &null) != value {
                continue
            }

            var st = mc->range.start.raw()
            var en = mc->range.end.raw()
            if self._macro_in(st, en) {
                continue
            }

            var h = Doc::nothing()
            if value {
                h = self._case_value_head(mc, st)
            } else if !self._case_grid_applies(mc) {
                var bs = unwrap!(mc->body)->range.start.raw()
                if self._line(st) == self._line(bs) && !self._comment_in(st, bs) {
                    h = self._span(st, bs)
                }
            }

            var hw = Renderer::flat_width(&h)
            if h.is_empty() || hw >= Renderer::unfittable() {
                continue
            }

            if !value {
                var c0  = self._calls
                var one = self._block_as(unwrap!(mc->body), true)
                var bw  = Renderer::flat_width(&one)
                if one.is_empty() || bw >= Renderer::unfittable() {
                    continue
                }

                blk[i] = bw
                cap[i] = self._calls != c0
            }

            wid[i] = hw
            live.push(i)
        }

        var widest: i32 = 0
        while !live.is_empty() {
            widest = 0
            var narrow       = Renderer::unfittable()
            var ws:    [i32]
            for var k: usize = 0; k < live.size(); ++k {
                var w = wid[live[k]]
                if w > widest {
                    widest = w
                }

                if w < narrow {
                    narrow = w
                }

                var p = ws.size()
                ws.push(w)
                while p > 0 && ws[p - 1] > w {
                    ws[p] = ws[p - 1]
                    p -= 1
                }

                ws[p] = w
            }

            // the arm farthest from the median head (the wider on a tie)
            var out: usize = live.size()
            if self.set.align && widest - narrow > arm_align_max_gap() {
                var med  = ws[(ws.size() - 1) / 2]
                var dist = -1
                for var k: usize = 0; k < live.size(); ++k {
                    var w = wid[live[k]]
                    var d = if w > med => w - med else => med - w
                    if d > dist || d == dist && w > wid[live[out]] {
                        dist = d
                        out  = k
                    }
                }
            } else if !value {
                // a block arm that does not fit with its padding breaks: the longest
                var room_call = self.set.call_width - (line_width() - room)
                for var k: usize = 0; k < live.size(); ++k {
                    var x   = live[k]
                    var w   = if self.set.align => widest else => wid[x]
                    var lim = if cap[x] => room_call else => room
                    if w + 1 + blk[x] > lim && (out == live.size() || blk[x] > blk[live[out]]) {
                        out = k
                    }
                }
            }

            if out == live.size() {
                break
            }

            var kept: [usize]
            for var k: usize = 0; k < live.size(); ++k {
                if k != out {
                    kept.push(live[k])
                }
            }

            live = kept
        }

        for var k: usize = 0; k < live.size(); ++k {
            pads[live[k]] = if self.set.align => widest - wid[live[k]] else => 0
        }

        return pads
    }

    // ----------------------------------------------------------------------
    //  Declarations
    // ----------------------------------------------------------------------

    priv fn _decl(self, d: *Decl?, st: u32, en: u32, e: *Entry?) -> Doc {
        if d == &null {
            return self._v(st, en)
        }

        if isa<VariableDecl>(d) {
            var *v = cast<VariableDecl>(d)
            return self._var(st, en, v->type_, v->init, v->default_init, e)
        }

        if isa<FieldDecl>(d) {
            var *f = cast<FieldDecl>(d)
            return self._var(st, en, f->type_, f->init, f->default_init, e)
        }

        if isa<FunctionDecl>(d) {
            return self._fn(cast<FunctionDecl>(d), st, en)
        }

        if isa<TestDecl>(d) {
            var *t = cast<TestDecl>(d)
            if t->body == &null {
                return self._v(st, en)
            }

            return self._hb(st, t->body)
        }

        if isa<ProcedureMacroDecl>(d) {
            var *p = cast<ProcedureMacroDecl>(d)
            if p->body == &null {
                return self._v(st, en)
            }

            return self._hb(st, p->body)
        }

        var els: [Elem]
        if isa<ClassDecl>(d) {
            var *c = cast<ClassDecl>(d)
            for var i: usize = 0; i < c->fields.size(); ++i {
                self._push_decl(c->fields[i], &els)
            }

            for var i: usize = 0; i < c->methods.size(); ++i {
                self._push_decl(c->methods[i], &els)
            }

            self._push_dc(c, &els)
            return self._aggregate(st, en, &els, true)
        }

        if isa<StructDecl>(d) {
            var *s = cast<StructDecl>(d)
            for var i: usize = 0; i < s->fields.size(); ++i {
                self._push_decl(s->fields[i], &els)
            }

            for var i: usize = 0; i < s->methods.size(); ++i {
                self._push_decl(s->methods[i], &els)
            }

            self._push_dc(s, &els)
            return self._aggregate(st, en, &els, true)
        }

        if isa<UnionDecl>(d) {
            var *u = cast<UnionDecl>(d)
            for var i: usize = 0; i < u->fields.size(); ++i {
                self._push_decl(u->fields[i], &els)
            }

            for var i: usize = 0; i < u->methods.size(); ++i {
                self._push_decl(u->methods[i], &els)
            }

            self._push_dc(u, &els)
            return self._aggregate(st, en, &els, true)
        }

        if isa<InterfaceDecl>(d) {
            var *it = cast<InterfaceDecl>(d)
            for var i: usize = 0; i < it->methods.size(); ++i {
                self._push_decl(it->methods[i], &els)
            }

            self._push_dc(it, &els)
            return self._aggregate(st, en, &els, false)
        }

        if isa<ExtensionDecl>(d) {
            var *x = cast<ExtensionDecl>(d)
            for var i: usize = 0; i < x->methods.size(); ++i {
                self._push_decl(x->methods[i], &els)
            }

            self._push_dc(x, &els)
            return self._aggregate(st, en, &els, false)
        }

        if isa<EnumDecl>(d) {
            var *en_ = cast<EnumDecl>(d)
            for var i: usize = 0; i < en_->variants.size(); ++i {
                var *v = en_->variants[i]
                if is_null_addr(v) || v->range.is_invalid() {
                    continue
                }

                els.push(
                    Elem { start: self._decl_start(v), end: v->range.end.raw(), variant: v },
                )
            }

            self._push_dc(en_, &els)
            return self._aggregate(st, en, &els, true)
        }

        if isa<ModuleDecl>(d) {
            self._push_dc(cast<ModuleDecl>(d), &els)

            return self._aggregate(st, en, &els, false)
        }

        if isa<VisibilityGroupDecl>(d) {
            var *g = cast<VisibilityGroupDecl>(d)
            for var i: usize = 0; i < g->members.size(); ++i {
                self._push_decl(g->members[i], &els)
            }

            return self._aggregate(st, en, &els, false)
        }

        if isa<FFIBlockDecl>(d) {
            var *fb = cast<FFIBlockDecl>(d)
            for var i: usize = 0; i < fb->body.size(); ++i {
                self._push_decl(fb->body[i], &els)
            }

            return self._aggregate(st, en, &els, false)
        }

        // type aliases, macro decls, eval blocks: as written
        return self._v(st, en)
    }

    priv fn _fill_row(self, e: *Entry?, kind: u8, c0: Doc, c1: Doc, c2: Doc, c3: Doc) {
        if e == null {
            return
        }

        e->row = kind
        e->cells.clear()
        e->cells.push(c0)
        e->cells.push(c1)
        e->cells.push(c2)
        e->cells.push(c3)
    }

    /// `var`/`const`/field. Rule 11.2 columns: everything before the name,
    /// `name:` (the `:` glued, 6.7), the type, the initializer. `dflt` is the
    /// word of `= default`, a cell like any other initializer
    priv fn _var(self,
                 st:   u32,
                 en:   u32,
                 ty:   *Type?,
                 init: *Expr?,
                 dflt: SourceRange,
                 e:    *Entry?) -> Doc {
        if self._comment_in(st, en) || ty == &null && init == &null {
            return self._v(st, en)
        }

        // the `:` (typed) or `=` (untyped) after the name. A type's range can
        // start after a leading qualifier (`unsafe *T` starts at `*`), so the
        // `:` is the first one outside brackets, not the token before the type
        var k = self.toks.size()
        if ty != &null {
            k = self._top_colon(st, ty->range.start.raw() + 1)
        } else {
            k = self._sig_before(self._lead_start(unwrap!(init)->range.start.raw()))
            if self._kind_at(k) != TokenKind::OpEqual {
                return self._v(st, en)
            }
        }

        if k >= self.toks.size() {
            return self._v(st, en)
        }

        // the name: the one token before the `:` / `=`
        var nm = self._sig_before(self.toks[k].start)
        if nm >= self.toks.size() || self.toks[nm].start < st {
            return self._v(st, en)
        }

        // tokens glued to the name belong to its cell (`var unsafe *x`: the
        // name cell is `*x`)
        var ns = nm
        while ns > 0 {
            var pv = self._sig_before(self.toks[ns].start)
            if pv >= self.toks.size()
                || self.toks[pv].start < st
                || self.toks[pv].end != self.toks[ns].start {
                break
            }

            ns = pv
        }

        var name = self._text(self.toks[ns].start, self.toks[nm].end)
        var kw   = self._span(st, self.toks[ns].start)
        if kw.hard {
            return self._v(st, en)
        }

        var c0 = self._calls
        if ty != &null {
            var te = self._type_end(ty, ty->range.start.raw())
            if te <= self.toks[k].end {
                return self._v(st, en)
            }

            // an initializer the parser holds no expression for (a macro use
            // whose macro is not defined here) is still code after the type
            var has_init = init != &null || dflt.is_valid()
            if !has_init && self._has_sig(te, en) {
                return self._v(st, en)
            }

            var tyd = self._span(self.toks[k].end, te)
            var ini = Doc::nothing()
            if has_init {
                var at = if (init != &null) => (self._lead_start(
                             init->range.start.raw(),
                         ))
                         else => dflt.start.raw()
                var eq = self._sig_after(te)
                if self._kind_at(eq) != TokenKind::OpEqual
                    || self._sig_after(self.toks[eq].end) != self._sig_after(at) {
                    return self._v(st, en)
                }

                ini = if (init != &null) => (self.fx(init, true)) else => Doc::text("default")
            }

            if has_init && !rules().decl_eq_column {
                // no `=` column: the initializer rides in the type cell
                self._fill_row(
                    e,
                    row_decl(),
                    kw.copy(),
                    Doc::text(name.copy() + ":"),
                    Doc::concat3(tyd.copy(), Doc::text(" = "), ini.copy()),
                    Doc::nothing(),
                )
            } else {
                self._fill_row(
                    e,
                    row_decl(),
                    kw.copy(),
                    Doc::text(name.copy() + ":"),
                    tyd.copy(),
                    ini.copy(),
                )
            }

            if e != null {
                e->capped = self._calls != c0
            }

            var head = if kw.is_empty() => Doc::text(name.copy() + ": ")
                       else => Doc::concat2(kw, Doc::text(" " + name + ": "))
            if !has_init {
                return Doc::concat2(head, tyd)
            }

            return Doc::concat4(head, tyd, Doc::text(" = "), ini)
        }

        var v = self.fx(init, true)
        self._fill_row(
            e,
            row_untyped(),
            kw.copy(),
            Doc::text(name),
            Doc::nothing(),
            v.copy(),
        )

        if e != null {
            e->capped = self._calls != c0
        }

        var head = if kw.is_empty() => Doc::text(name)
                   else => Doc::concat2(kw, Doc::text(" " + name))
        return Doc::concat3(head, Doc::text(" = "), v)
    }

    /// Header as written, the parameter list under rules 4.1 / 6.2, body
    /// formatted.
    priv fn _fn(self, f: *FunctionDecl, st: u32, en: u32) -> Doc {
        var be = en
        if f->body_kind == FnBodyKind::Block && f->body_block != &null {
            be = self._head_end(unwrap!(f->body_block)->range.start.raw())
        }

        // `= (a) < b`: the body's range starts inside its first operand's
        // parens, which belong to the body, not the head
        if f->body_kind == FnBodyKind::Expr && f->body_expr != &null {
            be = self._lead_start(unwrap!(f->body_expr)->range.start.raw())
        }

        var hd = self._fn_head(f, st, be)

        if f->body_kind == FnBodyKind::Block && f->body_block != &null {
            return Doc::concat3(hd, Doc::text(" "), self._block(unwrap!(f->body_block), be))
        }

        if f->body_kind == FnBodyKind::Expr && f->body_expr != &null {
            return Doc::concat3(hd, Doc::text(" "), self.fx(f->body_expr, true))
        }

        return hd
    }

    priv fn _fn_head(self, f: *FunctionDecl, st: u32, be: u32) -> Doc {
        if f->is_operator
            || f->params.is_empty()
            || f->params_end.is_invalid()
            || self._comment_in(st, be)
            || self._macro_in(st, be) {
            return self._span_glued(st, be, self._head_colons(st, be, false))
        }

        var c = self._lb(f->params_end.start.raw())
        if self._kind_at(c) != TokenKind::OpRParen {
            return self._span(st, be)
        }

        var o = self._match_open(c)
        if o >= self.toks.size() || self.toks[o].start < st {
            return self._span(st, be)
        }

        var starts: [u32]
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->range.is_invalid() {
                return self._span(st, be)
            }

            starts.push(p->range.start.raw())
        }

        var lo: [u32]
        var hi: [u32]
        if !self._slots(o, c, starts, &lo, &hi) {
            return self._span(st, be)
        }

        // a parameter is its slot: an attribute before its range (`@inout x:`)
        // and a default after it (`= &null`) are the parameter's too
        var keys: [Doc]
        var vals: [Doc]
        var flat: [Doc]
        for var i: usize = 0; i < starts.size(); ++i {
            var a   = lo[i]
            var b   = hi[i]
            var col = self._top_colon(a, b)
            var key = Doc::nothing()
            var val = Doc::nothing()
            if col < self.toks.size() {
                // `name: Type` (6.1): the `:` glued to the name, whatever
                // space was written before it
                key = self._span(a, self.toks[col].start)
                if !key.is_empty() {
                    key = Doc::concat2(key, Doc::text(":"))
                }

                val = self._span(self.toks[col].end, b)
            }

            if key.is_empty() || key.hard || val.is_empty() {
                key = Doc::nothing()
                val = self._span(a, b)
            }

            if val.is_empty() {
                return self._span(st, be)
            }

            keys.push(key.copy())
            vals.push(val.copy())
            if i > 0 {
                flat.push(Doc::text(", "))
            }

            if !key.is_empty() {
                flat.push(key)
                flat.push(Doc::text(" "))
            }

            flat.push(val)
        }

        // a written trailing comma is not an item: the list's form decides it (4.2)
        var flags = list_aligned() | list_keys()
        if rules().param_block_fallback {
            flags |= list_fallback()
        }

        var fd = Doc::concat3(Doc::text("("), Doc::concat(flat), Doc::text(")"))
        var lst = Doc::list("(", ")", keys, vals, fd, flags)
        var hs  = self.toks[o].start
        var hd = Doc::concat2(
            self._span_glued(st, hs, self._head_colons(st, hs, false)),
            lst,
        )

        var tail = self._span(self.toks[c].end, be)
        if tail.is_empty() {
            return hd
        }

        return Doc::concat3(hd, Doc::text(" "), tail)
    }

    /// The items between the opener at token `o` and the closer at `c`,
    /// one slot each: [lo[i], hi[i]) runs from the separator before item i to
    /// the one after it. `starts` are the items' range starts, which may sit
    /// after an attribute; the separators are the commas between them. False
    /// when the commas are not where the items say.
    priv fn _slots(self, o: usize, c: usize, const starts: [u32], lo: *[u32], hi: *[u32]) -> bool {
        var n = starts.size()
        if n == 0 {
            return false
        }

        lo->push(self.toks[o].end)
        for var i: usize = 1; i < n; ++i {
            if starts[i] <= starts[i - 1] || starts[i] > self.toks[c].start {
                return false
            }

            var k          = self._lb(starts[i])
            var depth: i32 = 0
            var found      = self.toks.size()
            while k > o + 1 {
                k -= 1
                var t = self.toks[k].kind
                if Formatter::_is_close(t) {
                    depth += 1
                }

                if Formatter::_is_open(t) {
                    depth -= 1
                    if depth < 0 {
                        return false
                    }
                }

                if t == TokenKind::OpComma && depth == 0 {
                    found = k
                    break
                }
            }

            if found >= self.toks.size() || self.toks[found].start < starts[i - 1] {
                return false
            }

            hi->push(self.toks[found].start)
            lo->push(self.toks[found].end)
        }

        // the last slot ends at the closer, or at a trailing comma before it
        var l = self._sig_before(self.toks[c].start)
        if self._kind_at(l) == TokenKind::OpComma && self.toks[l].start >= starts[n - 1] {
            hi->push(self.toks[l].start)
        } else {
            hi->push(self.toks[c].start)
        }

        return true
    }

    /// Expression `e` in its slot [a, b): laid out when the slot holds
    /// exactly `e` and pairs of parens around it, else the slot as written
    /// (an attribute `@move x`, a comment). `ok` is cleared for the latter.
    priv fn _slot_expr(self, e: *Expr?, a: u32, b: u32, ok: *bool) -> Doc {
        var f = self._sig_after(a)
        var l = self._sig_before(b)
        *ok = false
        if e == &null || f >= self.toks.size() || l >= self.toks.size() || self.toks[f].start >= b {
            return self._span(a, b)
        }

        if self._comment_in(a, b) || self._macro_in(a, b) {
            return self._span(a, b)
        }

        var es     = self._es(e)
        var ee     = self._ee(e)
        var k      = f
        var n: u32 = 0
        while self._kind_at(k) == TokenKind::OpLParen && self.toks[k].start < es {
            n += 1
            k = self._sig_after(self.toks[k].end)
        }

        if k >= self.toks.size() || self._prefix_start(self.toks[k].start) != es {
            return self._span(a, b)
        }

        var m       = self._sig_after(ee)
        var cl: u32 = 0
        while cl < n && self._kind_at(m) == TokenKind::OpRParen && self.toks[m].start < b {
            cl += 1
            m = self._sig_after(self.toks[m].end)
        }

        if cl != n || m < self.toks.size() && self.toks[m].start < b {
            return self._span(a, b)
        }

        *ok = true
        return self._wrap(e, self._expr(e), n, PCtx{})
    }

    /// Type `t` as written. Its range can run past its last token (to the
    /// start of whatever follows: a `)` closing the expression around it, the
    /// next line, an initializer), so it ends at the last token before an
    /// unbalanced closer, or a newline, `=` or `;` outside brackets.
    ///
    /// The range of `(T)?` and of `volatile T` starts at `T`: the parens and
    /// the qualifiers stand before it. `t` is an operand here: what stands
    /// before them is its operator.
    priv fn _type_doc(self, t: *Type) -> Doc {
        var a = t->range.start.raw()
        var p = self._sig_before(a)
        while self._kind_at(p) == TokenKind::OpLParen
            || self._kind_at(p) == TokenKind::KwUnsafe
            || self._kind_at(p) == TokenKind::KwConst
            || self._kind_at(p) == TokenKind::KwAtomic
            || self._kind_at(p) == TokenKind::KwVolatile {
            a = self.toks[p].start
            p = self._sig_before(a)
        }

        return self._v(a, self._type_end(t, a))
    }

    /// Where the text of type `t`, which starts at `a`, ends (see _type_doc).
    priv fn _type_end(self, t: *Type, a: u32) -> u32 {
        var b          = t->range.end.raw()
        var depth: i32 = 0
        var last       = a
        for var i = self._lb(a); i < self.toks.size(); ++i {
            var x = self.toks[i]
            if x.start >= b && depth == 0 {
                break
            }

            if x.kind == TokenKind::TkNewLine && depth == 0 {
                break
            }

            if Formatter::trivia(x.kind) {
                continue
            }

            // a type holds no `=` or `;` outside brackets: an initializer or
            // the statement's end follows it
            if depth == 0 && (x.kind == TokenKind::OpEqual || x.kind == TokenKind::OpSemicolon) {
                break
            }

            if Formatter::_is_close(x.kind) {
                if depth == 0 {
                    break
                }

                depth -= 1
            }

            if Formatter::_is_open(x.kind) {
                depth += 1
            }

            last = x.end
        }

        return last
    }

    /// The first `:` in [a, b) outside brackets, or toks.size().
    priv fn _top_colon(self, a: u32, b: u32) -> usize {
        var depth: i32 = 0
        for var i = self._lb(a); i < self.toks.size(); ++i {
            var t = self.toks[i]
            if t.start >= b {
                break
            }

            if Formatter::_is_open(t.kind) {
                depth += 1
            }

            if Formatter::_is_close(t.kind) {
                depth -= 1
            }

            if t.kind == TokenKind::OpColon && depth == 0 {
                return i
            }
        }

        return self.toks.size()
    }

    /// class/struct/union/interface/extend/enum/module/`pub { }`/ffi block.
    /// `typebody`: a body rule 7.5 may keep on one line.
    priv fn _aggregate(self, st: u32, en: u32, els: *[Elem], typebody: bool) -> Doc {
        var n = self.toks.size()
        var c = self._sig_before(en)
        if self._kind_at(c) != TokenKind::OpRBrace {
            return self._v(st, en) // forward declaration
        }

        // The body opens at the `{` matching the closing `}`, not at the first
        // `{` of the head: a set or map target holds its own (`extend <T> {T} {`).
        var o = self._match_open(c, TokenKind::OpLBrace, TokenKind::OpRBrace)
        if o >= n || o >= c || self.toks[o].start < st {
            return self._v(st, en) // forward declaration
        }

        var he   = self._head_end(self.toks[o].start)
        var head = self._span(st, he)
        var one = typebody
            && self._line(self.toks[o].start) == self._line(self.toks[c].start)
            && !self._comment_in(he, self.toks[c].start)
        return self._braced(
            head,
            self.toks[o].end,
            self.toks[c].start,
            self._line(self.toks[o].start),
            els,
            one,
            he,
        )
    }

    priv fn _variant(self, v: *EnumVariantDecl, st: u32, en: u32, e: *Entry) -> Doc {
        var *d? = v->discriminant
        if d != &null && v->payload.is_empty() && !self._comment_in(st, en) {
            var eq = self._sig_before(d->range.start.raw())
            if self._kind_at(eq) == TokenKind::OpEqual {
                var key = self._span(st, self.toks[eq].start)
                var val = self._v(d->range.start.raw(), d->range.end.raw())
                if !key.hard && !val.hard {
                    self._fill_row(
                        e,
                        row_enum(),
                        key.copy(),
                        Doc::nothing(),
                        Doc::nothing(),
                        Doc::concat2(val.copy(), Doc::text(e->sep)),
                    )

                    return Doc::concat4(
                        key,
                        Doc::text(" = "),
                        val,
                        Doc::text(e->sep),
                    )
                }
            }
        }

        return Doc::concat2(self._v(st, en), Doc::text(e->sep))
    }

    // ----------------------------------------------------------------------
    //  Expressions
    // ----------------------------------------------------------------------

    /// `e` with the parentheses the source had around it. Semantic parses
    /// fold parens away, so they come back from the tokens: a pair inside the
    /// node's own range, and, at operand positions (`ext`), pairs glued
    /// around it.
    fn fx(self, e: *Expr?, ext: bool) -> Doc {
        return self.fxc(e, ext, PCtx{})
    }

    /// fx in a known operand context: under `--normalize-parens` (rule 9.5)
    /// the pairs the parse does not need are dropped here.
    fn fxc(self, e: *Expr?, ext: bool, pc: PCtx) -> Doc {
        if e == &null {
            return Doc::nothing()
        }

        var n: u32 = 0
        if ext {
            n = self._ext_parens(self._es(e), self._ee(e))
        }

        return self._wrap(e, self._expr(e), n, pc)
    }

    /// `d`, the layout of `e`, inside its own pair of parens (if its
    /// range is one) and `ext` more around it: under `--normalize-parens`
    /// (rule 9.5) only as many as the parse needs.
    priv fn _wrap(self, e: *Expr, const d0: Doc, ext: u32, pc: PCtx) -> Doc {
        var d = d0.copy()
        var n = ext
        if self._int_parens(e) {
            n += 1
        }

        if n > 0 && self.set.normalize_parens && self._paren_candidate(e, pc) && !d.hard {
            n = if self._parens_needed(e, pc) || self._angle_hazard(e, ext) => 1 else => 0
        }

        for var i: u32 = 0; i < n; ++i {
            d = Doc::concat3(Doc::text("("), d, Doc::text(")"))
        }

        return d
    }

    /// Rule 9.5 candidates: an operator expression's parens, or a primary's
    /// as a prefix operand. Never an `if` / `try` expression, a tuple, a
    /// closure, a cast or a condition (kind 4).
    priv fn _paren_candidate(self, e: *Expr, pc: PCtx) -> bool {
        if pc.kind == 4 {
            return false
        }

        if isa<BinaryOperatorExpr>(e)
            || isa<AssignOperatorExpr>(e)
            || isa<UnaryOperatorExpr>(e)
            || isa<RangeExpr>(e) {
            return true
        }

        if pc.kind == 2 && rules().parens_unary_operand {
            return isa<ChainExpr>(e) || isa<CallExpr>(e) || isa<SubscriptExpr>(e)
        }

        return false
    }

    priv fn _prec_of(self, e: *Expr) -> i32 {
        if isa<BinaryOperatorExpr>(e) {
            return infix_prec(cast<BinaryOperatorExpr>(e)->op_token.kind)
        }

        if isa<AssignOperatorExpr>(e) {
            return 1
        }

        if isa<RangeExpr>(e) {
            return 3
        }

        return 16 // unary: tighter than every binary operator
    }

    priv fn _parens_needed(self, e: *Expr, pc: PCtx) -> bool {
        var p = self._prec_of(e)
        var prefix = isa<UnaryOperatorExpr>(e) && !cast<UnaryOperatorExpr>(e)->is_postfix()

        if pc.kind == 0 {
            return false
        }

        if pc.kind == 1 {
            if p == 0 || pc.prec == 0 {
                return true
            }

            if p > pc.prec {
                return false
            }

            if p < pc.prec {
                return true
            }

            // equal precedence: only the side associativity already groups
            if p == 3 { // ranges do not chain
                return true
            }

            if prec_right_assoc(p) {
                return !pc.right
            }

            return pc.right
        }

        if pc.kind == 2 {
            // a prefix operand: operators need the pair; so does a nested
            // prefix operator, whose tokens could glue (`- -x`, `& &x`)
            if p <= 15 || prefix {
                return true
            }

            return false
        }

        if pc.kind == 3 {
            // a postfix operand: `(*p)++` is not `*p++`
            return p <= 15 || prefix
        }

        return true
    }

    /// The pair around `e` (its own, or the outermost of `ext` glued ones)
    /// is what keeps a `<` and a `>` apart. The parser reads `name < ...`
    /// after an unknown name or a member step as tentative generic
    /// arguments, and commits when a `>` closes them before `(`, `.`, `,`,
    /// a line break and the like: `(xs[k].imp < 0) || f > (g)` without the
    /// pair is the call `imp<0 || f>(g)`. Precedence says the pair is
    /// redundant; the parse disagrees. So the pair stays when a depth-0 `<`
    /// inside it has a `>` after it in the statement, or a depth-0 `>` inside
    /// it has a `<` before it. Conservative: every real hazard is one of
    /// these, not every one of these is a hazard.
    priv fn _angle_hazard(self, e: *Expr, ext: u32) -> bool {
        var es = self._es(e)
        var ee = self._ee(e)
        var n  = self.toks.size()

        // what sits at the pair's depth 0
        var base:  i32 = if self._int_parens(e) => 1 else => 0
        var lt         = false
        var gt         = false
        var depth: i32 = 0
        for var i = self._lb(es); i < n && self.toks[i].start < ee; ++i {
            var k = self.toks[i].kind
            if Formatter::_is_open(k) {
                depth += 1
                continue
            }

            if Formatter::_is_close(k) {
                depth -= 1
                continue
            }

            if depth != base {
                continue
            }

            if k == TokenKind::OpLess {
                lt = true
            }

            if Formatter::_closes_angle(k) {
                gt = true
            }
        }

        if !lt && !gt {
            return false
        }

        // the outermost pair's own tokens
        var a = es
        var b = ee
        for var x: u32 = 0; x < ext; ++x {
            var o = self._sig_before(a)
            var c = self._sig_after(b)
            if o >= n || c >= n {
                return true
            }

            a = self.toks[o].start
            b = self.toks[c].end
        }

        if lt {
            // forward to the end of the statement or the enclosing bracket
            depth = 0
            for var i = self._lb(b); i < n; ++i {
                var k = self.toks[i].kind
                if depth == 0 && (k == TokenKind::OpSemicolon || k == TokenKind::OpLBrace) {
                    break
                }

                if Formatter::_is_open(k) {
                    depth += 1
                }

                if Formatter::_is_close(k) {
                    depth -= 1
                }

                if depth < 0 {
                    break
                }

                if Formatter::_closes_angle(k) {
                    return true
                }
            }
        }

        if gt {
            // back to the start of the statement or the enclosing bracket
            depth = 0
            var i = self._lb(a)
            while i > 0 {
                i -= 1
                var k = self.toks[i].kind
                if depth == 0 && (k == TokenKind::OpSemicolon || k == TokenKind::OpRBrace) {
                    break
                }

                if Formatter::_is_close(k) {
                    depth += 1
                }

                if Formatter::_is_open(k) {
                    depth -= 1
                }

                if depth < 0 {
                    break
                }

                if k == TokenKind::OpLess {
                    return true
                }
            }
        }

        return false
    }

    /// A token the generic-argument parser can close a `<` with.
    priv static fn _closes_angle(k: TokenKind) -> bool {
        return k == TokenKind::OpGreater
            || k == TokenKind::OpGreaterGreater
            || k == TokenKind::OpGreaterEqual
            || k == TokenKind::OpGreaterGreaterEqual
    }

    priv fn _wrapped(self, e: *Expr) -> bool {
        return self._int_parens(e) || self._ext_parens(self._es(e), self._ee(e)) > 0
    }

    priv fn _ext_parens(self, a: u32, b: u32) -> u32 {
        var n: u32 = 0
        var i      = self._sig_before(a)
        var j      = self._sig_after(b)
        while self._kind_at(i) == TokenKind::OpLParen
            && self._kind_at(j) == TokenKind::OpRParen
            && self._pair(i, j) {
            n += 1
            i = self._sig_before(self.toks[i].start)
            j = self._sig_after(self.toks[j].end)
        }

        return n
    }

    /// Where `e`'s text starts with the parens glued around it: the callee
    /// of `(*f)(x)` is `*f`, its glued text starts at the first `(`.
    priv fn _gs(self, e: *Expr) -> u32 {
        var a = self._es(e)
        var n = self._ext_parens(a, self._ee(e))
        for var k: u32 = 0; k < n; ++k {
            a = self.toks[self._sig_before(a)].start
        }

        return a
    }

    /// Where `e`'s text ends with the parens glued around it (mirror of _gs).
    priv fn _ge(self, e: *Expr) -> u32 {
        var b = self._ee(e)
        var n = self._ext_parens(self._es(e), b)
        for var k: u32 = 0; k < n; ++k {
            b = self.toks[self._sig_after(b)].end
        }

        return b
    }

    /// The `(` at token `i` is closed by the `)` at `j`, not earlier: in
    /// `(a) + (b)` the first `(` and the last `)` sit around the sum but
    /// are not one pair.
    priv fn _pair(self, i: usize, j: usize) -> bool {
        var depth: i32 = 0
        for var k = i; k <= j; ++k {
            var t = self.toks[k].kind
            if t == TokenKind::OpLParen {
                depth += 1
            }

            if t == TokenKind::OpRParen {
                depth -= 1
                if depth == 0 {
                    return k == j
                }
            }
        }

        return false
    }

    /// Where `e`'s text starts. An operator expression's range starts at
    /// its first operand's, which is inside that operand's parens: in
    /// `(a) + b` the sum starts at `a`. Every `(` right before the range
    /// whose `)` closes inside it belongs to the expression.
    priv fn _es(self, e: *Expr) -> u32 {
        var a = self._prefix_start(e->range.start.raw())
        var b = e->range.end.raw()
        var p = self._sig_before(a)
        while self._kind_at(p) == TokenKind::OpLParen {
            var m = self._match_close(p)
            if m >= self.toks.size() || self.toks[m].start >= b {
                break
            }

            a = self.toks[p].start
            p = self._sig_before(a)
        }

        return a
    }

    /// Where `e`'s text ends: the mirror of _es (`a + (b)` ends at `b`).
    priv fn _ee(self, e: *Expr) -> u32 {
        var a = self._es(e)
        var b = e->range.end.raw()
        // `"a " "b"`: one literal node, its range the first piece only
        if isa<StringLiteralExpr>(e) {
            var i = self._lb(e->range.start.raw())
            if i < self.toks.size() && self.toks[i].kind == TokenKind::LitString {
                var c = self._chain_end(i)
                if c > b {
                    b = c
                }
            }
        }

        var q = self._sig_after(b)
        while self._kind_at(q) == TokenKind::OpRParen {
            var m = self._match_open(q)
            if m >= self.toks.size() || self.toks[m].start < a {
                break
            }

            b = self.toks[q].end
            q = self._sig_after(b)
        }

        return b
    }

    /// The `)` matching the `(` at token `i`, or toks.size().
    priv fn _match_close(self, i: usize) -> usize {
        var depth: i32 = 0
        for var k = i; k < self.toks.size(); ++k {
            var t = self.toks[k].kind
            if t == TokenKind::OpLParen {
                depth += 1
            }

            if t == TokenKind::OpRParen {
                depth -= 1
                if depth == 0 {
                    return k
                }
            }
        }

        return self.toks.size()
    }

    /// A string or char literal at `a` with its prefix glued in front
    /// (`f"..."`, `r"..."`, `rf"..."`). The lexer folds the prefix into the
    /// literal's immediate and makes no token of it, and the node's range
    /// starts at the quote, so the prefix is found in the bytes.
    priv fn _prefix_start(self, a: u32) -> u32 {
        var i = self._lb(a)
        if i >= self.toks.size() || self.toks[i].start != a {
            return a
        }

        var k = self.toks[i].kind
        if k != TokenKind::LitString && k != TokenKind::LitChar {
            return a
        }

        var off       = (a - self.base) as usize
        var n:  usize = 0
        while off > n && n < 3 && Formatter::_alpha(self.src.data()[off - n - 1]) {
            n += 1
        }

        if n == 0 {
            return a
        }

        // a prefix stands alone: the byte before it is not part of a word
        if off > n
            && (Formatter::_alpha(self.src.data()[off - n - 1])
                || self.src.data()[off - n - 1] == ('_' as u8)
                || self.src.data()[off - n - 1] >= ('0' as u8)
                    && self.src.data()[off - n - 1] <= ('9' as u8)) {
            return a
        }

        return a - (n as u32)
    }

    priv static fn _alpha(c: u8) -> bool {
        return c >= ('a' as u8) && c <= ('z' as u8) || c >= ('A' as u8) && c <= ('Z' as u8)
    }

    /// The end of the last code token in [a, b), or `b`. A node's range can
    /// run past its last token over trivia: a type with no `;` after it
    /// reaches across the line break into the next line's doc comment.
    priv fn _code_end(self, a: u32, b: u32) -> u32 {
        var l = self._sig_before(b)
        if l >= self.toks.size() || self.toks[l].start < a {
            return b
        }

        if self.toks[l].kind == TokenKind::LitString {
            return self._chain_end(l)
        }

        return self.toks[l].end
    }

    /// The end of the string literal token `i` with the pieces chained to
    /// it (`"a " "b"`). The lexer folds a chain into the first piece's
    /// immediate and makes no token of the rest: they are bytes between
    /// tokens, so they are found that way.
    priv fn _chain_end(self, i: usize) -> u32 {
        var b = self.toks[i].end
        var k = i
        while k + 1 < self.toks.size() {
            var gs = self.toks[k].end
            // the next literal's prefix (`f` of `"a" "b"\n f"c"`) sits in the
            // gap too but is that literal's; taking it split `f` from its
            // quote onto a line of its own
            var ge = self._prefix_start(self.toks[k + 1].start)
            if ge > gs && self._trimmed(gs, ge).size() > 0 {
                b = self._trim_back(gs, ge, true)
            }

            var kk = self.toks[k + 1].kind
            if kk != TokenKind::TkWhitespace && kk != TokenKind::TkNewLine {
                break
            }

            k += 1
        }

        return b
    }

    /// `a` moved back over each `(` before it whose `)` closes inside [a, b).
    priv fn _grow_start(self, a: u32, b: u32) -> u32 {
        var s = self._prefix_start(a)
        var p = self._sig_before(s)
        while self._kind_at(p) == TokenKind::OpLParen {
            var m = self._match_close(p)
            if m >= self.toks.size() || self.toks[m].start >= b {
                break
            }

            s = self.toks[p].start
            p = self._sig_before(s)
        }

        return s
    }

    /// `b` moved past each `)` after it whose `(` opened inside [a, b).
    priv fn _grow_end(self, a: u32, b: u32) -> u32 {
        var e = b
        var q = self._sig_after(e)
        while self._kind_at(q) == TokenKind::OpRParen {
            var m = self._match_open(q)
            if m >= self.toks.size() || self.toks[m].start < a {
                break
            }

            e = self.toks[q].end
            q = self._sig_after(e)
        }

        return e
    }

    /// The `open` matching the `close` at token `j` (`(` and `)` by default),
    /// or toks.size().
    priv fn _match_open(self,
                        j:     usize,
                        open:  TokenKind = TokenKind::OpLParen,
                        close: TokenKind = TokenKind::OpRParen) -> usize {
        var depth: i32 = 0
        var k          = j + 1
        while k > 0 {
            k -= 1
            var t = self.toks[k].kind
            if t == close {
                depth += 1
            }

            if t == open {
                depth -= 1
                if depth == 0 {
                    return k
                }
            }
        }

        return self.toks.size()
    }

    /// The node's own range is one parenthesized whole: `(a + b)`.
    priv fn _int_parens(self, e: *Expr) -> bool {
        if isa<TupleLiteralExpr>(e) || isa<ParenExpr>(e) {
            return false
        }

        var f = self._sig_after(self._es(e))
        var l = self._sig_before(self._ee(e))
        if f >= l || l >= self.toks.size() {
            return false
        }

        if self.toks[f].kind != TokenKind::OpLParen || self.toks[l].kind != TokenKind::OpRParen {
            return false
        }

        var depth: i32 = 0
        for var i = f; i <= l; ++i {
            var k = self.toks[i].kind
            if k == TokenKind::OpLParen {
                depth += 1
            }

            if k == TokenKind::OpRParen {
                depth -= 1
                if depth == 0 && i < l {
                    return false
                }
            }
        }

        return true
    }

    /// `e` as written, minus a parenthesized range's own pair (fx adds it).
    priv fn _ev(self, e: *Expr) -> Doc {
        var a = self._es(e)
        var b = self._ee(e)
        if self._int_parens(e) {
            return self._span(
                self.toks[self._sig_after(a)].end,
                self.toks[self._sig_before(b)].start,
            )
        }

        return self._v(a, b)
    }

    priv fn _expr(self, e: *Expr) -> Doc {
        var a = self._es(e)
        var b = self._ee(e)

        if e->kind == ExprKind::RecoveryExpr || e->range.is_invalid() {
            return self._ev(e)
        }

        if self._comment_in(a, b) || self._macro_in(a, b) {
            return self._ev(e)
        }

        if isa<ChainExpr>(e) {
            return self._chain(cast<ChainExpr>(e))
        }

        if isa<CallExpr>(e) {
            return self._call(cast<CallExpr>(e))
        }

        if isa<BinaryOperatorExpr>(e) {
            return self._binary(cast<BinaryOperatorExpr>(e))
        }

        if isa<NamedArgExpr>(e) {
            var *na = cast<NamedArgExpr>(e)
            return Doc::concat2(
                Doc::text(self._tok(na->name) + ": "),
                self.fx(na->value, false),
            )
        }

        if isa<SubscriptExpr>(e) {
            var *s = cast<SubscriptExpr>(e)
            var c  = self._sig_before(b)
            if is_null_addr(s->base)
                || is_null_addr(s->index)
                || self._kind_at(c) != TokenKind::OpRSquare {
                return self._ev(e)
            }

            var o = self._sig_after(self._ee(s->base))
            if self._kind_at(o) != TokenKind::OpLSquare || o >= c {
                return self._ev(e)
            }

            var ok = false
            var ix = self._slot_expr(
                s->index,
                self.toks[o].end,
                self.toks[c].start,
                &ok,
            )

            return Doc::concat4(
                self.fxc(s->base, true, PCtx { kind: 3, prec: 0, right: false }),
                Doc::text("["),
                ix,
                Doc::text("]"),
            )
        }

        if isa<ListLiteralExpr>(e) && cast<ListLiteralExpr>(e)->repeat_count != &null {
            return self._ev(e) // `[x; n]` stays as written
        }

        if isa<ListLiteralExpr>(e) {
            var *l          = cast<ListLiteralExpr>(e)
            var xs: [*Expr]
            for var i: usize = 0; i < l->elements.size(); ++i {
                xs.push(l->elements[i])
            }

            return self._seq(
                e,
                TokenKind::OpLSquare,
                TokenKind::OpRSquare,
                xs,
                list_grid(),
            )
        }

        if isa<TupleLiteralExpr>(e) {
            var *t          = cast<TupleLiteralExpr>(e)
            var xs: [*Expr]
            for var i: usize = 0; i < t->elements.size(); ++i {
                xs.push(t->elements[i])
            }

            // (no one-element tuples: `(x,)` is S054E, so no comma is ever kept flat)
            return self._seq(
                e,
                TokenKind::OpLParen,
                TokenKind::OpRParen,
                xs,
                list_grid(),
            )
        }

        if isa<NamedInitializerExpr>(e) {
            var *ni = cast<NamedInitializerExpr>(e)
            if ni->is_dotted || ni->type_expr == &null || ni->fields.is_empty() {
                return self._ev(e)
            }

            var c = self._sig_before(b)
            var o = self._sig_after(self._ee(unwrap!(ni->type_expr)))
            if self._kind_at(c) != TokenKind::OpRBrace
                || self._kind_at(o) != TokenKind::OpLBrace
                || o >= c {
                return self._ev(e)
            }

            var starts: [u32]
            for var i: usize = 0; i < ni->fields.size(); ++i {
                starts.push(ni->fields.get(i)->name.range.start.raw())
            }

            var lo: [u32]
            var hi: [u32]
            if !self._slots(o, c, starts, &lo, &hi) {
                return self._ev(e)
            }

            var keys: [Doc]
            var vals: [Doc]
            var flat: [Doc]
            flat.push(Doc::text("{ "))
            for var i: usize = 0; i < ni->fields.size(); ++i {
                var *f = ni->fields.get(i)
                // `name: value`, the value alone in the rest of the slot
                var nm  = self._sig_after(lo[i])
                var co  = self._sig_after(self.toks[nm].end)
                var ok  = false
                var val = Doc::nothing()
                if self.toks[nm].start == starts[i] && self._kind_at(co) == TokenKind::OpColon {
                    val = self._slot_expr(
                        f->value,
                        self.toks[co].end,
                        hi[i],
                        &ok,
                    )
                }

                if ok {
                    keys.push(Doc::text(self._tok(f->name) + ":"))
                    vals.push(val)
                } else {
                    keys.push(Doc::nothing())
                    vals.push(self._span(lo[i], hi[i]))
                }

                if i > 0 {
                    flat.push(Doc::text(", "))
                }

                if !keys[i].is_empty() {
                    flat.push(keys[i].copy())
                    flat.push(Doc::text(" "))
                }

                flat.push(vals[i].copy())
            }

            flat.push(Doc::text(" }"))
            return Doc::concat3(
                self.fxc(
                    ni->type_expr,
                    true,
                    PCtx { kind: 3, prec: 0, right: false },
                ),
                Doc::text(" "),
                Doc::list("{", "}", keys, vals, Doc::concat(flat), list_keys()),
            )
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u  = cast<UnaryOperatorExpr>(e)
            var _op = self._tok(u->op_token)
            if u->is_postfix() {
                return Doc::concat2(
                    self.fxc(
                        u->operand,
                        true,
                        PCtx { kind: 3, prec: 0, right: false },
                    ),
                    Doc::text(_op),
                )
            }

            // word operators (`not`) need their space back
            var word = _op.size() > 0
                && (_op.data()[0] >= ('a' as u8) && _op.data()[0] <= ('z' as u8)
                    || _op.data()[0] >= ('A' as u8) && _op.data()[0] <= ('Z' as u8))
            if word {
                _op += " "
            }

            // `const &x`: the keyword is part of the operator.
            if u->const_addr {
                _op = "const " + _op
            }

            return Doc::concat2(
                Doc::text(_op),
                self.fxc(
                    u->operand,
                    true,
                    PCtx { kind: 2, prec: 0, right: false },
                ),
            )
        }

        if isa<AssignOperatorExpr>(e) {
            var *x = cast<AssignOperatorExpr>(e)
            return Doc::concat3(
                self.fxc(x->lhs, true, PCtx { kind: 1, prec: 1, right: false }),
                Doc::text(" " + self._tok(x->op_token) + " "),
                self.fxc(x->rhs, true, PCtx { kind: 1, prec: 1, right: true }),
            )
        }

        if isa<RangeExpr>(e) {
            var *r  = cast<RangeExpr>(e)
            var _op = if r->is_inclusive => "..=" else => ".."
            return Doc::concat3(
                self.fxc(
                    r->begin,
                    true,
                    PCtx { kind: 1, prec: 3, right: false },
                ),
                Doc::text(_op),
                self.fxc(r->end, true, PCtx { kind: 1, prec: 3, right: true }),
            )
        }

        if isa<TypeCastExpr>(e) {
            var *c = cast<TypeCastExpr>(e)
            // A type's range starts after its attributes and the qualifiers
            // behind them, so such a cast is kept as written.
            if c->mode != CastMode::Default
                || is_null_addr(c->target)
                || c->target->has_attribute() {
                return self._ev(e)
            }

            return Doc::concat3(
                self.fxc(
                    c->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
                Doc::text(" as "),
                self._type_doc(c->target),
            )
        }

        if isa<IfExpr>(e) && rules().if_expr_layout {
            return self._if_expr(cast<IfExpr>(e))
        }

        if isa<TryCatchExpr>(e) && rules().try_expr_layout {
            return self._try_expr(cast<TryCatchExpr>(e))
        }

        if isa<MatchExpr>(e) && rules().match_expr_break {
            return self._match_expr(cast<MatchExpr>(e))
        }

        if isa<AwaitExpr>(e) {
            return Doc::concat2(
                Doc::text("await "),
                self.fxc(
                    cast<AwaitExpr>(e)->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
            )
        }

        if isa<SpawnExpr>(e) {
            return Doc::concat2(
                Doc::text("spawn "),
                self.fxc(
                    cast<SpawnExpr>(e)->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
            )
        }

        if isa<ThreadExpr>(e) {
            return Doc::concat2(
                Doc::text("thread "),
                self.fxc(
                    cast<ThreadExpr>(e)->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
            )
        }

        if isa<EvalExpr>(e) {
            return Doc::concat2(
                Doc::text("eval "),
                self.fxc(
                    cast<EvalExpr>(e)->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
            )
        }

        if isa<UnsafeExpr>(e) {
            return Doc::concat2(
                Doc::text("unsafe "),
                self.fxc(
                    cast<UnsafeExpr>(e)->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
            )
        }

        if isa<PackExpansionExpr>(e) {
            return Doc::concat2(
                self.fxc(
                    cast<PackExpansionExpr>(e)->operand,
                    true,
                    PCtx { kind: 4, prec: 0, right: false },
                ),
                Doc::text("..."),
            )
        }

        if isa<ParenExpr>(e) {
            return Doc::concat3(
                Doc::text("("),
                self.fx(cast<ParenExpr>(e)->inner, false),
                Doc::text(")"),
            )
        }

        if isa<ConstraintExpr>(e) {
            var *c = cast<ConstraintExpr>(e)
            if is_null_addr(c->rhs) {
                return self._ev(e)
            }

            return Doc::concat3(
                self.fxc(c->lhs, true, PCtx { kind: 4, prec: 0, right: false }),
                Doc::text(" " + self._tok(c->op_token) + " "),
                self._type_doc(c->rhs),
            )
        }

        if isa<ClosureExpr>(e) {
            return self._closure(cast<ClosureExpr>(e))
        }

        // literals, names, initializers with no head, sizeof/typeof,
        // unwrap!/defined!, attributes, if/try/match expressions, the rest
        return self._ev(e)
    }

    /// Rule 9.7: a closure with a block body is its head as written (each
    /// parameter's `:` glued, 6.1), then the block. A body written on one line with one statement stays on one
    /// line while it fits (`_op_form(at, k, fn () { s->spell(at, p) }, t)`
    /// would be three lines per argument under 8.1); any other body is laid
    /// out by 8.1. Either way the body gets 13.1 and 9.5 like any block.
    priv fn _closure(self, c: *ClosureExpr) -> Doc {
        var *b? = c->body_block
        if b == &null {
            if self._int_parens(c) {
                return self._ev(c)
            }

            var ea = self._es(c)
            var ee = self._ee(c)
            return self._span_glued(ea, ee, self._head_colons(ea, ee, true))
        }

        var a = self._es(c)
        var z = b->range.end.raw()
        var o = self._sig_after(b->range.start.raw())
        var k = self._sig_before(z)
        if self._kind_at(o) != TokenKind::OpLBrace || self._kind_at(k) != TokenKind::OpRBrace {
            return self._ev(c)
        }

        var hz   = self._head_end(b->range.start.raw())
        var head = self._span_glued(a, hz, self._head_colons(a, hz, true))
        // a closure sits inside a statement: the block flags belong to that
        // statement's own blocks, so this one leaves them as it found them
        var ungroup = self._ungroup_next
        var broken  = self._blk_broken
        self._ungroup_next = false

        var lo   = self.toks[o].end
        var hi   = self.toks[k].start
        var body = Doc::nothing()
        if self._line(a) == self._line(z - 1)
            && b->body.size() == 1
            && !self._comment_in(hz, hi)
            && !self._is_block_stmt(b->body[0])
            && !self._macro_in(lo, hi) {
            var *s0 = b->body[0]
            var sa  = s0->range.start.raw()
            var se  = s0->range.end.raw()
            var sd  = self._stmt(s0, sa, self._core_end(sa, se), null)
            body = Doc::group(
                Doc::concat3(
                    Doc::text("{"),
                    Doc::indent(Doc::concat2(Doc::line(), sd)),
                    Doc::concat2(Doc::line(), Doc::text("}")),
                ),
            )
        } else {
            body = self._block(b, hz)
        }

        self._ungroup_next = ungroup
        self._blk_broken   = broken
        if head.is_empty() {
            return body
        }

        return Doc::concat3(head, Doc::text(" "), body)
    }

    /// Rule 8.3: `if c => a else if d => b else => z` on one line while it
    /// fits; otherwise broken before each `else`, one level in. Only the
    /// `=>` form, and only when the tokens between the parts are exactly the
    /// keywords; anything else is copied. The arms keep every paren they
    /// were written with (S077E / S078W ask for them).
    priv fn _if_expr(self, x: *IfExpr) -> Doc {
        if is_null_addr(x->condition) || is_null_addr(x->then_expr) || is_null_addr(x->else_expr) {
            return self._ev(x)
        }

        var keep = PCtx { kind: 4, prec: 0, right: false }

        var t = self._sig_after(self._es(x))
        if self._kind_at(t) != TokenKind::KwIf {
            return self._ev(x)
        }

        if !self._next_is(self.toks[t].end, x->condition) {
            return self._ev(x)
        }

        var parts: [Doc]
        if !self._arrow_then(x->condition, x->then_expr) {
            return self._ev(x)
        }

        parts.push(Doc::text("if "))
        parts.push(self.fxc(x->condition, true, keep))
        parts.push(Doc::text(" => "))
        parts.push(self.fxc(x->then_expr, true, keep))

        var *prev       = x->then_expr
        var tail: [Doc]
        for var i: usize = 0; i < x->else_ifs.size(); ++i {
            var *ei = x->else_ifs.get(i)
            if is_null_addr(ei->condition) || is_null_addr(ei->body) {
                return self._ev(x)
            }

            var el = self._after_expr(prev)
            if self._kind_at(el) != TokenKind::KwElse {
                return self._ev(x)
            }

            var kif = self._sig_after(self.toks[el].end)
            if self._kind_at(kif) != TokenKind::KwIf
                || !self._next_is(self.toks[kif].end, ei->condition) {
                return self._ev(x)
            }

            if !self._arrow_then(ei->condition, ei->body) {
                return self._ev(x)
            }

            tail.push(Doc::line())
            tail.push(Doc::text("else if "))
            tail.push(self.fxc(ei->condition, true, keep))
            tail.push(Doc::text(" => "))
            tail.push(self.fxc(ei->body, true, keep))
            prev = ei->body
        }

        var el = self._after_expr(prev)
        if self._kind_at(el) != TokenKind::KwElse {
            return self._ev(x)
        }

        var ar = self._sig_after(self.toks[el].end)
        if self._kind_at(ar) != TokenKind::OpFatArrow
            || !self._next_is(self.toks[ar].end, x->else_expr) {
            return self._ev(x)
        }

        tail.push(Doc::line())
        tail.push(Doc::text("else => "))
        tail.push(self.fxc(x->else_expr, true, keep))
        if !rules().if_expr_align {
            parts.push(Doc::indent(Doc::concat(tail)))
            return Doc::group(Doc::concat(parts))
        }

        // every clause at the `if`'s column, the first `if`
        // right-aligned under the `else if`s so the conditions line up
        // (`     if` / `else if` / `else`); the last `else` has no condition
        // and starts the column
        parts.push(Doc::concat(tail))
        var body = Doc::concat(parts)
        if x->else_ifs.size() > 0 {
            body = Doc::concat2(
                Doc::if_break(Doc::text("     "), Doc::nothing()),
                body,
            )
        }

        return Doc::group(Doc::align(body))
    }

    /// Rule 8.3: `try x catch e: T => v catch => w` on one
    /// line while it fits; otherwise each `catch` starts a line in the
    /// `try`'s column, the arms' `=>` aligned (a section 11 table). Only
    /// when every arm is `catch ... => value` with a one-line head and a
    /// value that is not itself broken; anything else is copied.
    priv fn _try_expr(self, x: *TryCatchExpr) -> Doc {
        if is_null_addr(x->try_expr) || x->catch_arms.size() == 0 {
            return self._ev(x)
        }

        var keep = PCtx { kind: 4, prec: 0, right: false }

        var t = self._sig_after(self._es(x))
        if self._kind_at(t) != TokenKind::KwTry || !self._next_is(self.toks[t].end, x->try_expr) {
            return self._ev(x)
        }

        var opd = self.fxc(x->try_expr, true, keep)
        if opd.hard {
            return self._ev(x)
        }

        var flat:  [Doc]
        var cells: [Doc]
        flat.push(Doc::text("try "))
        flat.push(opd.copy())
        var *prev = x->try_expr
        for var i: usize = 0; i < x->catch_arms.size(); ++i {
            var *arm = x->catch_arms.get(i)
            if arm->body == &null {
                return self._ev(x)
            }

            var c = self._after_expr(prev)
            if self._kind_at(c) != TokenKind::KwCatch {
                return self._ev(x)
            }

            var ar = self._sig_before(self._gs(unwrap!(arm->body)))

            if self._kind_at(ar) != TokenKind::OpFatArrow || ar <= c {
                return self._ev(x)
            }

            if self._line(self.toks[c].start) != self._line(self.toks[ar].start) {
                return self._ev(x)
            }

            var head = self._span(self.toks[c].start, self.toks[ar].start)
            var val  = self.fxc(arm->body, true, keep)
            if val.hard {
                return self._ev(x)
            }

            flat.push(Doc::text(" "))
            flat.push(head.copy())
            flat.push(Doc::text(" => "))
            flat.push(val.copy())
            cells.push(head)
            cells.push(Doc::concat2(Doc::text("=> "), val))
            prev = unwrap!(arm->body)
        }

        var seps: [string]
        seps.push("")
        seps.push(" ")
        var broken = Doc::align(
            Doc::concat5(
                Doc::text("try "),
                opd,
                Doc::hardline(),
                Doc::table(cells, 2, seps),
                Doc::nothing(),
            ),
        )

        return Doc::choice(Doc::concat(flat), broken)
    }

    /// Rule 8.4: a `match` expression with more than
    /// match_expr_max_flat() cases is broken, one `case` per line one level
    /// in; with fewer it is copied as written. Only when the arms are
    /// `case ... => value` with nothing but line breaks between them.
    priv fn _match_expr(self, x: *MatchExpr) -> Doc {
        if x->scrutinee == &null || x->cases.size() <= match_expr_max_flat() {
            return self._ev(x)
        }

        var a = self._es(x)
        var b = self._ee(x)
        var m = self._sig_after(a)
        if self._kind_at(m) != TokenKind::KwMatch
            || !self._next_is(self.toks[m].end, x->scrutinee) {
            return self._ev(x)
        }

        var o = self._after_expr(x->scrutinee)
        var c = self._sig_before(b)
        if self._kind_at(o) != TokenKind::OpLBrace
            || self._kind_at(c) != TokenKind::OpRBrace
            || o >= c {
            return self._ev(x)
        }

        var rows: [Doc]
        var plan        = self._plan_arms(&(x->cases))
        var cur         = self.toks[o].end
        for var i: usize = 0; i < x->cases.size(); ++i {
            var *mc = x->cases.get(i)
            if mc->range.is_invalid() || mc->expression == &null {
                return self._ev(x)
            }

            var st = mc->range.start.raw()
            // nothing but line breaks before the arm
            if self._has_sig(cur, st) {
                return self._ev(x)
            }

            var d = self._case_value(mc, st, plan[i])
            if d.is_empty() {
                return self._ev(x)
            }

            rows.push(Doc::hardline())
            rows.push(d)
            // past the value and the parens glued around it
            var q = self._after_expr(mc->expression)
            if q >= self.toks.size() {
                return self._ev(x)
            }

            cur = self.toks[q].start
        }

        if self._sig_after(cur) != c {
            return self._ev(x)
        }

        return Doc::concat5(
            Doc::text("match "),
            self.fxc(
                x->scrutinee,
                true,
                PCtx { kind: 4, prec: 0, right: false },
            ),
            Doc::text(" {"),
            Doc::indent(Doc::concat(rows)),
            Doc::concat2(Doc::hardline(), Doc::text("}")),
        )
    }

    /// The first code token after `e` with the parens glued around it.
    priv fn _after_expr(self, e: *Expr?) -> usize {
        return self._sig_after(self._ge(unwrap!(e)))
    }

    /// `e` (with any parens glued around it) is the next thing after `a`.
    priv fn _next_is(self, a: u32, e: *Expr?) -> bool {
        var *e_ = unwrap!(e)

        var n = self._ext_parens(self._es(e_), self._ee(e_))
        var f = self._sig_after(a)
        for var i: u32 = 0; i < n; ++i {
            if self._kind_at(f) != TokenKind::OpLParen {
                return false
            }

            f = self._sig_after(self.toks[f].end)
        }

        return f < self.toks.size() && self._prefix_start(self.toks[f].start) == self._es(e_)
    }

    /// `cond => value`: the `=>` right after `c`, then `v`.
    priv fn _arrow_then(self, c: *Expr, v: *Expr) -> bool {
        var ar = self._after_expr(c)
        if self._kind_at(ar) != TokenKind::OpFatArrow {
            return false
        }

        return self._next_is(self.toks[ar].end, v)
    }

    /// A rule 4.1 list of positional items, the elements of `e` between its
    /// `open` and `close` tokens: block form when broken (grid where
    /// `flags` allows), trailing comma by form.
    priv fn _seq(self,
                 e:     *Expr,
                 open:  TokenKind,
                 close: TokenKind,
                 items: [*Expr],
                 flags: u32) -> Doc {
        var o = self._sig_after(self._es(e))
        var c = self._sig_before(self._ee(e))
        if self._kind_at(o) != open || self._kind_at(c) != close || o >= c {
            return self._ev(e)
        }

        var os = self.tok_text(o)
        var cs = self.tok_text(c)
        if items.is_empty() {
            return Doc::text(os.copy() + cs)
        }

        var starts: [u32]
        for var i: usize = 0; i < items.size(); ++i {
            if is_null_addr(items[i]) {
                return self._ev(e)
            }

            starts.push(self._es(items[i]))
        }

        var lo: [u32]
        var hi: [u32]
        if !self._slots(o, c, starts, &lo, &hi) {
            return self._ev(e)
        }

        var keys: [Doc]
        var vals: [Doc]
        var flat: [Doc]
        flat.push(Doc::text(os))
        for var i: usize = 0; i < items.size(); ++i {
            var ok = false
            keys.push(Doc::nothing())
            vals.push(self._slot_expr(items[i], lo[i], hi[i], &ok))
            if i > 0 {
                flat.push(Doc::text(", "))
            }

            flat.push(vals[i].copy())
        }

        flat.push(Doc::text(cs))
        return Doc::list(os, cs, keys, vals, Doc::concat(flat), flags)
    }

    priv fn _chain(self, c: *ChainExpr) -> Doc {
        for var i: usize = 0; i < c->steps.size(); ++i {
            // a written `<>` too: dropping it turns `m::Seq<>` back into the pattern
            if c->steps.get(i)->has_arg_list() {
                return self._ev(c)
            }
        }

        var parts: [Doc]
        if c->base != &null {
            parts.push(
                self.fxc(c->base, true, PCtx { kind: 3, prec: 0, right: false }),
            )
        }

        for var i: usize = 0; i < c->steps.size(); ++i {
            var *s = c->steps.get(i)
            if s->is_operator() {
                return self._ev(c)
            }

            match s->access_kind {
                case ChainExpr::AccessKind::Dot {
                    parts.push(Doc::text("."))
                } case ChainExpr::AccessKind::Arrow {
                    parts.push(Doc::text("->"))
                } case ChainExpr::AccessKind::ColonColon {
                    parts.push(Doc::text("::"))
                } case ChainExpr::AccessKind::QuestionDot {
                    parts.push(Doc::text("?."))
                } case ChainExpr::AccessKind::QuestionArrow {
                    parts.push(Doc::text("?->"))
                }
            }

            if s->is_tuple_index() {
                parts.push(Doc::text(f"{s->index}"))
            } else if s->name != &null {
                parts.push(Doc::text(self._tok(unwrap!(s->name)->name)))
            } else {
                return self._ev(c)
            }
        }

        return Doc::concat(parts)
    }

    /// Rule 4.1 call: flat only when it ends by the call width (80, or
    /// `--call-width=N`, 2.8);
    /// broken in the block form, named arguments' values in one column (11.3).
    priv fn _call(self, c: *CallExpr) -> Doc {
        if is_null_addr(c->callee) {
            return self._ev(c)
        }

        var cl = self._sig_before(self._ee(c))
        if self._kind_at(cl) != TokenKind::OpRParen {
            return self._ev(c)
        }

        var lp = self._match_open(cl)
        if lp >= self.toks.size() || self.toks[lp].start < self._ge(c->callee) {
            return self._ev(c)
        }

        self._calls += 1

        var keys: [Doc]
        var vals: [Doc]
        var flat: [Doc]
        flat.push(Doc::text("("))
        if !c->args.is_empty() {
            var starts: [u32]
            for var i: usize = 0; i < c->args.size(); ++i {
                if is_null_addr(c->args[i]) {
                    return self._ev(c)
                }

                starts.push(self._es(c->args[i]))
            }

            var lo: [u32]
            var hi: [u32]
            if !self._slots(lp, cl, starts, &lo, &hi) {
                return self._ev(c)
            }

            for var i: usize = 0; i < c->args.size(); ++i {
                var *a = c->args[i]
                if i > 0 {
                    flat.push(Doc::text(", "))
                }

                var ok = false
                if isa<NamedArgExpr>(a) {
                    // `name: value`, the value alone in the rest of the slot
                    var *na = cast<NamedArgExpr>(a)
                    var nm  = self._sig_after(lo[i])
                    var co  = self._sig_after(self.toks[nm].end)
                    var val = Doc::nothing()
                    if self.toks[nm].start == na->name.range.start.raw()
                        && self._kind_at(co) == TokenKind::OpColon {
                        val = self._slot_expr(
                            na->value,
                            self.toks[co].end,
                            hi[i],
                            &ok,
                        )
                    }

                    if ok {
                        keys.push(Doc::text(self._tok(na->name) + ":"))
                        vals.push(val.copy())
                        flat.push(keys[i].copy())
                        flat.push(Doc::text(" "))
                        flat.push(val)
                        continue
                    }

                    keys.push(Doc::nothing())
                    vals.push(self._span(lo[i], hi[i]))
                    flat.push(vals[i].copy())
                    continue
                }

                keys.push(Doc::nothing())
                vals.push(self._slot_expr(a, lo[i], hi[i], &ok))
                flat.push(vals[i].copy())
            }
        }

        flat.push(Doc::text(")"))

        // the callee, then whatever sits between it and the `(` (generic
        // arguments the chain did not take), as written
        var callee = self.fxc(
            c->callee,
            true,
            PCtx { kind: 3, prec: 0, right: false },
        )

        // the call starts before its callee only for `@assume(...)`, whose
        // range includes the `@`; the callee doc already holds its glued
        // parens (`(*f)(x)`), so both spans are measured outside them
        if self._es(c) < self._gs(c->callee) {
            var pre = self._span(self._es(c), self._gs(c->callee))
            if pre.hard {
                return self._ev(c)
            }

            callee = Doc::concat3(pre, Doc::nothing(), callee)
        }

        var mid = self._span(self._ge(c->callee), self.toks[lp].start)
        if mid.hard {
            return self._ev(c)
        }

        if c->args.is_empty() {
            return Doc::concat3(callee, mid, Doc::text("()"))
        }

        var lst = Doc::list(
            "(",
            ")",
            keys,
            vals,
            Doc::concat(flat),
            list_keys(),
        )

        lst.num = self.set.call_width
        return Doc::concat3(callee, mid, lst)
    }

    priv fn _binary(self, b: *BinaryOperatorExpr) -> Doc {
        var k   = b->op_token.kind
        var _op = self._tok(b->op_token)
        var p   = infix_prec(k)

        // `<` / `>` / `>>` glued to a neighbour: maybe a generic the parser
        // read as comparisons (sema turns those into calls). As written, so
        // a misparse can never gain spaces.
        if k == TokenKind::OpLess || k == TokenKind::OpGreater || k == TokenKind::OpGreaterGreater {
            var os = b->op_token.range.start.raw()
            var oe = b->op_token.range.end.raw()
            var pv = self._sig_before(os)
            var nx = self._sig_after(oe)
            var glued = pv < self.toks.size() && self.toks[pv].end == os
                || nx < self.toks.size() && self.toks[nx].start == oe
            if glued {
                return self._ev(b)
            }
        }

        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
            var xs:  [*Expr]
            var ops: [string]
            self._flatten(b->lhs, k, &xs, &ops)
            ops.push(_op)
            self._flatten(b->rhs, k, &xs, &ops)

            // rule 4.6: break BEFORE every operator of the chain
            var tail: [Doc]
            for var i: usize = 1; i < xs.size(); ++i {
                tail.push(Doc::line())
                tail.push(Doc::text(ops[i - 1].copy() + " "))
                tail.push(
                    self.fxc(
                        xs[i],
                        true,
                        PCtx { kind: 1, prec: p, right: true },
                    ),
                )
            }

            return Doc::group(
                Doc::concat2(
                    self.fxc(
                        xs[0],
                        true,
                        PCtx { kind: 1, prec: p, right: false },
                    ),
                    Doc::indent(Doc::concat(tail)),
                ),
            )
        }

        var l = self.fxc(b->lhs, true, PCtx { kind: 1, prec: p, right: false })
        var r = self.fxc(b->rhs, true, PCtx { kind: 1, prec: p, right: true })
        if _op == ".*" || _op == "->*" || _op == "?.*" || _op == "?->*" {
            return Doc::concat3(l, Doc::text(_op), r)
        }

        return Doc::concat3(l, Doc::text(" " + _op + " "), r)
    }

    /// Operands of a run of one logical operator, unparenthesized ones only.
    priv fn _flatten(self, e: *Expr, k: TokenKind, xs: *[*Expr], ops: *[string]) {
        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null
            && b->op_token.kind == k
            && !self._wrapped(e)
            && !self._comment_in(self._es(e), self._ee(e))
            && !self._macro_in(self._es(e), self._ee(e)) {
            self._flatten(b->lhs, k, xs, ops)
            ops->push(self._tok(b->op_token))
            self._flatten(b->rhs, k, xs, ops)
            return
        }

        xs->push(e)
    }
}

/// Index of `needle` in `hay`, or hay.size().
pub fn find_str(const hay: string, const needle: string) -> usize {
    var n = hay.size()
    var m = needle.size()
    if m == 0 || m > n {
        return n
    }

    for var i: usize = 0; i + m <= n; ++i {
        var ok = true
        for var j: usize = 0; j < m; ++j {
            if hay.data()[i + j] != needle.data()[j] {
                ok = false
                break
            }
        }

        if ok {
            return i
        }
    }

    return n
}

/// Byte-wise ascending, stable (insertion: these lists are short).
pub fn sort_strings(xs: *[string]) {
    for var i: usize = 1; i < xs->size(); ++i {
        var j = i
        while j > 0 && (*xs)[j] < (*xs)[j - 1] {
            var t = (*xs)[j].copy()
            (*xs)[j]     = (*xs)[j - 1].copy()
            (*xs)[j - 1] = t.copy()
            j -= 1
        }
    }
}
