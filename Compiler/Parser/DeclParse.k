/// --- The Kairo Project --------------------------- Parser/DeclParse.k --- ///
///
///   The declaration parser mixin: recursive descent over declarations.
///
///     Entry point: parse_decl() -> consumes leading annotations/visibility,
///     dispatches on the leading (resolved) keyword to the correct production,
///     stamps annotations, and returns a *Decl. Returns null only at EOF or
///     when the current token cannot begin a declaration (caller decides what
///     that means in its context).
///
///     Derives from ASTParse (CRTP) which provides: check, check_peek,
///     match_tok, expect, advance, retreat, current, peek, prev, current_ptr,
///     ctx, diag, scope, is_eof, enter_depth/exit_depth,
///     enter_scope/exit_scope, consume_leading_annotations,
///     apply_annotations_to_decl, parse_type (TypeParse), parse_expr
///     (ExprParse), parse_compound (StmtParse), etc.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the Kairo
///   Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------- ///

ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::LangItems::{
    AllocNames,
    LangAttrs,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Mixin::FFILinkage::LinkageKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    is_recovery,
    isa,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    ClosureExpr,
    ConstraintExpr,
    ParenExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    FFILang,
    unsupported_ffi_lang_message,
}
import AST::Node::Types::{
    ChainType,
    NullableType,
    PackExpansionType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::is_library_tu
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Lexer::Immediate::{
    Immediate,
    ImmediateTable,
}
import Location::SourceRange::SourceRange
import Parser::LexicalScope::ScopeKind
import Parser::Shared::ImportGrammar::ImportSpec
import Parser::Shared::ImportGrammar::is_primitive_type_word
import Parser::Shared::MacroHeaderGrammar::MacroHeader
import Parser::Shared::StringOperand::{
    StringOperand,
    finish_unsupported_ffi_lang,
    prefixed_range,
    refused_prefix,
    refused_prefix_fixable,
    refused_prefix_message,
    refused_suffix_message,
}
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_annotation,
    is_builtin,
    token_kind_to_readable_string,
}
import Token::TokenSpan::TokenSpan

/// The word inside `eval( )` that marks a function callable at compile time and
/// at run time, one body: `eval(maybe) fn`. The only place the word is written.
priv fn eval_marker_word() -> string {
    return "maybe"
}

/// `self.f OP o.f`, every token at field `f`'s name, for a memberwise
/// member (DeclParse::_memberwise_parse).
priv fn _memberwise_pair(ts: *[Token], f: Token, opk: TokenKind, o: Token) {
    ts->push(Token(f.range, TokenKind::KwSelf))
    ts->push(Token(f.range, TokenKind::OpDot))
    ts->push(f)
    ts->push(Token(f.range, opk))
    ts->push(Token(f.range, o.kind, o.imm))
    ts->push(Token(f.range, TokenKind::OpDot))
    ts->push(f)
}

/// The type a name, a `::` path or a generic application denotes, as the
/// type parser would have built it: a ChainType in `ctx`, one segment per
/// name, each with its generic arguments. Null for any other expression.
/// It reads no parser state, so code outside the parser can call it.
pub fn expr_as_type(ctx: *ASTContext, e: *Expr) -> *Type? {
    var segs: [ChainType::ChainSegment]
    if isa<NamedIdentExpr>(e) {
        _push_type_segment(
            ctx,
            &segs,
            cast<NamedIdentExpr>(e)->name,
            cast<NamedIdentExpr>(e)->generic_args,
            e->range,
            ChainType::SegmentSeparator::None,
        )
    } else if isa<ChainExpr>(e) {
        var *ch = cast<ChainExpr>(e)
        var base: *NamedIdentExpr? = dyn_cast_if_present<NamedIdentExpr>(
            ch->base,
        )

        if base == &null {
            return &null
        }

        _push_type_segment(
            ctx,
            &segs,
            base->name,
            base->generic_args,
            base->range,
            ChainType::SegmentSeparator::None,
        )

        for var i: usize = 0; i < ch->steps.size(); ++i {
            var *st = ch->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::ColonColon
                || st->is_operator()
                || st->name == &null {
                return &null
            }

            _push_type_segment(
                ctx,
                &segs,
                unwrap!(st->name)->name,
                st->generic_args,
                st->range,
                ChainType::SegmentSeparator::ColonColon,
            )
        }
    } else {
        return &null
    }

    var buf = ctx->alloc_array<ChainType::ChainSegment>(segs.size())
    for var i: usize = 0; i < segs.size(); ++i {
        buf[i] = segs[i]
    }

    var *ct = ChainType::create(ctx, e->range)
    ct->segments.from_raw(buf, segs.size())
    return ct
}

priv fn _push_type_segment(ctx:        *ASTContext,
                           @inout out: [ChainType::ChainSegment],
                           name:       Token,
                           args:       FrozenList<ChainType::GenericArg>,
                           range:      SourceRange,
                           sep:        ChainType::SegmentSeparator) {
    var seg = ChainType::ChainSegment{}
    seg.name          = NamedIdentExpr::create(ctx, name.range, name)
    seg.generic_args  = args
    seg.resolved_type = &null
    seg.resolved_decl = &null
    seg.range         = range
    seg.sep           = sep
    seg.seg_kind = if (args.size() > 0) => (ChainType::SegmentKind::GenericApp)
                   else => ChainType::SegmentKind::Named
    out.push(seg)
}

/// the pointer shorthand read before a binder's name: `*`, `**`,
/// `unsafe *`. depth 0 means none was written; `range` covers the
/// `unsafe` and every star.
pub struct PointerShorthand {
    pub var depth:     u32         = 0
    pub var is_unsafe: bool        = false
    pub var range:     SourceRange
    pub var unsafe_at: SourceRange = SourceRange::invalid() ///< where its `unsafe` is spelled
}

// TODO(DUCK-GENERIC): T uses _consume_mode, _index_skip_block, _index_skip_stmt, _index_skip_to_body, _is_terminator_tok, _peek_mode, pay_close, _reject_mode_binding, _restore_cursor, advance, advance_raw, apply_annotations_to_decl, ... (60). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> DeclParse {
    /// sync contexts for declaration-level error recovery.
    enum DeclSyncCtx derives u8 {
        TopLevel, ///< sync to a decl lead-in keyword / newline / EOF.
        TypeBody, ///< inside a class/struct/enum/union body: sync to a member
        ///  lead-in or the closing `}`.
        Params,   ///< inside `( )` param list: sync to `,` or `)`.
        Generics, ///< inside `< >` generic list: sync to `,` or `>`.
    }

    //  CRTP helpers

    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// the current token's range, or an empty range at the end of the
    /// last token once the cursor has run off the stream.
    ///
    /// error recovery reaches EOF mid-decl (`fn h(@move`, `class D
    /// derives`, `enum E { pub`), where off_end() holds; every
    /// decl-path diagnostic and range join reads through here so a
    /// truncated head reports at the end of the last token instead of at
    /// the end-of-input token's own range.
    priv inline fn _cur_range(self) -> SourceRange {
        if !self.dyn()->off_end() {
            return self.dyn()->current_ptr()->range
        }

        if self.dyn()->no_prev() {
            return SourceRange::invalid()
        }

        var last = self.dyn()->prev_ptr()
        return SourceRange(last->range.end, last->range.end)
    }

    /// the kind of the token just consumed, or TkEof when there is
    /// none.
    ///
    /// no_prev() holds once a recovery path advances a second
    /// time past the last token (ASTParse::_advance moves the end-of-input
    /// cursor into _prev), and a parameter list cut off by EOF
    /// (`fn S :: h ( ( self ,`, `fn ( fn ( [`) gets there. The reads
    /// after a parameter list or a panic set went through it
    /// unguarded; the previous token's range has the same
    /// guard in _prev_range().
    priv inline fn _prev_kind(self) -> TokenKind {
        if self.dyn()->no_prev() {
            return TokenKind::TkEof
        }

        return self.dyn()->prev_ptr()->kind
    }

    /// the range of the token just consumed, or _cur_range() when
    /// there is none (see _prev_kind).
    priv inline fn _prev_range(self) -> SourceRange {
        if self.dyn()->no_prev() {
            return self._cur_range()
        }

        return self.dyn()->prev_ptr()->range
    }

    /// a name, a primitive type's word or a builtin other than `Self`.
    ///
    /// Reads the RESOLVED kind, like check(): a token a macro
    /// expanded carries the expansion's kind, not the identifier's,
    /// so reading the raw kind rejected every name a macro body
    /// declared.
    priv inline fn check_is_ident(self) -> bool {
        if self.dyn()->off_end() {
            return false
        }

        var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())
        return k == TokenKind::LitIdentifier
            || is_primitive_type_word(k)
            || (is_builtin(k) && k != TokenKind::BiSelf)
    }

    /// true if the resolved token can begin a declaration.
    ///
    /// mirrors StmtParse::_starts_decl; used both there and here.
    inline fn _starts_decl_kw(self, k: TokenKind) -> bool {
        return k == TokenKind::KwFn
            || k == TokenKind::KwClass
            || k == TokenKind::KwStruct
            || k == TokenKind::KwEnum
            || k == TokenKind::KwInterface
            || k == TokenKind::KwUnion
            || k == TokenKind::KwModule
            || k == TokenKind::KwImport
            || k == TokenKind::KwFfi
            || k == TokenKind::KwExtend
            || k == TokenKind::KwType
            || k == TokenKind::KwMacro
            || k == TokenKind::KwTest
            || k == TokenKind::KwStatic
            || k == TokenKind::KwVar
            || k == TokenKind::KwMutable
            || k == TokenKind::KwConst
            || k == TokenKind::KwEval
            || k == TokenKind::KwPub
            || k == TokenKind::KwPriv
            || k == TokenKind::KwProt
            || k == TokenKind::KwOverride
            || k == TokenKind::KwVirtual
            || k == TokenKind::KwFinal
            // `inline fn f()` is a decl; `inline "c++" { }` is not. Both lead
            // with `inline`, so admit it here and let _dispatch_decl return
            // null for the ffi form - every caller already falls back.
            || k == TokenKind::KwInline
    }

    /// true if the storage keyword under the cursor opens a binding
    /// rather than an expression.
    /// Lookahead:  KW ( 'const' | 'static' | 'thread' | 'eval' | 'var'
    ///          | 'unsafe'? '*'* name '?'? ( ':' | '=' | end ) )
    /// where `end` is a newline, `;`, `}` or the end of the file.
    ///
    /// `thread` and `eval` each front two things: a declaration
    /// (`thread n: i32 = 0`, `eval N = 4`) and a prefix expression
    /// (`thread work(&x)`, tether-threading.mdx; `eval f(3)`). Only
    /// what follows the name separates them: an expression operand
    /// is never followed by `:`, nor by `=` (that would assign to
    /// the operand of a spawn), and a spawn of a bare name means
    /// nothing, so `thread n` alone is the binding: Sema then
    /// reports it has neither a type nor an initializer (SC046E), as
    /// for `static n`, where the expression would pass silently. A
    /// second binding keyword is always a binding, so
    /// _parse_storage_head gets to name a bad combination. The guard
    /// rolls the cursor back unconditionally.
    pub fn _storage_binding_ahead(self) -> bool {
        type ASTTentativeGuard = T::TentativeGuard
        var t = ASTTentativeGuard(self.dyn())

        self.dyn()->advance() // the keyword under test
        if self.dyn()->check(TokenKind::KwConst)
            || self.dyn()->check(TokenKind::KwStatic)
            || self.dyn()->check(TokenKind::KwThread)
            || self.dyn()->check(TokenKind::KwEval)
            || self.dyn()->check(TokenKind::KwVar) {
            return true
        }

        if self.dyn()->check(TokenKind::KwUnsafe) && self.dyn()->check_peek(TokenKind::OpStar) {
            self.dyn()->advance()
        }

        while self.dyn()->check(TokenKind::OpStar) {
            self.dyn()->advance()
        }

        if !self.dyn()->check_is_ident() {
            return false
        }

        self.dyn()->advance() // the name
        if self.dyn()->check(TokenKind::OpQuestion) {
            self.dyn()->advance()
        }

        if self.dyn()->check(TokenKind::OpColon) || self.dyn()->check(TokenKind::OpEqual) {
            return true
        }

        // `thread n` alone: a binding with neither a type nor an initializer,
        // which Sema reports (SC046E) as it does for `static n`. As a spawn
        // of a bare name it would be accepted silently.
        return self.dyn()->is_eof()
            || self.dyn()->check(TokenKind::OpRBrace)
            || self.dyn()->_is_terminator_tok(self.dyn()->current_ptr())
        // guard dtor rolls back unconditionally (never commit)
    }

    /// true if the cursor is on a compile-time assertion: `eval assert`,
    /// or the retired `assert static`, routed here so it gets its error
    /// (StmtParse::_parse_assert). At file scope, in a module
    /// body and in a type body it is a declaration-like check carried by
    /// an EvalBlockDecl (_parse_eval_stmt_decl); in a function body the
    /// statement parser takes it.
    pub fn _eval_assert_ahead(self) -> bool {
        var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())
        if k == TokenKind::KwEval {
            return self.dyn()->check_peek(TokenKind::KwAssert)
        }

        return k == TokenKind::KwAssert && self.dyn()->check_peek(TokenKind::KwStatic)
    }

    /// _starts_decl_kw, plus `thread` when it opens a binding and
    /// `eval assert` (_eval_assert_ahead): the gate for every place
    /// that walks declarations (the index pass, a type body's index
    /// walk, top-level recovery). Neither is in _starts_decl_kw itself
    /// because `thread work()` is an expression, `assert c` a statement,
    /// and the callers of that predicate do not look ahead.
    pub fn _starts_decl_here(self, k: TokenKind) -> bool {
        if self._starts_decl_kw(k) {
            return true
        }

        if k == TokenKind::KwAssert {
            return self._eval_assert_ahead()
        }

        return k == TokenKind::KwThread && self._storage_binding_ahead()
    }

    //  Entry point

    /// parses a single declaration.
    /// Grammar (dispatch):
    /// visibility? modifiers? ( fn | class | struct | enum | interface
    /// | union | module | extend | type | macro | test | import | ffi
    /// | var | const | static | eval )
    ///
    /// consumes leading doc comments + visibility into a
    /// PendingAnnotations buffer, parses the core decl, then stamps
    /// annotations + visibility onto it. Returns null at EOF or when
    /// the lead token cannot begin a decl.
    fn parse_decl(self, allow_closure_fallback: bool = false) -> *Decl? {
        if self.dyn()->is_eof() {
            return &null
        }

        var annot: T::PendingAnnotations
        self.dyn()->consume_leading_annotations(&annot)

        if self.dyn()->is_eof() {
            return &null
        }

        var *d? = self._dispatch_decl(allow_closure_fallback)
        if d != &null {
            if !isa<Declarations::VisibilityGroupDecl>(d) {
                self.dyn()->apply_annotations_to_decl(d, &annot)
            }

            // group case: caller owns the annotation-on-group diagnostic,
            // since parse_decl's local annot buffer is empty when the caller
            // (parse / member-body) already consumed the annotations.
        }

        return d
    }

    /// `fn` is a decl iff the token after `fn` (and after an optional generic
    /// param list) is an identifier, `op`, or `self`. Anything else - `(`, `|`,
    /// `||` - is a closure literal. No diagnostics, no allocation, no sync.
    priv fn _fn_is_decl_head(self) -> bool {
        type ASTTentativeGuard = T::TentativeGuard
        var t = ASTTentativeGuard(self.dyn())
        self.dyn()->advance(T::SkipNL::After) // past `fn`
        if self.dyn()->check(TokenKind::OpLess) {
            var gp: llvm::SmallVector<*Declarations::GenericParamDecl, 2>
            self._parse_generic_params(&gp) // allocates; acceptable, discarded
        }

        if self.dyn()->check(TokenKind::LitIdentifier)
            || self.dyn()->check(TokenKind::KwOp)
            || self.dyn()->check(TokenKind::KwSelf) {
            return true
        }

        // `fn ::gf(...)`: a rooted name, which no closure starts with. Taken
        // for a closure, `::gf(a: i32)` was dropped without a word and every
        // use of `a` in the body was "undeclared"; _parse_function
        // reports the name instead.
        if self.dyn()->check(TokenKind::OpColonColon)
            && self.dyn()->ig_peek_kind() == TokenKind::LitIdentifier {
            return true
        }

        // `fn f16(c: T)`: a primitive type's name where the function's goes.
        // No closure starts that way, and taking it for one parsed
        // `f16` away and the rest as a parameterless closure, so every use
        // of a parameter was "undeclared". _parse_function reports the name.
        var k = self.dyn()->ig_kind()
        return is_annotation(k)
            && k != TokenKind::AtComment
            && (self.dyn()->ig_peek_kind() == TokenKind::OpLParen
                || self.dyn()->ig_peek_kind() == TokenKind::OpLess)
        // guard dtor rolls back unconditionally (never commit)
    }

    /// routes the current token to its declaration production.
    ///
    /// visibility and the leading-modifier keywords (override/virtual/
    /// final/static) are consumed here into a small modifier set that
    /// is threaded into the function/type productions. Anything not a
    /// decl lead-in returns null (caller's problem).
    priv fn _dispatch_decl(self, allow_closure_fallback: bool = false) -> *Decl? {
        var cur_ptr = self.dyn()->current_ptr()
        if self.dyn()->off_end() {
            return &null
        }

        // pub { ... } / priv { ... } / prot { ... } visibility group.
        // consume_leading_annotations leaves the keyword when `{` follows.
        var lead_k = self.dyn()->resolve_kind_deep(cur_ptr)
        if (lead_k == TokenKind::KwPub
            || lead_k == TokenKind::KwPriv
            || lead_k == TokenKind::KwProt)
            && self.dyn()->_peek_kind_past_nl(1) == TokenKind::OpLBrace {
            return self._parse_visibility_group()
        }

        // leading abi/dispatch modifiers (static/virtual/override) and the
        // `final` class/method modifier are collected, then we re-dispatch on
        // the keyword they precede.
        var lead = self._consume_leading_modifiers()

        var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())

        // `eval assert` at file scope or in a module body
        if self._eval_assert_ahead() {
            return self._parse_eval_stmt_decl()
        }

        match k {
            case TokenKind::KwFn {
                if !allow_closure_fallback || lead.any {
                    return self._parse_function(&lead)
                }

                if !self._fn_is_decl_head() {
                    return &null
                }

                return self._parse_function(&lead) // committed: it IS a decl
            } case TokenKind::KwClass {
                return self._parse_record(TokenKind::KwClass, &lead)
            } case TokenKind::KwStruct {
                return self._parse_record(TokenKind::KwStruct, &lead)
            } case TokenKind::KwEnum {
                return self._parse_enum()
            } case TokenKind::KwInterface {
                return self._parse_interface(&lead)
            } case TokenKind::KwUnion {
                return self._parse_record(TokenKind::KwUnion, &lead)
            } case TokenKind::KwExtend {
                return self._parse_extension(&lead)
            } case TokenKind::KwType {
                return self._parse_type_alias()
            } case TokenKind::KwModule {
                return self._parse_module()
            } case TokenKind::KwTest {
                return self._parse_test()
            } case TokenKind::KwMacro {
                return self._parse_macro()
            } case TokenKind::KwImport {
                return self._parse_import()
            } case TokenKind::KwFfi {
                return self._parse_ffi()
            } case TokenKind::KwVar {
                return self._parse_var_decl()
            } case TokenKind::KwConst {
                return self._parse_var_decl()
            } case TokenKind::KwStatic {
                return self._parse_var_decl()
            } case TokenKind::KwThread { // callers saw _storage_binding_ahead
                return self._parse_var_decl()
            } case TokenKind::KwMutable {
                return self._parse_var_decl()
            } case TokenKind::KwEval {
                // `eval if` / `eval for` in a module or class body
                if self.dyn()->check_peek(TokenKind::KwIf)
                    || self.dyn()->check_peek(TokenKind::KwFor) {
                    return self._parse_eval_stmt_decl()
                }

                // `eval {` decl block vs `eval var/const/fn ...`
                if self.dyn()->_peek_kind_past_nl(1) == TokenKind::OpLBrace {
                    return self._parse_eval_block_decl()
                }

                return self._parse_var_decl()
            }
            default { } // any other kind is not a decl lead-in: falls out to the recovery below.
        }

        // not a decl lead-in. If we consumed modifiers, that's a malformed
        // decl head report and recover; otherwise let the caller decide.
        if lead.any {
            var r = self._cur_range()
            self.dyn()->diag->report(
                DiagID::S063E,
                r.start,
                "expected a declaration after modifiers",
            ).first(r)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return unsafe (Declarations::FunctionDecl::create_error(
                self.dyn()->ctx,
                r,
            ) as *Decl)
        }

        return &null
    }

    /// leading modifiers consumed before the decl keyword.
    struct LeadMods {
        var abi:           Declarations::AbiKind
        var is_final:      bool                     = false
        var any:           bool                     = false ///< true if any modifier was consumed
        var fn_mods:       Declarations::FnModifier ///< leading `inline`/`eval`, folded into fd->modifiers
        var is_const_fn:   bool                     = false ///< leading `const` before `fn`: FunctionDecl::is_const_fn
        var const_range:   SourceRange ///< that `const`, for the fix-it that removes it
        var abi_range:     SourceRange ///< the `static` / `virtual` / `override` `abi` was read from: FunctionDecl::abi_at
        var static_range:  SourceRange ///< `static`, for the fix-it that removes it beside `virtual` or `override`
        var virtual_range: SourceRange ///< `virtual`, for the fix-it that removes it beside `override`
        var final_range:   SourceRange ///< `final`, for the fix-it that removes it from a struct or union
        var range:         SourceRange
    }

    /// `requires <expr>` after a declaration head, or null when there is
    /// none (the cursor left where it was) or it does not parse. The clause
    /// ends before the body's `{`, as an `if` condition does: `requires
    /// f<T> { ... }` is the clause `f<T>` and a body, never a brace
    /// initializer of `f<T>`.
    /// `shape { n: e, ... }` before a constructor's body: the lengths of a
    /// runtime-shaped class, given before its object exists. `shape` is an
    /// ordinary identifier everywhere else, so only `shape` followed by `{`
    /// on the same line opens the clause; Sema checks what it names.
    priv fn _parse_shape_clause(self, fd: *Declarations::FunctionDecl) {
        if !self.dyn()->check(TokenKind::LitIdentifier)
            || self.dyn()->ctx->get_spelling(self.dyn()->current()) != "shape"
            || self.dyn()->peek().kind != TokenKind::OpLBrace {
            return
        }

        fd->shape_at = self.dyn()->current().range
        self.dyn()->advance()                 // consume `shape`
        self.dyn()->advance(T::SkipNL::After) // consume `{`
        var names: [Token]
        var vals:  [*Expr]
        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            var nm = self.dyn()->expect(TokenKind::LitIdentifier)
            if nm.kind == TokenKind::TkError {
                break
            }

            self.dyn()->expect(TokenKind::OpColon)
            self.dyn()->advance(T::SkipNL::Only)
            var v: *Expr? = self.dyn()->parse_expr()
            if v == &null || is_recovery(v) {
                break
            }

            names.push(nm)
            vals.push(unwrap!(v))
            self.dyn()->advance(T::SkipNL::Only)
            if !self.dyn()->check(TokenKind::OpComma) {
                break
            }

            self.dyn()->advance(T::SkipNL::After) // consume `,`
        }

        self.dyn()->advance(T::SkipNL::Only)
        self.dyn()->expect(TokenKind::OpRBrace)
        fd->shape_names.from_vec(&names, self.dyn()->ctx)
        fd->shape_values.from_vec(&vals, self.dyn()->ctx)
    }

    priv fn _parse_requires_clause(self) -> *Expr? {
        if !self.dyn()->_skip_nl_if_next(TokenKind::KwRequires) {
            return &null
        }

        self.dyn()->advance(T::SkipNL::After)
        var req: *Expr? = self.dyn()->parse_expr(
            self.dyn()->stop_on(T::ExprStopKind::NoStructLiteral),
        )

        if req == &null || is_recovery(req) {
            return &null
        }

        return req
    }

    /// true if the modifier run starting at the current token leads to a
    /// `fn` declaration head.
    ///
    /// `static`, `inline` and `eval` are each ambiguous on their own:
    ///
    ///            static fn f()      -> abi modifier    | static X: T   -> binding
    ///            inline fn f()      -> fn modifier     | inline "c++"  -> ffi block
    ///            eval fn f()        -> fn modifier     | eval N: u8    -> binding
    ///                                                  | eval { ... }  -> eval block
    ///
    ///          Only a lookahead past the whole modifier run can tell them
    ///          apart, so both `_consume_leading_modifiers` and the type-body
    ///          member dispatch ask this before claiming the keyword. The
    ///          tentative guard rolls the cursor back unconditionally.
    ///
    /// ### Parameters
    /// - `require_decl_head`: when true (decl/statement scope) the `fn` must
    ///   also be a decl head, so `eval fn (x) { }` stays a closure
    ///   expression. Type bodies pass false: a `fn` there is always a
    ///   member, and insisting on a well-formed head would push a
    ///   malformed one down the field path for three confused diagnostics
    ///   instead of one good one.
    pub fn _mods_lead_to_fn(self, require_decl_head: bool = true) -> bool {
        type ASTTentativeGuard = T::TentativeGuard
        var t = ASTTentativeGuard(self.dyn())

        while !self.dyn()->is_eof() {
            var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())
            if k == TokenKind::KwEval && self._eval_marker_ahead() {
                self._skip_eval_marker()
                continue
            }

            if k == TokenKind::KwStatic
                || k == TokenKind::KwVirtual
                || k == TokenKind::KwOverride
                || k == TokenKind::KwFinal
                || k == TokenKind::KwInline
                || k == TokenKind::KwEval
                || k == TokenKind::KwConst {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            if k != TokenKind::KwFn {
                return false
            }

            if !require_decl_head {
                return true
            }

            // A closure literal (`eval fn (x) { }`) is an expression, not a
            // decl: claiming `eval` there would strand the closure in
            // _parse_function. Only a real decl head counts.
            return self._fn_is_decl_head()
        }

        return false
        // guard dtor rolls back unconditionally (never commit)
    }

    /// true if the cursor is on `eval` and `( word )` follows on the same
    /// line: the declaration marker, whichever word it holds (a misspelt one
    /// is reported where it is consumed). `eval (x)` alone is the unary
    /// expression, so the caller also needs a `fn` or a modifier after it.
    priv fn _eval_marker_ahead(self) -> bool {
        if !self.dyn()->check(TokenKind::KwEval) || !self.dyn()->check_peek(TokenKind::OpLParen) {
            return false
        }

        type ASTTentativeGuard = T::TentativeGuard
        var t = ASTTentativeGuard(self.dyn())
        self.dyn()->advance() // `eval`
        self.dyn()->advance() // `(`
        if !self.dyn()->check(TokenKind::LitIdentifier) {
            return false
        }

        self.dyn()->advance() // the word
        return self.dyn()->check(TokenKind::OpRParen)
        // guard dtor rolls back unconditionally (never commit)
    }

    /// steps over `eval ( word )` (_eval_marker_ahead), stopping at a newline
    /// after the `)`: `eval (x)` then a `fn` on the next line is no marker.
    priv fn _skip_eval_marker(self) {
        self.dyn()->advance() // `eval`
        self.dyn()->advance() // `(`
        self.dyn()->advance() // the word
        self.dyn()->advance() // `)`
    }

    /// consumes `eval(maybe)` (_eval_marker_ahead) into `m`: the function it
    /// fronts is eval-callable, its body checked as an eval body, with one
    /// body for both uses. Another word is S121E; the marker is taken as
    /// written so nothing after it cascades.
    priv fn _consume_eval_marker(self, m: *Self::LeadMods) {
        self.dyn()->advance() // `eval`
        self.dyn()->advance() // `(`
        var word = self.dyn()->current()
        var have = self.dyn()->ctx->get_spelling(word)
        if have != eval_marker_word() {
            var b = self.dyn()->diag->report(
                DiagID::S121E,
                word.range.start,
                f"'eval(...)' before a function takes '{eval_marker_word()}', not '{have}'",
            )

            b.first(word.range)
            b.fix(
                word.range,
                eval_marker_word(),
                f"write 'eval({eval_marker_word()})'",
            )

            self.dyn()->emit_repaired(&b)
        }

        self.dyn()->advance() // the word
        self.dyn()->advance() // `)`
        m->fn_mods |= Declarations::FunctionDecl::constexpr_modifiers(true)
        m->fn_mods |= Declarations::FnModifier::IsEvalMaybe
        m->any = true
    }

    /// consumes static/virtual/override/final/inline/eval appearing
    /// before a decl keyword. These bind to fn/class productions
    /// downstream.
    ///
    /// `virtual`, `override` and `final` are unambiguous leads and are
    /// always claimed (`final` also fronts a class). `static`,
    /// `inline` and `eval` are claimed only when a `fn` head follows -
    /// otherwise they belong to a binding, an ffi block or an eval
    /// block, each of which owns its own production and needs to see
    /// its keyword still on the cursor.
    priv fn _consume_leading_modifiers(self, require_decl_head: bool = true) -> Self::LeadMods {
        var m = Self::LeadMods{}
        m.abi           = Declarations::AbiKind::None
        m.is_final      = false
        m.any           = false
        m.fn_mods       = Declarations::FnModifier::None
        m.is_const_fn   = false
        m.abi_range     = SourceRange::invalid()
        m.static_range  = SourceRange::invalid()
        m.virtual_range = SourceRange::invalid()
        m.final_range   = SourceRange::invalid()

        var start = self._cur_range()
        m.range = start

        var to_fn = self._mods_lead_to_fn(require_decl_head)

        while true {
            if self.dyn()->check(TokenKind::KwStatic) && to_fn {
                // in either order `virtual` is the one kept, and SC375E
                // names it: _refuse_dispatch_pairs on a method with a
                // `self`, CallConvCheck on one with none
                m.static_range = self._cur_range()
                if m.abi != Declarations::AbiKind::Virtual
                    && m.abi != Declarations::AbiKind::Override {
                    m.abi       = Declarations::AbiKind::Static
                    m.abi_range = m.static_range
                }

                m.any = true
                self.dyn()->advance()
                continue
            }

            if self.dyn()->check(TokenKind::KwVirtual) {
                // beside `override`, in either order, `override` is the one
                // kept (_refuse_dispatch_pairs)
                m.virtual_range = self._cur_range()
                if m.abi != Declarations::AbiKind::Override {
                    m.abi       = Declarations::AbiKind::Virtual
                    m.abi_range = m.virtual_range
                }

                m.any = true
                self.dyn()->advance()
                continue
            }

            if self.dyn()->check(TokenKind::KwOverride) {
                m.abi       = Declarations::AbiKind::Override
                m.abi_range = self._cur_range()
                m.any       = true
                self.dyn()->advance()
                continue
            }

            if self.dyn()->check(TokenKind::KwFinal) {
                m.is_final    = true
                m.any         = true
                m.final_range = self._cur_range()
                self.dyn()->advance()
                continue
            }

            if self.dyn()->check(TokenKind::KwInline) && to_fn {
                m.fn_mods |= Declarations::FnModifier::IsInline
                m.any = true
                self.dyn()->advance()
                continue
            }

            if to_fn && self._eval_marker_ahead() {
                self._consume_eval_marker(&m)
                continue
            }

            if self.dyn()->check(TokenKind::KwEval) && to_fn {
                m.fn_mods |= Declarations::FnModifier::IsEval
                m.any = true
                self.dyn()->advance()
                continue
            }

            // `const fn`: only a `fn` head after it makes `const` a modifier;
            // `const x = 1` and `const static` stay bindings (to_fn is false).
            if self.dyn()->check(TokenKind::KwConst) && to_fn {
                m.is_const_fn = true
                m.any         = true
                m.const_range = self._cur_range()
                self.dyn()->advance()
                continue
            }

            break
        }

        if m.any {
            m.range = start | self.dyn()->prev().range
        }

        return m
    }

    //  Visibility group   pub { decl* }

    /// a visibility group's head, the keyword and its `{`, as the
    /// group node; the members are the caller's.
    priv fn _open_vis_group(self) -> *Declarations::VisibilityGroupDecl {
        var start = self._cur_range()
        var vis   = VisibilityKind::Public
        if self.dyn()->check(TokenKind::KwPriv) {
            vis = VisibilityKind::Private
        } else if self.dyn()->check(TokenKind::KwProt) {
            vis = VisibilityKind::Protected
        }

        self.dyn()->advance(T::SkipNL::After) // consume visibility keyword
        self.dyn()->advance(T::SkipNL::After) // consume `{`
        return Declarations::VisibilityGroupDecl::create(
            self.dyn()->ctx,
            start,
            (vis as u8),
        )
    }

    /// a visibility group's `}` (S051E when it is missing) and its
    /// members; `start` is the group keyword's range.
    priv fn _close_vis_group(self,
                             vg:      *Declarations::VisibilityGroupDecl,
                             start:   SourceRange,
                             members: *llvm::SmallVector<*Decl, 8>) {
        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before)
        } else {
            self.dyn()->diag->report(
                DiagID::S051E,
                start.start,
                "expected '}' to close visibility group",
            ).first(start)->emit()
        }

        vg->members.from_buf(members->data(), members->size(), self.dyn()->ctx)
        vg->range = start | self.dyn()->prev().range
    }

    /// parses a visibility group at decl scope.
    /// Grammar:  ('pub'|'priv'|'prot') '{' decl* '}'
    ///
    /// every member's visibility is stamped from the group keyword.
    /// an explicit visibility keyword on a member inside the group is
    /// an ERROR the group is an at-a-glance guarantee and local
    /// overrides destroy it. nesting another group inside is the same
    /// error by construction (the inner keyword is explicit
    /// visibility). attributes/doc-comments on the GROUP itself are
    /// rejected by parse_decl (see annotation check there); members
    /// carry their own annotations normally.
    priv fn _parse_visibility_group(self) -> *Decl {
        var start    = self._cur_range()
        var *vg      = self._open_vis_group()
        var vis_kind = (vg->group_visibility as VisibilityKind)

        var members: llvm::SmallVector<*Decl, 8>

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            if self.dyn()->check(TokenKind::TkNewLine)
                || self.dyn()->check(TokenKind::OpSemicolon) {
                self.dyn()->advance()
                continue
            }

            var d: *Decl? = self.parse_decl()
            if d == &null {
                break
            }

            if d->has_visibility() {
                self.dyn()->diag->report(
                    DiagID::S100E,
                    d->visibility_range().start,
                    "explicit visibility is not allowed inside a visibility group",
                ).first(d->visibility_range())->note(
                    DiagCode(DiagID::S100N),
                    d->visibility_range().start,
                    "every member of this group already has the group's visibility; "
                    "move the declaration outside the group to give it different visibility",
                )->emit()
            }

            d->set_visibility(vis_kind, start)

            members.push_back(unwrap!(d))
        }

        self._close_vis_group(vg, start, &members)
        return vg
    }

    /// A function `fm` (at `mr`) a struct or union body may not hold:
    /// reported, and the caller drops it. The body admits constructors and
    /// operators, but no named function (S048E), and nothing of its own for
    /// copy, move or destruction (S110E): those are its fields', member by
    /// member. A `virtual` or `override` member is S112E and kept without
    /// the keyword. Called after the annotations are applied: `@copy` / `@move`
    /// stamp FunctionDecl::transfer there.
    priv fn _record_member_refused(self,
                                   owner:      *DeclContext,
                                   fm:         *Declarations::FunctionDecl,
                                   owner_name: Token,
                                   mr:         SourceRange) -> bool {
        if !fm->is_operator && !self._is_ctor_of(fm, owner_name) {
            self.dyn()->diag->report(DiagID::S048E, mr.start,
                "a struct or union body cannot contain a named function; "
                "only fields, nested types, constructors, and operator "
                "overloads are permitted"
            ).first(mr)
             // No location: same span as the error, so a second
             // caret is noise. Plain text reads better.
             .note(DiagCode(DiagID::S048N),
                "move it into an 'extend' block on this type, or declare "
                "the type as a 'class' if it needs methods"
             )->emit()
            return true
        }

        var what = ""
        if fm->is_operator && OperatorFacts::single_kind(fm) == TokenKind::KwFinally {
            what = "a destructor ('op finally')"
        } else if fm->transfer == Declarations::TransferKind::Copy {
            what = "a '@copy' constructor"
        } else if fm->transfer == Declarations::TransferKind::Move {
            what = "a '@move' constructor"
        }

        var word = if (owner->dc_kind == DeclContextKind::Union) => ("union") else => "struct"
        if what.is_empty() {
            // kept, as a plain member: a vtable would make the struct more
            // than its fields, and braces could no longer build it
            var abi = fm->abi
            if abi == Declarations::AbiKind::Virtual || abi == Declarations::AbiKind::Override {
                var kw_text = if (abi == Declarations::AbiKind::Virtual) => ("virtual")
                              else => "override"
                var at = if (fm->abi_at.is_valid()) => (fm->abi_at) else => mr
                self.dyn()->diag->report(
                    DiagID::S112E,
                    at.start,
                    f"a {word} member cannot be '{kw_text}': a {word} has no virtual methods",
                ).first(at)->remove(at, f"remove '{kw_text}'")->emit()
                fm->abi = Declarations::AbiKind::None
            }

            return false
        }

        self.dyn()->diag->report(
            DiagID::S110E,
            mr.start,
            f"a {word} cannot declare {what}; a {word} runs no code of its own when it is copied, moved or destroyed",
        ).first(mr).note(
            DiagCode(DiagID::S110N),
            "declare the type as a 'class' to give it its own copy, move or destruction",
        )->emit()
        return true
    }

    /// `priv` / `prot` (`vis`, at `at`) on a member of an interface or a
    /// struct, or on a `group` there. An interface's is an error (S122E): a
    /// requirement is met by a public member. The result is what the member
    /// then has, `pub`. A struct's is obeyed, but a type that hides its
    /// members is a class (S114W); library files are not warned.
    priv fn _check_member_vis(self,
                              owner: *DeclContext,
                              vis:   VisibilityKind,
                              at:    SourceRange,
                              group: bool = false) -> VisibilityKind {
        if vis != VisibilityKind::Private && vis != VisibilityKind::Protected {
            return vis
        }

        var kw = if (vis == VisibilityKind::Private) => ("priv") else => "prot"
        if owner->dc_kind == DeclContextKind::Interface {
            var b = self.dyn()->diag->report(
                DiagID::S122E,
                at.start,
                f"'{kw}' on a member of an interface: every member of an interface is 'pub'",
            )

            b.first(at)
            if group {
                b.fix(at, "pub", f"replace '{kw}' with 'pub'")
            } else {
                b.remove(at, f"remove '{kw}'")
            }

            self.dyn()->emit_repaired(&b)
            return VisibilityKind::Public
        }

        if owner->dc_kind != DeclContextKind::Struct || is_library_tu(self.dyn()->tu) {
            return vis
        }

        self.dyn()->diag->report(
            DiagID::S114W,
            at.start,
            f"'{kw}' on a struct member: a struct's members are 'pub', and a type that hides its members is a class",
        ).first(at)->emit()
        return vis
    }

    /// visibility group inside a type body. Same rules as decl scope;
    /// members land in the SAME fields/methods buffers as ungrouped
    /// members (sema walks one list), and the group node goes into
    /// owner->dc_decls for printing fidelity, holding member pointers.
    priv fn _parse_member_vis_group(
        self,
        owner:              *DeclContext,
        owner_name:         Token,
        @inout fields_out:  llvm::SmallVector<*Declarations::FieldDecl, 8>,
        @inout methods_out: llvm::SmallVector<*Declarations::FunctionDecl, 8>,
        allow_methods:      bool,
        field_idx:          *u32,
    ) {
        var start = self._cur_range()
        var *vg   = self._open_vis_group()
        var vis_kind = self._check_member_vis(
            owner,
            (vg->group_visibility as VisibilityKind),
            start,
            true,
        )

        vg->group_visibility = (vis_kind as u8)

        var members: llvm::SmallVector<*Decl, 8>

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            if self.dyn()->check(TokenKind::TkNewLine)
                || self.dyn()->check(TokenKind::OpSemicolon) {
                self.dyn()->advance()
                continue
            }

            var m_annot: T::PendingAnnotations
            self.dyn()->consume_leading_annotations(&m_annot)
            if self.dyn()->check(TokenKind::OpRBrace) {
                break
            }

            // explicit visibility inside the group: error, then proceed.
            var m_has_vis = m_annot.visibility != VisibilityKind::None
            if m_has_vis {
                self.dyn()->diag->report(
                    DiagID::S048E,
                    m_annot.vis_range.start,
                    "explicit visibility is not allowed inside a visibility group",
                ).first(m_annot.vis_range)->note(
                    DiagCode(DiagID::S048N),
                    start.start,
                    "this visibility group already fixes the visibility of every member; "
                    "move the declaration out of the group to give it different visibility",
                )->child_first(start)->emit()
            }

            if self._member_inline_block("type") {
                continue
            }

            var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())

            var is_method_lead = self._mods_lead_to_fn(false)

            if is_method_lead {
                var mr   = self._cur_range()
                var lead = self._consume_leading_modifiers(false)
                if !self.dyn()->check(TokenKind::KwFn) {
                    self._sync_decl_progress(Self::DeclSyncCtx::TypeBody)
                    continue
                }

                var *m = self._parse_function(&lead)
                if !is_null_addr(m) && isa<Declarations::FunctionDecl>(m) {
                    var *fm = cast<Declarations::FunctionDecl>(m)
                    self.dyn()->apply_annotations_to_decl(
                        unsafe (fm as *Decl),
                        &m_annot,
                    )

                    if !allow_methods && self._record_member_refused(owner, fm, owner_name, mr) {
                        continue
                    }

                    fm->set_visibility(vis_kind, start)
                    methods_out.push_back(fm)
                    members.push_back(unsafe (fm as *Decl))
                }

                continue
            }

            var is_field_lead = k == TokenKind::KwVar
                || k == TokenKind::KwConst
                || k == TokenKind::KwStatic
                || k == TokenKind::KwEval
                || k == TokenKind::KwThread
                || k == TokenKind::KwMutable

            if is_field_lead {
                var *f = self._parse_field(*field_idx)
                if !is_recovery(unsafe (f as *Decl)) {
                    self.dyn()->apply_annotations_to_decl(
                        unsafe (f as *Decl),
                        &m_annot,
                    )

                    f->set_visibility(vis_kind, start)
                    fields_out.push_back(f)
                    members.push_back(unsafe (f as *Decl))
                    *field_idx += 1
                } else {
                    self._sync_decl_progress(Self::DeclSyncCtx::TypeBody)
                }

                continue
            }

            // nested types etc.
            var nested: *Decl? = self._dispatch_decl()
            if nested != &null {
                self.dyn()->apply_annotations_to_decl(nested, &m_annot)
                nested->set_visibility(vis_kind, start)
                owner->add_decl(nested)
                members.push_back(unwrap!(nested))
                continue
            }

            self._sync_decl(Self::DeclSyncCtx::TypeBody)
        }

        self._close_vis_group(vg, start, &members)
        owner->add_decl(unsafe (vg as *Decl))
    }

    //  Generic parameter list  <T, T impl Foo, const N: i32, ...T>

    /// parses the leading generic/specialization introducer at a decl
    /// head: either `<T, ...>` (type params) or `<>` (specialization
    /// marker). See issue #68.
    ///
    /// Precondition: caller has NOT yet checked for `<`. Handles the
    /// three head forms:
    ///   (a) no `<`            -> params empty, sets *intro = None
    ///   (b) `<>` empty        -> params empty, sets *intro = Explicit
    ///                            (the definitive kind primary vs
    ///                            explicit vs partial is decided by
    ///                            the post-name pattern; `<>` alone
    ///                            only tells us "this is specialized")
    ///   (c) `<T, ...>`        -> fills params, sets *intro = None
    ///                            (a `<T>` primary is a plain generic;
    ///                            Primary classification for the
    ///                            `<> Name<T>` form is set later)
    ///
    ///          Unlike a bare `_parse_generic_params`, empty `<>` here is NOT
    ///          an error (S049E) it is the specialization introducer. This
    ///          function is the single decl-position entry point; `_parse_generic_params`
    ///          remains for contexts where empty `<>`
    ///          is genuinely malformed.
    ///
    /// ### Returns
    /// true if recovery was entered while parsing type params.
    priv fn _parse_generic_or_spec_intro(
        self,
        out:   *llvm::SmallVector<*Declarations::GenericParamDecl, 2>,
        intro: *Declarations::SpecKind,
    ) -> bool {
        *intro = Declarations::SpecKind::None

        if !self.dyn()->check(TokenKind::OpLess) {
            return false
        }

        // Peek for the empty `<>` specialization marker. `<>` is lexed as two
        // adjacent tokens (OpLess, OpGreater); there is no fused diamond token.
        if self.dyn()->check_peek(TokenKind::OpGreater) {
            self.dyn()->advance_raw()                 // consume `<`
            self.dyn()->advance_raw()                 // consume `>`
            *intro = Declarations::SpecKind::Explicit // provisional; refined post-name
            return false
        }

        // Ordinary `<T, ...>` type-parameter list.
        return self._parse_generic_params(&*out)
    }

    /// parses the post-name specialization argument pattern
    /// (`sum<i32>`, `Box<[T]>`, `Box<T>`) into `out` as a list of types.
    ///
    /// Precondition: current token is `<` immediately after the decl
    /// name, and the head carried a `<>` introducer (so we are in a
    /// specialization). Each argument is a full type parsed via
    /// `parse_generic_arg`; a type variable (`T`), a concrete
    /// type (`i32`), or a structured pattern (`[T]`) are all just
    /// types here classification into Primary/Explicit/Partial is
    /// the caller's job based on whether the args are bare type vars.
    ///
    /// ### Returns
    /// true on clean close, false on recovery.
    priv fn _parse_spec_args(self, @inout out: llvm::SmallVector<*Type, 4>) -> bool {
        if !self.dyn()->check(TokenKind::OpLess) {
            return false
        }

        self.dyn()->advance(T::SkipNL::After) // consume `<`
        self.dyn()->nl_push()

        self.dyn()->forgive_close()

        // `<>` with no args after a name is not a valid specialization pattern.
        if self.dyn()->check(TokenKind::OpGreater) {
            self.dyn()->diag->report(
                DiagID::S049E,
                self.dyn()->prev().range.start,
                "specialization argument list cannot be empty",
            ).first(self.dyn()->prev().range)->emit()
            self.dyn()->nl_pop()
            self.dyn()->advance_raw()
            return false
        }

        while !self.dyn()->is_eof() {
            var ty: *Type? = self.dyn()->parse_lone_generic_arg()
            if ty == &null || is_recovery(ty) {
                self._sync_decl_progress(Self::DeclSyncCtx::Generics)
                if self.dyn()->pay_close() {
                    return false
                }

                if self.dyn()->check(TokenKind::OpGreater) {
                    self.dyn()->nl_pop()
                    self.dyn()->advance_raw()
                    return false
                }

                self.dyn()->nl_pop()
                return false
            }

            out.push_back(unwrap!(ty))

            // A nested `>>` may have been split, leaving us owing one `>`.
            if self.dyn()->pay_close() {
                return true
            }

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                if self.dyn()->check(TokenKind::OpGreater) {
                    break
                }

                if self.dyn()->check(TokenKind::OpGreaterGreater) {
                    break
                }

                continue
            }

            break
        }

        if self.dyn()->check(TokenKind::OpGreater) {
            self.dyn()->nl_pop()
            self.dyn()->advance_raw()
            return true
        }

        if self.dyn()->check(TokenKind::OpGreaterGreater) {
            self.dyn()->close_shift()
            return true
        }

        self.dyn()->diag->report(
            DiagID::S049E,
            self._cur_range().start,
            "expected '>' to close specialization arguments",
        ).first(self._cur_range())->emit()
        self.dyn()->nl_pop()
        return false
    }

    /// coarse *syntactic* classification of a specialization from its
    /// post-name argument pattern. See issue #68.
    ///
    /// The parser can only decide what is decidable from syntax alone:
    ///
    ///            all args are single simple identifiers (`Box<T>`, `Pair<A,B>`)
    ///              -> Primary  (candidate every arg *could* be a type var;
    ///                           sema confirms against the primary's params. A
    ///                           `Box<i32>` is syntactically identical to
    ///                           `Box<T>` at this stage one simple ident
    ///                           so both land here and sema splits Primary vs
    ///                           Explicit by checking whether the ident names a
    ///                           declared type.)
    ///
    ///            any arg is a *structured* type (`[T]`, `*T`, `(A, B)`, a path
    ///            with its own generic args like `Vec<T>`), AND the head bound
    ///            type parameters that the pattern can refer to
    ///              -> Partial  (`<P> Box<*P>`: `P` is free, so this is a
    ///                           pattern. `fn` rejects Partial - see below.)
    ///
    ///          Structure alone does NOT make a specialization partial. What
    ///          makes it partial is a free type variable in the pattern, and a
    ///          `<>` head binds none - so `<> Box<*i32>` is a *full*
    ///          specialization that merely happens to name a structured type.
    ///          This mirrors C++, which rejects `template <class T> bool f<T*>()`
    ///          as a function-template partial specialization but accepts
    ///          `template <> bool f<int*>()`. Collapsing the two would reject
    ///          the legal one.
    ///
    ///          The Primary/Explicit split for the all-simple-idents case is
    ///          intentionally left to sema: it is a name-resolution fact (does
    ///          the ident resolve to a type variable of the primary, or to a
    ///          concrete type?), not a syntactic one.
    ///
    /// ### Parameters
    /// - `head_has_params`: true when the decl head bound type parameters
    ///   (`<P> Name<...>`); false for the `<> Name<...>` marker.
    priv fn _classify_spec(self,
                           @inout spec_args: llvm::SmallVector<*Type, 4>,
                           head_has_params:  bool) -> Declarations::SpecKind {
        if spec_args.empty() {
            return Declarations::SpecKind::Explicit
        }

        // `<>` binds nothing, so no argument can be a pattern variable: this is
        // a full specialization regardless of how structured the args are.
        if !head_has_params {
            return Declarations::SpecKind::Explicit
        }

        for var i: usize = 0; i < ((spec_args.size()) as usize); ++i {
            if !self._is_simple_ident_type((spec_args)[i]) {
                return Declarations::SpecKind::Partial // free var in a structured pattern
            }
        }

        return Declarations::SpecKind::Primary // all simple idents; sema refines vs Explicit
    }

    /// _classify_spec for a RECORD, which can say more: the head's own
    /// parameter names are known here, so an all-simple-idents
    /// pattern is the primary form only when it is exactly those
    /// parameters, in order (`<T> Box<T>`, `<A, B> Pair<A, B>`).
    /// Anything else, such as a name the head does not bind (`<X> Pair<X,
    /// i32>`) or a repeat or reordering (`<A> Pair<A, A>`), is a pattern
    /// over the head's variables: Partial. Left as Primary it was a second
    /// primary to N, a redefinition of the first. A type pack named
    /// without `...` (`<T, ...R> Seq<T, R>`) is Partial too: a pack is a
    /// parameter list's entry only expanded, and T reports the bare one.
    /// Functions keep _classify_spec: a partial function spec is an
    /// error, and widening what lands there would change which
    /// function forms are rejected.
    priv fn _classify_record_spec(self,
                                  spec_args: *llvm::SmallVector<*Type, 4>,
                                  gparams:   *llvm::SmallVector<*Declarations::GenericParamDecl, 2>) -> Declarations::SpecKind {
        var k = self._classify_spec(&*spec_args, !gparams->empty())
        if k != Declarations::SpecKind::Primary {
            return k
        }

        if spec_args->size() != gparams->size() {
            return Declarations::SpecKind::Partial
        }

        for var i: usize = 0; i < ((spec_args->size()) as usize); ++i {
            var *ct = cast<ChainType>((*spec_args)[i])
            if ct->segments.is_empty() {
                return k
            }

            var *seg = ct->segments.get(0)
            if is_null_addr(seg->name) {
                return k
            }

            var arg = self.dyn()->ctx->get_spelling(seg->name->name)
            var *gp = (*gparams)[i]
            if is_null_addr(gp) {
                return k
            }

            if gp->is_pack || arg != self.dyn()->ctx->get_spelling(gp->name) {
                return Declarations::SpecKind::Partial
            }
        }

        return k
    }

    /// true if `ty` is a single-segment `ChainType` naming a bare
    /// identifier with no generic args of its own (`T`, `i32`, `Foo`).
    /// Structured types (`[T]`, `*T`, `Vec<T>`, `A::B`) return false.
    priv fn _is_simple_ident_type(self, ty: *Type?) -> bool {
        if ty == &null {
            return false
        }

        // `const P` must classify as structured (ChainType::bare_name), or
        // `<P> V<const P>` reads as the primary form and collides with the
        // primary.
        return isa<ChainType>(ty) && cast<ChainType>(ty)->bare_name() != &null
    }

    /// parses an optional generic parameter list into `out`.
    /// Grammar:  '<' generic_param (',' generic_param)* '>'
    /// generic_param := '...'? identifier (':' kind_bound)?
    /// kind_bound    := 'class' | 'struct' | 'enum' | 'union' | 'type'
    ///              (('impl'|'derives') 'virtual'? vis? type)*
    ///              ('=' type)?
    ///            | 'const' identifier ':' type ('=' type)?
    ///
    /// precondition: current token is `<` (caller checked). On a
    /// malformed list, recovers to `>` and returns what parsed.
    priv fn _parse_generic_params(self,
                                  @inout out: llvm::SmallVector<*Declarations::GenericParamDecl, 2>) -> bool {
        if !self.dyn()->check(TokenKind::OpLess) {
            return false
        }

        var open = self._cur_range()
        self.dyn()->advance(T::SkipNL::After) // consume `<`
        self.dyn()->nl_push()                 // suppress newlines inside `< >`

        // A nested generic in a *prior* sibling could have left us a pending
        // close-angle, but at the param-list opener that can't have happened
        // yet. Still, clear it defensively so a stale flag from an earlier
        // recovered parse can't leak in.
        self.dyn()->forgive_close()

        if self.dyn()->check(TokenKind::OpGreater) {
            self.dyn()->diag->report(
                DiagID::S049E,
                open.start,
                "empty generic parameter list is not allowed",
            ).first(open)->emit()
            self.dyn()->nl_pop()
            self.dyn()->advance_raw() // consume `>`
            return false
        }

        var idx: u32 = 0
        while !self.dyn()->is_eof() {
            var gp: *Declarations::GenericParamDecl? = self._parse_one_generic_param(
                idx,
            )

            if gp == &null {
                self._sync_decl_progress(Self::DeclSyncCtx::Generics)
                // honor a pending close-angle during recovery too
                if self.dyn()->pay_close() {
                    return false
                }

                if self.dyn()->check(TokenKind::OpGreater) {
                    self.dyn()->nl_pop()
                    self.dyn()->advance_raw()
                    return false
                }

                self.dyn()->nl_pop()
                return false
            }

            out.push_back(unwrap!(gp))
            ++idx

            // A bound type on this param (`T: Vec<U>`) may have consumed a
            // `>>` and left us owing one `>`. That closes THIS list.
            if self.dyn()->pay_close() {
                return true
            }

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                // trailing comma before either closer
                if self.dyn()->check(TokenKind::OpGreater) {
                    break
                }

                if self.dyn()->check(TokenKind::OpGreaterGreater) {
                    break
                }

                continue
            }

            break
        }

        // single `>` closes the list cleanly
        if self.dyn()->check(TokenKind::OpGreater) {
            self.dyn()->nl_pop()
            self.dyn()->advance_raw()
            return true
        }

        // `>>` here means a nested generic did NOT consume it (e.g. the list
        // itself nests: `<T<U>>` is not valid param syntax, but a trailing
        // comma path can land us on `>>`). Consume one level, leave the other
        // for an enclosing list via the pending flag mirroring TypeParse.
        if self.dyn()->check(TokenKind::OpGreaterGreater) {
            self.dyn()->close_shift()
            return true
        }

        self.dyn()->diag->report(
            DiagID::S049E,
            open.start,
            "expected '>' to close generic parameter list",
        ).first(open)->emit()
        self._sync_decl(Self::DeclSyncCtx::Generics)
        self.dyn()->nl_pop()
        return false
    }

    /// parses a single generic parameter.
    priv fn _parse_one_generic_param(self, idx: u32) -> *Declarations::GenericParamDecl? {
        self.dyn()->_reject_mode_binding() // `<@move T>`: a generic param is not passed.
        var start = self._cur_range()

        // value parameter: `eval N: T` (Compiler/Spec/Eval.md#generic-value-parameters). `const N: T` is a former
        // spelling: an error with a fix-it to `eval`, parsed as the same
        // parameter so nothing after it cascades.
        if self.dyn()->check(TokenKind::KwEval) || self.dyn()->check(TokenKind::KwConst) {
            var kw = self.dyn()->current()
            if kw.kind == TokenKind::KwConst {
                var b = self.dyn()->diag->report(
                    DiagID::S082E,
                    kw.range.start,
                    "a generic value parameter is written 'eval N: T', not 'const N: T'; its value is a compile-time constant",
                )

                b.first(kw.range)
                b.fix(kw.range, "eval", "write 'eval'")
                self.dyn()->emit_repaired(&b)
            }

            self.dyn()->advance(T::SkipNL::After) // consume `eval` / `const`
            if !self.dyn()->check_is_ident() {
                self.dyn()->diag->report(
                    DiagID::S049E,
                    start.start,
                    "expected parameter name after 'eval' in generic parameter list",
                ).first(start)->emit()
                return &null
            }

            var nm = self.dyn()->current()
            self.dyn()->advance()
            if !self.dyn()->check(TokenKind::OpColon) {
                self.dyn()->diag->report(
                    DiagID::S049E,
                    start.start,
                    "expected ':' and a type for a generic value parameter",
                ).first(start)->emit()
                return &null
            }

            self.dyn()->advance(T::SkipNL::After) // consume `:`
            var vty: *Type? = self.dyn()->parse_type()
            if vty == &null || is_recovery(vty) {
                return &null
            }

            var gp = Declarations::GenericParamDecl::create(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
                nm,
                idx,
            )

            gp->is_const_param = true
            gp->value_type     = vty
            self._maybe_parse_generic_default(gp)
            return gp
        }

        // variadic pack: `...T`. `..T`, `T...` and `T..` are slips, each read
        // as `...T` after its report so nothing past it cascades.
        var is_pack  = false
        var has_slip = false
        var slip     = Token()
        if self.dyn()->check(TokenKind::OpEllipsis) {
            is_pack = true
            self.dyn()->advance() // consume `...`
        } else if self.dyn()->check(TokenKind::OpRange)
            && self.dyn()->check_peek(TokenKind::LitIdentifier) {
            is_pack  = true
            has_slip = true
            slip     = self.dyn()->current()
            self.dyn()->advance() // consume `..`
        }

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S049E,
                start.start,
                "expected type parameter name in generic parameter list",
            ).first(start)->emit()
            return &null
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        if !is_pack
            && (self.dyn()->check(TokenKind::OpEllipsis) || self.dyn()->check(TokenKind::OpRange)) {
            is_pack  = true
            has_slip = true
            slip     = self.dyn()->current()
            self.dyn()->advance() // consume the trailing `...` / `..`
        }

        if has_slip {
            var want = name.range.start
            if slip.range.start.raw() < want.raw() {
                want = slip.range.start // `..T`: only the spelling is wrong
            }

            self.dyn()->report_pack_slip(slip, want, name.range, true)
        }

        var gp = Declarations::GenericParamDecl::create(
            self.dyn()->ctx,
            start | self.dyn()->prev().range,
            name,
            idx,
        )

        gp->is_pack = is_pack

        // optional kind bound: `: class|struct|enum|union`
        if self.dyn()->check(TokenKind::OpColon) {
            var colon = self.dyn()->current().range
            self.dyn()->advance(T::SkipNL::After) // consume `:`
            gp->kind_bound       = self._parse_kind_bound(start)
            gp->kind_bound_range = colon | self.dyn()->prev().range
        }

        // optional impl/derives bounds. Both may appear (in either order) and
        // each is routed to its own list so the impl (structural) vs derives
        // (nominal, vtable) distinction survives into sema.
        if self.dyn()->check(TokenKind::KwImpl) || self.dyn()->check(TokenKind::KwDerives) {
            var impl_edges:    llvm::SmallVector<Declarations::InheritEdge, 4>
            var derives_edges: llvm::SmallVector<Declarations::InheritEdge, 4>
            self._parse_param_bounds(&impl_edges, &derives_edges)
            gp->impl_bounds.from_buf(
                impl_edges.data(),
                impl_edges.size(),
                self.dyn()->ctx,
            )

            gp->derives_bounds.from_buf(
                derives_edges.data(),
                derives_edges.size(),
                self.dyn()->ctx,
            )
        }

        self._maybe_parse_generic_default(gp)
        gp->range = start | self.dyn()->prev().range
        return gp
    }

    /// `: type` is not a kind the way `: class` is. It is the DUCK bound,
    /// the opt-in to C++ template semantics, where the parameter admits any
    /// member access and every one of them is checked at instantiation
    /// instead of here. It is spelled in this slot because it occupies the
    /// same syntactic position and, like the kind bounds, describes the
    /// parameter SLOT rather than conjoining a constraint.
    priv fn _parse_kind_bound(self, ctx_range: SourceRange) -> Declarations::GenericParamKindBound {
        if self.dyn()->check(TokenKind::KwClass) {
            self.dyn()->advance()
            return Declarations::GenericParamKindBound::Class
        }

        if self.dyn()->check(TokenKind::KwStruct) {
            self.dyn()->advance()
            return Declarations::GenericParamKindBound::Struct
        }

        if self.dyn()->check(TokenKind::KwEnum) {
            self.dyn()->advance()
            return Declarations::GenericParamKindBound::Enum
        }

        if self.dyn()->check(TokenKind::KwUnion) {
            self.dyn()->advance()
            return Declarations::GenericParamKindBound::Union
        }

        if self.dyn()->check(TokenKind::KwType) {
            self.dyn()->advance()
            return Declarations::GenericParamKindBound::Duck
        }

        self.dyn()->diag->report(
            DiagID::S049E,
            ctx_range.start,
            "expected 'class', 'struct', 'enum', 'union', or 'type' as a kind bound after ':'",
        ).first(ctx_range)->emit()
        return Declarations::GenericParamKindBound::Any
    }

    /// parses one or more impl/derives bound clauses after a generic
    /// param, routing each edge to the matching list.
    /// Grammar:  (('impl'|'derives') 'virtual'? visibility? type)+  - each
    /// clause is keyword-led. A bare `,` belongs to the generic param list, not
    /// the bound list, so we only continue on another impl/derives keyword.
    /// `impl` edges go to `impl_out`, `derives` edges to `derives_out`; the
    /// keyword that introduced the clause is what decides, preserving the
    /// structural-vs-nominal distinction.
    ///
    /// parse_type() returns null without a diagnostic at EOF (`class D
    /// derives`, `fn <T impl`); a recovery node or any other null has
    /// already been reported, so only the silent case speaks here.
    /// Without it a truncated heritage clause was accepted cleanly.
    priv fn _report_missing_edge_type(self, bty: *Type?, const kw: string) {
        if bty != &null || !self.dyn()->is_eof() {
            return
        }

        var r = self._cur_range()
        self.dyn()->diag->report(
            DiagID::S053E,
            r.start,
            f"expected a type after '{kw}'",
        ).first(r)->emit()
    }

    priv fn _parse_param_bounds(self,
                                @inout impl_out:    llvm::SmallVector<Declarations::InheritEdge, 4>,
                                @inout derives_out: llvm::SmallVector<Declarations::InheritEdge, 4>) {
        while true {
            var is_derives = self.dyn()->check(TokenKind::KwDerives)
            var is_impl    = self.dyn()->check(TokenKind::KwImpl)
            if !is_derives && !is_impl {
                break
            }

            self.dyn()->advance(T::SkipNL::After) // consume `impl` / `derives`

            var e_start = self._cur_range()
            var edge    = Declarations::InheritEdge{}
            self._parse_edge_head(&edge)

            var bty: *Type? = self.dyn()->parse_bound_type()
            if bty == &null || is_recovery(bty) {
                var bkw: string = if (is_derives) => ("derives") else => "impl"
                self._report_missing_edge_type(bty, bkw)
                break
            }

            edge.base  = bty
            edge.range = e_start | self.dyn()->prev().range

            if is_derives {
                derives_out.push_back(edge)
            } else {
                impl_out.push_back(edge)
            }

            // another bound only if another impl/derives follows (a bare `,`
            // belongs to the generic param list, not the bound list).
            if self.dyn()->check(TokenKind::KwImpl) || self.dyn()->check(TokenKind::KwDerives) {
                continue
            }

            break
        }
    }

    priv fn _maybe_parse_generic_default(self, gp: *Declarations::GenericParamDecl) {
        if self.dyn()->check(TokenKind::OpEqual) {
            self.dyn()->advance(T::SkipNL::After) // consume `=`
            var dty: *Type? = if (gp->is_const_param) => (self.dyn()->parse_lone_generic_arg())
                              else => self.dyn()->parse_type()
            if dty != &null && !is_recovery(dty) {
                gp->default_type = dty
            }
        }
    }

    //  Function declaration

    /// `t` as an operator declaration stores it: through a macro
    /// expansion, so `fn op t (...)` with `t` bound to `<` is `<`.
    ///
    /// every reader of `op_token` keys by KIND (OperatorFacts::key,
    /// ASTParse::_op_decl_name, RedeclMerge, the codegen spelling,
    /// the `op finally` / `op as` tests): a kept TkMacroExpand made
    /// every operator from one macro the same table cell (R041E
    /// between `op <` and `op ==`). An operator spells from its kind,
    /// so the unwrapped token spells the same; the range stays the
    /// wrapped one (the invocation). The `l` / `r` marker is an
    /// identifier whose imm indexes the table of the file that WROTE
    /// it (an imported macro's), so it is re-interned here instead.
    pub fn _stored_op_token(self, t: Token) -> Token {
        if t.kind != TokenKind::TkMacroExpand {
            return t
        }

        var ctx = self.dyn()->ctx
        var u   = ctx->unwrap_token(t)
        if u.kind == TokenKind::LitIdentifier {
            return ctx->make_token(
                t.range,
                TokenKind::LitIdentifier,
                ctx->get_spelling(t),
            )
        }

        return u
    }

    /// ### Returns
    /// false if validation failed
    pub fn _parse_and_validate_op_spelling(self, out: *llvm::SmallVector<Token, 3>) -> bool {
        // `op delete`, the destructor's pre-0.2.0 spelling: keyed as `op
        // finally` (a token minted with that spelling, so OperatorFacts and
        // Speller read "finally" off it). The callers report the spelling.
        if self.dyn()->check(TokenKind::KwDelete) {
            out->push_back(
                self.dyn()->ctx->make_token(
                    self.dyn()->current_ptr()->range,
                    TokenKind::KwFinally,
                    "finally",
                ),
            )

            self.dyn()->advance(T::SkipNL::After)
            return true
        }

        // so we have upto 2 max 1 is single ops - anything else thats not a opener after is jut wrong
        var cur_tok = self.dyn()->current()
        out->push_back(self._stored_op_token(cur_tok))

        if self.dyn()->ig_kind() == TokenKind::OpLParen {
            self.dyn()->advance()
            if self.dyn()->ig_kind() == TokenKind::OpRParen {
                out->push_back(self._stored_op_token(self.dyn()->current()))
                self.dyn()->advance(T::SkipNL::After)
                return true
            }

            self.dyn()->report_tok(
                DiagID::S045E,
                self.dyn()->current_ptr(),
                "expected ')' to close the matching opener",
            )

            return false
        }

        if self.dyn()->ig_kind() == TokenKind::OpLSquare {
            self.dyn()->advance()
            if self.dyn()->ig_kind() == TokenKind::OpRSquare {
                var rsq = self.dyn()->current()
                out->push_back(self._stored_op_token(rsq))
                self.dyn()->advance(T::SkipNL::After)
                // `op []=`, the place form: an `=` touching the `]`.
                // No lexer token: a `]=` token would break `a[i]= 5`. Only a
                // parameter list can follow an operator name, so an `=` here
                // is always this operator; one written apart is still read
                // as it (one error, no cascade) and told to close the gap.
                if self.dyn()->ig_kind() == TokenKind::OpEqual {
                    var eq  = self.dyn()->current()
                    var ctx = self.dyn()->ctx
                    if ctx->written_range(eq).start != ctx->written_range(rsq).end {
                        var gap = SourceRange::from_bounds(
                            ctx->written_range(rsq).end,
                            ctx->written_range(eq).start,
                        )

                        var b = self.dyn()->diag->report(
                            DiagID::S045E,
                            eq.range.start,
                            "the place subscript operator is spelled 'op []=', with no space before '='",
                        )

                        b.first(eq.range)
                        b.remove(gap, "remove the space")
                        self.dyn()->emit_repaired(&b)
                    }

                    out->push_back(self._stored_op_token(eq))
                    self.dyn()->advance(T::SkipNL::After)
                }

                return true
            }

            self.dyn()->report_tok(
                DiagID::S045E,
                self.dyn()->current_ptr(),
                "expected ']' to close the matching opener",
            )

            return false
        }

        if self.dyn()->ig_kind() == TokenKind::LitIdentifier {
            // an `l`/`r` prefix must be followed by `++` or `--`; anything
            // else is invalid. a bare identifier here is not a valid operator.
            var spelling = self.dyn()->ctx->get_spelling(self.dyn()->current())
            var is_lr    = spelling == "l" || spelling == "r"

            if !is_lr {
                self.dyn()->report_tok(
                    DiagID::S045E,
                    self.dyn()->current_ptr(),
                    "given operator is not valid to overload",
                )

                self.dyn()->advance(T::SkipNL::After)
                return false
            }

            // the `l`/`r` prefix is already out[0] (pushed above as cur_tok);
            // pushing it again made `op r++` three tokens, `r r ++`, which no
            // size()==2 fixity test matches and SemaDump prints as `rr++`.
            self.dyn()->advance()

            // must be `++` or `--`
            if self.dyn()->ig_kind() != TokenKind::OpPlusPlus
                && self.dyn()->ig_kind() != TokenKind::OpMinusMinus {
                self.dyn()->report_tok(
                    DiagID::S045E,
                    self.dyn()->current_ptr(),
                    "l or r prefix is only valid for '++' and '--' op's",
                )

                return false
            }

            out->push_back(self._stored_op_token(self.dyn()->current())) // the `++` / `--`
            self.dyn()->advance(T::SkipNL::After)
            return true
        }

        match self.dyn()->ig_kind() {
            // arithmetic
            case TokenKind::OpPlus,           // +
                 TokenKind::OpMinus,          // -
                 TokenKind::OpStar,           // *
                 TokenKind::OpSlash,          // /
                 TokenKind::OpPercent,        // %
                 TokenKind::OpCaretCaret,     // ^^
                 TokenKind::OpLess,           // <
                 TokenKind::OpGreater,        // >
                 TokenKind::OpLessLess,       // "<<"
                 TokenKind::OpGreaterGreater, // ">>"
                 // bitwise
                 TokenKind::OpCaret, // ^
                 TokenKind::OpPipe,  // |
                 TokenKind::OpAmp,   // &
                 TokenKind::OpTilde, // ~
                 // boolean comparison
                 TokenKind::OpEqualEqual,       // "=="
                 TokenKind::OpExclaimEqual,     // "!="
                 TokenKind::OpLessEqualGreater, // "<=>"
                 TokenKind::OpEqualEqualEqual,  // "==="
                 TokenKind::OpAmpAmp,           // "&&"
                 TokenKind::OpPipePipe,         // "||"
                 TokenKind::OpLessEqual,        // "<="
                 TokenKind::OpGreaterEqual,     // ">="
                 // inc / dec
                 TokenKind::OpPlusPlus,   // ++
                 TokenKind::OpMinusMinus, // --
                 // assignment. Compound assignment is overloadable (one of each
                 // pair; the other is derived); `=` is NOT, but it parses here so
                 // OperatorSignatureCheck rejects it with the reason, the same as
                 // `===`, rather than a bare "not valid to overload".
                 TokenKind::OpEqual,               // =
                 TokenKind::OpPlusEqual,           // +=
                 TokenKind::OpMinusEqual,          // -=
                 TokenKind::OpStarEqual,           // *=
                 TokenKind::OpSlashEqual,          // /=
                 TokenKind::OpPercentEqual,        // %=
                 TokenKind::OpAmpEqual,            // &=
                 TokenKind::OpPipeEqual,           // |=
                 TokenKind::OpCaretEqual,          // ^=
                 TokenKind::OpLessLessEqual,       // <<=
                 TokenKind::OpGreaterGreaterEqual, // >>=
                 TokenKind::OpArrow, // ->
                 TokenKind::KwIn, // in
                 TokenKind::KwAs, // as
                 TokenKind::KwAwait,  // await
                 TokenKind::KwSpawn,  // spawn
                 TokenKind::KwThread, // thread
                 TokenKind::KwFinally, // finally: the destructor
                 TokenKind::KwYield,  // yield
                 // `fn op panic (const self) -> string`: an error type's message
                 // (Compiler/Spec/Panic.md#error-types). Optional; its signature is checked later.
                 TokenKind::KwPanic,  // panic
                 // nullability and boolean
                 TokenKind::OpQuestion { // ?
                self.dyn()->advance(T::SkipNL::After)
                return true
            } default {
                self.dyn()->report_tok(
                    DiagID::S045E,
                    self.dyn()->current_ptr(),
                    "given operator is not valid to overload",
                )

                self.dyn()->advance(T::SkipNL::After)
                return false
            }
        }
    }


    /// parses a function/method/operator declaration.
    /// Grammar:  'fn' generics? (identifier | 'op' operator | qualified-name)
    ///     '(' params? ')' fn_mods? ('->' return_type)? requires? body
    /// body := block | '=' expr | '=' ('default'|'delete'|'virtual') | <none>
    ///
    /// precondition: current token is `fn`. `lead` carries any
    /// static/virtual/override/final consumed before `fn`.
    ///
    /// S093E for a function name that starts with `::`; consumes the
    /// `::`. The cursor is on it, an identifier after it.
    priv fn _report_rooted_fn_name(self) {
        var colons = self._cur_range()
        self.dyn()->advance() // consume `::`
        var name      = self._cur_range()
        var qualified = self.dyn()->ig_peek_kind() == TokenKind::OpColonColon
        var nm        = self.dyn()->ctx->get_spelling(self.dyn()->current())
        if qualified {
            var b = self.dyn()->diag->report(
                DiagID::S093E,
                colons.start,
                "a function name cannot start with '::'; a function C++ declares in a namespace or a class is defined with its qualified name alone",
            )

            b.first(colons | name)
            b.remove(colons, "remove the leading '::'")
            b.emit()
            return
        }

        var b = self.dyn()->diag->report(
            DiagID::S093E,
            colons.start,
            f"'fn ::{nm}' would define the C++ global function '{nm}'; a C++ global function cannot be defined from Kairo yet",
        )

        b.first(colons | name)
        b.emit()
    }

    priv fn _parse_function(self, lead: *Self::LeadMods) -> *Decl {
        var start = if (lead->any) => (lead->range) else => self._cur_range()

        if !self.dyn()->enter_depth() {
            return Declarations::FunctionDecl::create_error(
                self.dyn()->ctx,
                start,
            )
        }

        self.dyn()->advance(T::SkipNL::After) // consume `fn`

        // capture the enclosing context *before* the function opens its own
        // scope: it tells us whether a `self` receiver is legal here.
        var enclosing_dc: *DeclContext? = self.dyn()->scope.current_dc()
        var in_type_scope = enclosing_dc != &null && enclosing_dc->is_type_scope()

        var fd: *Declarations::FunctionDecl = Declarations::FunctionDecl::create(
            self.dyn()->ctx,
            start,
            Token(),
            enclosing_dc,
        )

        fd->abi    = lead->abi
        fd->abi_at = lead->abi_range
        if lead->is_final {
            fd->modifiers |= Declarations::FnModifier::IsFinal
        }

        // leading `inline` / `eval` land in the same bitset as their trailing
        // spellings (`fn f() inline`), so downstream sees one form.
        fd->modifiers |= lead->fn_mods
        fd->is_const_fn = lead->is_const_fn && !in_type_scope
        if fd->is_const_fn {
            fd->purity_at = lead->const_range
        }

        if lead->is_const_fn && self.dyn()->mode == T::ParseMode::Full {
            // A const function is spelled after its parameters, where the
            // other specifiers go: `fn f(x: f64) const -> f64`. A leading
            // `const` reads as a binding (`const x = 1`). Still parsed as
            // const, so nothing after it cascades. On a method neither
            // spelling exists: `const self` is its promise.
            var cr = lead->const_range
            var b = self.dyn()->diag->report(DiagID::S047E, cr.start,
                (if (in_type_scope) => ("a method cannot be const; 'const self' is how a method promises not to change its object") else => "a const function is spelled 'fn name(...) const', after the parameters, not with a leading 'const'"))
            b.first(cr)
            b.remove(cr, "remove the leading 'const'")
            b.emit()
        }

        // optional generics or specialization introducer:
        //   `fn <T> name(...)`  -> type params
        //   `fn <> name<i32>()` -> specialization marker (#68)
        var fn_intro: Declarations::SpecKind = Declarations::SpecKind::None
        var gparams: llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        self._parse_generic_or_spec_intro(&gparams, &fn_intro)
        var has_generics = !gparams.empty()
        fd->generic_params.from_buf(
            gparams.data(),
            gparams.size(),
            self.dyn()->ctx,
        )

        // `fn ::gf` / `fn ::ns::f`: S093E at the name, then parsed on without
        // the `::`, so the parameters and body are checked as usual and the
        // one error is all the head reports. Defining a C++ global function
        // has no spelling yet; a qualified name is written without the `::`.
        if self.dyn()->check(TokenKind::OpColonColon)
            && self.dyn()->ig_peek_kind() == TokenKind::LitIdentifier {
            self._report_rooted_fn_name()
        }

        // name | `op <operator>` | qualified `Class::method`
        if self.dyn()->check(TokenKind::KwOp) {
            self.dyn()->advance() // consume `op`
            // A class's own allocator: `op new` (any storage; a
            // non-static one is ClassAllocatorCheck's error) and a STATIC
            // `op delete`, which a destructor never is. Both are declared
            // under the Allocator interface's member names, decided here at
            // the head because the index pass hoists from the head alone.
            var alloc_op: u8 = 0
            if self.dyn()->check(TokenKind::LitIdentifier)
                && self.dyn()->ctx->get_spelling(
                    self.dyn()->current(),
                ) == AllocNames::op_new_word() {
                alloc_op = 1
            } else if self.dyn()->check(TokenKind::KwDelete)
                && lead->abi == Declarations::AbiKind::Static {
                alloc_op = 2
            }

            if alloc_op != 0 {
                var at = self.dyn()->current()
                at.kind = TokenKind::LitIdentifier
                at.imm = self.dyn()->ctx->hoisted->intern(
                    if (alloc_op == 1) => (AllocNames::alloc_member())
                    else => AllocNames::free_member(),
                )

                fd->name           = at
                fd->class_alloc_op = alloc_op
                self.dyn()->advance(T::SkipNL::After)
            } else {
                fd->is_operator = true
                // `fn op delete(self)`: the destructor's spelling before
                // 0.2.0. Keyed as `op finally` from here on, so every later
                // pass sees one destructor; ClassAllocatorCheck reports the
                // spelling (S090E).
                if self.dyn()->check(TokenKind::KwDelete) {
                    fd->old_dtor_at = self.dyn()->current_ptr()->range
                }

                var ops: llvm::SmallVector<Token, 3>
                self._parse_and_validate_op_spelling(&ops)
                fd->op_token.from_buf(ops.data(), ops.size(), self.dyn()->ctx)
                fd->name = Token()
            }
        } else if self.dyn()->check(TokenKind::LitIdentifier)
            || self.dyn()->check(TokenKind::KwSelf)
            || (in_type_scope && self.dyn()->is_member_name_keyword(self.dyn()->ig_kind())) {
            var name_tok = self.dyn()->current()
            if self.dyn()->is_member_name_keyword(self.dyn()->ig_kind()) {
                name_tok = self.dyn()->keyword_as_name(name_tok)
            }

            self.dyn()->advance()

            // `fn self(self)`: `self` is a keyword, taken here only as the
            // head of a qualified name. As a function's own name it was
            // accepted silently; reported as every other keyword
            // name is (S047E), then kept, as the primitive-name case
            // below keeps its name, so the signature and body still parse.
            if name_tok.kind == TokenKind::KwSelf && !self.dyn()->check(TokenKind::OpColonColon) {
                self.dyn()->diag->report(
                    DiagID::S047E,
                    name_tok.range.start,
                    "'self' is a keyword and cannot name a function",
                ).first(name_tok.range)->emit()
                name_tok.imm  = self.dyn()->ctx->hoisted->intern("self")
                name_tok.kind = TokenKind::LitIdentifier
            }

            // a generic class's `Box<T>::method`: the args belong to the
            // qualifier only when `::` follows them, else `<` stays the
            // specialization pattern read below (`fn <> f<i32>(`)
            var head_args: llvm::SmallVector<ChainType::GenericArg, 4>
            if self.dyn()->check(TokenKind::OpLess) {
                self.dyn()->try_generic_args(&head_args, true)
            }

            // out-of-line `Class::method` / `Class::Inner::method`
            if self.dyn()->check(TokenKind::OpColonColon) {
                var qual = self._parse_qualified_fn_name(name_tok, &head_args)
                fd->qualifier = qual
                self._split_owner_params(fd, cast<ChainExpr>(qual), &gparams)
                has_generics = fd->generic_params.size() > 0
                // the trailing segment becomes the function name.
                if self.dyn()->check(TokenKind::KwOp) {
                    self.dyn()->advance()
                    fd->is_operator = true
                    if self.dyn()->check(TokenKind::KwDelete) {
                        fd->old_dtor_at = self.dyn()->current_ptr()->range
                    }

                    var ops: llvm::SmallVector<Token, 3>
                    self._parse_and_validate_op_spelling(&ops)
                    fd->op_token.from_buf(
                        ops.data(),
                        ops.size(),
                        self.dyn()->ctx,
                    )

                    fd->name = Token()
                } else {
                    fd->name = self.dyn()->current()
                    if self.dyn()->is_member_name_keyword(self.dyn()->ig_kind()) {
                        fd->name = self.dyn()->keyword_as_name(fd->name)
                    }

                    self.dyn()->advance()
                }
            } else {
                fd->name = name_tok
            }

            // specialization argument pattern: `name<i32>`, `name<[T]>`.
            // Only meaningful when a `<>` introducer preceded the name.
            if (fn_intro != Declarations::SpecKind::None || has_generics)
                && self.dyn()->check(TokenKind::OpLess) {
                var sargs: llvm::SmallVector<*Type, 4>
                self._parse_spec_args(&sargs)
                fd->spec_args.from_buf(
                    sargs.data(),
                    sargs.size(),
                    self.dyn()->ctx,
                )

                var kind = self._classify_spec(&sargs, has_generics)
                // Functions accept primary + explicit only; partial (a pattern
                // over the head's own type variables) is a class/struct/union
                // feature. See issue #68. Note a `<>` head can never land here:
                // it binds no variables, so `fn <> f<*i32>()` is a FULL
                // specialization and is accepted, matching C++.
                if kind == Declarations::SpecKind::Partial {
                    self.dyn()->diag->report(DiagID::S101E, fd->name.range.start,
                        "partial specialization is not allowed on functions; "
                        "only classes, structs, and unions may be partially specialized"
                    ).first(fd->name.range)
                     // FIXME(diag-table): placeholder id - S049N is not in the
                     // registry yet; wants its own note code next to S049E.
                     // No location: the note would point at the same span as the
                     // error, so a second caret is noise. Plain text reads better.
                     .note(DiagCode(DiagID::S045N),
                        "overload the function on the pattern instead, or move the "
                        "pattern onto a struct and partially specialize that"
                     )->emit()
                    kind = Declarations::SpecKind::Explicit // best-effort recovery
                }

                fd->spec_kind = kind
            } else if fn_intro != Declarations::SpecKind::None {
                // `fn <>` with no post-name `<...>` is malformed.
                self.dyn()->diag->report(
                    DiagID::S049E,
                    fd->name.range.start,
                    "expected specialization arguments '<...>' after the name "
                    "following the '<>' specialization marker",
                ).first(fd->name.range)->emit()
            }
        } else if is_annotation(self.dyn()->ig_kind())
            && self.dyn()->ig_kind() != TokenKind::AtComment
            && (self.dyn()->ig_peek_kind() == TokenKind::OpLParen
                || self.dyn()->ig_peek_kind() == TokenKind::OpLess) {
            // `fn f16(...)`: a primitive type's name is reserved.
            // Reported, then kept as the name so the parameters and body
            // still parse and resolve: nothing downstream cascades.
            var at = self.dyn()->current()
            // the name a macro makes is wrapped: ask for the kind inside
            var name = token_kind_to_readable_string(self.dyn()->ig_kind())
            self.dyn()->diag->report(
                DiagID::S047E,
                at.range.start,
                f"'{name}' names a primitive type and cannot name a function",
            ).first(at.range)->emit()
            at.imm = self.dyn()->ctx->hoisted->intern(name)

            at.kind  = TokenKind::LitIdentifier
            fd->name = at
            self.dyn()->advance()
        } else {
            self.dyn()->report_tok(
                DiagID::S047E,
                self.dyn()->current_ptr(),
                "expected function name, 'op', or a qualified name after 'fn'",
            )

            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::FunctionDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        // index mode: the head is fully parsed (generics, name, spec pattern
        // all live on `fd`). Token-skip the signature and body; the index
        // walker hoists from the returned node.
        if self.dyn()->mode == T::ParseMode::Index {
            self.dyn()->_index_skip_stmt()
            fd->range = start | self.dyn()->prev().range
            self.dyn()->exit_depth()
            return fd
        }

        // parameter list
        self.dyn()->enter_generic_scope(
            ScopeKind::Function,
            fd,
            fd->generic_params,
        )

        if !self.dyn()->check(TokenKind::OpLParen) {
            self.dyn()->report_tok(
                DiagID::S047E,
                self.dyn()->current_ptr(),
                "expected '(' to begin the parameter list",
            )

            self.dyn()->exit_scope()
            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::FunctionDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var params: llvm::SmallVector<*Declarations::ParamDecl, 4>
        self._parse_param_list(&params)
        fd->params.from_buf(params.data(), params.size(), self.dyn()->ctx)
        // The list's `)`, where a fix-it inserts a ` panic` specifier.
        if self._prev_kind() == TokenKind::OpRParen {
            fd->params_end = self._prev_range()
        }

        // DERIVED, never written directly: the parameter list is the truth
        // about which parameter is the pack (ParamDecl::is_pack), and a flag on
        // the function cannot say which one it is.
        fd->is_variadic = false
        for var i: usize = 0; i < fd->params.size(); ++i {
            if !is_null_addr(fd->params[i]) && fd->params[i]->is_pack {
                fd->is_variadic = true
            }
        }

        // A non-pack parameter after the pack can only ever be supplied by
        // name: every positional argument from the pack onward belongs to it.
        var seen_pack = false
        for var i: usize = 0; i < fd->params.size(); ++i {
            var *p = fd->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_pack {
                seen_pack = true
                continue
            }

            if seen_pack {
                p->keyword_only = true
            }
        }

        // a signature with any type-only (unnamed) parameter is a forward
        // declaration: it is purely a type signature and cannot carry a body.
        var is_type_only_sig = false
        var has_self_param   = false
        for var i: usize = 0; i < fd->params.size(); ++i {
            if fd->params[i]->unname {
                is_type_only_sig = true
            }

            if fd->params[i]->is_self {
                has_self_param = true
                // `const self` -> const method. RedeclMerge, DeclImport and
                // the printer all key on fd->is_const(); keeping that the
                // single flag means nothing downstream learns a second form.
                if fd->params[i]->is_const {
                    fd->modifiers |= Declarations::FnModifier::IsConst
                }
            }
        }

        // `self` is a method receiver: legal only inside a type body or on an
        // out-of-line method definition (`fn Class::m(self)`), never in a free
        // function.
        if has_self_param && !in_type_scope && !fd->is_out_of_line() {
            self.dyn()->diag->report(
                DiagID::S047E,
                start.start,
                "the `self` receiver is only allowed on a method; a free "
                "function cannot take `self`",
            ).first(start)->emit()
        }

        if has_self_param {
            self._refuse_dispatch_pairs(lead)
        }

        // function modifiers: volatile unsafe eval async final panic inline
        // (a trailing `const` is diagnosed there; it is spelled `const self`)
        self._parse_fn_modifiers(fd)

        // return type
        // `->` may start a continuation line under the signature. Nothing
        // else begins with `->`, so the newline in front of it never ends a
        // declaration; without the peek the arrow parsed on its own line only
        // when the `)` before it happened to be consumed under newline
        // suppression (a list ending in a typed parameter), and `fn f()` or
        // `fn m(self)` with it was S048E in a type body and S052E outside.
        if self.dyn()->_skip_nl_if_next(TokenKind::OpArrow) {
            self.dyn()->advance(T::SkipNL::After) // consume `->`
            if self.dyn()->check(TokenKind::OpExclaim) {
                fd->is_noreturn = true
                self.dyn()->advance() // consume `!`
            } else {
                var rty: *Type? = self.dyn()->parse_type()
                if rty != &null && !is_recovery(rty) {
                    fd->return_type = rty
                }
            }
        }

        // optional `requires <expr>` constraint
        var req: *Expr? = self._parse_requires_clause()
        if req != &null {
            fd->requires_clause = req
        }

        // optional `where <expr>` runtime-dispatch guard (functions only).
        // Comes after requires: `fn f(...) -> T requires <ct> where <rt> { }`.
        // where.mdx writes it on its own line under the head, the way
        // `requires` may sit; `where` cannot begin a declaration or a
        // statement, so the newline in front of it never ends anything.
        if self.dyn()->_skip_nl_if_next(TokenKind::KwWhere) {
            var wh = self._cur_range()
            self.dyn()->advance(T::SkipNL::After)
            var wex: *Expr? = self.dyn()->parse_guard_expr()
            if wex != &null && !is_recovery(wex) {
                fd->where_clause = wex
            } else if wex == &null {
                self.dyn()->diag->report(
                    DiagID::S052E,
                    wh.start,
                    "expected a condition after 'where'",
                ).first(wh)->emit()
            }
        }

        self._parse_shape_clause(fd)

        // body: a `{` on a later line opens it, so a declaration without one
        // cannot be followed by a bare block
        self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace)
        self._parse_fn_body(fd)

        // type-only signatures are forward declarations: reject any body.
        if is_type_only_sig && fd->body_kind != Declarations::FnBodyKind::None {
            self.dyn()->diag->report(
                DiagID::S047E,
                start.start,
                "a function signature with type-only (unnamed) parameters is a "
                "forward declaration and cannot have a body; name the parameters "
                "to give it one",
            ).first(start)->emit()
        }

        // a type-only signature is a forward declaration; never mark it as the
        // definition (even on the errored with-a-body path above) so it cannot
        // poison the redeclaration chain.
        if fd->body_kind != Declarations::FnBodyKind::None && !is_type_only_sig {
            fd->mark_definition()
        }

        fd->range = start | self.dyn()->prev().range
        self.dyn()->exit_scope()
        self.dyn()->exit_depth()
        return fd
    }

    /// parses the `Class::` (or `Class::Inner::`) qualifier path of an
    /// out-of-line definition, leaving the cursor on the final segment.
    ///
    /// ### Returns
    /// a ChainExpr representing the qualifier path.
    priv fn _parse_qualified_fn_name(self,
                                     first:     Token,
                                     head_args: *llvm::SmallVector<ChainType::GenericArg, 4>) -> *Expr {
        var start = first.range
        var base  = NamedIdentExpr::create(self.dyn()->ctx, first.range, first)
        base->generic_args.from_buf(
            head_args->data(),
            head_args->size(),
            self.dyn()->ctx,
        )

        var ce = ChainExpr::create(self.dyn()->ctx, start, base)
        var steps: llvm::SmallVector<ChainExpr::Step, 4>

        // we are sitting on the first `::`
        while self.dyn()->check(TokenKind::OpColonColon) {
            self.dyn()->advance() // consume `::`
            // the trailing segment is the method name: an identifier with
            // neither `::` nor `<...>::` after it. Cursor stays on it for
            // the caller.
            if self.dyn()->check_is_ident()
                && !self.dyn()->check_peek(TokenKind::OpColonColon)
                && !self._generic_segment_ahead() {
                break
            }

            if !self.dyn()->check_is_ident() {
                break
            }

            var seg_tok = self.dyn()->current()
            var step    = ChainExpr::Step{}
            step.name = NamedIdentExpr::create(
                self.dyn()->ctx,
                seg_tok.range,
                seg_tok,
            )

            step.range         = seg_tok.range
            step.access_kind   = ChainExpr::AccessKind::ColonColon
            step.resolved_type = &null
            step.resolved_decl = &null
            self.dyn()->advance() // consume the segment identifier

            // `Outer::Inner<U>::m`: _generic_segment_ahead already saw
            // these args close with `::` after them
            if self.dyn()->check(TokenKind::OpLess) {
                var seg_args: llvm::SmallVector<ChainType::GenericArg, 4>
                if self.dyn()->try_generic_args(&seg_args, true) {
                    step.generic_args.from_buf(
                        seg_args.data(),
                        seg_args.size(),
                        self.dyn()->ctx,
                    )

                    step.range = seg_tok.range | self.dyn()->prev().range
                }
            }

            steps.push_back(step)
        }

        ce->steps.from_buf(steps.data(), steps.size(), self.dyn()->ctx)
        ce->range = start | self.dyn()->prev().range
        return ce
    }

    /// true when the identifier at the cursor is a qualifier segment
    /// carrying generic args (`Inner<U>::`), not the method name
    /// (`get<i32>(` is a specialization pattern). Never moves the cursor.
    priv fn _generic_segment_ahead(self) -> bool {
        if !self.dyn()->check_peek(TokenKind::OpLess) {
            return false
        }

        type ASTTentativeGuard = T::TentativeGuard
        var t = ASTTentativeGuard(self.dyn()) // never committed: always rolls back

        self.dyn()->advance() // the identifier
        var args: llvm::SmallVector<ChainType::GenericArg, 4>
        return self.dyn()->try_generic_args(&args, true)
    }

    /// `fn <T> Box<T>::get`: a param that some qualifier arg names
    /// re-declares the class's own, so it moves to `fd->owner_params`; the
    /// rest stay on the method, renumbered. Names only: whether they are the
    /// class's params in the class's order needs the class, which is N's
    /// (_check_owner_args).
    priv fn _split_owner_params(self,
                                fd:      *Declarations::FunctionDecl,
                                qual:    *ChainExpr,
                                gparams: *llvm::SmallVector<*Declarations::GenericParamDecl, 2>) {
        if gparams->empty() {
            return
        }

        // the head is the NamedIdentExpr _parse_qualified_fn_name made
        var head = cast<NamedIdentExpr>(unwrap!(qual->base))
        var owner: llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var own:   llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        for var i: usize = 0; i < ((gparams->size()) as usize); ++i {
            var *gp = (*gparams)[i]
            if is_null_addr(gp) {
                continue
            }

            var named = self._args_name_param(head->generic_args, gp)
            for var j: usize = 0; !named && j < qual->steps.size(); ++j {
                var *st = qual->steps.get(j)
                named = self._args_name_param(st->generic_args, gp)
            }

            if named {
                owner.push_back(gp)
            } else {
                gp->index = (own.size() as u32)
                own.push_back(gp)
            }
        }

        if owner.empty() {
            return
        }

        fd->owner_params.from_buf(owner.data(), owner.size(), self.dyn()->ctx)
        fd->generic_params.from_buf(own.data(), own.size(), self.dyn()->ctx)
    }

    /// true when one of `args` is the bare name of `gp` (`T` in `Box<T>`).
    priv fn _args_name_param(self,
                             args: FrozenList<ChainType::GenericArg>,
                             gp:   *Declarations::GenericParamDecl) -> bool {
        var want = self.dyn()->ctx->get_spelling(gp->name)
        for var i: usize = 0; i < args.size(); ++i {
            var *a = args.get(i)
            if !isa<ChainType>(a->ty) {
                continue
            }

            var bare: *NamedIdentExpr? = cast<ChainType>(a->ty)->bare_name()
            if bare == &null {
                continue
            }

            var tok = unwrap!(bare)->name
            if self.dyn()->ctx->get_spelling(tok) == want {
                return true
            }
        }

        return false
    }

    /// S071E: `const x: const T`, a `what` ("parameter",
    /// "binding") already 'const' with a second 'const' on its type
    /// `ty`. The second one is at fault and the fix-it removes it.
    priv fn _report_second_const(self, ty: *Type, const what: string) {
        var c_range = self.dyn()->top_const_range(ty)
        self.dyn()->diag->report(
            DiagID::S071E,
            c_range.start,
            f"the {what} is already 'const'; a second 'const' on its type is not allowed",
        ).first(c_range)->remove(c_range, "remove the second 'const'")->emit()
    }

    /// parses a parameter list `( param (',' param)* )`.
    /// Grammar:  param := 'self' | '...'? name ':' type ('=' expr)?
    ///
    /// ### Returns
    /// true if a trailing variadic pack `...name: T` was seen.
    /// `xs...: T` / `xs..: T`: a parameter name followed by a pack marker
    /// and the `:`. Lookahead only; the cursor does not move.
    priv fn _name_then_pack_marker(self) -> bool {
        if !self.dyn()->check(TokenKind::LitIdentifier)
            || !(self.dyn()->check_peek(TokenKind::OpEllipsis)
                || self.dyn()->check_peek(TokenKind::OpRange)) {
            return false
        }

        var cp = self.dyn()->tentative_begin()
        self.dyn()->advance() // the name
        self.dyn()->advance() // the marker
        var ok = self.dyn()->check(TokenKind::OpColon)
        self.dyn()->tentative_rollback(cp)
        return ok
    }

    priv fn _parse_param_list(self,
                              @inout out: llvm::SmallVector<*Declarations::ParamDecl, 4>) -> bool {
        var lparen_tok = self.dyn()->current() // kept whole: expansion-aware diags below need the token, not just the range
        var lparen     = lparen_tok.range
        self.dyn()->advance(T::SkipNL::After) // consume `(`

        // a parameter list is bracket-delimited, so newlines inside it are
        // never significant - the closing `)` is the terminator, not the line
        // break. Suppress them for the whole list so signatures may wrap:
        //     fn create(
        //         ctx: *ASTContext,
        //         range: SourceRange
        //     ) -> *Expr
        self.dyn()->nl_push()

        var variadic     = false
        var idx:     u32 = 0

        // a parameter list is either all-named (`name: T`, the ordinary form,
        // which may carry a body) or all type-only (`T`, a forward-declaration
        // signature with no body). these track the two so a mixed list errors.
        var saw_named   = false
        var saw_unnamed = false

        if self.dyn()->check(TokenKind::OpRParen) {
            self.dyn()->nl_pop()
            self.dyn()->advance() // consume `)`
            return false
        }

        while !self.dyn()->is_eof() {
            // `self`. The receiver is neutral w.r.t. the named/type-only split:
            // it is compatible with both a named method (`fn m(self, x: T)`) and
            // a type-only member forward declaration (`fn m(self, T)`), so it
            // sets neither saw_named nor saw_unnamed. (Whether `self` is allowed
            // at all here is a placement check in `_parse_function`.)
            // `const self` is the only spelling of a const method: the
            // qualifier belongs to the receiver it actually constrains, not
            // to a trailing slot after `)` (that form is rejected in
            // `_parse_fn_modifiers`). `_parse_function` lifts it onto
            // FnModifier::IsConst so Sema keeps one source of truth.
            // Passing mode. Written either side of `const` (`@inout x: T`,
            // `const @move x: T`); the second spot is taken in the const probe
            // below. Taken here, first, so the `self` check sees it as well.
            // Never through the attribute parser: inside a parameter list
            // `@move` is a mode, never the transfer-ctor attribute.
            var p_mode       = self.dyn()->_peek_mode()
            var p_mode_range = SourceRange::invalid()
            if p_mode != ParamMode::Value {
                p_mode_range = self.dyn()->_consume_mode()
            }

            var self_const = false
            var self_start = self._cur_range()
            if self.dyn()->check(TokenKind::KwConst) && self.dyn()->check_peek(TokenKind::KwSelf) {
                self_const = true
                self.dyn()->advance() // consume `const`
            } else if self.dyn()->check(TokenKind::KwConst)
                && self.dyn()->check_peek(TokenKind::OpAt) {
                // `const @inout self`: the mode sits between `const` and
                // `self`, three tokens along, so probe. A hit falls into the
                // `self` path below and draws the same receiver error as
                // `@inout self`; a miss rolls back for the named-param probe.
                var sprobe = self.dyn()->tentative_begin()
                self.dyn()->advance() // consume `const`
                var sm       = self.dyn()->_peek_mode()
                var sm_range = SourceRange::invalid()
                if sm != ParamMode::Value {
                    sm_range = self.dyn()->_consume_mode()
                }

                if sm != ParamMode::Value && self.dyn()->check(TokenKind::KwSelf) {
                    self.dyn()->tentative_commit(sprobe)
                    self_const = true
                    if p_mode == ParamMode::Value {
                        p_mode       = sm
                        p_mode_range = sm_range
                    }
                } else {
                    self.dyn()->tentative_rollback(sprobe)
                }
            }

            if self.dyn()->check(TokenKind::KwSelf) {
                var s_tok = self.dyn()->current()
                self.dyn()->advance()
                // Reported and dropped: ParamDecl::mode is never set on `self`.
                if p_mode != ParamMode::Value {
                    self.dyn()->diag->report(
                        DiagID::S069E,
                        p_mode_range.start,
                        "'self' takes no passing mode; the receiver is already passed "
                        "by reference, and its mutability is written 'const self'",
                    ).first(p_mode_range)->emit()
                }

                var pd = Declarations::ParamDecl::create_self(
                    self.dyn()->ctx,
                    self_start | s_tok.range,
                    s_tok,
                )

                pd->is_const = self_const
                pd->index    = idx
                out.push_back(pd)
                ++idx
                if self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance(T::SkipNL::After)
                    continue
                }

                break
            }

            // The pack marker. `const ...s: T` and `...s: T` are both accepted
            // and mean the same thing; the qualifier comes FIRST, so the probe
            // below also has to accept `const` followed by `...`. Marked here
            // when the `...` leads; the const probe marks the other order.
            var p_start = self._cur_range()
            var p_pack  = false
            /// `...const s: T`: diagnosed below, but the `const` is consumed
            /// and kept, so it still reaches the ParamDecl.
            var p_const_pre = false
            // a pack marker spelled wrong (`..xs: T`, `xs...: T`, `xs: ...T`,
            // `xs: T...` and their `..` forms): reported once the name is
            // known, and the parameter read as `...xs: T`
            var p_has_slip = false
            var p_slip     = Token()
            if self.dyn()->check(TokenKind::OpRange)
                && self.dyn()->check_peek(TokenKind::LitIdentifier) {
                p_pack     = true
                p_has_slip = true
                p_slip     = self.dyn()->current()
                self.dyn()->advance() // consume `..`
            } else if self.dyn()->check(TokenKind::OpEllipsis) {
                p_pack = true
                self.dyn()->advance() // consume `...`
                // `...const s: T`: the marker is where the qualifier belongs.
                // Diagnosed, then the `const` is CONSUMED and kept, so the
                // parameter stays usable for everything downstream instead of
                // cascading into "expected type".
                if self.dyn()->check(TokenKind::KwConst) {
                    var c_tok = self.dyn()->current()
                    self.dyn()->diag->report(
                        DiagID::S067E,
                        c_tok.range.start,
                        "qualifiers precede the pack marker: write 'const ...s'",
                    ).first(c_tok.range)->emit()
                    self.dyn()->advance() // consume `const`
                    p_const_pre = true
                }
            }

            // Disambiguate a named param (`name: T`) from a bare type-only
            // param (`T`). A name is an identifier immediately followed by `:`
            // (but not `::`, which begins a scoped type path). Anything else
            // (a leading `*`, `[` or `(`, a scoped name, a bare type name) is a
            // type-only parameter, i.e. a forward-declaration signature
            // (`fn foo(i32, f64)`, the equivalent of C's `void foo(int, double)`).
            // optional `const` on a parameter. Two shapes stay distinct:
            //     const start: Source   -> named param, const binding
            //     const Source          -> type-only param, const type
            // Both open `const` + identifier, so the discriminator is the `:`
            // two tokens along. Probe for the named shape; on a miss roll back
            // so the `const` is left for parse_type to fold into the type.
            var p_const = p_const_pre
            if !p_pack && self.dyn()->check(TokenKind::KwConst) {
                var probe = self.dyn()->tentative_begin()
                self.dyn()->advance() // consume `const`
                // `const @mode x: T`, the other order of `@mode const x: T`.
                // Inside the probe: a rollback un-consumes it with the const.
                var c_mode       = self.dyn()->_peek_mode()
                var c_mode_range = SourceRange::invalid()
                if c_mode != ParamMode::Value {
                    c_mode_range = self.dyn()->_consume_mode()
                }

                // `const ...s: T`: the canonical pack spelling. Consumed here
                // so the named-shape test below sees `s :` as usual.
                var c_pack = false
                if self.dyn()->check(TokenKind::OpEllipsis) {
                    c_pack = true
                    self.dyn()->advance()
                }

                // `const ...T` with no name is a pack too, and its `const` the
                // binding's; rolled back, the `...` would reach parse_type
                // and read as a misspelled expansion. `const xs...: T` keeps
                // its `const` for the slip below.
                if c_pack
                    || self.dyn()->check(TokenKind::LitIdentifier)
                        && self.dyn()->check_peek(TokenKind::OpColon)
                        && !self.dyn()->check_peek(TokenKind::OpColonColon)
                    || self._name_then_pack_marker() {
                    self.dyn()->tentative_commit(probe)
                    p_const = true
                    if c_pack {
                        p_pack = true
                    }

                    if c_mode != ParamMode::Value && p_mode == ParamMode::Value {
                        p_mode       = c_mode
                        p_mode_range = c_mode_range
                    }
                } else {
                    self.dyn()->tentative_rollback(probe)
                }
            }

            var is_named = self.dyn()->check(TokenKind::LitIdentifier)
                && self.dyn()->check_peek(TokenKind::OpColon)
                && !self.dyn()->check_peek(TokenKind::OpColonColon)

            var name_slip = !is_named && !p_pack && self._name_then_pack_marker()

            var pname = Token()
            if is_named || name_slip {
                is_named  = true
                saw_named = true
                pname     = self.dyn()->current()
                self.dyn()->advance() // consume name
                if name_slip { // `xs...: T` / `xs..: T`
                    p_pack     = true
                    p_has_slip = true
                    p_slip     = self.dyn()->current()
                    self.dyn()->advance()
                }

                self.dyn()->advance(T::SkipNL::After) // consume `:`
            } else {
                saw_unnamed = true
            }

            // `xs: ...T` / `xs: ..T`
            if is_named
                && !p_pack
                && (self.dyn()->check(TokenKind::OpEllipsis)
                    || self.dyn()->check(TokenKind::OpRange)
                        && self.dyn()->check_peek(TokenKind::LitIdentifier)) {
                p_pack     = true
                p_has_slip = true
                p_slip     = self.dyn()->current()
                self.dyn()->advance()
            }

            // Prevent parse_type from consuming delimiters on error
            if self.dyn()->check(TokenKind::OpComma) || self.dyn()->check(TokenKind::OpRParen) {
                self.dyn()->report_tok(
                    DiagID::S053E,
                    self.dyn()->current_ptr(),
                    "expected type",
                )

                if self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance(T::SkipNL::After)
                    continue
                }

                break
            }

            var pty: *Type? = self.dyn()->parse_type()
            if pty == &null || is_recovery(pty) {
                self._sync_decl(Self::DeclSyncCtx::Params)
                if self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance(T::SkipNL::After)
                    continue
                }

                break
            }

            // `xs: T...` / `xs: T..`: an ordinary parameter cannot be a pack,
            // so the expansion is the declaration's `...` on the wrong side
            if is_named && !p_pack {
                if isa<PackExpansionType>(pty) && self.dyn()->prev().kind == TokenKind::OpEllipsis {
                    p_pack     = true
                    p_has_slip = true
                    p_slip     = self.dyn()->prev()
                    pty        = cast<PackExpansionType>(pty)->pattern
                } else if self.dyn()->check(TokenKind::OpRange)
                    && (self.dyn()->check_peek(TokenKind::OpComma)
                        || self.dyn()->check_peek(TokenKind::OpRParen)
                        || self.dyn()->check_peek(TokenKind::OpEqual)) {
                    p_pack     = true
                    p_has_slip = true
                    p_slip     = self.dyn()->current()
                    self.dyn()->advance() // consume `..`
                }
            }

            if p_has_slip {
                var want    = p_slip.range.start  // `..xs: T`: only the spelling is wrong
                var subject = unwrap!(pty)->range
                if is_named {
                    subject = pname.range
                    if p_slip.range.start.raw() > pname.range.start.raw() {
                        want = pname.range.start
                    }
                }

                self.dyn()->report_pack_slip(p_slip, want, subject, true)
            }

            var pd = Declarations::ParamDecl::create(
                self.dyn()->ctx,
                p_start | self.dyn()->prev().range,
                pname,
                pty,
                idx,
                !is_named,
            )

            pd->is_const   = p_const
            pd->mode       = p_mode
            pd->mode_range = p_mode_range

            // A second pack has no rule that could decide where the first one
            // stops. Diagnosed, and NOT marked: the list keeps exactly one
            // pack so placement downstream stays well-defined.
            if p_pack && variadic {
                self.dyn()->diag->report(
                    DiagID::S068E,
                    p_start.start,
                    "only one pack parameter is allowed; the first pack takes every remaining positional argument",
                ).first(p_start)->emit()
            } else if p_pack {
                pd->is_pack = true
                variadic    = true
            }

            // `const` with a mode contradicts it. Reported at the mode, and the
            // mode KEPT: the decl stays usable for everything downstream.
            if p_const && p_mode != ParamMode::Value {
                var cmsg = "'const' cannot be combined with " + LangAttrs::quoted(
                    LangAttrs::param_move(),
                )

                if p_mode == ParamMode::Inout {
                    var q = LangAttrs::quoted(LangAttrs::param_inout())
                    cmsg = "'const' and " + q + " contradict: an " + q + " parameter is a mutable borrow; a read-only borrow is 'const x: T'"
                }

                self.dyn()->diag->report(
                    DiagID::S070E,
                    p_mode_range.start,
                    cmsg.copy(),
                ).first(p_mode_range)->emit()
            }

            // `x: const T` on a NAMED parameter is `const x: T` spelled on the
            // type: identical in meaning, harder to read. Same warning as
            // `var x: const T`. An unnamed parameter has no binding to move
            // the const onto, so it is left alone.
            if is_named && !p_const && pty->is_const() {
                var c_range = self.dyn()->top_const_range(pty)
                var b = self.dyn()->diag->report(
                    DiagID::S071W,
                    c_range.start,
                    "'const' on the type of a parameter is hard to read; declare the parameter 'const' instead",
                )

                b.first(c_range)
                b.insert(
                    pname.range.start,
                    "const ",
                    "make the parameter 'const'",
                )

                b.remove(c_range, "and drop it from the type")
                b.emit()
            } else if is_named && p_const && pty->is_const() {
                // `const x: const T`: the same rule as a variable, a hard error
                // on the second const.
                self._report_second_const(pty, "parameter")
            }

            // default value
            if self.dyn()->check(TokenKind::OpEqual) {
                self.dyn()->advance(T::SkipNL::After) // consume `=`
                var dv: *Expr? = self.dyn()->parse_expr(
                    self.dyn()->stop_on(T::ExprStopKind::StopComma),
                )

                if dv != &null && !is_recovery(dv) {
                    pd->default_val = dv
                }
            }

            // bind named params in the function scope for body lookups.
            // type-only params have no name to bind.
            if is_named {
                self.dyn()->scope.bind(
                    self.dyn()->ctx->get_spelling(pname),
                    pd,
                    pname.range,
                )
            }

            out.push_back(pd)
            ++idx

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                if self.dyn()->check(TokenKind::OpRParen) { // trailing comma
                    break
                }

                continue
            }

            break
        }

        if self.dyn()->check(TokenKind::OpRParen) {
            self.dyn()->advance()
        } else {
            self.dyn()->report_tok(
                DiagID::S047E,
                &lparen_tok,
                "expected ')' to close the parameter list",
            )

            // Only synchronize to TopLevel if we are not at a capture list or body block
            if !self.dyn()->check(TokenKind::OpPipe)
                && !self.dyn()->check(TokenKind::OpPipePipe)
                && !self.dyn()->check(TokenKind::OpLBrace) {
                self._sync_decl(Self::DeclSyncCtx::TopLevel)
            }
        }

        // a list may be all-named or all type-only, never a mix: type-only
        // params name no binding for a body to refer to.
        if saw_named && saw_unnamed {
            self.dyn()->report_tok(
                DiagID::S047E,
                &lparen_tok,
                "cannot mix named parameters (`name: T`) and type-only "
                "parameters (`T`) in one signature; a type-only signature is a "
                "bodyless forward declaration",
            )
        }

        self.dyn()->nl_pop()
        return variadic
    }

    /// Parses the capture list for a closure, supporting value, pointer, and const pointer captures.
    ///
    /// Implements the grammar:
    ///   '|' capture (',' capture)* '|'
    ///   capture := 'const'? '*'? identifier | '*'
    ///
    /// ### Returns
    /// true only for a list SPELLED empty (`| |`). An entry that
    /// failed to parse (S047E) also leaves `out` empty, and keying
    /// "captures nothing" on the count read `|3|` as `||`: the
    /// closure then drew a follow-on "not captured" error for every
    /// free name after the syntax error.
    priv fn _parse_capture_list(self,
                                @inout out: llvm::SmallVector<ClosureExpr::Capture, 4>) -> bool {
        self.dyn()->advance(T::SkipNL::After) // consume opening `|`

        // empty capture list `| |`
        if self.dyn()->check(TokenKind::OpPipe) {
            self.dyn()->advance() // consume closing `|`
            return true
        }

        // first capture, handled separately to avoid comma-before-first logic
        {
            var p_start        = self._cur_range()
            var is_const: bool = false

            if self.dyn()->check(TokenKind::KwConst) {
                is_const = true
                self.dyn()->advance() // consume `const`

                // Recovery: check that 'const' is followed by a valid next token
                if !self.dyn()->check(TokenKind::OpStar) && !self.dyn()->check_is_ident() {
                    self.dyn()->report_tok(
                        DiagID::S047E,
                        self.dyn()->current_ptr(),
                        "expected '*' or identifier after 'const' in capture list",
                    )

                    self._sync_decl_progress(Self::DeclSyncCtx::Params)
                }
            }

            if self.dyn()->check(TokenKind::OpStar) {
                var star_range = self._cur_range()
                self.dyn()->advance() // consume `*`

                // `|*|` or `|const *|`, all-by-ptr sentinel, no named capture
                if self.dyn()->check(TokenKind::OpPipe) {
                    self.dyn()->advance() // consume `|`
                    var capture = ClosureExpr::Capture()
                    capture.name     = &null
                    capture.by_ptr   = true
                    capture.is_const = is_const
                    out.push_back(capture)
                    return false
                }

                if !self.dyn()->check_is_ident() {
                    self.dyn()->diag->report(
                        DiagID::S047E,
                        star_range.start,
                        "expected capture name after '*'",
                    ).first(star_range)->emit()
                    self._sync_decl_progress(Self::DeclSyncCtx::Params)
                    // fall through to closing `|` check
                } else {
                    var cname = self.dyn()->current()
                    self.dyn()->advance()
                    var capture = ClosureExpr::Capture()
                    capture.name = NamedIdentExpr::create(
                        self.dyn()->ctx,
                        p_start | cname.range,
                        cname,
                    )

                    capture.by_ptr   = true
                    capture.is_const = is_const
                    out.push_back(capture)
                }
            } else if self.dyn()->check(TokenKind::LitIdentifier)
                || self.dyn()->check(TokenKind::KwSelf) {
                // `self` names the receiver: spelled as a `self`
                // expression is, a NamedIdentExpr on the keyword, so it
                // resolves to the receiver ParamDecl and ClosureCaptures
                // gives it the receiver mode whatever the list says.
                var cname = self.dyn()->current()
                self.dyn()->advance()
                var capture = ClosureExpr::Capture()
                capture.name = NamedIdentExpr::create(
                    self.dyn()->ctx,
                    p_start | cname.range,
                    cname,
                )

                capture.by_ptr   = false
                capture.is_const = is_const
                out.push_back(capture)
            } else {
                self.dyn()->diag->report(
                    DiagID::S047E,
                    p_start.start,
                    "expected capture name or '*' in capture list",
                ).first(p_start)->emit()
                self._sync_decl_progress(Self::DeclSyncCtx::Params)
            }

            // after first capture: comma continues, pipe or nothing closes
            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                if self.dyn()->check(TokenKind::OpPipe) {
                    self.dyn()->advance() // handle trailing comma before closing `|`
                    return false
                }
            } else {
                if self.dyn()->check(TokenKind::OpPipe) {
                    self.dyn()->advance()
                }

                return false
            }
        }

        // remaining captures
        while !self.dyn()->is_eof() {
            var p_start        = self._cur_range()
            var is_const: bool = false
            var by_ptr:   bool = false

            if self.dyn()->check(TokenKind::KwConst) {
                //TODO recovery incase of anything other than const here
                is_const = true
                self.dyn()->advance() // consume `const`

                // Recovery: check that a valid structural capture token follows
                if !self.dyn()->check(TokenKind::OpStar) && !self.dyn()->check_is_ident() {
                    self.dyn()->report_tok(
                        DiagID::S047E,
                        self.dyn()->current_ptr(),
                        "expected '*' or identifier after 'const' in capture list",
                    )

                    self._sync_decl(Self::DeclSyncCtx::Params)
                    if self.dyn()->check(TokenKind::OpComma) {
                        self.dyn()->advance(T::SkipNL::After)
                        continue
                    }

                    break
                }
            }

            if self.dyn()->check(TokenKind::OpStar) {
                by_ptr = true
                self.dyn()->advance() // consume `*`
            }

            if !self.dyn()->check_is_ident() && !self.dyn()->check(TokenKind::KwSelf) {
                self.dyn()->diag->report(
                    DiagID::S047E,
                    p_start.start,
                    "expected capture name",
                ).first(p_start)->emit()
                self._sync_decl(Self::DeclSyncCtx::Params)
                if self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance(T::SkipNL::After)
                    continue
                }

                break
            }

            var cname = self.dyn()->current()
            self.dyn()->advance()

            var capture = ClosureExpr::Capture()
            capture.name = NamedIdentExpr::create(
                self.dyn()->ctx,
                p_start | cname.range,
                cname,
            )

            capture.by_ptr   = by_ptr
            capture.is_const = is_const
            out.push_back(capture)

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                if self.dyn()->check(TokenKind::OpPipe) { // trailing comma
                    break
                }

                continue
            }

            break
        }

        if self.dyn()->check(TokenKind::OpPipe) {
            self.dyn()->advance() // consume closing `|`
        } else {
            self.dyn()->report_tok(
                DiagID::S047E,
                self.dyn()->current_ptr(),
                "expected '|' to close the capture list",
            )

            self._sync_decl(Self::DeclSyncCtx::TopLevel)
        }

        return false
    }

    priv fn _sync_to_closure_milestone(self) {
        var depth: i32 = 0
        while !self.dyn()->is_eof() {
            var k = self.dyn()->ig_kind()
            if k == TokenKind::OpLParen || k == TokenKind::OpLSquare || k == TokenKind::OpLBrace {
                ++depth
            } else if k == TokenKind::OpRParen
                || k == TokenKind::OpRSquare
                || k == TokenKind::OpRBrace {
                if depth > 0 {
                    --depth
                }
            } else if depth == 0 {
                if k == TokenKind::OpPipe
                    || k == TokenKind::OpArrow
                    || k == TokenKind::OpEqual
                    || self._is_closure_modifier(k) {
                    return
                }
            }

            self.dyn()->advance()
        }
    }

    priv fn _is_closure_modifier(self, k: TokenKind) -> bool {
        return k == TokenKind::KwPanic
            || k == TokenKind::KwVolatile
            || k == TokenKind::KwAsync
            || k == TokenKind::KwConst
            || k == TokenKind::KwUnsafe
            || k == TokenKind::KwEval
            || k == TokenKind::KwFinal
            || k == TokenKind::KwInline
            || k == TokenKind::KwVirtual
            || k == TokenKind::KwOverride
    }

    /// parses trailing function modifiers into fd->modifiers.
    ///
    /// a modifier sits on the line of what it follows. A keyword
    /// that starts a line opens the next declaration: after a
    /// signature with no body, `eval if`, `eval N: T`, `inline fn`
    /// or `const x` on the following line is not this function's.
    priv fn _parse_fn_modifiers(self, fd: *Declarations::FunctionDecl) {
        while !self.dyn()->starts_line() {
            if self.dyn()->check(TokenKind::KwConst) {
                self._reject_trailing_const(fd)
            } else if self.dyn()->check(TokenKind::KwVolatile) {
                fd->modifiers |= Declarations::FnModifier::IsVolatile
                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwUnsafe) {
                fd->modifiers |= Declarations::FnModifier::IsUnsafe
                fd->unsafe_at = self._cur_range()
                self.dyn()->note_unsafe(
                    unsafe (fd as usize),
                    fd->unsafe_at,
                    self.dyn()->spelled_range(self.dyn()->current_ptr()),
                )

                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwEval) {
                fd->modifiers |= Declarations::FnModifier::IsEval
                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwAsync) {
                fd->modifiers |= Declarations::FnModifier::IsAsync
                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwFinal) {
                fd->modifiers |= Declarations::FnModifier::IsFinal
                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwPanic) {
                fd->modifiers |= Declarations::FnModifier::IsPanic
                var pk = self._cur_range()
                self.dyn()->advance()
                // `panic(E1, E2)`: the declared set (TypeParse::parse_panic_set
                // has the disambiguation rule).
                if self.dyn()->check(TokenKind::OpLParen) {
                    var pset: llvm::SmallVector<*Type, 4>
                    self.dyn()->parse_panic_set(&pset)
                    fd->panic_set.from_buf(
                        pset.data(),
                        pset.size(),
                        self.dyn()->ctx,
                    )
                }

                // The specifier as written, its set included: what a fix-it
                // removes or rewrites.
                fd->panic_range = pk | self._prev_range()
            } else if self.dyn()->check(TokenKind::KwInline) {
                fd->modifiers |= Declarations::FnModifier::IsInline
                self.dyn()->advance()
            } else {
                break
            }
        }
    }

    /// Two of `static`, `virtual` and `override` on a method that takes
    /// `self`: they exclude each other. `static` goes, since `self` says
    /// the method has an object, and `virtual` goes beside `override`
    priv fn _refuse_dispatch_pairs(self, lead: *Self::LeadMods) {
        if lead->virtual_range.is_valid() && lead->abi == Declarations::AbiKind::Override {
            var v = self.dyn()->diag->report(
                DiagID::SC375E,
                lead->virtual_range.start,
                "a method cannot be both 'virtual' and 'override'; one that overrides is virtual already",
            )

            v.first(lead->virtual_range)
            v.remove(lead->virtual_range, "remove 'virtual'")
            self.dyn()->emit_repaired(&v)
        }

        if !lead->static_range.is_valid() || lead->abi == Declarations::AbiKind::Static {
            return
        }

        var kw = if (lead->abi == Declarations::AbiKind::Virtual) => ("virtual") else => "override"
        var b = self.dyn()->diag->report(
            DiagID::SC375E,
            lead->static_range.start,
            f"a method cannot be both 'static' and '{kw}'; one that takes 'self' is not 'static'",
        )

        b.first(lead->static_range)
        b.remove(lead->static_range, "remove 'static'")
        self.dyn()->emit_repaired(&b)
    }

    /// diagnoses the C++-style trailing `fn f(self) const` and consumes it.
    ///
    /// the const belongs on the receiver: `fn f(const self)`. Recovery
    /// still marks the method (and its receiver) const, so a decl
    /// paired with a `const self` definition does not cascade into a
    /// const-disagreement error on top of this one.
    priv fn _reject_trailing_const(self, fd: *Declarations::FunctionDecl) {
        var c_range = self._cur_range()
        self.dyn()->advance() // consume `const`

        var recv: *Declarations::ParamDecl? = null
        for var i: usize = 0; i < fd->params.size(); ++i {
            if fd->params[i]->is_self {
                recv = fd->params[i]
                break
            }
        }

        if recv == &null {
            // `fn f(x: f64) const -> f64`: a function that reads only its
            // inputs (FunctionDecl::is_const_fn). A method has no such form:
            // `const self` is its promise, and a static one has no receiver
            // to make that promise about.
            var *dc? = fd->parent_context()
            if dc != &null && dc->is_type_scope() {
                var sb = self.dyn()->diag->report(
                    DiagID::S047E,
                    c_range.start,
                    "a method cannot be const; 'const self' is how a method promises not to change its object",
                )

                sb.first(c_range)
                sb.remove(c_range, "remove the trailing 'const'")
                self.dyn()->emit_repaired(&sb)
                return
            }

            fd->is_const_fn = true
            fd->purity_at   = c_range
            return
        }

        if recv->is_const {
            var rb = self.dyn()->diag->report(
                DiagID::S047E,
                c_range.start,
                "a trailing 'const' is not valid; the receiver is already 'const self'",
            )

            rb.first(c_range)
            rb.remove(c_range, "remove the trailing 'const'")
            self.dyn()->emit_repaired(&rb)
            return
        }

        var b = self.dyn()->diag->report(
            DiagID::S047E,
            c_range.start,
            "a const method is spelled 'fn name(const self)', not with a trailing 'const'",
        )

        // strike the misplaced const in place; the one fix-it moves it onto
        // the receiver, which is not itself at fault so it gets no label.
        b.strike(c_range)
        b.insert(recv->range.start, "const ", "qualify the receiver instead")
        b.emit()

        recv->is_const = true
        fd->modifiers |= Declarations::FnModifier::IsConst
    }

    /// parses the function body, setting body_kind + body_block/expr.
    /// Grammar:  block | '=' expr | '=' ('default'|'delete'|'virtual') | <none>
    priv fn _parse_fn_body(self, fd: *Declarations::FunctionDecl) {
        // `= default` / `= delete` / `= expr`
        if self.dyn()->check(TokenKind::OpEqual) {
            var before_eq = self.dyn()->prev().range
            self.dyn()->advance(T::SkipNL::After) // consume `=`

            if self.dyn()->check(TokenKind::KwDefault) {
                self.dyn()->advance()
                fd->body_kind = Declarations::FnBodyKind::Default
                return
            }

            if self.dyn()->check(TokenKind::KwDelete) {
                self.dyn()->advance()
                fd->body_kind = Declarations::FnBodyKind::Delete
                return
            }

            // `= virtual` is not a pure-virtual spelling. A pure virtual
            // method is a `virtual fn` with no body (_mark_abstract marks
            // it), so the fix-it rewrites to that, and recovery reads the
            // method as pure virtual so the class is not also reported for
            // a missing body or a non-abstract instantiation.
            if self.dyn()->check(TokenKind::KwVirtual) {
                var vr   = self._cur_range()
                var gone = SourceRange(before_eq.end, vr.end)
                var b = self.dyn()->diag->report(
                    DiagID::S047E,
                    vr.start,
                    "'= virtual' is not a function body; a pure virtual method is a 'virtual fn' with no body",
                )

                b.first(vr)
                b.remove(gone, "remove '= virtual'")
                if fd->abi != Declarations::AbiKind::Virtual {
                    b.insert(
                        fd->range.start,
                        "virtual ",
                        "declare the method 'virtual'",
                    )
                }

                b.emit()
                self.dyn()->advance()
                fd->abi = Declarations::AbiKind::Virtual
                return
            }

            if self.dyn()->check(TokenKind::KwStatic) {
                self.dyn()->report_tok(
                    DiagID::S047E,
                    self.dyn()->current_ptr(),
                    "static functions must be declared with the 'static' modifier",
                )

                self.dyn()->advance()
                return
            }

            if self.dyn()->check(TokenKind::KwAsync) {
                self.dyn()->report_tok(
                    DiagID::S047E,
                    self.dyn()->current_ptr(),
                    "async functions must be declared with the 'async' modifier",
                )

                self.dyn()->advance()
                return
            }

            if self.dyn()->check(TokenKind::KwInline) {
                self.dyn()->report_tok(
                    DiagID::S047E,
                    self.dyn()->current_ptr(),
                    "inline functions must be declared with the 'inline' modifier",
                )

                self.dyn()->advance()
                return
            }

            if self.dyn()->check(TokenKind::KwFinal) {
                self.dyn()->report_tok(
                    DiagID::S047E,
                    self.dyn()->current_ptr(),
                    "final functions must be declared with the 'final' modifier",
                )

                self.dyn()->advance()
                return
            }

            if self.dyn()->check(TokenKind::KwPanic) {
                self.dyn()->report_tok(
                    DiagID::S047E,
                    self.dyn()->current_ptr(),
                    "panic functions must be declared with the 'panic' modifier",
                )

                self.dyn()->advance()
                return
            }

            // expression-bodied
            var e: *Expr? = self.dyn()->parse_expr()
            if e != &null && !is_recovery(e) {
                fd->body_kind = Declarations::FnBodyKind::Expr
                fd->body_expr = e
            }

            return
        }

        // block body
        if self.dyn()->check(TokenKind::OpLBrace) {
            // --check-past-syntax-errors: errors the body kept inside its own
            // braces leave the rest of the file parsed as it would have been;
            // the driver may drop the body and check the signature
            // (Driver/CompilerRecovery.k). Outermost bodies only: a nested
            // function or closure is part of the body around it.
            var open  = self.dyn()->c_idx
            var errs0 = self.dyn()->diag->error_count()
            var watch = self.dyn()->recover_bodies && self.dyn()->recover_body_depth == 0
            self.dyn()->recover_body_depth += 1
            var block = self.dyn()->parse_compound()
            self.dyn()->recover_body_depth -= 1
            fd->body_kind  = Declarations::FnBodyKind::Block
            fd->body_block = block
            var errs = self.dyn()->diag->error_count() - errs0
            if watch && errs > 0 && self.dyn()->closes_lexically(open) {
                self.dyn()->tu->recovered_bodies.push(unsafe (fd as *Decl))

                self.dyn()->tu->recovered_errors += errs
            }

            return
        }

        // no body forward declaration / FFI import.
        fd->body_kind = Declarations::FnBodyKind::None
    }

    //  Variable / field declaration

    /// reads `'unsafe'? '*'*` before a binder's name. Every binder reads it
    /// here, so a `for` header scanned as a binder takes whatever a
    /// declaration takes (`for var **it = pp; ...`). `unsafe` counts only
    /// before a star: alone it is left on the cursor.
    fn parse_pointer_shorthand(self) -> PointerShorthand {
        var sh = PointerShorthand{}
        sh.range = SourceRange::invalid()
        if self.dyn()->check(TokenKind::KwUnsafe) && self.dyn()->check_peek(TokenKind::OpStar) {
            sh.range     = self._cur_range()
            sh.is_unsafe = true
            sh.unsafe_at = self.dyn()->spelled_range(self.dyn()->current_ptr())
            self.dyn()->advance() // consume `unsafe`
        }

        while self.dyn()->check(TokenKind::OpStar) {
            if sh.depth == 0 && !sh.is_unsafe {
                sh.range = self._cur_range()
            } else {
                sh.range = sh.range | self._cur_range()
            }

            sh.depth += 1
            self.dyn()->advance() // consume `*`
        }

        return sh
    }

    /// the keywords that open a binding, read by _parse_storage_head.
    struct StorageHead {
        var storage:       Declarations::StorageClass
        var is_thread:     bool                       = false
        var const_binding: bool                       = false ///< `static const` / `thread const`: the binding itself is const.
        var saw_const:     bool                       = false ///< a `const` was read, whatever it meant (`eval const` sets nothing else).
    }

    /// reads the keywords that open a binding or a field, in either
    /// order where `const` combines with a storage keyword.
    /// Grammar:  'var'
    ///   | 'const' ( 'static' 'thread'? | 'thread' | 'eval' )?
    ///   | 'static' 'thread'? 'const'?
    ///   | 'thread' 'const'?
    ///   | 'eval' 'const'?
    ///
    /// `static const x` and `const static x` are one declaration
    /// (variables.mdx): the storage keyword says where the object
    /// lives, `const` that the binding cannot be reassigned. Both
    /// orders land on the same node: `storage` keeps the storage
    /// keyword and `const_binding` the const, so nothing after the
    /// parser can tell which was written. `eval` is const already, so
    /// `eval const` / `const eval` is plain `eval` and sets nothing.
    /// `thread` is `static` storage with `is_thread`, the shape
    /// `static thread` always had: every consumer that asks
    /// is_static() (`Type::name` lookup, nullness, the C++ spelling)
    /// is already right for it. Anything else after the keyword is
    /// left for the name check, whose S046E names the real problem.
    priv fn _parse_storage_head(self) -> Self::StorageHead {
        var first = self.dyn()->current()
        var h     = self._storage_head_core()

        // A keyword of the set still on the cursor is a combination the
        // grammar above refuses (`var thread`, `static eval`, `const const`).
        // Named here, where both keywords are known: left for the name check
        // it was S046E "expected a name", which hides the real mistake. The
        // extra keyword is dropped and the declaration parses on.
        // FIXME(diag-table): S045 is "unexpected token in parsing"; a
        // storage-class combination wants its own code.
        while self.dyn()->check(TokenKind::KwVar)
            || self.dyn()->check(TokenKind::KwConst)
            || self.dyn()->check(TokenKind::KwStatic)
            || self.dyn()->check(TokenKind::KwEval)
            || self.dyn()->check(TokenKind::KwThread) {
            var extra = self.dyn()->current()
            var msg = f"'{self.dyn()->ctx->get_spelling(first)}' cannot be combined with '{self.dyn()->ctx->get_spelling(extra)}'; a binding takes one of 'var', 'static', 'thread' or 'eval', and 'const' once"
            if self.dyn()->check(TokenKind::KwConst) && h.saw_const {
                msg = "'const' is written twice; a binding takes it once"
            }

            var b = self.dyn()->diag->report(
                DiagID::S045E,
                extra.range.start,
                msg.copy(),
            )

            b.first(extra.range)
            b.remove(extra.range, "remove it")
            self.dyn()->emit_repaired(&b)
            self.dyn()->advance() // consume the extra keyword
        }

        return h
    }

    priv fn _storage_head_core(self) -> Self::StorageHead {
        var h = Self::StorageHead{}
        h.storage       = Declarations::StorageClass::Var
        h.is_thread     = false
        h.const_binding = false
        h.saw_const     = false

        var lead_const = self.dyn()->check(TokenKind::KwConst)
        if lead_const {
            h.storage   = Declarations::StorageClass::Const
            h.saw_const = true
            self.dyn()->advance() // consume `const`
            if self.dyn()->check(TokenKind::KwStatic) || self.dyn()->check(TokenKind::KwThread) {
                h.storage       = Declarations::StorageClass::Static
                h.is_thread     = self.dyn()->check(TokenKind::KwThread)
                h.const_binding = true
                self.dyn()->advance() // consume `static` / `thread`
                if !h.is_thread && self.dyn()->check(TokenKind::KwThread) {
                    h.is_thread = true
                    self.dyn()->advance() // consume `thread` of `const static thread`
                }
            } else if self.dyn()->check(TokenKind::KwEval) {
                h.storage = Declarations::StorageClass::Eval
                self.dyn()->advance() // consume `eval`
            }

            return h
        }

        if self.dyn()->check(TokenKind::KwStatic) {
            h.storage = Declarations::StorageClass::Static
        } else if self.dyn()->check(TokenKind::KwThread) {
            h.storage   = Declarations::StorageClass::Static
            h.is_thread = true
        } else if self.dyn()->check(TokenKind::KwEval) {
            h.storage = Declarations::StorageClass::Eval
        }

        var is_var = self.dyn()->check(TokenKind::KwVar)
        self.dyn()->advance() // consume the storage keyword
        if is_var {
            return h
        }

        if h.storage == Declarations::StorageClass::Static
            && !h.is_thread
            && self.dyn()->check(TokenKind::KwThread) {
            h.is_thread = true
            self.dyn()->advance() // consume `thread` of `static thread`
        }

        if self.dyn()->check(TokenKind::KwConst) {
            if h.storage == Declarations::StorageClass::Static {
                h.const_binding = true
            }

            h.saw_const = true
            self.dyn()->advance() // consume `const`
        }

        return h
    }

    /// parses the optional initializer of a variable or a field. `default` is
    /// no expression: its range goes to `default_at` and the result is null,
    /// as for a declaration with no initializer.
    /// Grammar:  ('=' (expr | 'default'))?
    priv fn _parse_binding_init(self, @inout default_at: SourceRange) -> *Expr? {
        if !self.dyn()->check(TokenKind::OpEqual) {
            return &null
        }

        self.dyn()->advance(T::SkipNL::After) // consume `=`
        if self.dyn()->check(TokenKind::KwDefault) {
            default_at = self._cur_range()
            self.dyn()->advance()
            self._reject_default_tail()
            return &null
        }

        var init: *Expr? = self.dyn()->parse_expr()
        return if (init != &null && !is_recovery(init)) => (init) else => &null
    }

    /// `= default` takes no operator, call or braces: a token on its line that
    /// would continue an expression is reported, and the rest of the
    /// declaration skipped. A token that begins a new statement or
    /// declaration is left to it, as after any other initializer
    priv fn _reject_default_tail(self) {
        var k = self.dyn()->ig_kind()
        if !self.dyn()->at_value_expr_continuation()
            && k != TokenKind::OpColonColon
            && k != TokenKind::OpPlusPlus
            && k != TokenKind::OpMinusMinus
            && k != TokenKind::OpQuestion
            && k != TokenKind::OpEllipsis
            && k != TokenKind::OpLBrace
            && k != TokenKind::KwDefault {
            return
        }

        var r = self._cur_range()
        var b = self.dyn()->diag->report(
            DiagID::S045E,
            r.start,
            "'= default' is the whole initializer; nothing can continue it",
        )

        b.first(r)
        b.emit()
        self.dyn()->_index_skip_stmt()
    }

    /// parses a var/const/static/eval binding as a VariableDecl.
    /// Grammar:  ('var'|'const'|'static'|'eval') identifier (':' type)?
    ///     ('=' (expr | 'default'))?
    ///
    /// **Note:** destructuring (`var (a, b) = ...`) is handled by StmtParse at
    /// statement scope; this path is for plain single-name bindings,
    /// including the C-style for-loop init and namespace/local decls.
    priv fn _parse_var_decl(self) -> *Decl {
        var start = self._cur_range()

        var head    = self._parse_storage_head()
        var storage = head.storage
        self.dyn()->_reject_mode_binding() // `var @inout x`: modes are parameter-only.

        // `var *y = e`, `var **y = e`, `var unsafe *y = e`: the pointer
        // shorthand (Compiler/Spec/Nullables.md#declaration-shorthands). Before the name, so the name check
        // below sees the identifier; left unread, the `*` was S046E.
        var ptr = self.parse_pointer_shorthand()

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S046E,
                start.start,
                "expected a name after the binding keyword",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::VariableDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        var vd: *Declarations::VariableDecl = Declarations::VariableDecl::create(
            self.dyn()->ctx,
            start,
            name,
            storage,
        )

        vd->storage_kw     = start // the first binding keyword: a Sema fix-it rewrites it.
        vd->is_thread      = head.is_thread
        vd->const_binding  = head.const_binding
        vd->pointer_depth  = ptr.depth
        vd->pointer_unsafe = ptr.is_unsafe
        vd->pointer_range  = ptr.range
        self.dyn()->note_unsafe(unsafe (vd as usize), ptr.range, ptr.unsafe_at)

        // `var x? = e`: the nullable shorthand. Read before the index-mode
        // skip so both parses see the same name; left for the statement
        // parser, the `?` became an expression and S052E.
        var q_range = SourceRange()
        if self.dyn()->check(TokenKind::OpQuestion) {
            q_range = self._cur_range()
            self.dyn()->advance()
            vd->nullable_shorthand = true
        }

        // index mode: the name is all the table needs; skip type and init
        // (the init is an expression parsing it here would query the
        // half-built table).
        if self.dyn()->mode == T::ParseMode::Index {
            self.dyn()->_index_skip_stmt()
            vd->range = start | self.dyn()->prev().range
            return vd
        }

        // optional `: type`
        if self.dyn()->check(TokenKind::OpColon) {
            self.dyn()->advance(T::SkipNL::After) // consume `:`
            var ty: *Type? = self.dyn()->parse_type()
            if ty != &null && !is_recovery(ty) && vd->pointer_depth > 0 {
                // `var *y: T`. Same reasoning as `var x?: T` below: the
                // stars restate what the annotation already says, and if
                // they disagree one of them is a mistake. The annotation
                // wins (it is the explicit one); the fix-it drops the stars.
                var stars = Declarations::pointer_shorthand_spelling(
                    vd->pointer_depth,
                    vd->pointer_unsafe,
                )

                var b = self.dyn()->diag->report(
                    DiagID::S058E,
                    vd->pointer_range.start,
                    f"'{stars}{self.dyn()->ctx->get_spelling(name)}' states that the binding is a pointer, but the declaration also annotates its type; drop the '{stars}'",
                )

                b.first(vd->pointer_range)
                b.remove(vd->pointer_range, "remove the shorthand")
                self.dyn()->emit_repaired(&b)
                vd->pointer_depth  = 0
                vd->pointer_unsafe = false
            }

            if ty != &null && !is_recovery(ty) && vd->nullable_shorthand {
                // `var x?: T`. The shorthand exists to infer the type, and
                // the annotation says it outright, so one of them is a
                // mistake: refused rather than read as redundant, because
                // `var x?: i32` would otherwise mean `x: i32?` through a
                // spelling no other declaration uses. Recovered as the
                // annotation made nullable (`x: T?`, or `x: T` when T is
                // already nullable), which is what the fix-it writes.
                var already = isa<NullableType>(ty)
                var b = self.dyn()->diag->report(
                    DiagID::S058E,
                    q_range.start,
                    f"'{self.dyn()->ctx->get_spelling(name)}?' infers a nullable type, but the declaration also annotates one; write the '?' on the type",
                )

                b.first(q_range)
                b.remove(q_range, "remove the shorthand")
                if !already {
                    b.insert(
                        ty->range.end,
                        "?",
                        "make the annotated type nullable",
                    )
                }

                self.dyn()->emit_repaired(&b)
                vd->nullable_shorthand = false
                if !already {
                    ty = NullableType::create(self.dyn()->ctx, ty->range, unwrap!(ty))
                }
            }

            if ty != &null && !is_recovery(ty) {
                vd->type_ = ty
                // `var x: const T` is `const x: T`: legal and identical in
                // meaning, but the binding keyword does not say what the
                // binding is. A readability warning, not an error; the fix
                // moves the const onto the binding.
                if storage == Declarations::StorageClass::Var && ty->is_const() {
                    var c_range = self.dyn()->top_const_range(ty)
                    var b = self.dyn()->diag->report(
                        DiagID::S071W,
                        c_range.start,
                        "'const' on the type of a 'var' binding is hard to read; declare the binding 'const' instead",
                    )

                    b.first(c_range)
                    b.strike(start)
                    b.fix(start, "const", "make the binding 'const'")
                    b.remove(c_range, "and drop it from the type")
                    b.emit()
                } else if (storage == Declarations::StorageClass::Const || vd->const_binding)
                    && ty->is_const() {
                    // `const x: const T` says it twice. The second is the one
                    // at fault: the binding keyword is the idiomatic place.
                    self._report_second_const(ty, "binding")
                }
            }
        }

        vd->init = self._parse_binding_init(&vd->default_init)

        // bind into the current scope for subsequent lookups.
        self.dyn()->scope.bind(
            self.dyn()->ctx->get_spelling(name),
            vd,
            name.range,
        )

        vd->range = start | self.dyn()->prev().range
        return vd
    }

    /// parses a class/struct/union member field as a FieldDecl.
    /// Grammar:  'mutable'? ('var'|'const'|'static'|'eval') name ':' type
    ///     ('=' (expr | 'default'))?
    ///
    /// fields require an explicit type (no inference at member scope)
    /// except where a default initializer is present; sema enforces.
    priv fn _parse_field(self, idx: u32) -> *Declarations::FieldDecl {
        var start = self._cur_range()

        var is_mutable = false
        if self.dyn()->check(TokenKind::KwMutable) {
            is_mutable = true
            self.dyn()->advance()
        }

        if !(self.dyn()->check(TokenKind::KwConst)
            || self.dyn()->check(TokenKind::KwStatic)
            || self.dyn()->check(TokenKind::KwEval)
            || self.dyn()->check(TokenKind::KwVar)
            || self.dyn()->check(TokenKind::KwThread)) {
            self.dyn()->diag->report(
                DiagID::S048E,
                start.start,
                "expected 'var', 'const', 'static', 'thread', or 'eval' to begin a field",
            ).first(start)->emit()
            return Declarations::FieldDecl::create_error(self.dyn()->ctx, start)
        }

        var head    = self._parse_storage_head()
        var storage = head.storage
        self.dyn()->_reject_mode_binding() // `var @inout f: T` on a field.

        // `var *f = e` in a type body: refused for the reason `var f? = e`
        // is below (a field never infers). Read here so the name is still
        // found and the member parses; left unread, the `*` was S048E.
        var ptr = self.parse_pointer_shorthand()

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S048E,
                start.start,
                "expected field name",
            ).first(start)->emit()
            return Declarations::FieldDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            )
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        // `var f? = e` in a type body. A field's type is declared, never
        // inferred (StmtTyping types a field's default against it), so the
        // shorthand has nothing to reshape. Refused here, where the `?` is
        // still known to be the shorthand: left alone it parses as the
        // start of the next member and the real mistake is lost.
        var q_range = SourceRange()
        var has_q   = false
        if self.dyn()->check(TokenKind::OpQuestion) {
            q_range = self._cur_range()
            has_q   = true
            self.dyn()->advance()
        }

        var fty:      *Type? = null
        var has_colon        = false
        if self.dyn()->check(TokenKind::OpColon) {
            has_colon = true
            self.dyn()->advance(T::SkipNL::After) // consume `:`
            fty = self.dyn()->parse_type()
            if fty != &null && is_recovery(fty) {
                fty = &null
            }
        }

        // `var a = 5` in a type body. Nothing infers a field's type (see
        // `var f? = e` above), so a typeless field would pass Sema with
        // a null type and ICE in codegen. The shorthand errors below
        // already say the same thing; a `:` whose type failed to parse was
        // reported by parse_type.
        if !has_colon && !has_q && ptr.depth == 0 {
            var b = self.dyn()->diag->report(
                DiagID::S058E,
                name.range.start,
                f"a field declares its type; write '{self.dyn()->ctx->get_spelling(name)}: T'",
            )

            b.first(name.range)
            b.emit()
        }

        if has_q {
            // Reported after the type so the fix-it can move the `?` onto
            // it when one is written (and drop it when that is nullable).
            var b = self.dyn()->diag->report(
                DiagID::S058E,
                q_range.start,
                f"a field declares its type and cannot use the '?' shorthand; write '{self.dyn()->ctx->get_spelling(name)}: T?'",
            )

            b.first(q_range)
            b.remove(q_range, "remove the shorthand")
            if fty != &null && !isa<NullableType>(fty) {
                b.insert(fty->range.end, "?", "make the field's type nullable")
            }

            b.emit()
        }

        if ptr.depth > 0 {
            var stars = Declarations::pointer_shorthand_spelling(
                ptr.depth,
                ptr.is_unsafe,
            )

            var b = self.dyn()->diag->report(
                DiagID::S058E,
                ptr.range.start,
                f"a field declares its type and cannot use the '{stars}' shorthand; write '{self.dyn()->ctx->get_spelling(name)}: {stars}T'",
            )

            b.first(ptr.range)
            b.remove(ptr.range, "remove the shorthand")
            b.emit()
        }

        var fd = Declarations::FieldDecl::create(
            self.dyn()->ctx,
            start,
            name,
            storage,
            fty,
            idx,
        )

        fd->is_mutable    = is_mutable
        fd->is_thread     = head.is_thread
        fd->const_binding = head.const_binding
        fd->init          = self._parse_binding_init(&fd->default_init)

        fd->range = start | self.dyn()->prev().range
        return fd
    }

    //  Inheritance clauses:  derives <edges> | impl <edges>

    /// an inheritance edge's head, `'virtual'? ('pub' | 'prot' |
    /// 'priv')?`, into `edge` (no keyword: VisibilityKind::None).
    priv fn _parse_edge_head(self, edge: *Declarations::InheritEdge) {
        edge->is_virtual = self.dyn()->match_tok(TokenKind::KwVirtual)
        edge->visibility = (VisibilityKind::None as u8)
        if self.dyn()->match_tok(TokenKind::KwPub) {
            edge->visibility = (VisibilityKind::Public as u8)
        } else if self.dyn()->match_tok(TokenKind::KwProt) {
            edge->visibility = (VisibilityKind::Protected as u8)
        } else if self.dyn()->match_tok(TokenKind::KwPriv) {
            edge->visibility = (VisibilityKind::Private as u8)
        }
    }

    /// parses an inheritance edge list following `derives` or `impl`.
    /// Grammar:  ('derives'|'impl') ('virtual'? visibility? type)
    ///     (',' 'virtual'? visibility? type)*
    ///
    /// precondition: current is `derives` or `impl` (caller decides
    /// which list it fills). Visibility/virtual modifiers attach
    /// per-edge. Stops at `{`, `requires`, or a non-comma token.
    priv fn _parse_inherit_edges(self,
                                 @inout out: llvm::SmallVector<Declarations::InheritEdge, 4>) {
        var kw: string = if (self.dyn()->check(TokenKind::KwDerives)) => ("derives") else => "impl"
        self.dyn()->advance(T::SkipNL::After) // consume `derives` / `impl`

        while true {
            var e_start = self._cur_range()
            var edge    = Declarations::InheritEdge{}
            self._parse_edge_head(&edge)

            var bty: *Type? = self.dyn()->parse_bound_type()
            if bty == &null || is_recovery(bty) {
                self._report_missing_edge_type(bty, kw)
                break
            }

            edge.base  = bty
            edge.range = e_start | self.dyn()->prev().range
            out.push_back(edge)

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            break
        }
    }

    /// parses an interface's `derives` clause as an expression over
    /// interfaces: `derives X + (Y - Z) & W`, and `derives A, B` as
    /// `A + B`. The expression parser does the precedence climbing
    /// and reads the leaves (names, `::` chains, generic applications);
    /// this checks the shape and turns each leaf into the type
    /// derives_list[i] resolves (InterfaceDecl::derives_expr).
    ///
    ///        Its precedence is the expression grammar's: `+`/`-` bind tighter
    ///        than `&`, so `A + B & C` is `(A + B) & C`, and mixing them
    ///        unparenthesized is warned.
    priv fn _parse_derives_expr(self,
                                id:  *Declarations::InterfaceDecl,
                                out: *llvm::SmallVector<Declarations::InheritEdge, 4>) -> bool {
        self.dyn()->advance(T::SkipNL::After) // consume `derives` (or a recovered `impl`)
        var stop = self.dyn()->stop_on(T::ExprStopKind::NoStructLiteral).plus(
            T::ExprStopKind::StopComma,
        )

        // `X - fn goo`: caught before the expression parser, which would read
        // `fn goo { ... }` as a closure and take the body with it.
        var n = self.dyn()->span.size()
        for var i: usize = self.dyn()->c_idx; i < n; ++i {
            // Kinds resolved through a macro wrapper: an interface declared
            // by a macro body has its `{` and `fn` wrapped.
            var tk  = self.dyn()->span.get(i)
            var tkk = self.dyn()->resolve_kind_deep(tk)
            if tkk == TokenKind::OpLBrace {
                break
            }

            if tkk == TokenKind::KwFn {
                self._reject_member_removal(tk->range)
                return false
            }
        }

        var tree: *Expr? = null
        while true {
            var e: *Expr? = self.dyn()->parse_expr(stop)
            if e == &null || is_recovery(e) {
                self.dyn()->diag->report(
                    DiagID::S083E,
                    self._cur_range().start,
                    "expected an interface after 'derives'",
                ).first(self._cur_range())->emit()
                return false
            }

            if tree == &null {
                tree = e
            } else {
                // `A, B` is `A + B`: the comma becomes the union operator.
                var plus = self.dyn()->ctx->make_token(
                    e->range,
                    TokenKind::OpPlus,
                    "+",
                )

                tree = (BinaryOperatorExpr::create(
                    self.dyn()->ctx,
                    tree->range | e->range,
                    unwrap!(tree),
                    unwrap!(e),
                    plus,
                ))
            }

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            break
        }

        var composed = false
        if !self._derives_leaves(tree, out, &composed) {
            return false
        }

        id->derives_expr     = tree
        id->derives_composed = composed
        id->derives_end      = self.dyn()->prev().range
        return true
    }

    /// After a malformed `derives` clause: skip to the body's `{`, so the
    /// interface's members still parse and the next declaration is not
    /// swallowed. Stops at end of file or a newline-led declaration keyword.
    priv fn _sync_to_body(self) {
        while !self.dyn()->is_eof() {
            if self.dyn()->check(TokenKind::OpLBrace) {
                return
            }

            self.dyn()->advance()
        }
    }

    /// Check `e` is `+` / `-` / `&` over interface names, appending each leaf
    /// as a type to `out` in source order. False after a diagnostic.
    priv fn _derives_leaves(self,
                            e_in:     *Expr?,
                            out:      *llvm::SmallVector<Declarations::InheritEdge, 4>,
                            composed: *bool) -> bool {
        var e: *Expr? = e_in
        while e != &null && isa<ParenExpr>(e) {
            e = cast<ParenExpr>(e)->inner
        }

        if e == &null {
            return false
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b = cast<BinaryOperatorExpr>(e)
            var k  = b->op_token.kind
            if k == TokenKind::OpPipe {
                var pb = self.dyn()->diag->report(
                    DiagID::S084E,
                    b->op_token.range.start,
                    "'|' is not an interface operator; union is '+'",
                )

                pb.first(b->op_token.range)
                pb.fix(b->op_token.range, "+", "replace '|' with '+'")
                pb.emit()
                return false
            }

            if k == TokenKind::OpCaret {
                self.dyn()->diag->report(
                    DiagID::S084E,
                    b->op_token.range.start,
                    "'^' (symmetric difference) is not an interface operator; use '+', '-' or '&'",
                ).first(b->op_token.range)->emit()
                return false
            }

            if k != TokenKind::OpPlus && k != TokenKind::OpMinus && k != TokenKind::OpAmp {
                self.dyn()->diag->report(
                    DiagID::S084E,
                    b->op_token.range.start,
                    "only '+' (union), '-' (difference) and '&' (intersection) compose interfaces",
                ).first(b->op_token.range)->emit()
                return false
            }

            if k != TokenKind::OpPlus {
                *composed = true
            }

            if k == TokenKind::OpAmp {
                self._warn_mixed_amp(b)
            }

            if !self._derives_leaves(b->lhs, out, composed) {
                return false
            }

            return self._derives_leaves(b->rhs, out, composed)
        }

        if isa<ClosureExpr>(e) {
            self._reject_member_removal(e->range)
            return false
        }

        var t: *Type? = expr_as_type(self.dyn()->ctx, unwrap!(e))
        if t == &null {
            self.dyn()->diag->report(
                DiagID::S083E,
                e->range.start,
                "expected an interface name in a 'derives' clause",
            ).first(e->range)->emit()
            return false
        }

        var edge = Declarations::InheritEdge{}
        edge.visibility = (VisibilityKind::None as u8)
        edge.is_virtual = false
        edge.base       = unwrap!(t)
        edge.range = e->range
        out->push_back(edge)
        return true
    }

    /// `-` and `&` group LOOSER than `+`/`-` here, as in every C expression:
    /// `A + B & C` is `(A + B) & C`. Unparenthesized, that is a guess.
    priv fn _warn_mixed_amp(self, b: *BinaryOperatorExpr) {
        var sides: [*Expr]
        sides.push(b->lhs)
        sides.push(b->rhs)
        for var i: usize = 0; i < sides.size(); ++i {
            var o: *BinaryOperatorExpr? = dyn_cast<BinaryOperatorExpr>(sides[i])
            if o == &null {
                continue
            }

            var k = o->op_token.kind
            if k != TokenKind::OpPlus && k != TokenKind::OpMinus {
                continue
            }

            if self.dyn()->is_parenthesized(o) {
                continue
            }

            var w = self.dyn()->diag->report(
                DiagID::S085W,
                o->range.start,
                "'+' and '-' bind tighter than '&' in a 'derives' clause; parenthesize to say which you mean",
            )

            w.first(o->range)
            w.insert(o->range.start, "(", "insert '('")
            w.insert(o->range.end, ")", "insert ')'")
            w.emit()
        }
    }

    /// A single member cannot be removed from a composition (`X - fn goo`):
    /// requirements come and go by whole interface.
    priv fn _reject_member_removal(self, at: SourceRange) {
        self.dyn()->diag->report(
            DiagID::S086E,
            at.start,
            "a 'derives' clause composes whole interfaces; a single member cannot be removed. "
            "Declare an interface with that member and subtract it",
        ).first(at)->emit()
    }

    /// rejects a `where` clause on a type declaration. `where` is
    /// runtime-conditional dispatch, which only free functions/methods
    /// support; type instantiation and interface conformance are
    /// compile-time only and must use `requires`. Consumes and discards
    /// the offending clause so parsing can recover into the body.
    priv fn _reject_where_on_type(self, const kind_word: string) {
        // On its own line too (where.mdx writes `class <T> Buffer` and then
        // `where ...` under it): the newline must not hide the clause, or it
        // reaches the body parser as a stray `where`.
        if !self.dyn()->_skip_nl_if_next(TokenKind::KwWhere) {
            return
        }

        var wh = self._cur_range()
        self.dyn()->diag->report(
            DiagID::S045E,
            wh.start,
            f"'where' is not allowed on a {kind_word}; runtime-conditional "
            "dispatch is only valid on functions. Use 'requires' for a "
            "compile-time constraint instead",
        ).first(wh)->fix(wh, "requires", "use 'requires'")->emit()
        self.dyn()->advance(T::SkipNL::After) // consume `where`
        var _discard = self.dyn()->parse_expr( // eat + drop the clause
            self.dyn()->stop_on(T::ExprStopKind::NoStructLiteral),
        )
    }

    /// parses the `derives ...` and `impl ...` clauses in either order,
    /// filling the provided edge buffers. Either may be absent.
    priv fn _parse_class_heritage(self,
                                  derives_out: *llvm::SmallVector<Declarations::InheritEdge, 4>,
                                  impl_out:    *llvm::SmallVector<Declarations::InheritEdge, 4>) {
        while true {
            // heritage clauses may sit on their own continuation line:
            //     class StreamCursor
            //       derives ImportGrammar<StreamCursor> { ... }
            // neither keyword can begin a declaration, so a newline in front of
            // them is never ambiguous with the start of a new one.
            if self.dyn()->nl_depth == 0 && self.dyn()->ig_kind() == TokenKind::TkNewLine {
                var hk = self.dyn()->peek_past_nl_kind()
                if hk == TokenKind::KwDerives || hk == TokenKind::KwImpl {
                    self.dyn()->advance(T::SkipNL::Only)
                }
            }

            if self.dyn()->check(TokenKind::KwDerives) {
                self._parse_inherit_edges(&*derives_out)
                continue
            }

            if self.dyn()->check(TokenKind::KwImpl) {
                self._parse_inherit_edges(&*impl_out)
                continue
            }

            break
        }
    }

    //  Type-scope body  { fields, methods, nested types }

    /// parses a braced member body into the given DeclContext owner,
    /// collecting fields and methods into the supplied buffers.
    /// Grammar:  '{' (field | method | nested-decl | visibility-group)* '}'
    ///
    /// ### Parameters
    /// - `allow_methods`: false for structs/unions (no in-body methods).
    ///
    /// pushes no scope of its own the caller owns scope lifetime;
    /// this only routes members. Nested type decls are appended to
    /// the owner's dc_decls via add_decl.
    ///
    /// index-mode type-body walk: parses member decls shallowly (every
    /// production cuts after its head in index mode) and lands them in
    /// `owner->dc_decls` so the post-parse hoist recursion
    /// (ASTParse::_index_hoist_decl) can insert them under the type's
    /// scope-path segment. Anything that is not a decl lead-in is
    /// token-skipped never walked into.
    ///
    /// **Precondition:** the opening `{` is consumed (via _index_skip_to_body).
    ///
    /// **Postcondition:** the closing `}` is consumed if present.
    priv fn _index_walk_body(self, owner: *DeclContext) {
        var prev_idx: usize = 0
        var have_prev       = false

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            // progress guard (same rationale as _parse_member_body).
            if have_prev && self.dyn()->c_idx == prev_idx {
                self.dyn()->advance()
                continue
            }

            prev_idx  = self.dyn()->c_idx
            have_prev = true

            if self.dyn()->check(TokenKind::TkNewLine)
                || self.dyn()->check(TokenKind::OpSemicolon) {
                self.dyn()->advance()
                continue
            }

            var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())
            if self._starts_decl_here(k) {
                var *d? = self.parse_decl()
                if d == &null {
                    self.dyn()->_index_skip_stmt()
                } else {
                    owner->add_decl(d)
                }
            } else {
                self.dyn()->_index_skip_stmt()
            }
        }

        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before) // consume `}`
        }
    }

    /// An inline foreign block where a member belongs (a type body, a
    /// visibility group in one, a module body; `scope` says which):
    /// parsed by StmtParse::_parse_inline_block, which gives every language
    /// but "asm" its one S095E. An `inline "asm"` block is a statement, so
    /// here it is S048E.
    ///
    /// ### Returns
    /// true if the cursor was on one (it is consumed).
    priv fn _member_inline_block(self, const scope: string) -> bool {
        if !self.dyn()->check(TokenKind::KwInline)
            || !self.dyn()->check_peek(TokenKind::LitString) {
            return false
        }

        var unsafe *s = self.dyn()->_parse_inline_block()
        if s != &null && !s->is_error() {
            self.dyn()->diag->report(
                DiagID::S048E,
                s->range.start,
                f"an 'inline \"asm\"' block is a statement, not a member of a {scope} body; put it in a function body",
            ).first(s->range)->emit()
        }

        return true
    }

    /// true if `fd` names the type it is declared in, i.e. it is a
    /// constructor rather than a named method.
    ///
    /// identifiers are interned per file, so the enclosing type's name
    /// and a ctor's name share an imm - the same test the symbol
    /// indexer uses to key a decl as DeclName::ctor().
    priv fn _is_ctor_of(self, fd: *Declarations::FunctionDecl, owner_name: Token) -> bool {
        if fd->is_operator {
            return false
        }

        var fn_imm    = self.dyn()->ctx->get_ident_imm(fd->name)
        var owner_imm = self.dyn()->ctx->get_ident_imm(owner_name)
        if fn_imm == u32::MAX || owner_imm == u32::MAX {
            return false
        }

        return fn_imm == owner_imm
    }

    /// ### Parameters
    /// - `owner_name`: the enclosing type's name, used to tell a constructor
    ///   from a named method in bodies that forbid the latter. Pass an
    ///   empty Token where the distinction does not apply (extensions).
    priv fn _parse_member_body(self,
                               owner:         *DeclContext,
                               owner_name:    Token,
                               fields_out:    *llvm::SmallVector<*Declarations::FieldDecl, 8>,
                               methods_out:   *llvm::SmallVector<*Declarations::FunctionDecl, 8>,
                               allow_methods: bool) -> bool {
        if self.dyn()->is_eof() {
            // No token to point at: anchor on the last one read.
            var pr = self.dyn()->prev().range
            self.dyn()->diag->report(
                DiagID::S048E,
                pr.start,
                "expected '{' to begin the type body",
            ).first(pr)->emit()
            return false
        }

        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            var r = self._cur_range()
            self.dyn()->diag->report(
                DiagID::S048E,
                r.start,
                "expected '{' to begin the type body",
            ).first(r)->emit()
            return false
        }

        var open = self._cur_range()          // the `{`, for the unclosed-body note
        self.dyn()->advance(T::SkipNL::After) // consume `{`

        var field_idx: u32   = 0
        var prev_idx:  usize = 0
        var have_prev        = false

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            // progress guard: if the previous iteration consumed nothing - a
            // recovery path whose `_sync_decl` stopped on a member-start token
            // it could not parse (e.g. a `fn` in a method-less body) - force a
            // single advance so a malformed member can never spin the parser.
            if have_prev && self.dyn()->c_idx == prev_idx {
                self.dyn()->advance()
                continue
            }

            prev_idx  = self.dyn()->c_idx
            have_prev = true

            if self.dyn()->check(TokenKind::TkNewLine)
                || self.dyn()->check(TokenKind::OpSemicolon) {
                self.dyn()->advance()
                continue
            }

            // leading annotations on a member (doc comments, @attr, visibility)
            var m_annot: T::PendingAnnotations
            self.dyn()->consume_leading_annotations(&m_annot)

            // annotations can run to EOF (`class C { @`): the missing `}` is
            // reported after the loop, there is no member left to dispatch.
            if self.dyn()->is_eof() || self.dyn()->check(TokenKind::OpRBrace) {
                break
            }

            m_annot.visibility = self._check_member_vis(
                owner,
                m_annot.visibility,
                m_annot.vis_range,
            )

            var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())

            // visibility group inside a type body: members route through the
            // normal field/method paths with the group's visibility stamped.
            if (k == TokenKind::KwPub || k == TokenKind::KwPriv || k == TokenKind::KwProt)
                && self.dyn()->_peek_kind_past_nl(1) == TokenKind::OpLBrace {
                var grp_annot = !m_annot.empty()
                if grp_annot {
                    self.dyn()->report_tok(
                        DiagID::S048E,
                        self.dyn()->current_ptr(),
                        "annotations and attributes cannot be applied to a visibility group; "
                        "apply them to individual members instead",
                    )
                }

                self._parse_member_vis_group(
                    owner,
                    owner_name,
                    &*fields_out,
                    &*methods_out,
                    allow_methods,
                    &field_idx,
                )

                continue
            }

            // An assertion checks a record once it is complete; an interface
            // or extension body adds no layout of its own to check.
            if self._eval_assert_ahead()
                && owner->dc_kind != DeclContextKind::Struct
                && owner->dc_kind != DeclContextKind::Class
                && owner->dc_kind != DeclContextKind::Union {
                var r = self._cur_range()
                self.dyn()->diag->report(
                    DiagID::S048E,
                    r.start,
                    "a compile-time assertion is allowed in a struct, class or union body, not here; put it at file scope",
                ).first(r)->emit()
                self._parse_eval_stmt_decl() // consumed for recovery, discarded
                continue
            }

            // `eval if` / `eval for` / `eval assert`: before the field lead,
            // which `eval` also opens. Its branches are statements, not
            // members of this type (DeclParse::_parse_eval_stmt_decl). An
            // assertion is checked once the type is complete.
            if (k == TokenKind::KwEval
                && (self.dyn()->check_peek(TokenKind::KwIf)
                    || self.dyn()->check_peek(TokenKind::KwFor)))
                || self._eval_assert_ahead() {
                var *ev = self._parse_eval_stmt_decl()
                if !is_null_addr(ev) {
                    self.dyn()->apply_annotations_to_decl(ev, &m_annot)
                    owner->add_decl(ev)
                }

                continue
            }

            if self._member_inline_block("type") {
                continue
            }

            // method lead: `fn`, possibly behind static/virtual/override/final/
            // inline/eval. The lookahead is what separates `static fn f()` from
            // the `static x: T` field that shares its keyword.
            var is_method_lead = self._mods_lead_to_fn(false)

            if is_method_lead && allow_methods {
                var lead = self._consume_leading_modifiers(false)
                if self.dyn()->check(TokenKind::KwFn) {
                    var *m = self._parse_function(&lead)
                    if !is_null_addr(m) && isa<Declarations::FunctionDecl>(m) {
                        var *fm = cast<Declarations::FunctionDecl>(m)
                        self.dyn()->apply_annotations_to_decl(
                            unsafe (fm as *Decl),
                            &m_annot,
                        )

                        methods_out->push_back(fm)
                    }
                } else {
                    var r = self._cur_range()
                    self.dyn()->diag->report(
                        DiagID::S048E,
                        r.start,
                        "expected 'fn' after method modifiers",
                    ).first(r)->emit()
                    self._sync_decl_progress(Self::DeclSyncCtx::TypeBody)
                }

                continue
            }

            // Function member in a struct/union body, always parsed in full:
            // dropping tokens would desync the body and turn one bad member
            // into a cascade. _record_member_refused reports a member the body
            // may not hold once and drops it; the method's own parse may have
            // reported its modifiers (`static` beside `virtual`).
            if is_method_lead {
                var mr   = self._cur_range()
                var lead = self._consume_leading_modifiers(false)
                var *m   = self._parse_function(&lead)
                if !is_null_addr(m) && isa<Declarations::FunctionDecl>(m) {
                    var *fm = cast<Declarations::FunctionDecl>(m)
                    self.dyn()->apply_annotations_to_decl(
                        unsafe (fm as *Decl),
                        &m_annot,
                    )

                    if !self._record_member_refused(owner, fm, owner_name, mr) {
                        methods_out->push_back(fm)
                    }
                }

                continue
            }

            // nested type decl
            if k == TokenKind::KwClass
                || k == TokenKind::KwStruct
                || k == TokenKind::KwEnum
                || k == TokenKind::KwUnion
                || k == TokenKind::KwInterface
                || k == TokenKind::KwType {
                var *nested? = self._dispatch_decl()
                if nested != &null {
                    self.dyn()->apply_annotations_to_decl(nested, &m_annot)

                    owner->add_decl(nested)
                }

                continue
            }

            // field: mutable? var/const/static/eval ...
            var is_field_lead = k == TokenKind::KwVar
                || k == TokenKind::KwConst
                || k == TokenKind::KwStatic
                || k == TokenKind::KwEval
                || k == TokenKind::KwThread
                || k == TokenKind::KwMutable

            if is_field_lead {
                var *f = self._parse_field(field_idx)
                if !is_recovery(unsafe (f as *Decl)) {
                    self.dyn()->apply_annotations_to_decl(
                        unsafe (f as *Decl),
                        &m_annot,
                    )

                    fields_out->push_back(f)
                    ++field_idx
                } else {
                    self._sync_decl_progress(Self::DeclSyncCtx::TypeBody)
                }

                continue
            }

            // unknown member lead recover.
            var r = self._cur_range()
            self.dyn()->diag->report(
                DiagID::S048E,
                r.start,
                "expected a field, method, or nested type in the type body",
            ).first(r)->emit()
            self._sync_decl(Self::DeclSyncCtx::TypeBody)
        }

        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before) // consume `}`
            return true
        }

        // The loop leaves only on `}` or at the end of the file, so the
        // error lands on the file's last token, which can be hundreds of
        // lines from the body that is open: the note names the `{`.
        var b = self.dyn()->diag->report(
            DiagID::S048E,
            self.dyn()->prev().range.start,
            "expected '}' to close the type body",
        )

        b.first(self.dyn()->prev().range)
        if open.is_valid() {
            b.note(open.start, "the type body opened here is not closed")->child_first(
                open,
            )
        }

        b.emit()
        return false
    }

    //  Class, struct and union

    /// the members _parse_record writes, read off whichever of the
    /// three record kinds it built. Each kind derives its own mixin
    /// instantiations, so no base pointer reaches them.
    struct RecordSlots {
        var generic_params:  unsafe *FrozenList<*Declarations::GenericParamDecl> = &null
        var spec_args:       unsafe *FrozenList<*Type>                           = &null
        var spec_kind:       unsafe *Declarations::SpecKind                      = &null
        var implements:      unsafe *FrozenList<Declarations::InheritEdge>       = &null
        var requires_clause: unsafe *(*Expr?)                                    = &null
        var fields:          unsafe *FrozenList<*Declarations::FieldDecl>        = &null
        var methods:         unsafe *FrozenList<*Declarations::FunctionDecl>     = &null
        var dc:              *DeclContext?                                       = null
    }

    /// the record keyword's word, as diagnostics spell it.
    priv fn _record_word(self, kw: TokenKind) -> string {
        if kw == TokenKind::KwClass {
            return "class"
        }

        if kw == TokenKind::KwStruct {
            return "struct"
        }

        return "union"
    }

    /// `final`, `virtual` and `override` before `struct` or `union`: nothing
    /// derives from one and it has no virtual method, so each is an error
    /// with a fix-it that removes it.
    priv fn _refuse_record_mods(self, kw: TokenKind, lead: *Self::LeadMods) {
        var word = self._record_word(kw)
        if lead->is_final {
            self.dyn()->diag->report(
                DiagID::S113E,
                lead->final_range.start,
                f"a {word} cannot be 'final': nothing derives from a {word}",
            ).first(lead->final_range)->remove(
                lead->final_range,
                "remove 'final'",
            )->emit()
        }

        var abi = lead->abi
        if abi == Declarations::AbiKind::Virtual || abi == Declarations::AbiKind::Override {
            var kw_text = if (abi == Declarations::AbiKind::Virtual) => ("virtual")
                          else => "override"
            self.dyn()->diag->report(
                DiagID::S112E,
                lead->abi_range.start,
                f"a {word} cannot be '{kw_text}': a {word} has no virtual methods",
            ).first(lead->abi_range)->remove(
                lead->abi_range,
                f"remove '{kw_text}'",
            )->emit()
        }
    }

    priv fn _record_error(self, kw: TokenKind, range: SourceRange) -> *Decl {
        if kw == TokenKind::KwClass {
            return Declarations::ClassDecl::create_error(self.dyn()->ctx, range)
        }

        if kw == TokenKind::KwStruct {
            return Declarations::StructDecl::create_error(
                self.dyn()->ctx,
                range,
            )
        }

        return Declarations::UnionDecl::create_error(self.dyn()->ctx, range)
    }

    /// creates the record `kw` introduces and points `slots` at its
    /// members.
    priv fn _record_create(self,
                           kw:    TokenKind,
                           start: SourceRange,
                           name:  Token,
                           slots: unsafe *Self::RecordSlots) -> *Decl {
        var parent: *DeclContext? = self.dyn()->scope.current_dc()
        if kw == TokenKind::KwClass {
            var unsafe *cd = Declarations::ClassDecl::create(
                self.dyn()->ctx,
                start,
                name,
                parent,
            )

            slots->generic_params  = unsafe &cd->generic_params
            slots->spec_args       = unsafe &cd->spec_args
            slots->spec_kind       = unsafe &cd->spec_kind
            slots->implements      = unsafe &cd->implements
            slots->requires_clause = unsafe &cd->requires_clause
            slots->fields          = unsafe &cd->fields
            slots->methods         = unsafe &cd->methods
            slots->dc              = cd
            return unsafe (cd as *Decl)
        }

        if kw == TokenKind::KwStruct {
            var unsafe *sd = Declarations::StructDecl::create(
                self.dyn()->ctx,
                start,
                name,
                parent,
            )

            slots->generic_params  = unsafe &sd->generic_params
            slots->spec_args       = unsafe &sd->spec_args
            slots->spec_kind       = unsafe &sd->spec_kind
            slots->implements      = unsafe &sd->implements
            slots->requires_clause = unsafe &sd->requires_clause
            slots->fields          = unsafe &sd->fields
            slots->methods         = unsafe &sd->methods
            slots->dc              = sd
            return unsafe (sd as *Decl)
        }

        var unsafe *ud = Declarations::UnionDecl::create(
            self.dyn()->ctx,
            start,
            name,
            parent,
        )

        slots->generic_params  = unsafe &ud->generic_params
        slots->spec_args       = unsafe &ud->spec_args
        slots->spec_kind       = unsafe &ud->spec_kind
        slots->implements      = unsafe &ud->implements
        slots->requires_clause = unsafe &ud->requires_clause
        slots->fields          = unsafe &ud->fields
        slots->methods         = unsafe &ud->methods
        slots->dc              = ud
        return unsafe (ud as *Decl)
    }

    priv fn _mark_record_definition(self, d: *Decl) {
        if isa<Declarations::ClassDecl>(d) {
            cast<Declarations::ClassDecl>(d)->mark_definition()
        } else if isa<Declarations::StructDecl>(d) {
            cast<Declarations::StructDecl>(d)->mark_definition()
        } else if isa<Declarations::UnionDecl>(d) {
            cast<Declarations::UnionDecl>(d)->mark_definition()
        }
    }

    /// parses a class, struct or union declaration; `kw` is its
    /// keyword, the current token.
    /// Grammar:  'final'? 'class' head heritage requires? body?
    ///     ('struct' | 'union') head ('impl' ...)* requires? body?
    /// head     := generics? name spec-args?
    /// heritage := ('derives' ... | 'impl' ...)*, either order
    /// No body is a forward declaration (a non-definition redecl link that
    /// merges with the definition wherever it sits in the scope); under ffi
    /// (`ffi "c" struct timezone`) it may instead name the header's tag
    /// (ImportResolution::_bind_ffi_forwards keys on the ffi linkage, not on
    /// the missing body). A struct or union body admits constructors and
    /// operators but no named method; only a class reads lead modifiers.
    priv fn _parse_record(self, kw: TokenKind, lead: *Self::LeadMods) -> *Decl {
        var is_class = kw == TokenKind::KwClass
        var start = if (is_class && lead->any) => (lead->range) else => self._cur_range()

        if !self.dyn()->enter_depth() {
            return self._record_error(kw, start)
        }

        self.dyn()->advance(T::SkipNL::After) // consume the keyword

        // the name may itself carry generics or a specialization marker:
        //   `class <T> Foo`     -> type params
        //   `class <> Box<T>`   -> primary via specialization form (#68)
        //   `class <> Box<i32>` -> explicit specialization
        //   `class <> Box<[T]>` -> partial specialization
        var gparams: llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var intro: Declarations::SpecKind = Declarations::SpecKind::None
        self._parse_generic_or_spec_intro(&gparams, &intro)
        var has_generics = !gparams.empty()

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S046E,
                start.start,
                f"expected {self._record_word(kw)} name",
            ).first(start)->emit()
            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return self._record_error(kw, start | self.dyn()->prev().range)
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        var        slots = Self::RecordSlots{}
        var unsafe *d    = self._record_create(kw, start, name, unsafe &slots)
        if is_class {
            cast<Declarations::ClassDecl>(d)->is_final = lead->is_final
        } else {
            self._refuse_record_mods(kw, lead)
        }

        if has_generics {
            slots.generic_params->from_buf(
                gparams.data(),
                gparams.size(),
                self.dyn()->ctx,
            )
        }

        // Specialization argument pattern (#68). Two heads reach it:
        //   `<> Name<i32>`  - the explicit/full specialization marker.
        //   `<P> Name<*P>`  - a PARTIAL specialization: the param list binds
        //                     the pattern variables, the post-name args give
        //                     the pattern. Without the second form SpecKind::
        //                     Partial would be unreachable from the grammar.
        // A bare `Name<i32>` with neither head is still not a specialization.
        if (intro != Declarations::SpecKind::None || has_generics)
            && self.dyn()->check(TokenKind::OpLess) {
            var sargs: llvm::SmallVector<*Type, 4>
            self._parse_spec_args(&sargs)
            slots.spec_args->from_buf(
                sargs.data(),
                sargs.size(),
                self.dyn()->ctx,
            )

            *slots.spec_kind = self._classify_record_spec(&sargs, &gparams)
        } else if intro != Declarations::SpecKind::None {
            self.dyn()->diag->report(
                DiagID::S049E,
                name.range.start,
                "expected specialization arguments '<...>' after the name "
                "following the '<>' specialization marker",
            ).first(name.range)->emit()
        }

        // index mode: token-skip heritage/requires to the body (no type or
        // expression parsing against the half-built table), then walk members
        // shallowly into dc_decls for the hoist recursion.
        if self.dyn()->mode == T::ParseMode::Index {
            if self.dyn()->_index_skip_to_body() {
                self._index_walk_body(unwrap!(slots.dc))
            }

            d->range = start | self.dyn()->prev().range
            self.dyn()->exit_depth()
            return d
        }

        var ilist: llvm::SmallVector<Declarations::InheritEdge, 4>
        var dlist: llvm::SmallVector<Declarations::InheritEdge, 4>
        self._parse_class_heritage(&dlist, &ilist)
        if is_class {
            var unsafe *cd = cast<Declarations::ClassDecl>(d)
            cd->derives_list.from_buf(
                dlist.data(),
                dlist.size(),
                self.dyn()->ctx,
            )
        } else if !dlist.empty() {
            // parsed as a class's so the body after it still parses; dropped
            var bases = dlist[0].range | dlist[dlist.size() - 1].range
            var word  = self._record_word(kw)
            self.dyn()->diag->report(
                DiagID::S111E,
                bases.start,
                f"a {word} cannot derive from another type; a {word} is its fields",
            ).first(bases)->note(
                DiagCode(DiagID::S111N),
                "declare a 'class' to inherit, or name an interface with 'impl'",
            )->emit()
        }

        slots.implements->from_buf(ilist.data(), ilist.size(), self.dyn()->ctx)

        var req: *Expr? = self._parse_requires_clause()
        if req != &null {
            *slots.requires_clause = req
        }

        self._reject_where_on_type(self._record_word(kw))

        if self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            var body_dc: *DeclContext = unwrap!(slots.dc)
            self.dyn()->enter_generic_scope(
                ScopeKind::Block,
                body_dc,
                *slots.generic_params,
            )

            var fields:  llvm::SmallVector<*Declarations::FieldDecl, 8>
            var methods: llvm::SmallVector<*Declarations::FunctionDecl, 8> // a struct's or union's: ctors + operators only
            self._parse_member_body(body_dc, name, &fields, &methods, is_class)
            if kw == TokenKind::KwStruct {
                self._memberwise_members(&ilist, &fields, &methods)
            }

            slots.fields->from_buf(
                fields.data(),
                fields.size(),
                self.dyn()->ctx,
            )

            slots.methods->from_buf(
                methods.data(),
                methods.size(),
                self.dyn()->ctx,
            )

            if is_class {
                self._mark_abstract(cast<Declarations::ClassDecl>(d))
            }

            self._mark_record_definition(d)
            self.dyn()->exit_scope()
        }

        d->range = start | self.dyn()->prev().range
        self.dyn()->exit_depth()
        return d
    }

    /// A struct is its fields, so `impl Eq`, `impl Hash` or `impl Ord` in
    /// its head asks for members written from them, in declared order,
    /// when the body has none of its own: `op ==` for Eq or Hash (none
    /// when Ord is listed or the body has `op <=>`, whose `==` is derived),
    /// a lexicographic `op <=>` for Ord, and `hash` feeding every field to
    /// the one Hasher. They are parsed from tokens as if written here, so
    /// typing, overloads, witnesses and codegen see an ordinary member.
    /// Each one's name or operator token carries its `impl` edge's range:
    /// that is how MemberwiseCheck knows it from a written member, and
    /// where a note about it points. Static fields are no part of a value.
    priv fn _memberwise_members(self,
                                edges:   *llvm::SmallVector<Declarations::InheritEdge, 4>,
                                fields:  *llvm::SmallVector<*Declarations::FieldDecl, 8>,
                                methods: *llvm::SmallVector<*Declarations::FunctionDecl, 8>) {
        var eq_at   = SourceRange::invalid()
        var hash_at = SourceRange::invalid()
        var ord_at  = SourceRange::invalid()
        for var i: usize = 0; i < edges->size(); ++i {
            var e    = (*edges)[i]
            var *ct? = dyn_cast_if_present<ChainType>(e.base)
            if ct == &null || ct->segments.size() == 0 {
                continue
            }

            var *seg = ct->segments.get(ct->segments.size() - 1)
            if ChainType::seg_has_arg_list(seg) {
                continue
            }

            var sp = self.dyn()->ctx->get_spelling(seg->name->name)
            if sp == "Eq" {
                eq_at = e.range
            } else if sp == "Hash" {
                hash_at = e.range
            } else if sp == "Ord" {
                ord_at = e.range
            }
        }

        if !eq_at.is_valid() && !hash_at.is_valid() && !ord_at.is_valid() {
            return
        }

        var has_eq  = false
        var has_cmp = false
        for var i: usize = 0; i < methods->size(); ++i {
            var k = OperatorFacts::single_kind((*methods)[i])
            has_eq  = has_eq || k == TokenKind::OpEqualEqual
            has_cmp = has_cmp || k == TokenKind::OpLessEqualGreater
        }

        var names: [Token]
        for var i: usize = 0; i < fields->size(); ++i {
            var *f = (*fields)[i]
            if !f->is_static() && f->name.kind == TokenKind::LitIdentifier {
                names.push(f->name)
            }
        }

        var eq_from = if (eq_at.is_valid()) => (eq_at) else => hash_at
        if eq_from.is_valid() && !ord_at.is_valid() && !has_eq && !has_cmp {
            self._memberwise_parse(
                TokenKind::OpEqualEqual,
                eq_from,
                &names,
                methods,
            )
        }

        if ord_at.is_valid() && !has_cmp {
            self._memberwise_parse(
                TokenKind::OpLessEqualGreater,
                ord_at,
                &names,
                methods,
            )
        }

        if hash_at.is_valid() {
            self._memberwise_parse(
                TokenKind::TkUnknown,
                hash_at,
                &names,
                methods,
            )
        }
    }

    /// One memberwise member (`op` `==` or `<=>`, TkUnknown for `hash`)
    /// over the fields `names`, its tokens at `at` but for each field's
    /// own name, so an error in a field's operation is reported at the
    /// field. Appended to `methods`.
    priv fn _memberwise_parse(self,
                              opk:     TokenKind,
                              at:      SourceRange,
                              names:   *[Token],
                              methods: *llvm::SmallVector<*Declarations::FunctionDecl, 8>) {
        type _StreamGuard = T::StreamGuard

        // typed here: through self.dyn() the nullable reaches C++ unresolved
        var tbl: *ImmediateTable? = self.dyn()->ctx->get_imm_table()
        if tbl == &null {
            return
        }

        var imm: *ImmediateTable = unwrap!(tbl)

        var o = Token(at, TokenKind::LitIdentifier, imm->intern_ident_copy("o"))
        var ts: [Token]
        ts.push(Token(at, TokenKind::KwFn))
        if opk == TokenKind::TkUnknown {
            ts.push(
                Token(
                    at,
                    TokenKind::LitIdentifier,
                    imm->intern_ident_copy("hash"),
                ),
            )
        } else {
            ts.push(Token(at, TokenKind::KwOp))
            ts.push(Token(at, opk))
        }

        ts.push(Token(at, TokenKind::OpLParen))
        ts.push(Token(at, TokenKind::KwConst))
        ts.push(Token(at, TokenKind::KwSelf))
        ts.push(Token(at, TokenKind::OpComma))
        var h = Token(at, TokenKind::LitIdentifier, imm->intern_ident_copy("h"))
        if opk == TokenKind::TkUnknown {
            ts.push(Token(at, TokenKind::OpAt))
            ts.push(
                Token(
                    at,
                    TokenKind::LitIdentifier,
                    imm->intern_ident_copy(LangAttrs::param_inout()),
                ),
            )

            ts.push(h)
            ts.push(Token(at, TokenKind::OpColon))
            ts.push(
                Token(
                    at,
                    TokenKind::LitIdentifier,
                    imm->intern_ident_copy("Hasher"),
                ),
            )
        } else {
            ts.push(Token(at, TokenKind::KwConst))
            ts.push(o)
            ts.push(Token(at, TokenKind::OpColon))
            ts.push(Token(at, TokenKind::BiSelf))
        }

        ts.push(Token(at, TokenKind::OpRParen))
        var ordering = Token(
            at,
            TokenKind::LitIdentifier,
            imm->intern_ident_copy("Ordering"),
        )

        var equal = Token(
            at,
            TokenKind::LitIdentifier,
            imm->intern_ident_copy("Equal"),
        )

        if opk == TokenKind::OpEqualEqual {
            ts.push(Token(at, TokenKind::OpArrow))
            ts.push(Token(at, TokenKind::AtBool))
        } else if opk == TokenKind::OpLessEqualGreater {
            ts.push(Token(at, TokenKind::OpArrow))
            ts.push(ordering)
        }

        ts.push(Token(at, TokenKind::OpLBrace))
        var n = names->size()
        if opk == TokenKind::OpEqualEqual {
            // return self.a == o.a && ...   (true with no field)
            ts.push(Token(at, TokenKind::KwReturn))
            if n == 0 {
                ts.push(Token(at, TokenKind::KwTrue))
            }

            for var i: usize = 0; i < n; ++i {
                if i > 0 {
                    ts.push(Token(at, TokenKind::OpAmpAmp))
                }

                _memberwise_pair(&ts, (*names)[i], opk, o)
            }
        } else if opk == TokenKind::OpLessEqualGreater {
            // if (self.a <=> o.a) != Ordering::Equal { return self.a <=> o.a };
            // ... return self.z <=> o.z   (Ordering::Equal with no field)
            for var i: usize = 0; i + 1 < n; ++i {
                ts.push(Token(at, TokenKind::KwIf))
                ts.push(Token(at, TokenKind::OpLParen))
                _memberwise_pair(&ts, (*names)[i], opk, o)
                ts.push(Token(at, TokenKind::OpRParen))
                ts.push(Token(at, TokenKind::OpExclaimEqual))
                ts.push(ordering)
                ts.push(Token(at, TokenKind::OpColonColon))
                ts.push(equal)
                ts.push(Token(at, TokenKind::OpLBrace))
                ts.push(Token(at, TokenKind::KwReturn))
                _memberwise_pair(&ts, (*names)[i], opk, o)
                ts.push(Token(at, TokenKind::OpRBrace))
                ts.push(Token(at, TokenKind::OpSemicolon))
            }

            ts.push(Token(at, TokenKind::KwReturn))
            if n == 0 {
                ts.push(ordering)
                ts.push(Token(at, TokenKind::OpColonColon))
                ts.push(equal)
            } else {
                _memberwise_pair(&ts, (*names)[n - 1], opk, o)
            }
        } else {
            // self.a.hash(&h); ...
            for var i: usize = 0; i < n; ++i {
                var f = (*names)[i]
                ts.push(Token(f.range, TokenKind::KwSelf))
                ts.push(Token(f.range, TokenKind::OpDot))
                ts.push(f)
                ts.push(Token(f.range, TokenKind::OpDot))
                ts.push(
                    Token(
                        f.range,
                        TokenKind::LitIdentifier,
                        imm->intern_ident_copy("hash"),
                    ),
                )

                ts.push(Token(f.range, TokenKind::OpLParen))
                ts.push(Token(f.range, TokenKind::OpAmp))
                ts.push(Token(f.range, h.kind, h.imm))
                ts.push(Token(f.range, TokenKind::OpRParen))
                ts.push(Token(at, TokenKind::OpSemicolon))
            }
        }

        ts.push(Token(at, TokenKind::OpRBrace))

        var flat = self.dyn()->ctx->alloc_array<Token>(ts.size())
        for var k: usize = 0; k < ts.size(); ++k {
            flat[k] = ts[k]
        }

        var m: *Decl? = null
        {
            var g    = _StreamGuard(self.dyn(), TokenSpan(flat, ts.size()))
            var lead = Self::LeadMods{}
            lead.abi     = Declarations::AbiKind::None
            lead.fn_mods = Declarations::FnModifier::None
            m            = self._parse_function(&lead)
        } // g.opk finally restores the main stream here

        // `pub`, as a struct's members are: a `==` the type has is
        // callable wherever the type is.
        var *fm? = dyn_cast_if_present<Declarations::FunctionDecl>(m)
        if fm != &null && !fm->is_poisoned() {
            fm->set_visibility(VisibilityKind::Public, at)
            methods->push_back(unwrap!(fm))
        }
    }

    /// a `virtual fn` with no body is pure virtual, and its class
    /// abstract (a bodyless method that is not virtual stays a
    /// declaration). FnBodyKind::Virtual is what every later stage
    /// reads: TypeUtil's polymorphism, ClassLifecycle, the `= 0`.
    priv fn _mark_abstract(self, cd: *Declarations::ClassDecl) {
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if m->abi == Declarations::AbiKind::Virtual
                && m->body_kind == Declarations::FnBodyKind::None {
                m->body_kind = Declarations::FnBodyKind::Virtual
            }

            if m->body_kind == Declarations::FnBodyKind::Virtual {
                cd->is_abstract = true
            }
        }
    }

    //  Interface

    /// parses an interface declaration.
    /// Grammar:  'interface' generics? name (derives ...)? '{' sig* '}'
    /// sig := method/operator/ctor/static signature (no body)
    priv fn _parse_interface(self, lead: *Self::LeadMods) -> *Decl {
        var start = if (lead->any) => (lead->range) else => self._cur_range()

        if !self.dyn()->enter_depth() {
            return Declarations::InterfaceDecl::create_error(
                self.dyn()->ctx,
                start,
            )
        }

        self.dyn()->advance(T::SkipNL::After) // consume `interface`

        var gparams:     llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var has_generics                                                       = false
        if self.dyn()->check(TokenKind::OpLess) {
            self._parse_generic_params(&gparams)
            has_generics = true
        }

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S046E,
                start.start,
                "expected interface name",
            ).first(start)->emit()
            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::InterfaceDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        var id: *Declarations::InterfaceDecl = Declarations::InterfaceDecl::create(
            self.dyn()->ctx,
            start,
            name,
            self.dyn()->scope.current_dc(),
        )

        // `virtual interface`: the lead `virtual` is the interface's.
        id->is_virtual = lead->abi == Declarations::AbiKind::Virtual

        if has_generics {
            id->generic_params.from_buf(
                gparams.data(),
                gparams.size(),
                self.dyn()->ctx,
            )
        }

        // index mode: see _parse_record.
        if self.dyn()->mode == T::ParseMode::Index {
            if self.dyn()->_index_skip_to_body() {
                self._index_walk_body(id)
            }

            id->range = start | self.dyn()->prev().range
            self.dyn()->exit_depth()
            return id
        }

        // interface composition via `derives <expr>`. `impl` is accepted for
        // recovery only: an interface that composes others conforms to
        // nothing, it derives.
        var dlist: llvm::SmallVector<Declarations::InheritEdge, 4>
        if self.dyn()->check(TokenKind::KwImpl) {
            var it = self._cur_range()
            var b = self.dyn()->diag->report(
                DiagID::S087E,
                it.start,
                "an interface derives from other interfaces; 'impl' is for a type that conforms to one",
            )

            b.first(it)
            b.fix(it, "derives", "replace 'impl' with 'derives'")
            self.dyn()->emit_repaired(&b)
        }

        if self.dyn()->check(TokenKind::KwDerives) || self.dyn()->check(TokenKind::KwImpl) {
            if !self._parse_derives_expr(id, &dlist) {
                self._sync_to_body()
            }
        }

        id->derives_list.from_buf(dlist.data(), dlist.size(), self.dyn()->ctx)

        var req: *Expr? = self._parse_requires_clause()
        if req != &null {
            id->requires_clause = req
        }

        self._reject_where_on_type("interface")

        // body: method signatures (bodies are a sema error; parser still
        // accepts a body for recovery via _parse_member_body's method path,
        // which yields FunctionDecls with body_kind set sema rejects bodies).
        self.dyn()->enter_generic_scope(
            ScopeKind::Block,
            id,
            id->generic_params,
        )

        var fields:  llvm::SmallVector<*Declarations::FieldDecl, 8>    // reported below
        var methods: llvm::SmallVector<*Declarations::FunctionDecl, 8>
        self._parse_member_body(id, name, &fields, &methods, true)
        self._refuse_fields(
            &fields,
            "an interface",
            "require a function that returns the value instead",
        )

        id->methods.from_buf(methods.data(), methods.size(), self.dyn()->ctx)

        id->mark_definition()
        id->range = start | self.dyn()->prev().range
        self.dyn()->exit_scope()
        self.dyn()->exit_depth()
        return id
    }

    /// An interface's or an extension's body holds functions and types and no
    /// field: none of its node's lists takes one, so `fields` is reported
    /// here and dropped. EvalIfFolding says the same of an `eval if` branch.
    /// A field with no type has its own syntax error already
    priv fn _refuse_fields(self,
                           fields:     *llvm::SmallVector<*Declarations::FieldDecl, 8>,
                           const what: string,
                           const hint: string) {
        for var i: usize = 0; i < fields->size(); ++i {
            var *f = (*fields)[i]
            if f->type_ == &null {
                continue
            }

            var at = f->name.range
            var nm = self.dyn()->ctx->get_spelling(f->name)
            var b = self.dyn()->diag->report(
                DiagID::S048E,
                at.start,
                f"'{nm}' is a field in {what} body, which declares functions and types only",
            )

            b.first(at)
            b.note(DiagCode(DiagID::S048N), hint.copy())
            b.emit()
        }
    }

    //  Extension

    /// parses an extension declaration.
    /// Grammar:  'final'? 'extend' generics? type (impl ...)? '{' (method|static)* '}'
    priv fn _parse_extension(self, lead: *Self::LeadMods) -> *Decl {
        // a final block's range starts at its modifiers, as a record's does,
        // so the formatter keeps `final` with the block.
        var start = if (lead->is_final) => (lead->range) else => self._cur_range()

        if !self.dyn()->enter_depth() {
            return Declarations::ExtensionDecl::create_error(
                self.dyn()->ctx,
                start,
            )
        }

        self.dyn()->advance(T::SkipNL::After) // consume `extend`

        // `extend <T> Foo` introduces type params; `extend <> Foo<bool>` is the
        // full-specialization marker, exactly as on struct/class/fn. Unlike
        // those, the specialization arguments live in the *target type*
        // (`Foo<bool>`) rather than after a name, so there is no separate
        // _parse_spec_args step here.
        var gparams: llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var ext_intro: Declarations::SpecKind = Declarations::SpecKind::None
        self._parse_generic_or_spec_intro(&gparams, &ext_intro)
        var has_generics = !gparams.empty()

        var target: *Type? = self.dyn()->parse_type()
        if target == &null || is_recovery(target) {
            self.dyn()->diag->report(
                DiagID::S053E,
                start.start,
                "expected a type to extend after 'extend'",
            ).first(start)->emit()
            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ExtensionDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var ed: *Declarations::ExtensionDecl = Declarations::ExtensionDecl::create(
            self.dyn()->ctx,
            start,
            unwrap!(target),
            self.dyn()->scope.current_dc(),
        )

        if has_generics {
            ed->generic_params.from_buf(
                gparams.data(),
                gparams.size(),
                self.dyn()->ctx,
            )
        }

        ed->spec_kind = ext_intro
        ed->is_final  = lead->is_final

        var ilist: llvm::SmallVector<Declarations::InheritEdge, 4>
        while self.dyn()->check(TokenKind::KwImpl) {
            self._parse_inherit_edges(&ilist)
        }

        ed->implements.from_buf(ilist.data(), ilist.size(), self.dyn()->ctx)

        // A specialized extension is constrained the same way its type is:
        //   extend <P> NS<P> requires is_ptr<P>() { ... }
        // Without this the clause parsed as a stray expression and took the
        // whole body down with it.
        var req: *Expr? = self._parse_requires_clause()
        if req != &null {
            ed->requires_clause = req
        }

        self.dyn()->enter_generic_scope(
            ScopeKind::Block,
            ed,
            ed->generic_params,
        )

        var fields:  llvm::SmallVector<*Declarations::FieldDecl, 8>    // reported below
        var methods: llvm::SmallVector<*Declarations::FunctionDecl, 8>
        self._parse_member_body(ed, Token(), &fields, &methods, true)
        self._refuse_fields(
            &fields,
            "an extension",
            "declare it in the body of the type or at file scope, or add a static function that returns the value",
        )

        ed->methods.from_buf(methods.data(), methods.size(), self.dyn()->ctx)

        ed->range = start | self.dyn()->prev().range
        self.dyn()->exit_scope()
        self.dyn()->exit_depth()
        return ed
    }

    //  Enum

    /// parses an enum declaration.
    /// Grammar:  'enum' generics? name ('derives' int_type)? ('requires' expr)? '{' variant* '}'
    /// variant := name ('=' const_expr)?                  (plain)
    ///      | name '{' field (',' field)* '}'         (ADT payload)
    priv fn _parse_enum(self) -> *Decl {
        var start = self._cur_range()

        if !self.dyn()->enter_depth() {
            return unsafe (Declarations::EnumDecl::create_error(
                self.dyn()->ctx,
                start,
            ) as *Decl)
        }

        self.dyn()->advance(T::SkipNL::After) // consume `enum`

        var gparams:     llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var has_generics                                                       = false
        if self.dyn()->check(TokenKind::OpLess) {
            self._parse_generic_params(&gparams)
            has_generics = true
        }

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S046E,
                start.start,
                "expected enum name",
            ).first(start)->emit()
            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return unsafe (Declarations::EnumDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ) as *Decl)
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        var en = Declarations::EnumDecl::create(
            self.dyn()->ctx,
            start,
            name,
            self.dyn()->scope.current_dc(),
        )

        if has_generics {
            en->generic_params.from_buf(
                gparams.data(),
                gparams.size(),
                self.dyn()->ctx,
            )
        }

        // index mode: variants are not decls and are not hoisted; skip the
        // `derives` clause and the whole body.
        if self.dyn()->mode == T::ParseMode::Index {
            if self.dyn()->_index_skip_to_body() {
                self.dyn()->_index_skip_block()
            }

            en->range = start | self.dyn()->prev().range
            self.dyn()->exit_depth()
            return unsafe (en as *Decl)
        }

        // `derives <int type>` underlying type (NOT inheritance for enums).
        if self.dyn()->check(TokenKind::KwDerives) {
            self.dyn()->advance(T::SkipNL::After) // consume `derives`
            var uty: *Type? = self.dyn()->parse_type()
            if uty != &null && !is_recovery(uty) {
                en->underlying = uty
            }
        }

        // `enum <T> Compact requires sizeof T <= 8 { ... }` (requires.mdx,
        // Requires on Types), on its own line too, as a class's. Without it
        // the clause parsed as a stray expression and took the body with it.
        var req: *Expr? = self._parse_requires_clause()
        if req != &null {
            en->requires_clause = req
        }

        self._reject_where_on_type("enum")

        // forward decl: `enum Foo derives u8` with no body.
        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            en->range = start | self.dyn()->prev().range
            self.dyn()->exit_depth()
            return unsafe (en as *Decl)
        }

        self.dyn()->advance(T::SkipNL::After) // consume `{`

        var variants: llvm::SmallVector<*Declarations::EnumVariantDecl, 8>
        var vidx:     u32                                                  = 0
        var any_adt                                                        = false

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            if self.dyn()->check(TokenKind::TkNewLine) || self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance()
                continue
            }

            var v_annot: T::PendingAnnotations
            self.dyn()->consume_leading_annotations(&v_annot)
            if self.dyn()->check(TokenKind::OpRBrace) {
                break
            }

            var v: *Declarations::EnumVariantDecl? = self._parse_enum_variant(
                vidx,
            )

            if v == &null {
                self._sync_decl_progress(Self::DeclSyncCtx::TypeBody)
                continue
            }

            self.dyn()->apply_annotations_to_decl(unsafe (v as *Decl), &v_annot)

            if v->is_adt() {
                any_adt = true
            }

            variants.push_back(unwrap!(v))
            ++vidx

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            if self.dyn()->check(TokenKind::TkNewLine) {
                self.dyn()->advance(T::SkipNL::Only)
                continue
            }

            break
        }

        en->variants.from_buf(variants.data(), variants.size(), self.dyn()->ctx)
        en->is_adt = any_adt

        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before) // consume `}`
        } else {
            self.dyn()->diag->report(
                DiagID::S048E,
                start.start,
                "expected '}' to close the enum body",
            ).first(start)->emit()
        }

        en->mark_definition()
        en->range = start | self.dyn()->prev().range
        self.dyn()->exit_depth()
        return unsafe (en as *Decl)
    }

    /// parses one enum variant (plain or ADT-payload).
    priv fn _parse_enum_variant(self, idx: u32) -> *Declarations::EnumVariantDecl? {
        if !self.dyn()->check_is_ident() {
            var r = self._cur_range()
            self.dyn()->diag->report(
                DiagID::S048E,
                r.start,
                "expected variant name in enum body",
            ).first(r)->emit()
            return &null
        }

        var name  = self.dyn()->current()
        var start = name.range
        self.dyn()->advance()

        var v = Declarations::EnumVariantDecl::create(
            self.dyn()->ctx,
            start,
            name,
            idx,
        )

        // ADT payload: `Found { key: K, value: V }`
        if self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            self.dyn()->advance(T::SkipNL::After) // consume `{`
            var pf:   llvm::SmallVector<*Declarations::FieldDecl, 4>
            var fidx: u32                                            = 0
            while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
                if self.dyn()->check(TokenKind::TkNewLine)
                    || self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance()
                    continue
                }

                // payload fields are `name: Type` (no var/const keyword).
                self.dyn()->_reject_mode_binding()
                if !self.dyn()->check_is_ident() {
                    break
                }

                var fname  = self.dyn()->current()
                var fstart = fname.range
                self.dyn()->advance()
                if !self.dyn()->check(TokenKind::OpColon) {
                    self.dyn()->diag->report(
                        DiagID::S048E,
                        fstart.start,
                        "expected ':' and a type in enum variant payload",
                    ).first(fstart)->emit()
                    break
                }

                self.dyn()->advance(T::SkipNL::After) // consume `:`
                var fty: *Type? = self.dyn()->parse_type()
                if fty == &null || is_recovery(fty) {
                    break
                }

                var fd = Declarations::FieldDecl::create(
                    self.dyn()->ctx,
                    fstart | self.dyn()->prev().range,
                    fname,
                    Declarations::StorageClass::Var,
                    fty,
                    fidx,
                )

                pf.push_back(fd)
                ++fidx
                if self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance(T::SkipNL::After)
                    continue
                }

                // the last field takes no comma: its `}` may be a line below
                self.dyn()->_skip_nl_if_next(TokenKind::OpRBrace)
                break
            }

            if self.dyn()->check(TokenKind::OpRBrace) {
                self.dyn()->advance()
            }

            v->payload.from_buf(pf.data(), pf.size(), self.dyn()->ctx)
        } // explicit discriminant: `= <const expr>`
        else if self.dyn()->check(TokenKind::OpEqual) {
            self.dyn()->advance(T::SkipNL::After) // consume `=`
            var disc: *Expr? = self.dyn()->parse_expr(
                self.dyn()->stop_on(T::ExprStopKind::StopComma),
            )

            if disc != &null && !is_recovery(disc) {
                v->discriminant = disc
            }
        }

        // A pack-expanded variant, `Err { e: E }...`: one variant per element
        // of the pack its payload names. A nullary `V...` is read too, so
        // Sema can say why it means nothing (VariadicEnumCheck).
        if self.dyn()->check(TokenKind::OpEllipsis) {
            v->is_pack_expansion = true
            v->pack_range        = self._cur_range()
            self.dyn()->advance()
        }

        v->range = start | self.dyn()->prev().range
        return v
    }

    //  Type alias

    /// parses a type alias.
    /// Grammar:  'type' generics? name '=' type
    priv fn _parse_type_alias(self) -> *Decl {
        var start = self._cur_range()
        self.dyn()->advance(T::SkipNL::After) // consume `type`

        var gparams:     llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var has_generics                                                       = false
        if self.dyn()->check(TokenKind::OpLess) {
            self._parse_generic_params(&gparams)
            has_generics = true
        }

        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S046E,
                start.start,
                "expected alias name after 'type'",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::TypeAliasDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        // index mode: the name and generics are all the table needs; the
        // aliased type is sema's business. Node carries a null `aliased`.
        if self.dyn()->mode == T::ParseMode::Index {
            var ita = Declarations::TypeAliasDecl::create(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
                name,
                &null,
            )

            if has_generics {
                ita->generic_params.from_buf(
                    gparams.data(),
                    gparams.size(),
                    self.dyn()->ctx,
                )
            }

            self.dyn()->_index_skip_stmt()
            return ita
        }

        // Inside an interface, `type N` is an ASSOCIATED type
        // (interfaces.md, "Associated Types"): `=` gives its default and is
        // optional, and `impl X, Y` bounds it. Anywhere else it is an alias,
        // `=` is required and `impl` has no meaning.
        var cur:     *DeclContext? = self.dyn()->scope.current_dc()
        var in_iface               = cur != &null && cur->dc_kind == DeclContextKind::Interface
        var bounds:  *Expr?        = null
        if self.dyn()->check(TokenKind::KwImpl) {
            if !in_iface {
                var it = self._cur_range()
                self.dyn()->diag->report(
                    DiagID::S088E,
                    it.start,
                    "'impl' bounds an associated type, which is only declared inside an interface",
                ).first(it)->emit()
                self._sync_decl(Self::DeclSyncCtx::TopLevel)
                return (Declarations::TypeAliasDecl::create_error(
                    self.dyn()->ctx,
                    start | self.dyn()->prev().range,
                ))
            }

            bounds = self._parse_assoc_bounds(name)
            if bounds == &null {
                return (Declarations::TypeAliasDecl::create_error(
                    self.dyn()->ctx,
                    start | self.dyn()->prev().range,
                ))
            }
        }

        var aliased: *Type? = null
        if self.dyn()->check(TokenKind::OpEqual) {
            self.dyn()->advance(T::SkipNL::After) // consume `=`
            aliased = self.dyn()->parse_type()
            if aliased == &null || is_recovery(aliased) {
                return (Declarations::TypeAliasDecl::create_error(
                    self.dyn()->ctx,
                    start | self.dyn()->prev().range,
                ))
            }
        } else if !in_iface {
            var b = self.dyn()->diag->report(
                DiagID::S050E,
                start.start,
                "expected '=' in type alias declaration",
            )

            b.first(start)
            b.note(
                start.start,
                "a 'type' with no '=' is an associated type, which is only declared inside an interface",
            )

            b.emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::TypeAliasDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var ta = Declarations::TypeAliasDecl::create(
            self.dyn()->ctx,
            start | self.dyn()->prev().range,
            name,
            aliased,
        )

        ta->is_associated   = in_iface
        ta->requires_clause = bounds
        if has_generics {
            ta->generic_params.from_buf(
                gparams.data(),
                gparams.size(),
                self.dyn()->ctx,
            )
        }

        return ta
    }

    /// `impl X, Y` on associated type `name`: its bounds as the requires
    /// clause every bound is, `N impl X && N impl Y` (ConstraintExpr
    /// conjuncts), so ConstraintExtraction partitions them as it does any
    /// decl's. Null after a diagnostic.
    priv fn _parse_assoc_bounds(self, name: Token) -> *Expr? {
        var impl_tok = self.dyn()->current()
        self.dyn()->advance(T::SkipNL::After) // consume `impl`
        var clause: *Expr? = null
        while true {
            var ty: *Type? = self.dyn()->parse_type()
            if ty == &null || is_recovery(ty) {
                self.dyn()->diag->report(
                    DiagID::S083E,
                    self._cur_range().start,
                    "expected an interface after 'impl'",
                ).first(self._cur_range())->emit()
                return &null
            }

            var lhs = NamedIdentExpr::create(self.dyn()->ctx, name.range, name)
            var c = ConstraintExpr::create(
                self.dyn()->ctx,
                name.range | ty->range,
                lhs,
                unwrap!(ty),
                impl_tok,
            )

            if clause == &null {
                clause = c
            } else {
                var and_tok = self.dyn()->ctx->make_token(
                    ty->range,
                    TokenKind::OpAmpAmp,
                    "&&",
                )

                clause = (BinaryOperatorExpr::create(
                    self.dyn()->ctx,
                    clause->range | c->range,
                    unwrap!(clause),
                    c,
                    and_tok,
                ))
            }

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            break
        }

        return clause
    }

    //  Module

    /// parses a module declaration.
    /// Grammar:  'inline'? 'module' name? '{' decl* '}'
    priv fn _parse_module(self) -> *Decl {
        var start = self._cur_range()

        if !self.dyn()->enter_depth() {
            return Declarations::ModuleDecl::create_error(
                self.dyn()->ctx,
                start,
            )
        }

        var is_inline = false
        // `inline` may precede `module` (rare; the dispatcher routes KwInline
        // to the stmt path normally, but a module-inline reaches here when the
        // caller pre-checked). Defensive handling:
        if self.dyn()->check(TokenKind::KwInline) {
            is_inline = true
            self.dyn()->advance(T::SkipNL::After)
        }

        self.dyn()->advance(T::SkipNL::After) // consume `module`

        var name_tok = Token()
        var anon     = true
        if self.dyn()->check(TokenKind::LitIdentifier) {
            name_tok = self.dyn()->current()
            anon     = false
            self.dyn()->advance()
        }

        var md: *Declarations::ModuleDecl = Declarations::ModuleDecl::create(
            self.dyn()->ctx,
            start,
            name_tok,
            self.dyn()->scope.current_dc(),
        )

        md->is_inline    = is_inline
        md->is_anonymous = anon

        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            self.dyn()->diag->report(
                DiagID::S050E,
                start.start,
                "expected '{' to begin module body",
            ).first(start)->emit()
            self.dyn()->exit_depth()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ModuleDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        self.dyn()->advance(T::SkipNL::After) // consume `{`

        self.dyn()->enter_scope(ScopeKind::Block, md)

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            if self.dyn()->check(TokenKind::TkNewLine)
                || self.dyn()->check(TokenKind::OpSemicolon) {
                self.dyn()->advance()
                continue
            }

            // parse_decl has no decl for an inline foreign block, and the
            // loop would stop on it (S051E for a `}` that is there).
            if self._member_inline_block("module") {
                continue
            }

            var *inner? = self.parse_decl()
            if inner == &null {
                break
            }

            md->add_decl(inner)
        }

        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before) // consume `}`
        } else {
            self.dyn()->diag->report(
                DiagID::S051E,
                start.start,
                "expected '}' to close module body",
            ).first(start)->emit()
        }

        md->mark_definition()
        md->range = start | self.dyn()->prev().range
        self.dyn()->exit_scope()
        self.dyn()->exit_depth()
        return md
    }

    //  Test

    /// parses a test declaration.
    /// Grammar:  'test' string_literal block
    priv fn _parse_test(self) -> *Decl {
        var start = self._cur_range()
        self.dyn()->advance(T::SkipNL::After) // consume `test`

        var td: *Declarations::TestDecl = Declarations::TestDecl::create(
            self.dyn()->ctx,
            start,
            self.dyn()->scope.current_dc(),
        )

        // index mode: tests contribute nothing to the table; skip wholesale.
        if self.dyn()->mode == T::ParseMode::Index {
            self.dyn()->_index_skip_stmt()
            td->range = start | self.dyn()->prev().range
            return td
        }

        if self.dyn()->check(TokenKind::LitString) {
            var s_tok = self.dyn()->current()
            td->label = StringLiteralExpr::create(
                self.dyn()->ctx,
                s_tok.range,
                s_tok,
                FlagSet<StringLiteralExpr::StringKind, u8>(),
            )

            self.dyn()->advance(T::SkipNL::After)
        }

        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            self.dyn()->diag->report(
                DiagID::S050E,
                start.start,
                "expected '{' to begin test body",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::TestDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        self.dyn()->enter_scope(ScopeKind::Function, td)
        td->body = self.dyn()->parse_compound()
        self.dyn()->exit_scope()

        td->range = start | self.dyn()->prev().range
        return td
    }

    //  Macro (token macro vs proc/attribute macro)

    /// parses a macro declaration.
    /// Grammar:  'macro' ( name '!' '(' params? ')' '{' raw '}'      (token macro)
    ///              | '@' name '(' typed_params? ')' block )   (proc macro)
    priv fn _parse_macro(self) -> *Decl {
        var start = self._cur_range()

        // dispatch invariant, not a user error: this production is only ever
        // entered on `macro` (including the `macro @proc` form, which is
        // dispatched below AFTER `macro` is consumed). ICE-with-report instead
        // of a compiled-out assert so release builds fail loudly instead of
        // mis-parsing.
        if !self.dyn()->check(TokenKind::KwMacro) {
            self.dyn()->diag->report(
                DiagID::I002F,
                start.start,
                f"internal: _parse_macro entered on '{token_kind_to_readable_string(self.dyn()->current().kind)}', expected 'macro '",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return Declarations::MacroDecl::create_error(self.dyn()->ctx, start)
        }

        self.dyn()->advance(T::SkipNL::After) // consume `macro`

        if self.dyn()->check(TokenKind::OpAt) {
            return self._parse_proc_macro(start)
        }

        var hdr: MacroHeader = self.dyn()->parse_macro_header()
        if !hdr.ok {
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::MacroDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var mac = Declarations::MacroDecl::create(
            self.dyn()->ctx,
            start,
            hdr.name,
        )

        // MacroDecl keeps its lossy Token parameter list; this block is a
        // pure adapter and would be replaced by FrozenList<MacroParamSpec>.
        var params: [Declarations::MacroParamSpec]
        for var i: usize = 0; i < hdr.params.size(); ++i {
            if hdr.params[i].variadic != 0 {
                mac->is_variadic = true
            }

            if hdr.params[i].variadic != 2 {
                var sp = Declarations::MacroParamSpec{}
                sp.name     = hdr.params[i].name
                sp.variadic = hdr.params[i].variadic
                params.push(sp)
            }
        }

        var pbuf: unsafe *Declarations::MacroParamSpec = &null
        if !params.is_empty() {
            pbuf = unsafe (unwrap!(params.c_ptr_mutable()) as unsafe *Declarations::MacroParamSpec)
        }

        mac->params_spec.from_buf(pbuf, params.size(), self.dyn()->ctx)

        // body: unchanged from current implementation (brace-balance, span)
        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            self.dyn()->diag->report(
                DiagID::S050E,
                start.start,
                "expected '{' to begin macro body",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::MacroDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        self.dyn()->advance()
        var body_start     = self._cur_range()
        var body_end       = body_start
        var depth:     u32 = 1
        while !self.dyn()->is_eof() && depth > 0 {
            var k = self.dyn()->ig_kind()
            if k == TokenKind::OpLBrace {
                depth += 1
            } else if k == TokenKind::OpRBrace {
                depth -= 1
                if depth == 0 {
                    break
                }
            }

            body_end = self._cur_range()
            self.dyn()->advance()
        }

        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before)
        }

        mac->body_span = body_start | body_end
        mac->range     = start | self.dyn()->prev().range
        return mac
    }

    /// parses a procedural / attribute macro `macro @name(...) { }`.
    priv fn _parse_proc_macro(self, start: SourceRange) -> *Decl {
        self.dyn()->advance() // consume `@`
        if !self.dyn()->check_is_ident() {
            self.dyn()->diag->report(
                DiagID::S046E,
                start.start,
                "expected name after 'macro @'",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ProcedureMacroDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var name = self.dyn()->current()
        self.dyn()->advance()

        var pm: *Declarations::ProcedureMacroDecl = Declarations::ProcedureMacroDecl::create(
            self.dyn()->ctx,
            start,
            name,
            self.dyn()->scope.current_dc(),
        )

        // index mode: proc-macro bodies are full statement blocks; skip them.
        // (Token macros run their normal production its body is a raw
        // brace-balanced span, no expression parsing.)
        if self.dyn()->mode == T::ParseMode::Index {
            self.dyn()->_index_skip_stmt()
            pm->range = start | self.dyn()->prev().range
            return pm
        }

        self.dyn()->enter_scope(ScopeKind::Function, pm)

        // typed param list (reuse the function param parser shape)
        if self.dyn()->check(TokenKind::OpLParen) {
            var params: llvm::SmallVector<*Declarations::ParamDecl, 4>
            self._parse_param_list(&params)
            pm->params.from_buf(params.data(), params.size(), self.dyn()->ctx)
        }

        // attribute macros transform AST in place they cannot declare a
        // return type. catch `-> T` here for a targeted message instead of
        // letting the body parser produce garbage.
        if self.dyn()->check(TokenKind::OpArrow) {
            var r = self._cur_range()
            self.dyn()->diag->report(
                DiagID::S047E,
                r.start,
                "an attribute macro cannot declare a return type; it transforms its node argument in place",
            ).first(r)->emit()
            self.dyn()->advance(T::SkipNL::After) // consume `->`
            var dead = self.dyn()->parse_type()   // consume the type for recovery
            // discard; body parse continues below
        }

        // A body is MANDATORY: unlike a function, a proc macro cannot be
        // forward-declared.
        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            var r = self._cur_range()
            self.dyn()->diag->report(
                DiagID::S050E,
                r.start,
                "a proc macro requires a body; it cannot be forward-declared "
                "(proc macros run at compile time and must be defined before use)",
            ).first(start)->emit()
            self.dyn()->exit_scope()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ProcedureMacroDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        pm->body = self.dyn()->parse_compound()

        self.dyn()->exit_scope()
        pm->range = start | self.dyn()->prev().range
        return pm
    }

    //  Import

    /// parses an import declaration.
    /// Grammar:
    /// 'import' (('self' | 'module') '::')? path
    /// ('::' '{' import_item (',' import_item)* '}')?
    /// ('::' '*')?
    /// ('as' name)?
    /// path        := identifier ('::' identifier)*
    /// import_item := sub_path ('as' name)? | '*'
    /// sub_path    := identifier ('::' identifier)*
    ///
    /// resolution semantics (enforced by the import resolution pass,
    /// not the parser):
    /// `import Foo`         the search roots (libraries, -I, std, builtin)
    /// `import self::Foo`   the importing file's own directory
    /// `import module::Foo` the importing file's module root (nearest module.k)
    /// each in one place: Foo.k or Foo/module.k there, both is an error
    /// `import Foo::bar`    resolve Foo, then find symbol bar
    /// `import module Foo`  removed (S089E, fix-it drops `module`)
    priv fn _parse_import(self) -> *Decl {
        var start = self._cur_range()

        var spec: ImportSpec = self.dyn()->parse_import_spec()
        if !spec.ok {
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ImportDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var id = Declarations::ImportDecl::create(
            self.dyn()->ctx,
            spec.range,
            spec.kind,
        )

        // base path
        var segs: llvm::SmallVector<Token, 8>
        for var i: usize = 0; i < spec.segments.size(); ++i {
            segs.push_back(spec.segments[i])
        }

        id->path_segments.from_buf(segs.data(), segs.size(), self.dyn()->ctx)
        id->last_seg_is_macro = spec.last_seg_is_macro
        id->is_wildcard       = spec.is_wildcard

        // selective items
        if spec.has_items {
            var items: llvm::SmallVector<Declarations::ImportItem, 8>
            for var i: usize = 0; i < spec.items.size(); ++i {
                var *s                               = &spec.items[i]
                var item                             = Declarations::ImportItem{}
                var sub: llvm::SmallVector<Token, 4>
                for var j: usize = 0; j < s->sub_path.size(); ++j {
                    sub.push_back(s->sub_path[j])
                }

                item.sub_path.from_buf(sub.data(), sub.size(), self.dyn()->ctx)
                item.alias       = s->alias
                item.has_alias   = s->has_alias
                item.is_wildcard = s->is_wildcard
                item.is_macro    = s->is_macro
                item.range       = s->range
                items.push_back(item)
            }

            id->items.from_buf(items.data(), items.size(), self.dyn()->ctx)
            id->has_items = true
        }

        id->alias     = spec.alias
        id->has_alias = spec.has_alias
        id->range     = spec.range
        return id
    }

    //  FFI

    /// parses an ffi construct.
    /// Grammar:
    /// 'ffi' string_literal 'import' string_literal ('as' name)?
    /// 'ffi' string_literal '{' decl* '}'
    /// 'ffi' string_literal decl
    ///
    /// - ffi import      ImportDecl with FFILinkage stamped
    /// - ffi { } block   FFIBlockDecl grouping N child decls, each stamped
    /// - ffi single decl the decl itself, stamped with FFILinkage
    ///
    ///   The parser rejects decl kinds that don't carry the FFILinkage mixin
    ///   (test, macro, enum, etc.). Sema validates deeper constraints (e.g.
    ///   ffi "c" on a ClassDecl).
    /// Reports an ffi header path written as a format or byte string
    /// (StringOperand::Path) or with a literal suffix; the import goes on
    /// with its text.
    priv fn _check_header_prefix(self, raw: Token) {
        var tok = self.dyn()->ctx->unwrap_token(raw)
        if tok.kind != TokenKind::LitString {
            return
        }

        var ptbl: *ImmediateTable? = self.dyn()->ctx->get_payload_table(raw)
        var tbl: *ImmediateTable = unwrap!(ptbl)
        var unsafe *d = tbl->get<Immediate::StringData>(tok.imm)

        if d != &null && d->suffix.range.is_valid() {
            self.dyn()->diag->report(
                DiagID::S064E,
                d->suffix.range.start,
                refused_suffix_message(StringOperand::Path, "ffi"),
            ).first(d->suffix.range)->remove(
                d->suffix.range,
                "remove the suffix",
            )->emit()
        }

        var refused: string = refused_prefix(d, StringOperand::Path)
        if refused.is_empty() {
            return
        }

        var b = self.dyn()->diag->report(
            DiagID::S064E,
            prefixed_range(d->prefix.range, tok.range).start,
            refused_prefix_message(StringOperand::Path, "ffi", refused),
        )

        b.first(prefixed_range(d->prefix.range, tok.range))
        if refused_prefix_fixable(d->prefix.range, refused) {
            b.remove(d->prefix.range, "remove the prefix")
        }

        b.emit()
    }

    priv fn _parse_ffi(self) -> *Decl {
        var start = self._cur_range()
        self.dyn()->advance(T::SkipNL::After) // consume `ffi`

        // language string: "c", "c++", etc.
        if !self.dyn()->check(TokenKind::LitString) {
            self.dyn()->diag->report(
                DiagID::S064E,
                start.start,
                "expected a language string after 'ffi' (e.g. \"c++\")",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ImportDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        var lang_tok = self.dyn()->current()
        var lang     = self.dyn()->parse_ffi_lang(lang_tok, start, true)
        self.dyn()->advance(T::SkipNL::After) // consume the language string; parse_ffi_lang only classifies, it does not advance
        var linkage_kind: LinkageKind
        match lang {
            case FFILang::C {
                linkage_kind = LinkageKind::C
            } case FFILang::Cpp {
                linkage_kind = LinkageKind::Cpp
            } default {
                // A string a macro expanded to has no spelling of its own here,
                // and no source to fix.
                var spelling = string()
                if lang_tok.kind == TokenKind::LitString {
                    spelling = self.dyn()->ctx->get_spelling(lang_tok)
                }

                var b = self.dyn()->diag->report(
                    DiagID::S064E,
                    start.start,
                    unsupported_ffi_lang_message(),
                )

                finish_unsupported_ffi_lang(&b, start, lang_tok.range, spelling)
                self._sync_decl(Self::DeclSyncCtx::TopLevel)
                return (Declarations::ImportDecl::create_error(
                    self.dyn()->ctx,
                    start | self.dyn()->prev().range,
                ))
            }
        }

        var ffi_range = start | lang_tok.range

        /// # ffi "c++" import "header.h" (as alias)?
        if self.dyn()->check(TokenKind::KwImport) {
            self.dyn()->advance(T::SkipNL::After) // consume `import`

            if !self.dyn()->check(TokenKind::LitString) {
                self.dyn()->diag->report(
                    DiagID::S064E,
                    start.start,
                    "expected a header path string after 'ffi \"...\" import'",
                ).first(start)->emit()
                self._sync_decl(Self::DeclSyncCtx::TopLevel)
                return (Declarations::ImportDecl::create_error(
                    self.dyn()->ctx,
                    start | self.dyn()->prev().range,
                ))
            }

            var header_tok = self.dyn()->current()
            self.dyn()->advance()
            self._check_header_prefix(header_tok)

            var id = Declarations::ImportDecl::create(
                self.dyn()->ctx,
                start,
                Declarations::ImportKind::Native,
            )

            id->set_ffi_linkage(linkage_kind, lang_tok, ffi_range)
            id->header = header_tok

            // optional alias: `as gfx`
            if self.dyn()->check(TokenKind::KwAs) {
                self.dyn()->advance(T::SkipNL::After) // consume `as`
                if self.dyn()->check(TokenKind::LitIdentifier) {
                    id->alias     = self.dyn()->current()
                    id->has_alias = true
                    self.dyn()->advance()
                } else {
                    self.dyn()->report_tok(
                        DiagID::S064E,
                        self.dyn()->current_ptr(),
                        "expected a name after 'as' in ffi import",
                    )
                }
            }

            id->range = start | self.dyn()->prev().range
            return id
        }

        /// # ffi "c++" { decl* }
        if self.dyn()->check(TokenKind::OpLBrace) {
            self.dyn()->advance(T::SkipNL::After) // consume `{`

            var fb = Declarations::FFIBlockDecl::create(
                self.dyn()->ctx,
                start,
                lang_tok,
            )

            var decls: llvm::SmallVector<*Decl, 8>

            while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
                if self.dyn()->check(TokenKind::TkNewLine)
                    || self.dyn()->check(TokenKind::OpSemicolon) {
                    self.dyn()->advance()
                    continue
                }

                self.dyn()->ffi_decl_depth = self.dyn()->ffi_decl_depth + 1
                var d: *Decl? = self.parse_decl()
                self.dyn()->ffi_decl_depth = self.dyn()->ffi_decl_depth - 1
                if d == &null {
                    break
                }

                if !self._stamp_ffi_linkage(
                    unwrap!(d),
                    linkage_kind,
                    lang_tok,
                    ffi_range,
                ) {
                    self.dyn()->diag->report(
                        DiagID::S064E,
                        d->range.start,
                        "this declaration cannot appear in an ffi block",
                    ).first(d->range)->emit()
                }

                decls.push_back(unwrap!(d))
            }

            if self.dyn()->check(TokenKind::OpRBrace) {
                self.dyn()->advance(T::SkipNL::Before) // consume `}`
            } else {
                self.dyn()->diag->report(
                    DiagID::S064E,
                    start.start,
                    "expected '}' to close ffi block",
                ).first(start)->emit()
            }

            fb->body.from_buf(decls.data(), decls.size(), self.dyn()->ctx)
            fb->range = start | self.dyn()->prev().range
            return fb
        }

        /// # ffi "c++" fn foo(...)
        self.dyn()->ffi_decl_depth = self.dyn()->ffi_decl_depth + 1
        var d: *Decl? = self._dispatch_decl()
        self.dyn()->ffi_decl_depth = self.dyn()->ffi_decl_depth - 1
        if d == &null {
            self.dyn()->diag->report(
                DiagID::S064E,
                start.start,
                "expected a declaration, 'import', or '{' after 'ffi \"...\"'",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::ImportDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        if !self._stamp_ffi_linkage(unwrap!(d), linkage_kind, lang_tok, ffi_range) {
            self.dyn()->diag->report(
                DiagID::S064E,
                d->range.start,
                "this declaration cannot have foreign linkage",
            ).first(d->range)->emit()
        }

        return d
    }

    /// stamps FFILinkage on a decl if it carries the mixin.
    ///
    /// ### Returns
    /// true if the stamp succeeded, false if the decl kind doesn't
    /// support foreign linkage.
    priv fn _stamp_ffi_linkage(self,
                               d:         *Decl,
                               kind:      LinkageKind,
                               lang_tok:  Token,
                               ffi_range: SourceRange) -> bool {
        if isa<Declarations::FunctionDecl>(d) {
            cast<Declarations::FunctionDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        if isa<Declarations::ClassDecl>(d) {
            cast<Declarations::ClassDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        if isa<Declarations::StructDecl>(d) {
            cast<Declarations::StructDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        if isa<Declarations::UnionDecl>(d) {
            cast<Declarations::UnionDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            cast<Declarations::TypeAliasDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        if isa<Declarations::VariableDecl>(d) {
            cast<Declarations::VariableDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        if isa<Declarations::ImportDecl>(d) {
            cast<Declarations::ImportDecl>(d)->set_ffi_linkage(
                kind,
                lang_tok,
                ffi_range,
            )

            return true
        }

        return false
    }

    //  eval { decl* }  decl block

    /// index mode: crosses an `eval if` / `eval for` chain without
    /// parsing its statements. With `out`, an `eval if`'s branches
    /// are walked and the declarations written in them land in
    /// `out`; with &null every body is skipped.
    ///
    /// _index_skip_stmt stops at a `;` or a newline, which a C-style
    /// `for` header and an `else` on its own line both contain: here
    /// the header runs to the body's `{`, the body to its `}`, and an
    /// `else` (same line or the next) continues the chain.
    ///
    ///          The walk exists for the importer's parser: EvalIfFolding
    ///          (phase E) hoists the taken branch's declarations, so an
    ///          importer's Sema sees them, but the disambig table built here
    ///          is what the importer's PARSER asks whether `name<T>` is
    ///          generic, and it is frozen long before the fold. A branch that
    ///          hoisted nothing left `pick<i32> + 1` a chain of comparisons in
    ///          every importer. Which branch is taken is not known here, so
    ///          all of them are indexed, like an overload set: a generic in
    ///          any branch makes the name generic, the same over-approximation
    ///          the full-mode symbol index makes (ASTParse::_index_eval_branches).
    ///          The hoist recursion (ASTParse::_index_hoist_decl, EvalBlockDecl)
    ///          puts `out` in the table as if hoisted.
    priv fn _index_eval_chain(self, out: *llvm::SmallVector<*Decl, 8>?) {
        while !self.dyn()->is_eof() {
            var depth: u32 = 0
            while !self.dyn()->is_eof() {
                var k = self.dyn()->resolve_kind_deep(self.dyn()->current_ptr())
                if depth == 0 && k == TokenKind::OpLBrace {
                    break
                }

                // no body before the enclosing closer: malformed, leave it
                if depth == 0 && k == TokenKind::OpRBrace {
                    return
                }

                if k == TokenKind::OpLParen || k == TokenKind::OpLSquare {
                    depth += 1
                } else if k == TokenKind::OpRParen || k == TokenKind::OpRSquare {
                    if depth > 0 {
                        depth -= 1
                    }
                }

                self.dyn()->advance_raw()
            }

            if self.dyn()->is_eof() {
                return
            }

            self.dyn()->advance_raw() // `{`

            if out == &null {
                self.dyn()->_index_skip_block() // through the matching `}`
            } else {
                // The branch body: the loop of _index_walk_body, into `out`.
                // A nested `eval if` is a decl lead-in, so it recurses through
                // _parse_eval_stmt_decl and is hoisted from its own carrier.
                var prev_idx: usize = 0
                var have_prev       = false
                while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
                    if have_prev && self.dyn()->c_idx == prev_idx {
                        self.dyn()->advance()
                        continue
                    }

                    prev_idx  = self.dyn()->c_idx
                    have_prev = true

                    if self.dyn()->check(TokenKind::TkNewLine)
                        || self.dyn()->check(TokenKind::OpSemicolon) {
                        self.dyn()->advance()
                        continue
                    }

                    var k = self.dyn()->resolve_kind_deep(
                        self.dyn()->current_ptr(),
                    )

                    if self._starts_decl_here(k) {
                        var d: *Decl? = self.parse_decl()
                        if d == &null {
                            self.dyn()->_index_skip_stmt()
                        } else {
                            out->push_back(unwrap!(d))
                        }
                    } else {
                        self.dyn()->_index_skip_stmt()
                    }
                }

                if self.dyn()->is_eof() {
                    return
                }

                self.dyn()->advance_raw() // `}`
            }

            if self.dyn()->nl_depth == 0
                && self.dyn()->ig_kind() == TokenKind::TkNewLine
                && self.dyn()->peek_past_nl_kind() == TokenKind::KwElse {
                self.dyn()->advance(T::SkipNL::Only)
            }

            if !self.dyn()->check(TokenKind::KwElse) {
                return
            }

            self.dyn()->advance_raw() // `else`
        }
    }

    /// an `eval if` / `eval for` / `eval assert`
    /// written directly at file scope, in a module or in a type body,
    /// carried by an EvalBlockDecl whose `stmt` is the statement.
    /// Grammar:  'eval' ( if_stmt | for_stmt | assert_tail )
    ///         | 'assert' 'static' assert_tail
    ///
    /// An assertion declares nothing: it stays in its carrier through
    /// Sema, and codegen checks it where what it names is complete
    /// (namespace scope after every definition, or the record's body).
    ///
    /// the statement is the statement parser's own, so the node is
    /// the one file scope and a function body build (a
    /// ConditionalStmt / RangedForStmt / IndexedForStmt with
    /// declarations as DeclStmts in its blocks). Those bodies hold
    /// declarations only, hence the carrier. Which branch is taken,
    /// and putting its declarations into the enclosing scope, is eval
    /// semantics, not the parser's: here the branches' declarations
    /// stay branch-local (eval_branch_dc keeps a module body from
    /// absorbing them), and FeatureGateCheck reports the form as not
    /// yet supported. Index mode walks an `eval if`'s branches into
    /// the carrier's `body` (_index_eval_chain) and skips an
    /// `eval for`, whose body hoists nothing.
    priv fn _parse_eval_stmt_decl(self) -> *Decl {
        var start = self._cur_range()
        var eb    = Declarations::EvalBlockDecl::create(self.dyn()->ctx, start)

        if self.dyn()->mode == T::ParseMode::Index {
            // no braces of its own, and nothing in it is indexed
            if self._eval_assert_ahead() {
                self.dyn()->_index_skip_stmt()
                eb->range = start | self.dyn()->prev().range
                return eb
            }

            if self.dyn()->check_peek(TokenKind::KwIf) {
                var decls: llvm::SmallVector<*Decl, 8>
                self._index_eval_chain(&decls)
                eb->body.from_buf(decls.data(), decls.size(), self.dyn()->ctx)
                eb->range = start | self.dyn()->prev().range
                return eb
            }

            self._index_eval_chain(&null)
            eb->range = start | self.dyn()->prev().range
            return eb
        }

        if self.dyn()->check_peek(TokenKind::KwIf) && self.dyn()->tu != &null {
            self.dyn()->tu->has_eval_if = true
        }

        var saved_dc = self.dyn()->eval_branch_dc
        self.dyn()->eval_branch_dc = self.dyn()->scope.current_dc()
        var s = self.dyn()->parse_stmt()
        self.dyn()->eval_branch_dc = saved_dc

        if s == &null {
            return (Declarations::EvalBlockDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        eb->stmt  = s
        eb->range = start | self.dyn()->prev().range
        return eb
    }

    /// parses a decl-only eval block at namespace/type scope.
    /// Grammar:  'eval' '{' decl* '}'
    priv fn _parse_eval_block_decl(self) -> *Decl {
        var start = self._cur_range()
        self.dyn()->advance(T::SkipNL::After) // consume `eval`

        if !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace) {
            self.dyn()->diag->report(
                DiagID::S050E,
                start.start,
                "expected '{' after 'eval'",
            ).first(start)->emit()
            self._sync_decl(Self::DeclSyncCtx::TopLevel)
            return (Declarations::EvalBlockDecl::create_error(
                self.dyn()->ctx,
                start | self.dyn()->prev().range,
            ))
        }

        self.dyn()->advance(T::SkipNL::After) // consume `{`

        var eb = Declarations::EvalBlockDecl::create(self.dyn()->ctx, start)
        var decls: llvm::SmallVector<*Decl, 8>

        while !self.dyn()->is_eof() && !self.dyn()->check(TokenKind::OpRBrace) {
            if self.dyn()->check(TokenKind::TkNewLine)
                || self.dyn()->check(TokenKind::OpSemicolon) {
                self.dyn()->advance()
                continue
            }

            var d: *Decl? = self.parse_decl()
            if d == &null {
                break
            }

            decls.push_back(unwrap!(d))
        }

        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->advance(T::SkipNL::Before) // consume `}`
        } else {
            self.dyn()->diag->report(
                DiagID::S051E,
                start.start,
                "expected '}' to close eval block",
            ).first(start)->emit()
        }

        eb->body.from_buf(decls.data(), decls.size(), self.dyn()->ctx)
        eb->range = start | self.dyn()->prev().range
        return eb
    }

    //  Recovery

    /// consumes tokens until a declaration boundary or stop delimiter.
    ///
    /// delimiter-aware (tracks ()/[]/{} and <> for generics). Stops
    /// at depth 0 on a decl lead-in keyword, a `}` closing the
    /// enclosing scope, a newline/`;` at top level, or EOF. Capped at
    /// MAX_SYNC tokens.
    priv fn _sync_decl(self, ctx: Self::DeclSyncCtx) {
        var   bp:       i32 = 0   // paren
        var   bs:       i32 = 0   // square
        var   bb:       i32 = 0   // brace
        var   ba:       i32 = 0   // angle (generics)
        var   consumed: u32 = 0
        const max_sync: u32 = 128

        while !self.dyn()->is_eof() {
            if consumed >= max_sync {
                return
            }

            ++consumed

            var k = self.dyn()->ig_kind()

            if k == TokenKind::OpLParen {
                ++bp
            } else if k == TokenKind::OpLSquare {
                ++bs
            } else if k == TokenKind::OpLBrace {
                ++bb
            } else if k == TokenKind::OpLess {
                ++ba
            } else if k == TokenKind::OpRParen {
                if bp == 0 && ctx == Self::DeclSyncCtx::Params {
                    return
                }

                if bp > 0 {
                    --bp
                }
            } else if k == TokenKind::OpRSquare {
                if bs > 0 {
                    --bs
                }
            } else if k == TokenKind::OpGreater {
                if ba == 0 && ctx == Self::DeclSyncCtx::Generics {
                    return
                }

                if ba > 0 {
                    --ba
                }
            } else if k == TokenKind::OpRBrace {
                if bb == 0 {
                    // closer of the enclosing type/module body don't consume.
                    return
                }

                --bb
            } else if bp == 0 && bs == 0 && bb == 0 && ba == 0 {
                if ctx == Self::DeclSyncCtx::Params || ctx == Self::DeclSyncCtx::Generics {
                    if k == TokenKind::OpComma {
                        return
                    }

                    if k == TokenKind::OpPipe
                        || k == TokenKind::OpPipePipe
                        || k == TokenKind::OpLBrace {
                        return
                    }
                }

                if ctx == Self::DeclSyncCtx::TopLevel {
                    if k == TokenKind::TkNewLine || k == TokenKind::OpSemicolon {
                        return
                    }

                    if self._starts_decl_here(k) {
                        return
                    }
                }

                if ctx == Self::DeclSyncCtx::TypeBody {
                    // member lead-ins inside a type body.
                    if k == TokenKind::KwFn
                        || k == TokenKind::KwVar
                        || k == TokenKind::KwConst
                        || k == TokenKind::KwStatic
                        || k == TokenKind::KwEval
                        || k == TokenKind::KwThread
                        || k == TokenKind::KwClass
                        || k == TokenKind::KwStruct
                        || k == TokenKind::KwEnum
                        || k == TokenKind::KwUnion
                        || k == TokenKind::KwInterface
                        || k == TokenKind::KwType
                        || k == TokenKind::KwOverride
                        || k == TokenKind::KwVirtual
                        || k == TokenKind::KwFinal
                        || k == TokenKind::KwMutable {
                        return
                    }
                }
            }

            self.dyn()->advance()
        }
    }

    /// Sync, then guarantee the cursor moved. For use inside recovery LOOPS:
    /// _sync_decl stops ON a boundary token without consuming it, which is
    /// correct positioning but spins a caller that retries from the same spot.
    priv fn _sync_decl_progress(self, ctx: Self::DeclSyncCtx) {
        var before = self.dyn()->current_ptr()
        self._sync_decl(ctx)
        // at EOF "no progress" is the end, not a stuck token: advancing there
        // would null out prev() too, and the caller's loop ends on is_eof().
        if self.dyn()->is_eof() {
            return
        }

        if self.dyn()->current_ptr() == before {
            self.dyn()->advance()
        }
    }

    /// The top-level loop's recovery after an item that failed: to the
    /// next line or declaration, always moving.
    pub fn sync_top_level_progress(self) {
        self._sync_decl_progress(Self::DeclSyncCtx::TopLevel)
    }

    // Closures

    /// Parses a complete closure signature with structured error recovery.
    pub fn _parse_closure_sig(self) -> (FrozenList<*Declarations::ParamDecl>, FrozenList<*Declarations::GenericParamDecl>, FrozenList<ClosureExpr::Capture>, Declarations::FnModifier, *Type?, bool, bool) {
        var gparams:            llvm::SmallVector<*Declarations::GenericParamDecl, 2>
        var params:             llvm::SmallVector<*Declarations::ParamDecl, 4>
        var captures:           llvm::SmallVector<ClosureExpr::Capture, 4>
        var ret_type:           *Type?                                                = null
        var explicit_no_capture                                                       = false
        var is_noreturn                                                               = false
        var errs_at_start = self.dyn()->diag->error_count()

        // optional generic params: `fn <T> |captures| (params) -> T`
        if self.dyn()->check(TokenKind::OpLess) {
            self._parse_generic_params(&gparams)
        }

        // parameter list: `(x: i32, y: i32)`
        self.dyn()->closure_params_end = SourceRange::invalid()
        if self.dyn()->check(TokenKind::OpLParen) {
            self._parse_param_list(&params)
            if self._prev_kind() == TokenKind::OpRParen {
                self.dyn()->closure_params_end = self._prev_range()
            }
        }

        // Recovery: If parameter list parsing exited unexpectedly or left corrupt tokens,
        // synchronize up to the next logical milestone before proceeding.
        if !self.dyn()->check(TokenKind::OpPipe)
            && !self.dyn()->check(TokenKind::OpPipePipe)
            && !self.dyn()->check(TokenKind::OpArrow)
            && !self.dyn()->_skip_nl_if_next(TokenKind::OpLBrace)
            && !self.dyn()->check(TokenKind::OpEqual)
            && !self._is_closure_modifier(self.dyn()->ig_kind())
            && !self.dyn()->is_eof() {
            // The skip below may drop tokens; when it does and the lists
            // above said nothing, say it here. Silent, it ate `main` from
            // `fn` NEWLINE `fn main() -> i32 { }` and `::gf(a: i32)` from
            // `fn ::gf(a: i32) -> i32 { }`, leaving the body's names
            // undeclared with no reason given.
            var r      = self._cur_range()
            var k      = self.dyn()->ig_kind()
            var at_idx = self.dyn()->c_idx
            self._sync_to_closure_milestone()
            // Stopped at EOF, the body check after it reports S054E; stopped
            // at a milestone, a body follows and nothing else would speak.
            if self.dyn()->c_idx != at_idx
                && (!self.dyn()->is_eof())
                && self.dyn()->diag->error_count() == errs_at_start {
                self.dyn()->diag->report(
                    DiagID::S047E,
                    r.start,
                    f"unexpected '{token_kind_to_readable_string(k)}' in a closure signature; " + "expected '(' and the parameters, '|' and the captures, '->', '{' or '='",
                ).first(r | self._prev_range())->emit()
            }
        }

        // capture list: `|a, *b|` / `|*|` / `||`
        self.dyn()->closure_cap_range = SourceRange::invalid()
        if self.dyn()->check(TokenKind::OpPipe) {
            var cap_start     = self._cur_range()
            var spelled_empty = self._parse_capture_list(&captures)
            self.dyn()->closure_cap_range = cap_start | self._prev_range()
            // `| |` is the empty list spelled apart: no captures, as `||` is.
            // Keyed on the tokens, not on captures.size(): see the callee.
            explicit_no_capture = spelled_empty
        } else if self.dyn()->check(TokenKind::OpPipePipe) {
            self.dyn()->closure_cap_range = self._cur_range()
            self.dyn()->advance() // consume `||`
            explicit_no_capture = true
        }

        // capture list: `|a, *b|` / `|*|` / `||`
        if self.dyn()->check(TokenKind::OpPipe) {
            self._parse_capture_list(&captures)
        }

        // trailing modifiers: panic(set) / volatile / async; the other
        // function modifiers are reported (S047E) and skipped
        var modifiers = Declarations::FnModifier::None
        self.dyn()->closure_panic_set   = FrozenList<*Type>::empty()
        self.dyn()->closure_panic_range = SourceRange::invalid()
        while true {
            if self.dyn()->check(TokenKind::KwConst)
                || self.dyn()->check(TokenKind::KwUnsafe)
                || self.dyn()->check(TokenKind::KwEval)
                || self.dyn()->check(TokenKind::KwFinal)
                || self.dyn()->check(TokenKind::KwInline)
                || self.dyn()->check(TokenKind::KwVirtual)
                || self.dyn()->check(TokenKind::KwOverride) {
                var r = self._cur_range()
                var kw = token_kind_to_readable_string(
                    self.dyn()->resolve_kind_deep(self.dyn()->current_ptr()),
                )

                self.dyn()->diag->report(
                    DiagID::S047E,
                    r.start,
                    f"'{kw}' is not a valid closure modifier",
                ).first(r)->emit()
                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwPanic) {
                modifiers |= Declarations::FnModifier::IsPanic
                var pk = self._cur_range()
                self.dyn()->advance()
                if self.dyn()->check(TokenKind::OpLParen) {
                    var pset: llvm::SmallVector<*Type, 4>
                    self.dyn()->parse_panic_set(&pset)
                    self.dyn()->closure_panic_set.from_buf(
                        pset.data(),
                        pset.size(),
                        self.dyn()->ctx,
                    )
                }

                self.dyn()->closure_panic_range = pk | self._prev_range()
            } else if self.dyn()->check(TokenKind::KwVolatile) {
                modifiers |= Declarations::FnModifier::IsVolatile
                self.dyn()->advance()
            } else if self.dyn()->check(TokenKind::KwAsync) {
                modifiers |= Declarations::FnModifier::IsAsync
                self.dyn()->advance()
            } else {
                break
            }
        }

        // return type: `-> T`
        if self.dyn()->check(TokenKind::OpArrow) {
            self.dyn()->advance(T::SkipNL::After) // consume `->`
            if self.dyn()->check(TokenKind::OpExclaim) {
                is_noreturn = true
                self.dyn()->advance() // consume `!`
            } else {
                var rty: *Type? = self.dyn()->parse_type()
                if rty != &null && !is_recovery(rty) {
                    ret_type = rty
                }
            }
        }

        var gp_list:  FrozenList<*Declarations::GenericParamDecl>
        var p_list:   FrozenList<*Declarations::ParamDecl>
        var cap_list: FrozenList<ClosureExpr::Capture>

        gp_list.from_buf(gparams.data(), gparams.size(), self.dyn()->ctx)
        p_list.from_buf(params.data(), params.size(), self.dyn()->ctx)
        cap_list.from_buf(captures.data(), captures.size(), self.dyn()->ctx)

        return (p_list, gp_list, cap_list, modifiers, ret_type, explicit_no_capture, is_noreturn)
    }
}
