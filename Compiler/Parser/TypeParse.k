/// --- The Kairo Project --------------------------- Parser/TypeParse.k --- ///
///
///   The type expression parser mixin.
///
///     Handles: *T, atomic T, Foo, Foo<T>, (T1, T2), (T) -> U
///     (const/atomic/unsafe/eval/async are TypeQual flags, not wrapper nodes)
///     Derives from ASTParse which provides: check, match_tok, expect, advance,
///     ctx, diag, is_eof, current, peek, prev, current_ptr,
///     consume_leading_quals, apply_quals, consume_leading_annotations,
///     apply_annotations_to_node, depth, etc.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the Kairo
///   Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE SPDX-License-Identifier:
///   Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception Copyright (c) 2026 Kairo Software
///   Foundation
///
/// ----------------------------------------------------------------------- ///

ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "set"

import API::LinkABI::{
    CALL_CONV_PRESERVE_ALL,
    CALL_CONV_PRESERVE_MOST,
    CALL_CONV_PRESERVE_NONE,
}
import AST::CodeCompleteConsumer::CompletionContextKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LangAttrs,
    TUPLE_MAX_ARITY,
}
import AST::Mixin::TypeQual::TypeQual
import AST::Node::Base::{
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    builtin_for_token,
}
import AST::Node::Casting::{
    cast,
    is_recovery,
    isa,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types
import AST::ParamMode::ParamMode
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Parser::ExprParse::{
    ExprStopBit,
    SyncCtx,
}
import Parser::LexicalScope::PendingQuals
import Parser::Shared::ImportGrammar::is_primitive_type_word
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_builtin,
    is_keyword,
    token_kind_to_readable_string,
}

/// CRTP mixin providing type expression parsing for the Kairo parser.
///
/// concrete parser type `T` (always `ASTParse`) derives
/// `TypeParse::<T>` to inherit all type-position productions. the
/// mixin owns no state beyond a monotonic `inferred_type_counter`
/// and a static token-kind lookup table used for leaf-type dispatch.
///
/// \par grammar coverage
/// handles pointer types (`*T`, `*const T`, `**T`), parenthesized groupings and
/// tuples (`(T)`, `(T, U)`), fixed arrays and vectors (`[T; N]`, `[T]`), set
/// and map types (`{T}`, `{K: V}`), function pointer types (`fn(T) -> U`), and
/// leaf named/builtin types. qualifier keywords (`const`, `atomic`, `unsafe`,
/// `eval`, `async`) are consumed by the caller (`parse_type`) via
/// `consume_leading_quals` and applied as `TypeQual` flags on the returned node
/// they do not produce wrapper AST nodes.
///
/// \par entry point
/// `parse_type()` is the single public entry point. it strips leading
/// annotations and qualifiers, dispatches to `parse_primary_type`, and applies
/// the collected qualifiers to the result. all other `_parse_*` methods are
/// private productions called from the primary dispatch.
///
/// \par error recovery
/// every production constructs a valid AST node on all paths, using
/// `create_error` factory methods to produce recovery sentinels that suppress
/// cascading diagnostics in sema. `_sync_type` implements delimiter-aware token
/// skipping with a 64-token runaway cap and configurable sync contexts
/// (`SyncCtx`).
///
/// \par code completion
/// `TkCodeComplete` tokens are checked at each delimiter boundary and forwarded
/// to `CompletionContextKind::TypeRef` via `maybe_complete` before returning an
/// error node, allowing the LSP to offer type-position completions mid-parse.
///
/// \par flag propagation
/// child element types propagate their `TypeQual` flags upward into composite
/// nodes (tuples, arrays, vectors, maps, sets) via `propagate_flags`. That way
/// effect qualifiers on inner types are visible to sema without
/// re-traversal.
///
/// \par limitations
/// `_parse_qual_type` currently produces a bare `NamedType` from a single
/// identifier token. template arguments (`Foo::<T>`) and scoped paths
/// (`Foo::Bar`) are not yet handled; these require integration with the
/// `ChainExpr` parser (tracked as a FIXME). `_parse_const_expr` only accepts
/// integer literals; full constant folding is deferred until the expression
/// parser is complete.
///
/// See ASTParse, TypeQual, Type, TupleType, PointerType, FixedArrayType.
// TODO(DUCK-GENERIC): T uses _consume_mode, _peek_mode, advance, advance_raw, apply_annotations_to_node, apply_quals, at_value_expr_continuation, c_idx, check, check_peek, check_prev, consume_leading_annotations, ... (32). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> TypeParse {
    var inferred_type_counter: u32 = 0

    /// The `>>` debt. The lexer gives `>>` as one token, so a nested generic
    /// whose `>` is the first half closes itself and owes the second half to
    /// the list around it. close_shift() consumes the `>>` and sets it
    /// through owe_close(), the one writer; pay_close() settles it (test
    /// and clear, and closes the owed list), forgive_close() drops one
    /// nobody is owed, owes_close() looks without settling. Only 0 or 1:
    /// `>>>` reaches the parser as `>>` then `>`, so it needs no more, and
    /// owing twice is owing one. `>=` and `>>=` close a list by narrowing
    /// their token (_split_close), which owes nothing.
    ///
    /// Part of a speculation's checkpoint (ASTParse::checkpoint), so a
    /// rollback cannot leave a debt behind that a later list pays wrongly.
    pub var _angle_debt: u8 = 0

    /// The generic argument list being read: the index of its first token,
    /// and whether it, or a list around it, is read on speculation
    /// (ExprParse::angle_closes).
    pub var _angle_from:  usize = 0
    pub var _angle_guess: bool  = false

    /// An operator may follow the type being read (`x as Foo<N> - 1`).
    pub var _operand_type: bool = false

    /// a type that an operator may follow: a cast's, `sizeof`'s.
    pub fn parse_operand_type(self) -> *Type? {
        var was = self._operand_type
        self._operand_type = true
        var ty: *Type? = self.parse_type()
        self._operand_type = was
        return ty
    }

    /// a nested generic consumed `>>`: the enclosing list's `>` is gone.
    pub inline fn owe_close(self) {
        self._angle_debt = 1
    }

    /// consumes the `>>` under the cursor as the closer of the current
    /// list (its newline guard pops here) and of the list around it,
    /// which is owed its `>`. The newline after the `>>` is left for
    /// pay_close or forgive_close to settle: the guard of the list
    /// around is still pushed, and skipping on it read the next line as
    /// the token after the generic arguments (`var e = f<i32, B<i32>>`
    /// newline `return 0` rolled back to a comparison).
    pub inline fn close_shift(self) {
        self.owe_close()
        self.dyn()->nl_pop()
        self.dyn()->advance_raw(1)
    }

    /// settles the debt if there is one: the caller's list is closed,
    /// so its newline guard pops here, and the newline after the `>>`
    /// is skipped only when a bracket around the list suppresses it,
    /// as after a `>` (ASTParse::advance_raw).
    ///
    /// ### Returns
    /// true if a `>` was owed (the caller's list is closed).
    pub inline fn pay_close(self) -> bool {
        if self._angle_debt == 0 {
            return false
        }

        self._angle_debt = 0
        self.dyn()->nl_pop()
        self.dyn()->settle_nl()
        return true
    }

    /// drops a debt without using it: after a list nothing encloses
    /// (a `>>` there owes no one, and its newline is settled here), and
    /// the defensive clears at a list's start, where a debt can only be
    /// stale.
    pub inline fn forgive_close(self) {
        if self._angle_debt != 0 {
            self._angle_debt = 0
            self.dyn()->settle_nl()
        }
    }

    /// is a `>` owed? Settles nothing.
    pub inline fn owes_close(self) -> bool {
        return self._angle_debt != 0
    }

    /// Kinds that start a type: the primitive `@`-types, the builtins,
    /// identifiers and `self`: ExprParse::_is_expr_ident_kind's set plus the
    /// primitive types.
    priv static fn _is_type_tok_kind(k: TokenKind) -> bool {
        return k == TokenKind::LitIdentifier
            || k == TokenKind::KwSelf
            || is_primitive_type_word(k)
            || is_builtin(k)
    }

    /// ExprParse::_sync_expr in a type position, where a `->` at
    /// depth 0 is a boundary too.
    priv inline fn _sync_type(self,
                              ctx:             SyncCtx,
                              paren_depth:     i32  = 0,
                              square_depth:    i32  = 0,
                              brace_depth:     i32  = 0,
                              stop_at_newline: bool = false) {
        self.dyn()->_sync_expr(
            ctx,
            paren_depth,
            square_depth,
            brace_depth,
            stop_at_newline,
            true,
        )
    }

    /// ExprParse::_sync_expr_progress in a type position (a `->` at
    /// depth 0 is a boundary too): returns true when the cursor is
    /// left on an owned closer or EOF.
    priv fn _sync_type_progress(self,
                                ctx:             SyncCtx,
                                paren_depth:     i32  = 0,
                                square_depth:    i32  = 0,
                                brace_depth:     i32  = 0,
                                stop_at_newline: bool = false) -> bool {
        return self.dyn()->_sync_expr_progress(
            ctx,
            paren_depth,
            square_depth,
            brace_depth,
            stop_at_newline,
            true,
        )
    }

    /// performs a static downcast of `self` to the generic parser type
    /// `T`.
    ///
    /// this is a CRTP helper that allows `TypeParse` to access the
    /// full
    /// state and methods of the concrete parser implementation
    /// (usually `ASTParse`) without virtual dispatch overhead.
    ///
    /// ### Returns
    /// a pointer to the derived `T` instance.
    inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// creates a placeholder error type for failed type resolutions.
    ///
    /// constructs a `ChainType` in the error state via
    /// `ChainType::create_error`.
    /// this node serves as a sentinel in the AST to prevent further
    /// cascading errors during semantic analysis after a primary parse
    /// failure.
    ///
    /// ### Parameters
    /// - `range`: the source location where the type resolution failed.
    ///
    /// ### Returns
    /// a pointer to the newly allocated error-state type node.
    priv inline fn _error_type(self, range: SourceRange) -> *Type {
        return Types::ChainType::create_error(self.dyn()->ctx, range)
    }

    /// top-level entry point for parsing a type expression.
    ///
    /// handles the full lifecycle of type parsing, including
    /// annotation processing,
    /// qualifier application, and primary type resolution.
    ///
    /// examples:
    /// ```
    /// var x: *const u32; // parses '*const u32' fn foo(a: [i32; 10]);
    /// // parses '[i32; 10]'
    /// ```
    ///
    /// the method first strips leading annotations (e.g., `@maybe_unused`) and
    /// qualifiers (e.g., `const`, `unsafe`), then descends into primary type
    /// parsing.
    ///
    /// ### Parameters
    /// - `is_inferred`: if true, skips parsing and creates an `InferredType`
    ///   node.
    ///    used for `var` declarations without explicit types.
    /// - `skip_newline`: if true, the parser will ignore leading newlines
    ///   before the
    ///   type tokens.
    ///
    /// ### Returns
    /// a pointer to the parsed `Type` node, or `null` on exhaustion or
    /// error.
    /// `pointee` leaves a trailing `?` or `...` for the caller: a pointer's
    /// pointee is parsed that way, so `*T?` is a nullable POINTER, `(*T)?`,
    /// as nullables.md and pointers.md write it, and `*T...` repeats the
    /// pointer over the pack, `(*T)...`. A pointer to a nullable is spelled
    /// `*(T?)`; `*(T...)` names no type.
    ///
    /// a bound's type: an `impl` / `derives` bound of a generic
    /// parameter, an inherit list, or a `requires` constraint. Only
    /// here may the path be rooted, `::m::I`; see the gate in
    /// the primary dispatch. Generic arguments inside the bound
    /// inherit it.
    fn parse_bound_type(self) -> *Type? {
        var saved = self.dyn()->rooted_type_ok
        self.dyn()->rooted_type_ok = true
        var *t? = self.parse_type()
        self.dyn()->rooted_type_ok = saved
        return t
    }

    fn parse_type(self,
                  is_inferred:  bool = false,
                  skip_newline: bool = false,
                  gen_arg:      bool = false,
                  pointee:      bool = false) -> *Type? {
        if self.dyn()->is_eof() {
            return &null
        }

        if !self.dyn()->enter_depth() {
            return &null
        }

        if is_inferred {
            var prev_tok = self.dyn()->prev()

            if prev_tok.kind == TokenKind::TkUnknown {
                var cur_ptr = self.dyn()->current_ptr()
                var loc = if (!self.dyn()->off_end()) => (cur_ptr->range.start)
                          else => SourceLocation()

                self.dyn()->diag->report(
                    DiagID::S053E,
                    loc,
                    "unexpected start of input, expected type",
                ).emit()
                self.dyn()->exit_depth()
                return &null
            }

            var rt = Types::InferredType::create(
                self.dyn()->ctx,
                prev_tok.range,
                self.inferred_type_counter,
            )

            ++self.inferred_type_counter

            self.dyn()->exit_depth()
            return rt
        }

        // A passing mode is not part of a type. Asked BEFORE the annotation
        // scan below: `@inout` is `@` + identifier, which it would otherwise
        // swallow as an attribute and never report. Consumed so the type
        // that follows still parses. The fn-pointer parameter list takes its
        // modes itself (_parse_fn_ptr_params) and never lets one reach here.
        if self.dyn()->_peek_mode() != ParamMode::Value {
            var mr = self.dyn()->_consume_mode()
            self.dyn()->diag->report(
                DiagID::S069E,
                mr.start,
                f"a passing mode is not part of a type; write it on the parameter ('{LangAttrs::at(LangAttrs::param_inout())} x: T'); " + f"in a function pointer type the mode goes before the parameter type ('fn({LangAttrs::at(LangAttrs::param_inout())} T)')",
            ).first(mr)->emit()
        }

        var annot: T::PendingAnnotations
        var quals: T::PendingQuals

        self.dyn()->consume_leading_annotations(&annot)
        self.dyn()->consume_leading_quals(&quals)

        var ty: *Type? = self.parse_primary_type(skip_newline, gen_arg)
        if ty == &null {
            self.dyn()->exit_depth()
            return &null
        }

        // secondary pass
        // a pointee's suffixes belong to the pointer it is the pointee of.
        // none while a `>>` owes the list around us its `>`: that list is
        // closed too, so the suffix is the outer type's (`A<B<i32>>?` is a
        // nullable `A`, never `A<B<i32>?>`)
        var takes_suffix = !pointee && !self.owes_close()
        if takes_suffix
            && (self.dyn()->check(TokenKind::OpQuestion)
                || self.dyn()->check(TokenKind::OpQuestionQuestion)) {
            ty = self._parse_nullable_type(ty)
        } else if takes_suffix && self.dyn()->check(TokenKind::OpEllipsis) {
            ty = self._parse_pack_expansion_type(ty)
        }

        self.dyn()->apply_quals(unwrap!(ty), &quals)
        self.dyn()->apply_annotations_to_node(ty, &annot)

        // `unsafe` on a pointer is not just a qualifier bit: `unsafe *T` is a
        // distinct canonical from `*T`, and the store keys on the field rather
        // than on flags. The bit stays in `flags` for the printer.
        if unwrap!(ty)->kind == TypeKind::PointerType && unwrap!(ty)->is_unsafe() {
            cast<Types::PointerType>(unwrap!(ty))->is_unsafe_ptr = true
        }

        // Likewise `unsafe fn(A) -> R`: the raw function pointer, a canonical
        // of its own (CanonicalTypeStore::func), not the `fn` value.
        if unwrap!(ty)->kind == TypeKind::FunctionPointerType && unwrap!(ty)->is_unsafe() {
            cast<Types::FunctionPointerType>(unwrap!(ty))->is_raw = true
        }

        self.dyn()->exit_depth()
        return ty
    }

    /// dispatches the current token to the correct primary type
    /// production.
    ///
    /// this is the central recursion point for type parsing after any
    /// leading
    /// qualifiers (like `const` or `unsafe`) or annotations have been
    /// consumed by `parse_type`. it handles structural types
    /// (pointers, arrays, functions) and leaf types (built-ins,
    /// identifiers).
    ///
    /// ### Parameters
    /// - `skip_newline`: if true, leading `TkNewLine` tokens are consumed and
    ///   ignored.
    ///    useful in contexts where a type is expected across
    ///    a line boundary, such as after an assignment
    ///    operator.
    ///
    /// ### Returns
    /// a pointer to the parsed `Type` node, or `_error_type` if no
    /// valid
    /// type production could be matched. returns null only on `is_eof`.
    fn parse_primary_type(self, skip_newline: bool = false, gen_arg: bool = false) -> *Type? {
        if self.dyn()->is_eof() {
            return &null
        }

        if skip_newline {
            while self.dyn()->check(TokenKind::TkNewLine) {
                self.dyn()->advance() // consume newlines
                if self.dyn()->is_eof() {
                    return &null
                }
            }
        }

        var cur_ptr = self.dyn()->current_ptr()
        if self.dyn()->off_end() {
            return &null
        }

        var cur_range = cur_ptr->range

        // pointer types: `*T`, `*const T`, etc.
        if self.dyn()->check(TokenKind::OpStar) {
            return self._parse_pointer_type()
        }

        // braced types: currently used for structural records or inline unions.
        if self.dyn()->check(TokenKind::OpLBrace) {
            return self._parse_braced_type()
        }

        // parenthesized types: `(T)` or tuple types `(T, U)`.
        if self.dyn()->check(TokenKind::OpLParen) {
            return self._parse_paren_type()
        }

        // square bracket types: arrays `[T; N]` or slices `[T]`.
        if self.dyn()->check(TokenKind::OpLSquare) {
            return self._parse_square_type()
        }

        // function pointer types: `fn(args) -> Ret`.
        if self.dyn()->check(TokenKind::KwFn) {
            return self._parse_fn_ptr_type()
        }

        if self.dyn()->check(TokenKind::OpEllipsis) {
            return self._parse_variadic_type()
        }

        // `Self` alone is a SelfType. `Self::Inner` is a chain whose head is
        // the enclosing type; only T can step into it, so hand it the chain.
        if self.dyn()->check(TokenKind::BiSelf) {
            if self.dyn()->check_peek(TokenKind::OpColonColon) {
                return self._parse_qual_type()
            }

            return self._parse_self_type()
        }

        if self.dyn()->check(TokenKind::KwTypeOf) {
            return self._parse_typeof_type()
        }

        // `ffi::ref<T>` / `ffi::mref<T>`: a C++ reference return.
        // Parsed wherever a type may stand, so a misplaced one gets
        // FfiRefReturnCheck's one error, not a cascade from `ffi`.
        if self.dyn()->check(TokenKind::KwFfi) && self.dyn()->check_peek(TokenKind::OpColonColon) {
            return self._parse_ffi_ref_type()
        }

        if self.dyn()->check(TokenKind::TkCodeComplete) {
            self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
            self.dyn()->advance(T::SkipNL::After) // consume code complete token and any newlines after it
            return self._error_type(cur_range)
        }

        // leaf types: built-ins (u32, f64, etc.), `Self`, or identifiers.
        if self.dyn()->check(
            fn(k: TokenKind) -> bool {
                return Self::_is_type_tok_kind(k)
            },
        ) {
            return self._parse_qual_type()
        }

        // `::m::I` in a bound: a path from the file's root, as `::m::f()` is
        // in an expression (ChainBinding anchors that at the TU). Without this a
        // generic list or a requires clause would refuse it with S049E / S053E.
        // Bounds only (parse_bound_type): the docs give no rooted
        // type anywhere else, so there it stays S053E below.
        if self.dyn()->rooted_type_ok
            && self.dyn()->check(TokenKind::OpColonColon)
            && self.dyn()->ig_peek_kind() == TokenKind::LitIdentifier {
            return self._parse_qual_type()
        }

        // no type production matched. in a generic-argument position a value
        // expression is legal (const/value generic args like `Array<i32, 12>`),
        // so fall through to parsing the token as a value expression wrapped in
        // a TypeExpr. StopAngle|StopComma keeps `parse_expr` from swallowing the
        // `>`/`>>` closer or the `,` separator as binary operators. Outside
        // generic args (sizeof/alignof/typeof operands, param/tuple types, ...)
        // a bare value is still an error, so the diagnostic below stands.
        if gen_arg {
            return self._parse_generic_value_arg()
        }

        // a macro use the preprocessor already reported (a bare `NAME!` no
        // table knows, in a file with no ffi import): one error at the use,
        // none here, as in the expression parser
        if self.dyn()->_is_rejected_macro_use(self.dyn()->resolve_deep(cur_ptr)) {
            self.dyn()->advance()
            return self._error_type(cur_range)
        }

        // no production matched; report error and attempt recovery.
        var resolved_kind = self.dyn()->resolve_kind_deep(cur_ptr)
        self.dyn()->report_tok(
            DiagID::S053E,
            cur_ptr,
            f"expected type, found '{token_kind_to_readable_string(resolved_kind)}'",
        )

        // as in the expression parser's no-match path: a terminator, or a
        // closer whose opener is still open, ends something around the
        // missing type (`var x:` then the body's `}`) and is left for the
        // loop that owns it.
        var k    = resolved_kind
        var keep = k == TokenKind::OpSemicolon || k == TokenKind::TkNewLine || k == TokenKind::TkEof
        if k == TokenKind::OpRBrace || k == TokenKind::OpRParen || k == TokenKind::OpRSquare {
            keep = self.dyn()->operand_closer_is_owned()
        }

        if !keep {
            self.dyn()->advance() // junk in type position (a stray closer included)
        }

        return self._error_type(cur_range)
    }

    /// `ffi::ref<T>` (C++ `T&`; `ffi::ref<const T>` is `const T&`) or
    /// `ffi::mref<T>` (`T&&`). The referee's own `const` is the C++ one, so
    /// it is parsed as any generic argument is. The node is the C++
    /// reference type imports already build, marked as written
    /// (`ffi_spelled`): the printer spells it back and FfiRefReturnCheck
    /// decides whether it stands where one may.
    priv inline fn _parse_ffi_ref_type(self) -> *Type {
        var start = self.dyn()->current_ptr()->range
        self.dyn()->advance() // `ffi`
        var sep = self.dyn()->current_ptr()->range
        self.dyn()->advance() // `::`

        var *nt = self.dyn()->current_ptr()
        var nm  = ""
        if !self.dyn()->off_end() && nt->kind == TokenKind::LitIdentifier {
            nm = self.dyn()->ctx->get_spelling(*nt)
        }

        if nm != "ref" && nm != "mref" {
            var at = if (nt != &null) => (nt->range) else => sep
            self.dyn()->diag->report(
                DiagID::S092E,
                at.start,
                "expected 'ref' or 'mref' after 'ffi::'; a C++ reference return is written 'ffi::ref<T>', 'ffi::ref<const T>' or 'ffi::mref<T>'",
            ).first(at)->emit()
            if nt != &null && nt->kind == TokenKind::LitIdentifier {
                self.dyn()->advance()
                if self.dyn()->check(TokenKind::OpLess) {
                    var skipped: llvm::SmallVector<Types::ChainType::GenericArg, 4>
                    self._parse_generic_args(&skipped)
                }
            }

            return self._error_type(start | self.dyn()->prev().range)
        }

        self.dyn()->advance() // `ref` / `mref`
        if !self.dyn()->check(TokenKind::OpLess) {
            var at = self.dyn()->prev().range
            self.dyn()->diag->report(
                DiagID::S092E,
                at.start,
                f"'ffi::{nm}' takes the referenced type: 'ffi::{nm}<T>'",
            ).first(start | at)->emit()
            return self._error_type(start | at)
        }

        var args: llvm::SmallVector<Types::ChainType::GenericArg, 4>
        self._parse_generic_args(&args)
        var full = start | self.dyn()->prev().range
        if args.size() != 1 || is_null_addr(args[0].ty) || args[0].name_range.start.is_valid() {
            self.dyn()->diag->report(
                DiagID::S092E,
                full.start,
                f"'ffi::{nm}' takes exactly one type, the referenced one: 'ffi::{nm}<T>'",
            ).first(full)->emit()
            return self._error_type(full)
        }

        if nm == "mref" {
            var unsafe *rr = Types::CXXRValueRefType::create(
                self.dyn()->ctx,
                full,
                args[0].ty,
            )

            rr->ffi_spelled = true
            return rr
        }

        var unsafe *lr = Types::CXXLValueRefType::create(
            self.dyn()->ctx,
            full,
            args[0].ty,
        )

        lr->ffi_spelled = true
        return lr
    }

    priv inline fn _parse_self_type(self) -> *Types::SelfType {
        var tok = self.dyn()->current()
        var ty  = Types::SelfType::create(self.dyn()->ctx, tok.range)
        self.dyn()->advance() // consume `Self`
        return ty
    }

    priv inline fn _parse_typeof_type(self) -> *Types::TypeOfType {
        var tok         = self.dyn()->current()
        var start_range = tok.range

        self.dyn()->advance() // consume `typeof`

        // A prefix-level operand: the `=` of `var y: typeof x = 100` is the
        // declaration's, not an assignment inside the typeof. No struct
        // literal: the `{` of `-> typeof x { ... }` opens the body.
        var inner: *Expr? = self.dyn()->parse_typeof_operand(
            self.dyn()->stop_on(T::ExprStopKind::NoStructLiteral),
        )

        if inner == &null {
            self.dyn()->diag->report(
                DiagID::S053E,
                start_range.start,
                "expected type after 'typeof'",
            ).first(start_range)->emit()

            return Types::TypeOfType::create_error(self.dyn()->ctx, start_range)
        }

        var ty = Types::TypeOfType::create(
            self.dyn()->ctx,
            start_range | inner->range,
            unwrap!(inner),
        )

        return ty
    }

    /// parses parenthesized type constructs including groupings `(T)`
    /// and tuples `(T1, T2, ...)`.
    ///
    /// entry point for types starting with `(`. if only one type is
    /// present, it is
    /// treated as a grouping expression and the inner type is returned
    /// unwrapped. if a comma follows the first type, it transitions to
    /// tuple parsing.
    ///
    /// **Note:** empty tuples `()` are syntactically valid but semantically illegal
    /// in Kairo;
    /// this method emits a diagnostic suggesting `void` and returns a
    /// recovery type.
    ///
    /// FIXME: handle the case where `parse_type` returns an error type
    /// (recovery node) instead of null by using `isa_recovery(...)`.
    priv inline fn _parse_paren_type(self) -> *Type {
        // precondition: current token is `(`
        var lparen_ptr  = self.dyn()->current_ptr()
        var start_range = lparen_ptr->range

        self.dyn()->advance(T::SkipNL::After) // consume `(`

        // empty tuple: `()`
        if self.dyn()->check(TokenKind::OpRParen) {
            self.dyn()->advance() // consume `)`
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "empty tuple types are not allowed, did you mean 'void'?",
            ).first(start_range)->emit()

            var tt = Types::TupleType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            return tt
        }

        var first: *Type? = self.parse_type(false, true)
        if first == &null || is_recovery(first) {
            self.dyn()->diag->report(
                DiagID::S053E,
                start_range.start,
                "expected type after '('",
            ).first(start_range)->emit()

            self._sync_type(SyncCtx::Paren, 1, 0, 0, true)
            return self._error_type(start_range | self.dyn()->prev().range)
        }

        // tuple: `(T1, T2, ...)`
        if self.dyn()->check(TokenKind::OpComma) {
            return self._finish_tuple_type(start_range, unwrap!(first))
        }

        // grouping: `(T)` just unwrap
        if self.dyn()->check(TokenKind::OpRParen) {
            self.dyn()->advance() // consume `)`
            return first
        }

        // missing `)` emit diagnostic but still return what we parsed
        self.dyn()->diag->report(
            DiagID::S055E,
            start_range.start,
            "expected ')' after type in grouping expression ",
        ).first(start_range)->emit()

        return first
    }

    /// completes the parsing of a tuple type after the first element.
    ///
    /// called when `parse_type` encounters a comma after an initial
    /// type within
    /// parentheses, e.g., `(T,`. this method handles subsequent
    /// elements, trailing commas, and closing delimiter verification.
    ///
    /// for a single parenthesized type like `(int)`, the parser never enters
    /// this method. a tuple must have at least two elements, such as `(int,
    /// void)`.
    ///
    /// ### Parameters
    /// - `start_range`: source range starting from the opening `(`.
    /// - `first`: the already-parsed first element of the tuple.
    ///
    /// ### Returns
    /// a `TupleType` node, or a `TupleType` error node if parsing fails
    /// or
    /// arity constraints are violated.
    priv inline fn _finish_tuple_type(self,
                                      start_range: SourceRange,
                                      first:       *Type) -> *Types::TupleType {
        if !self.dyn()->enter_depth() {
            self.dyn()->diag->report(
                DiagID::S063E,
                start_range.start,
                "exceeded maximum nesting depth in tuple type",
            ).first(start_range)->emit()

            return Types::TupleType::create_error(self.dyn()->ctx, start_range)
        }

        var vals: llvm::SmallVector<*Type, 8>
        vals.push_back(first)

        while self.dyn()->check(TokenKind::OpComma) {
            self.dyn()->advance(T::SkipNL::After) // consume `,`

            if self.dyn()->check(TokenKind::OpRParen) {
                break
            }

            if self.dyn()->check(TokenKind::TkNewLine) {
                // allow newlines between tuple elements for readability
                continue
            }

            if self.dyn()->check(TokenKind::TkCodeComplete) {
                self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
                self.dyn()->advance(T::SkipNL::After) // consume code complete token and any newlines after it
                break
            }

            var elem: *Type? = self.parse_type(false, true)
            if elem == &null || is_recovery(elem) {
                // no stop_at_newline we're mid-tuple, newlines are legal
                if self._sync_type_progress(SyncCtx::Comma) {
                    break
                }

                continue
            }

            vals.push_back(unwrap!(elem))
        }

        var full_range = start_range | self.dyn()->prev().range

        var comma_range: SourceRange
        if self.dyn()->check_prev(TokenKind::OpComma) {
            comma_range = self.dyn()->prev().range

            if self.dyn()->check(TokenKind::TkCodeComplete) {
                self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
                self.dyn()->advance(T::SkipNL::After)
            }
        }

        self.dyn()->advance(T::SkipNL::Only) // consume any trailing newlines after the last element

        if self.dyn()->check(TokenKind::OpRParen) {
            full_range = full_range | self.dyn()->current_ptr()->range
            self.dyn()->advance(T::SkipNL::Before) // consume `)`
        } else {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "expected ')' to close tuple type",
            ).first(start_range)->emit()
        }

        /// **Note:** Kairo requires tuples to have N >= 2 elements. single-element
        /// parenthesized expressions are desugared to their inner type.
        if vals.size() == 1 {
            self.dyn()->diag->report(
                DiagID::S055E,
                full_range.start,
                "tuple types must contain at least two elements or more, did you "
                "mean to write '(T)' without the comma for a parenthesised type? ",
            ).first(comma_range)->fix(
                comma_range,
                "remove",
                "remove this comma to make it a parenthesised type",
            )->emit()

            return Types::TupleType::create_error(
                self.dyn()->ctx,
                full_range | self.dyn()->prev().range,
            )
        }

        // The cap is the flag's, under the compiler's own
        // (LangItems::TUPLE_MAX_ARITY: a tuple is the record of its arity,
        // and TupleRecords mints none wider). 0 means "no flag cap" (the
        // flag's documented meaning), so the zero test comes first.
        // Past the compiler's cap the fix-it does not offer the
        // flag, which cannot raise it.
        var flag_cap = self.dyn()->ctx->ci->frontend.max_tuple_arity
        var cap      = TUPLE_MAX_ARITY
        if flag_cap > 0 && (flag_cap as usize) < cap {
            cap = (flag_cap as usize)
        }

        if (vals.size() as usize) > cap {
            var range = vals[cap]->range
            var endr  = vals[vals.size() - 1]->range
            var hint  = "reduce the number of elements in this tuple type"
            if cap < TUPLE_MAX_ARITY {
                hint += " or increase the limit with --cmax-tuple-arity"
            }

            self.dyn()->diag->report(
                DiagID::S055E,
                range.start,
                f"tuple arity exceeds the maximum of {cap} (got {vals.size()})",
            ).first(range)->fix(range | endr, "remove", hint.copy())->strike(
                SourceRange::from_bounds(range.end, full_range.end),
            )->emit()

            return Types::TupleType::create_error(self.dyn()->ctx, full_range)
        }

        var tt = Types::TupleType::create(self.dyn()->ctx, full_range)
        tt->elements.from_buf(vals.data(), vals.size(), self.dyn()->ctx)

        /// verify and merge type qualifiers/effects from child elements into
        /// the tuple node.
        for var i: usize = 0; i < tt->elements.size(); ++i {
            Types::propagate_flags(tt, tt->elements[i])
        }

        self.dyn()->exit_depth()
        return tt
    }

    /// parses types delimited by square brackets, including vectors
    /// `[T]` and arrays `[T; N]`.
    ///
    /// this method handles the logic for constructing sequence-based
    /// types after an opening `[`
    /// is encountered. the parser distinguishes between two primary
    /// forms:
    /// - `VectorType`: a dynamically sized or slice-like sequence,
    ///   written as `[T]`.
    /// - `ArrayType`: a fixed-size sequence, written as `[T; N]`,
    ///   delegated to `_finish_array_type`.
    ///
    /// **Note:** if a comma is encountered (e.g., `[T, U]`), the parser emits a
    /// diagnostic suggesting
    /// tuple syntax `(T, U)` but recovers by treating it as an erroneous
    /// array type.
    ///
    /// ### Returns
    /// a `VectorType`, an `ArrayType`, or a recovery error node. never
    /// returns `&null`
    /// unless a fatal internal inconsistency occurs during element
    /// parsing.
    priv inline fn _parse_square_type(self) -> *Type? {
        // precondition: current token is `[`
        var lsquare_ptr = self.dyn()->current_ptr()
        var start_range = lsquare_ptr->range
        self.dyn()->advance(T::SkipNL::After) // consume `[`

        if self.dyn()->check(TokenKind::OpRSquare) {
            self.dyn()->advance() // consume `]`
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "empty arrays/vector types are not allowed, expected a type `[T]` or `[T; N]`",
            ).first(start_range)->emit()
            var vt = Types::VectorType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            return vt
        }

        if self.dyn()->check(TokenKind::TkCodeComplete) {
            self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
            self.dyn()->advance(T::SkipNL::After) // consume code complete token and any newlines after it
            var vt = Types::VectorType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            return vt
        }

        var elem_type: *Type? = self.parse_type()
        self.dyn()->advance(T::SkipNL::Only) // consume any newlines after the element type

        if elem_type == &null {
            // this should never get called since we should
            // always be making a fully valid tree (even with broken nodes)
            self.dyn()->diag->report(
                DiagID::S053E,
                start_range.start,
                "expected type after '['",
            ).first(start_range)->emit()
            return &null
        }

        if is_recovery(elem_type) {
            var err_st = Types::VectorType::create_error(
                self.dyn()->ctx,
                start_range | elem_type->range,
            )

            Types::propagate_flags(err_st, unwrap!(elem_type))
            return err_st
        }

        // common error, if we have a , in here this is invalid syntax, maybe they
        // meant to write a tuple type with parentheses instead of square brackets?
        if self.dyn()->check(TokenKind::OpComma) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "unexpected ',' in square bracket type, did you mean to use parentheses for a tuple type?",
            ).first(start_range)->emit()
            return self._finish_array_type(start_range, unwrap!(elem_type), true) // in error state
        }

        if self.dyn()->check(TokenKind::OpColon) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "unexpected ':' in square bracket type, did you mean ';' for an array type with size '[T; N]'?",
            ).first(start_range)->emit()
            return self._finish_array_type(start_range, unwrap!(elem_type), true) // in error state
        }

        if self.dyn()->check(TokenKind::OpSemicolon) {
            return self._finish_array_type(start_range, unwrap!(elem_type))
        }

        if !self.dyn()->check(TokenKind::OpRSquare) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "expected ']' after type in square brackets",
            ).first(start_range)->emit()
            // try to sync to ']' to continue parsing
            self._sync_type(SyncCtx::Square, 0, 1, 0, true)
            return Types::VectorType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )
        }

        self.dyn()->advance(T::SkipNL::Before) // consume `]`
        var full_range = start_range | self.dyn()->prev().range

        var st = Types::VectorType::create(
            self.dyn()->ctx,
            full_range,
            unwrap!(elem_type),
        )

        Types::propagate_flags(st, unwrap!(elem_type))
        return st
    }

    /// completes the parsing of a `FixedArrayType` after the element
    /// type has been consumed.
    ///
    /// handles the trailing portion of the array type syntax `[T; N]`.
    /// this method is
    /// invoked when the parser is positioned at the semicolon
    /// separating the element type from the size expression. it
    /// supports three primary outcomes:
    ///   1. a complete array type with a constant size expression `[T;
    ///      42]`.
    ///   2. an incomplete array type `[T; ]`, typically used in
    ///      contexts where the
    ///      size is inferred or provided later.
    ///   3. an error node for recovery when the size expression is
    ///      missing or invalid.
    ///
    /// ### Parameters
    /// - `start_range`: the source range of the opening `[` and possibly
    ///   preceding tokens.
    /// - `elem_type`: the already-parsed element type `T`.
    /// - `is_error`: if true, indicates a grammar violation was already
    ///   detected prior
    ///       to calling this method; the method will continue to
    ///       sync and return an error node rather than a valid
    ///       type.
    ///
    /// ### Returns
    /// a pointer to the constructed `FixedArrayType`, or `&null` on
    /// fatal failure.
    priv inline fn _finish_array_type(self,
                                      start_range: SourceRange,
                                      elem_type:   *Type,
                                      is_error:    bool = false) -> *Type? {
        // we are sitting on the `;` after parsing the element type in an array type like `[T; N]`
        // or we got here in error recovery after seeing a `,` which is not valid syntax for array types
        var semicolon_ptr   = self.dyn()->current_ptr()
        var semicolon_range = semicolon_ptr->range
        self.dyn()->advance(T::SkipNL::After) // consume `;`

        if self.dyn()->check(TokenKind::OpRSquare) {
            if is_error {
                self.dyn()->diag->report(
                    DiagID::S055E,
                    semicolon_range.start,
                    "expected array size expression after ';' in array type",
                ).first(semicolon_range)->emit()
                self.dyn()->advance()
                return Types::FixedArrayType::create_error(
                    self.dyn()->ctx,
                    start_range | semicolon_range,
                )
            }

            var rsquare_range = self.dyn()->current_ptr()->range
            self.dyn()->advance()
            var arr = Types::FixedArrayType::create_incomplete(
                self.dyn()->ctx,
                start_range | rsquare_range,
                elem_type,
            )

            Types::propagate_flags(arr, elem_type)
            return arr
        }

        var size_expr: *Expr? = self._parse_const_expr()
        self.dyn()->advance(T::SkipNL::Only)

        if size_expr == &null {
            self.dyn()->diag->report(
                DiagID::S055E,
                semicolon_range.start,
                "expected constant expression for array size after ';' in array type",
            ).first(semicolon_range)->emit()
            return &null
        }

        // if we have a , here this is invalid syntax, maybe they meant to write a tuple type with parentheses instead of square brackets?
        if self.dyn()->check(TokenKind::OpComma) {
            self.dyn()->diag->report(
                DiagID::S055E,
                semicolon_range.start,
                "unexpected ',' in array type, did you mean to use parentheses for a tuple type?",
            ).first(semicolon_range)->emit()
            self._sync_type(SyncCtx::Square, 0, 1) // sync to closing `]` to continue parsing
            return Types::FixedArrayType::create_error(
                self.dyn()->ctx,
                start_range | size_expr->range,
            )
        }

        // check for ']'
        if !self.dyn()->check(TokenKind::OpRSquare) {
            self.dyn()->diag->report(
                DiagID::S055E,
                semicolon_range.start,
                "expected ']' after array size expression in array type",
            ).first(semicolon_range)->emit()
            // try to sync to ']' to continue parsing
            self._sync_type(SyncCtx::Square, 0, 1, 0, true)
            return Types::FixedArrayType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )
        }

        self.dyn()->advance(T::SkipNL::Before) // consume `]`
        var full_range = start_range | self.dyn()->prev().range

        if is_error {
            var err_at = Types::FixedArrayType::create_error(
                self.dyn()->ctx,
                full_range,
            )

            err_at->element   = elem_type
            err_at->size_expr = size_expr
            Types::propagate_flags(err_at, elem_type)
            return err_at
        }

        var at = Types::FixedArrayType::create(
            self.dyn()->ctx,
            full_range,
            elem_type,
            unwrap!(size_expr),
        )

        Types::propagate_flags(at, elem_type)
        return at
    }

    /// parses types enclosed in braces, primarily `SetType` and
    /// `MapType`.
    ///
    /// handles the syntactic disambiguation between set types `{T}`
    /// and
    /// map types `{K: V}`. the parser first attempts to parse a single
    /// type; if followed by a colon `:`, it transitions to map-type
    /// parsing.
    ///
    /// \example
    /// ```kairo
    /// var s: {u32}; // SetType var m: {string: i32}; // MapType
    /// ```
    ///
    /// **Note:** empty braced types `{}` are prohibited to avoid ambiguity with
    /// empty blocks or future syntax; `void` should be used if a
    /// unit-like type is intended in a braced context.
    priv inline fn _parse_braced_type(self) -> *Type {
        // precondition: current token is `{`
        var lbrace_ptr  = self.dyn()->current_ptr()
        var start_range = lbrace_ptr->range

        self.dyn()->advance(T::SkipNL::After) // consume `{`

        // empty braced type: `{}`
        if self.dyn()->check(TokenKind::OpRBrace) {
            var r = start_range | self.dyn()->current_ptr()->range

            self.dyn()->advance() // consume `}`
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "empty braced types are not allowed, use 'void' for empty or '{T}' for a set type",
            ).first(start_range)->emit()

            return Types::MapType::create_error(self.dyn()->ctx, r)
        }

        if self.dyn()->check(TokenKind::TkCodeComplete) {
            self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
            self.dyn()->advance(T::SkipNL::After) // consume code complete token and any newlines after it

            var r      = start_range | self.dyn()->prev().range
            var err_mt = Types::MapType::create_error(self.dyn()->ctx, r)

            return err_mt
        }

        var key_type: *Type? = self.parse_type(false, true)
        self.dyn()->advance(T::SkipNL::Only)

        if key_type == &null {
            self.dyn()->diag->report(
                DiagID::S053E,
                start_range.start,
                "expected type after '{'",
            ).first(start_range)->emit()

            self._sync_type(SyncCtx::Brace, 0, 0, 1, true)
            return self._error_type(start_range)
        }

        if is_recovery(key_type) {
            self._sync_type(SyncCtx::Brace, 0, 0, 1, true)

            var err = Types::SetType::create_error(
                self.dyn()->ctx,
                start_range | key_type->range,
            )

            Types::propagate_flags(err, unwrap!(key_type))

            return err
        }

        // `{K: V}` map type
        if self.dyn()->check(TokenKind::OpColon) {
            return self._finish_map_type(start_range, unwrap!(key_type))
        }

        // common error: `{K; V}` semicolon instead of colon
        if self.dyn()->check(TokenKind::OpSemicolon) {
            self.dyn()->report_tok(
                DiagID::S055E,
                self.dyn()->current_ptr(),
                "unexpected ';' in braced type, did you mean ':' for a map type '{K: V}'?",
            )

            return self._finish_map_type(start_range, unwrap!(key_type), true)
        }

        // common error: `{K, V}` comma instead of colon, probably confused with tuple
        if self.dyn()->check(TokenKind::OpComma) {
            self.dyn()->report_tok(
                DiagID::S055E,
                self.dyn()->current_ptr(),
                "unexpected ',' in braced type, did you mean ':' for a map type '{K: V}'"
                "or '(' for a tuple type?",
            )

            self._sync_type(SyncCtx::Brace, 0, 0, 1)
            return Types::SetType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )
        }

        // `{T}` set type
        if self.dyn()->check(TokenKind::OpRBrace) {
            var full_range = start_range | self.dyn()->current_ptr()->range
            self.dyn()->advance(T::SkipNL::Before) // consume `}`

            // FIXME: instead of having a custom node for set types, we could
            // directly desugar into kairo::core::Set<T> here in the parser.
            var st = Types::SetType::create(
                self.dyn()->ctx,
                full_range,
                unwrap!(key_type),
            )

            return st
        }

        // missing `}` or `:`
        self.dyn()->diag->report(
            DiagID::S055E,
            start_range.start,
            "expected '}' to close set type or ':' to begin map type value",
        ).first(start_range)->emit()

        self._sync_type(SyncCtx::Brace, 0, 0, 1, true)

        return Types::SetType::create_error(
            self.dyn()->ctx,
            start_range | self.dyn()->prev().range,
        )
    }

    /// completes the parsing of a map type literal `{K: V}`
    /// after the
    /// key type and the colon separator have been identified.
    ///
    /// ### Parameters
    /// - `start_range`: range starting from the opening `{`.
    /// - `key_type`: the already-parsed key type `K`.
    /// - `is_error`: if true, forces the return of an error-kind
    ///   `MapType`
    ///       regardless of whether the value type parses
    ///       successfully.
    ///
    /// **Note:** expects the lexer to be positioned at the `:` separator.
    /// handles
    /// recovery for missing value types, extraneous commas, and
    /// nested colons.
    priv inline fn _finish_map_type(self,
                                    start_range: SourceRange,
                                    key_type:    *Type,
                                    is_error:    bool = false) -> *Types::MapType {
        // precondition: sitting on `:` (or `;` in error case, already diagnosed)
        var sep_range = self.dyn()->current_ptr()->range
        self.dyn()->advance(T::SkipNL::After) // consume `:` or `;`

        // `{K:}` missing value type
        if self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->diag->report(
                DiagID::S053E,
                sep_range.start,
                "expected value type after ':' in map type '{K: V}'",
            ).first(sep_range)->emit()
            self.dyn()->advance() // consume `}`
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            Types::propagate_flags(err, key_type)
            return err
        }

        if self.dyn()->check(TokenKind::TkCodeComplete) {
            self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
            self.dyn()->advance(T::SkipNL::After) // consume code complete token and any newlines after it
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | sep_range,
            )

            Types::propagate_flags(err, key_type)
            return err
        }

        var val_type: *Type? = self.parse_type(false, true)
        self.dyn()->advance(T::SkipNL::Only)

        if val_type == &null {
            self.dyn()->diag->report(
                DiagID::S053E,
                sep_range.start,
                "expected value type after ':' in map type '{K: V}'",
            ).first(sep_range)->emit()
            self._sync_type(SyncCtx::Brace, 0, 0, 1)
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            Types::propagate_flags(err, key_type)
            return err
        }

        if is_recovery(val_type) {
            self._sync_type(SyncCtx::Brace, 0, 0, 1)
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | val_type->range,
            )

            Types::propagate_flags(err, key_type)
            Types::propagate_flags(err, unwrap!(val_type))
            return err
        }

        // common error: `{K: V, ...}`
        if self.dyn()->check(TokenKind::OpComma) {
            self.dyn()->report_tok(
                DiagID::S055E,
                self.dyn()->current_ptr(),
                "unexpected ',' in map type, map types take exactly one key and one value type '{K: V}'",
            )

            self._sync_type(SyncCtx::Brace, 0, 0, 1)
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            Types::propagate_flags(err, key_type)
            Types::propagate_flags(err, unwrap!(val_type))
            return err
        }

        // common error: `{K: V: W}` double colon
        if self.dyn()->check(TokenKind::OpColon) {
            self.dyn()->report_tok(
                DiagID::S055E,
                self.dyn()->current_ptr(),
                "unexpected ':' in map type, expected '}' after value type",
            )

            self._sync_type(SyncCtx::Brace, 0, 0, 1)
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            Types::propagate_flags(err, key_type)
            Types::propagate_flags(err, unwrap!(val_type))
            return err
        }

        if !self.dyn()->check(TokenKind::OpRBrace) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "expected '}' to close map type",
            ).first(start_range)->emit()
            self._sync_type(SyncCtx::Brace, 0, 0, 1)
            var err = Types::MapType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            Types::propagate_flags(err, key_type)
            Types::propagate_flags(err, unwrap!(val_type))
            return err
        }

        var full_range = start_range | self.dyn()->current_ptr()->range
        self.dyn()->advance(T::SkipNL::Before) // consume `}`

        if is_error {
            var err = Types::MapType::create_error(self.dyn()->ctx, full_range)
            err->key = key_type
            if val_type != &null {
                err->value = unwrap!(val_type)
            }

            Types::propagate_flags(err, key_type)
            Types::propagate_flags(err, unwrap!(val_type))
            return err
        }

        var mt = Types::MapType::create(
            self.dyn()->ctx,
            full_range,
            key_type,
            unwrap!(val_type),
        )

        return mt
    }

    /// parses a pointer type declaration starting with the `*`
    /// sigil.
    ///
    /// handles simple pointers `*T`, multi-level pointers `**T`, and
    /// qualified
    /// pointers such as `*const T`. because `parse_type` is called
    /// recursively for the pointee, qualifier associativity is
    /// naturally handled by the descent: `*const T` is parsed as a
    /// pointer to a `const T`.
    ///
    /// ### Returns
    /// a `PointerType` node. if parsing fails or hits a code completion
    /// token,
    ///  returns a `PointerType` marked with error flags to suppress
    ///  redundant diagnostics during sema.
    priv inline fn _parse_pointer_type(self) -> *Types::PointerType {
        // precondition: current token is `*`
        var star_ptr    = self.dyn()->current_ptr()
        var start_range = star_ptr->range
        self.dyn()->advance() // consume `*`

        if self.dyn()->check(TokenKind::TkCodeComplete) {
            self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
            var err_pt = Types::PointerType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )

            return err_pt
        }

        // parse_type() recurses handles `**T`, `*const T`, etc.
        // because parse_type() will see `const` as a qualifier and `*` as another pointer.
        // The `?` and `...` are left for the parse_type this pointer is the
        // primary of: `*T?` is `(*T)?`, `**T?` is `(**T)?`, `*T...` is
        // `(*T)...`.
        var pointee: *Type? = self.parse_type(false, false, false, true)
        if pointee == &null {
            self.dyn()->diag->report(
                DiagID::S053E,
                start_range.start,
                "expected type after '*'",
            ).first(start_range)->emit()

            return Types::PointerType::create_error(
                self.dyn()->ctx,
                start_range,
            )
        }

        var end_range = if (pointee != &null) => (pointee->range) else => start_range
        if is_recovery(unwrap!(pointee)) {
            var err_pt = Types::PointerType::create_error(
                self.dyn()->ctx,
                start_range | end_range,
            )

            Types::propagate_flags(err_pt, unwrap!(pointee))
            return err_pt
        }

        var pty = Types::PointerType::create(
            self.dyn()->ctx,
            start_range | end_range,
            unwrap!(pointee),
        )

        return pty
    }

    /// parses a function pointer type such as `fn(i32) -> bool`.
    ///
    /// entry point for the `fn` keyword in a type context. handles
    /// optional
    /// generic parameter placeholders (currently skipped), the
    /// parameter list, trailing function qualifiers (e.g., `const`,
    /// `panic`, `async`), and the optional return type arrow.
    ///
    /// ```kairo
    /// var callback: fn(u32, u32) -> bool; var worker: fn() async panic;
    /// ```
    ///
    /// **Note:** does not support named parameters; only types are permitted within
    /// the
    /// parentheses. if a name is detected immediately following `fn`, the
    /// parser assumes a declaration was intended and attempts to recover.
    priv inline fn _parse_fn_ptr_type(self) -> *Types::FunctionPointerType {
        var start_range = self.dyn()->current_ptr()->range
        self.dyn()->advance() // consume `fn`

        if self.dyn()->check(TokenKind::OpLess) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "unexpected '<' after 'fn' in function pointer type, generic parameters are not supported here",
            ).first(start_range)->emit()
            self._sync_type(SyncCtx::TopLevel, 0, 0, 0, true)
            return Types::FunctionPointerType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )
        }

        if self.dyn()->check(
            fn (k: TokenKind) -> bool {
                return Self::_is_type_tok_kind(k)
            },
        ) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "unexpected identifier after 'fn' in function pointer type, "
                "did you mean to write a function declaration?",
            ).first(start_range)->emit()
            self._sync_type(SyncCtx::TopLevel, 0, 0, 0, true)
            return Types::FunctionPointerType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )
        }

        // require `(`
        if !self.dyn()->check(TokenKind::OpLParen) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "expected '(' after 'fn' in function pointer type",
            ).first(start_range)->emit()
            self._sync_type(SyncCtx::TopLevel, 0, 0, 0, true)
            return Types::FunctionPointerType::create_error(
                self.dyn()->ctx,
                start_range | self.dyn()->prev().range,
            )
        }

        self.dyn()->advance(T::SkipNL::After) // consume `(`

        var param_types: llvm::SmallVector<*Type, 8>
        var param_modes: llvm::SmallVector<ParamMode, 8> // parallel to param_types.

        if !self.dyn()->check(TokenKind::OpRParen) {
            self._parse_fn_ptr_params(&param_types, &param_modes, start_range)
        }

        // consume `)`
        if self.dyn()->check(TokenKind::OpRParen) {
            self.dyn()->advance()
        } else {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "expected ')' to close function pointer parameter list",
            ).first(start_range)->emit()
            self._sync_type(SyncCtx::Paren, 1, 0, 0, true)
        }

        // `fn(A) @preserve_most -> R`: the calling convention, right after
        // the parameter list (FunctionPointerType::call_conv). Only the three
        // convention names are taken; any other `@x` here is not this type's
        // and is left where it is.
        var fn_cc: u8 = 0 // the default convention
        if self.dyn()->check(TokenKind::OpAt) && self.dyn()->check_peek(TokenKind::LitIdentifier) {
            var an = self.dyn()->ctx->hoisted->intern_tok(self.dyn()->peek())
            if an == self.dyn()->ctx->hoisted->intern(
                LangAttrs::preserve_most(),
            ) {
                fn_cc = CALL_CONV_PRESERVE_MOST
            } else if an == self.dyn()->ctx->hoisted->intern(
                LangAttrs::preserve_all(),
            ) {
                fn_cc = CALL_CONV_PRESERVE_ALL
            } else if an == self.dyn()->ctx->hoisted->intern(
                LangAttrs::preserve_none(),
            ) {
                fn_cc = CALL_CONV_PRESERVE_NONE
            }

            if fn_cc != 0 {
                self.dyn()->advance() // `@`
                self.dyn()->advance() // the name
            }
        }

        // trailing qualifiers: fn(T) const panic async -> U. A `(` right
        // after `panic`, on its line, is the declared set (Compiler/Spec/Panic.md#declared-sets):
        // nothing else can follow a qualifier here, so the set is never a
        // tuple. Qualifiers may continue after it (`panic(E) async`).
        var fn_quals: PendingQuals
        self.dyn()->consume_leading_quals(&fn_quals)
        var pset:       llvm::SmallVector<*Type, 4>
        var more_quals: T::PendingQuals
        // The LAST qualifier, as consume_leading_quals resolved it (a
        // `panic` from a macro expansion included), not the raw prev token.
        var nq = fn_quals.spans.size()
        var last_is_panic = nq > 0
            && fn_quals.spans[nq - 1].qual_flag == (TypeQual<Type>::Flags::IsPanic as u16)
        if last_is_panic && self.dyn()->check(TokenKind::OpLParen) {
            self.parse_panic_set(&pset)
            self.dyn()->consume_leading_quals(&more_quals)
        }

        // optional return type
        var return_type: *Type? = null
        if self.dyn()->check(TokenKind::OpArrow) {
            self.dyn()->advance() // consume `->`
            // `!` is the never type, a builtin spelled by punctuation. It is
            // deliberately not in _is_type_tok_kind (`!x` must stay an expression
            // everywhere else), so the one place it is a type, a return
            // position, takes it here the way a function decl's `-> !` does.
            if self.dyn()->check(TokenKind::OpExclaim) {
                return_type = self._parse_qual_type()
            } else {
                return_type = self.parse_type()
            }

            if return_type == &null || is_recovery(return_type) {
                var err = Types::FunctionPointerType::create_error(
                    self.dyn()->ctx,
                    start_range | self.dyn()->prev().range,
                )

                if return_type != &null {
                    Types::propagate_flags(err, unwrap!(return_type))
                }

                return err
            }
        }

        var fpt = Types::FunctionPointerType::create(
            self.dyn()->ctx,
            start_range | self.dyn()->prev().range,
            return_type,
        )

        fpt->params.from_buf(
            param_types.data(),
            param_types.size(),
            self.dyn()->ctx,
        )

        // Always, even when empty: TypeResolution ICEs on a count mismatch.
        // The create_error / create_unprototyped nodes populate neither, so
        // they are parallel at zero.
        fpt->modes.from_buf(
            param_modes.data(),
            param_modes.size(),
            self.dyn()->ctx,
        )

        fpt->panic_set.from_buf(pset.data(), pset.size(), self.dyn()->ctx)
        fpt->call_conv = fn_cc
        for var i: usize = 0; i < (pset.size() as usize); ++i {
            Types::propagate_flags(fpt, pset[i])
        }

        self.dyn()->apply_quals(fpt, &fn_quals)
        self.dyn()->apply_quals(fpt, &more_quals)
        return fpt
    }

    /// parses the declared panic set `(E1, E2)` after a `panic`
    /// specifier (Compiler/Spec/Panic.md#declared-sets) into `out`.
    ///
    /// the caller has consumed `panic` and calls this only when `(`
    /// is the very next token, on the same line. That position is
    /// where the specifier can be, never a statement, so the list is
    /// always the set and never a tuple or a `panic (expr)`
    /// statement: in a function header, a closure header (both after
    /// the parameter list, before `->` and the body), and a `fn`
    /// type. `panic` then a newline then `(` is NOT a set: a
    /// bodiless declaration ends at the newline, as everywhere.
    ///
    ///          Each element is a type. One that fails to parse is dropped
    ///          and the list recovers at the next `,` / `)`. `panic()` names
    ///          no type, which no set can be: S055E with a fix-it removing
    ///          the parentheses, and it parses as a bare `panic` (inferred).
    pub fn parse_panic_set(self, out: *llvm::SmallVector<*Type, 4>) {
        var open = self.dyn()->current_ptr()->range
        self.dyn()->advance(T::SkipNL::After) // consume `(`

        // set once something in the list was diagnosed, so a missing `)`
        // after it is not reported a second time.
        var failed = false
        while !self.dyn()->is_eof() {
            if self.dyn()->check(TokenKind::OpRParen) {
                break
            }

            var ty: *Type? = self.parse_type()
            if ty != &null && !is_recovery(ty) {
                out->push_back(unwrap!(ty))
                if self.dyn()->check(TokenKind::OpComma) {
                    self.dyn()->advance(T::SkipNL::After)
                    continue
                }

                if self.dyn()->check(TokenKind::OpRParen) {
                    break
                }

                self.dyn()->report_tok(
                    DiagID::S055E,
                    self.dyn()->current_ptr(),
                    "expected ',' or ')' after a type in the panic set",
                )
            }

            failed = true
            self._sync_panic_set()
            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            break
        }

        if !self.dyn()->check(TokenKind::OpRParen) {
            if !failed {
                self.dyn()->diag->report(
                    DiagID::S055E,
                    open.start,
                    "expected ')' to close the panic set",
                ).first(open, "opened here")->emit()
            }

            return
        }

        var close = self.dyn()->current_ptr()->range
        self.dyn()->advance() // consume `)`

        if out->size() == 0 && !failed {
            var b = self.dyn()->diag->report(
                DiagID::S055E,
                open.start,
                "an explicit panic set names at least one error type; a bare 'panic' has its set inferred",
            )

            b.first(open | close, "empty panic set")
            b.remove(open | close, "remove the empty list")
            b.emit()
        }
    }

    /// Recovery inside a panic set: skip to the next `,` or the closing `)`
    /// at this level, never past the rest of the header (`->`, the body's
    /// `{` or `=`, the end of the line), which the caller still parses.
    priv fn _sync_panic_set(self) {
        var depth: i32 = 0
        while !self.dyn()->is_eof() {
            var k = self.dyn()->ig_kind()
            if depth == 0 {
                if k == TokenKind::OpRParen
                    || k == TokenKind::OpComma
                    || k == TokenKind::OpArrow
                    || k == TokenKind::OpLBrace
                    || k == TokenKind::OpEqual
                    || k == TokenKind::OpSemicolon
                    || k == TokenKind::TkNewLine {
                    return
                }
            }

            if k == TokenKind::OpLParen || k == TokenKind::OpLSquare {
                ++depth
            } else if (k == TokenKind::OpRParen || k == TokenKind::OpRSquare) && depth > 0 {
                --depth
            }

            self.dyn()->advance()
        }
    }

    /// parses the parameter type list for a function pointer type.
    ///
    /// handles the comma-separated list of types within `fn(...)`
    /// pointer
    /// syntax. unlike formal function declarations, function pointer
    /// types do not support named parameters or default values.
    ///
    /// ### Parameters
    /// - `out`: buffer to collect successfully parsed parameter types.
    /// - `start_range`: the source location of the opening parenthesis, used
    ///   for
    ///    error context if the list is never closed.
    ///
    /// **Note:** if an `=` token is encountered, it is treated as a syntax error
    /// (default
    /// values are illegal in function pointer signatures) and the parser
    /// synchronizes to the next parameter or the end of the list.
    ///
    /// ### Parameters
    /// - `modes`: parallel to `out`: one entry pushed with every type, so a
    ///   parameter dropped in recovery drops its mode too.
    priv inline fn _parse_fn_ptr_params(self,
                                        out:         *llvm::SmallVector<*Type, 8>,
                                        modes:       *llvm::SmallVector<ParamMode, 8>,
                                        start_range: SourceRange) {
        while !self.dyn()->is_eof() {
            if self.dyn()->check(TokenKind::OpRParen) {
                return
            }

            if self.dyn()->check(TokenKind::TkCodeComplete) {
                self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
                return
            }

            // function pointer types cannot have default values (e.g., `fn(u32 = 0)` is invalid).
            if self.dyn()->check(TokenKind::OpEqual) {
                self.dyn()->report_tok(
                    DiagID::S055E,
                    self.dyn()->current_ptr(),
                    "unexpected '=' in function pointer type parameter list, default values are not allowed here",
                )

                if self._sync_type_progress(SyncCtx::Paren, 0, 0, 0, true) {
                    return
                }

                continue
            }

            // `fn(@inout T)`: the one type-shaped place a mode is legal. Taken
            // here so parse_type's mode-in-type rejection never sees it.
            var m = self.dyn()->_peek_mode()
            if m != ParamMode::Value {
                self.dyn()->_consume_mode()
            }

            var param_ty: *Type? = self.parse_type(false, true)
            if param_ty == &null || is_recovery(param_ty) {
                if self._sync_type_progress(SyncCtx::Paren) {
                    return
                }

                continue
            }

            out->push_back(unwrap!(param_ty))
            modes->push_back(m)

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After)
                continue
            }

            if !self.dyn()->check(TokenKind::OpRParen) {
                self.dyn()->report_tok(
                    DiagID::S055E,
                    self.dyn()->current_ptr(),
                    "expected ',' or ')' after parameter type in function pointer type",
                )

                self._sync_type(SyncCtx::Paren, 1, 0, 0, true)
            }
        }
    }

    priv inline fn _parse_variadic_type(self) -> *Type? {
        // ...T, const ...T
        // cur token == `...`
        var dots        = self.dyn()->current()
        var start_range = dots.range
        self.dyn()->advance() // consume '...'

        if !self.dyn()->check(
            fn(k: TokenKind) -> bool {
                return Self::_is_type_tok_kind(k)
            },
        ) {
            self.dyn()->diag->report(
                DiagID::S055E,
                start_range.start,
                "expected type parameter name after '...' for variadic pack type",
            ).first(start_range)->emit()
            return Types::VariadicPackType::create_error(
                self.dyn()->ctx,
                start_range,
            )
        }

        var *chain = self._parse_qual_type()

        if is_null_addr(chain) {
            self.dyn()->diag->report(
                DiagID::S053E,
                start_range.start,
                "expected type after '...' for variadic pack type",
            ).first(start_range)->emit()
            return Types::VariadicPackType::create_error(
                self.dyn()->ctx,
                start_range,
            )
        }

        if is_recovery(chain) {
            return Types::VariadicPackType::create_error(
                self.dyn()->ctx,
                start_range | chain->range,
            )
        }

        // no type is written `...T`: a pack is declared that way only by a
        // generic or value parameter, and both parsers take the `...` (and a
        // `const` before it) themselves, so here it is an expansion with its
        // `...` on the wrong side; any pattern (`...Box<T>`) reads `Box<T>...`
        self.dyn()->report_pack_slip(
            dots,
            chain->range.end,
            chain->range,
            false,
        )

        return Types::PackExpansionType::create(
            self.dyn()->ctx,
            start_range | chain->range,
            chain,
        )
    }

    priv inline fn _parse_pack_expansion_type(self, ty: *Type?) -> *Types::PackExpansionType? {
        // current token is `...`
        if ty == &null {
            self.dyn()->report_tok(
                DiagID::I002F,
                self.dyn()->current_ptr(),
                "Fatal compiler bug, please raise an issue on our github at "
                "https://github.com/kairolang/kairo/issues "
                "along with the code to reproduce it",
            )

            return &null
        }

        var end_range = self.dyn()->current_ptr()->range
        self.dyn()->advance() //consume '...'

        if isa<Types::PackExpansionType>(ty) { // `T......` is not valid syntax
            self.dyn()->diag->report(
                DiagID::S055E,
                ty->range.start,
                "unexpected '...' after type in pack expansion type, '...' can only "
                "appear once in a pack expansion type declaration",
            ).first(ty->range)->emit()
            return Types::PackExpansionType::create_error(
                self.dyn()->ctx,
                ty->range,
            )
        }

        if isa<Types::VariadicPackType>(ty) { // `...T...` is not valid syntax
            self.dyn()->diag->report(
                DiagID::S055E,
                ty->range.start,
                "unexpected '...' before type in pack expansion type, '...' can only "
                "appear once in a pack expansion type declaration",
            ).first(ty->range)->emit()
            return Types::PackExpansionType::create_error(
                self.dyn()->ctx,
                ty->range,
            )
        }

        var pt = Types::PackExpansionType::create(
            self.dyn()->ctx,
            ty->range | end_range,
            unwrap!(ty),
        )

        return pt
    }


    /// parses a chain type starting from an identifier or builtin token.
    ///
    /// builds a `ChainType` with one or more segments. handles:
    /// - simple names: `i32`, `Foo`
    /// - scoped paths: `std::vec`, `Foo::Bar::Baz`
    /// - generic instantiations: `Vec<i32>`, `Map<K, V>`
    /// - named generic arguments: `Map<Key: str, Value: i32>`
    /// - mixed chains: `std::Map<K, V>::Iterator<const K>`
    ///
    /// ### Returns
    /// a new `ChainType` node. single-segment chains with no generics
    /// will have `is_simple() == true` for sema fast-pathing.
    priv inline fn _parse_qual_type(self) -> *Types::ChainType {
        var start_range = self.dyn()->current_ptr()->range

        var segments: llvm::SmallVector<Types::ChainType::ChainSegment, 4>

        // A leading `::` roots the path: the first segment keeps the
        // separator, which is what ChainType::accesses_global_scope reads.
        var first_sep = Types::ChainType::SegmentSeparator::None
        if self.dyn()->check(TokenKind::OpColonColon) {
            first_sep = Types::ChainType::SegmentSeparator::ColonColon
            self.dyn()->advance() // consume the leading `::`
        }

        var seg = self._parse_chain_segment(first_sep)
        if is_null_addr(seg.name) {
            return Types::ChainType::create_error(self.dyn()->ctx, start_range)
        }

        segments.push_back(seg)

        while self.dyn()->check(TokenKind::OpColonColon) {
            if self.owes_close() {
                break
            }

            var sep_range = self.dyn()->current_ptr()->range
            self.dyn()->advance() // consume `::`

            if self.dyn()->check(TokenKind::TkCodeComplete) {
                self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
                self.dyn()->advance(T::SkipNL::After)
                break
            }

            var bare_kw = is_keyword(self.dyn()->ig_kind())
                && self.dyn()->current_ptr()->range.start == sep_range.end
                && !Self::_is_type_tok_kind(self.dyn()->ig_kind())
            if !bare_kw
                && !self.dyn()->check(
                    fn(k: TokenKind) -> bool {
                        return Self::_is_type_tok_kind(k)
                    },
                ) {
                self.dyn()->diag->report(
                    DiagID::S053E,
                    sep_range.start,
                    "expected identifier after '::' in type path",
                ).first(sep_range)->emit()
                break
            }

            var next_seg = self._parse_chain_segment(
                Types::ChainType::SegmentSeparator::ColonColon,
                bare_kw,
            )

            if is_null_addr(next_seg.name) {
                break
            }

            segments.push_back(next_seg)
        }

        var end_range  = self.dyn()->prev().range
        var full_range = start_range | end_range

        var ct = Types::ChainType::create(self.dyn()->ctx, full_range)
        ct->segments.from_buf(segments.data(), segments.size(), self.dyn()->ctx)

        return ct
    }

    /// parses a single segment of a chain type: identifier + optional
    /// generic argument list.
    ///
    /// ### Parameters
    /// - `sep`: the separator that preceded this segment (`None` for first,
    ///   `ColonColon` for subsequent).
    ///
    /// ### Returns
    /// a populated `ChainSegment`. `.name` is null on failure.
    priv inline fn _parse_chain_segment(self,
                                        sep:     Types::ChainType::SegmentSeparator,
                                        bare_kw: bool = false) -> Types::ChainType::ChainSegment {
        var result = Types::ChainType::ChainSegment{}
        result.sep           = sep
        result.seg_kind      = Types::ChainType::SegmentKind::Named
        result.resolved_type = &null
        result.resolved_decl = &null

        var id_ptr   = self.dyn()->current_ptr()
        var id_range = id_ptr->range
        var id_tok   = *id_ptr
        if bare_kw {
            id_tok = self.dyn()->keyword_needs_escape(id_tok, DiagID::S053E)
        }

        // A builtin primitive takes no generic arguments, so a `<` after one
        // is never their opener: in `sizeof usize < 8` the operand is
        // `usize` and `<` compares (Compiler/Spec/Eval.md#deferred-conditions).
        var prim = sep == Types::ChainType::SegmentSeparator::None
            && builtin_for_token(self.dyn()->resolve_kind_deep(id_ptr)) != BuiltinKind::COUNT
        self.dyn()->advance() // consume identifier

        var nte = NamedIdentExpr::create(self.dyn()->ctx, id_range, id_tok)
        result.name  = nte
        result.range = id_range

        if !prim
            && self.dyn()->check(TokenKind::OpLess)
            && (self._angle_from == 0
                || sep != Types::ChainType::SegmentSeparator::None
                || self.dyn()->opens_list(id_tok)) {
            var generic_args: llvm::SmallVector<Types::ChainType::GenericArg, 4>
            var closed = self._parse_generic_args(&generic_args)

            result.generic_args.from_buf(
                generic_args.data(),
                generic_args.size(),
                self.dyn()->ctx,
            )

            result.range = id_range | self.dyn()->prev().range

            // `Seq<>` is an application too: the empty instance of an
            // all-pack type
            if closed || !generic_args.empty() {
                result.seg_kind = Types::ChainType::SegmentKind::GenericApp
            }
        }

        return result
    }

    /// parses a generic argument list `<T1, T2, ..., TN>` with optional
    /// named bindings `<Key: str, Value: i32>`.
    ///
    /// each argument is either:
    /// - positional: a bare type like `i32` or `Vec<u8>`
    /// - named: `Name: Type` matching a generic parameter name
    ///
    /// named and positional can be mixed; sema enforces ordering.
    ///
    /// ### Parameters
    /// - `out`: buffer to collect parsed generic arguments.
    /// - `paren_value`: see parse_generic_arg; false for a list parsed
    ///   on speculation, where `<` may still be a comparison.
    ///
    /// ### Returns
    /// true if the argument list closed successfully.
    fn _parse_generic_args(self,
                           out:         *llvm::SmallVector<Types::ChainType::GenericArg, 4>,
                           paren_value: bool = true) -> bool {
        var from  = self._angle_from
        var guess = self._angle_guess
        self._angle_from  = self.dyn()->c_idx + 1
        self._angle_guess = guess || !paren_value
        var closed = self._generic_arg_list(out, paren_value)
        self._angle_from  = from
        self._angle_guess = guess
        return closed
    }

    priv inline fn _generic_arg_list(
        self,
        out:         *llvm::SmallVector<Types::ChainType::GenericArg, 4>,
        paren_value: bool,
    ) -> bool {
        var start_range = self.dyn()->current_ptr()->range
        self.dyn()->advance(T::SkipNL::After) // consume `<`
        self.dyn()->nl_push()                 // suppress newlines inside `< >`

        // a prior nested generic consumed >> and left one > for us
        if self.pay_close() {
            return true
        }

        // `<>` closes on the first pass of the loop: an empty list is how the
        // empty instance of an all-pack type is named (`Seq<>`). Sema checks
        // the count against the parameters, so `Box<>` is an arity error there.
        while !self.dyn()->is_eof() {
            if self.dyn()->check(TokenKind::TkCodeComplete) {
                self.dyn()->maybe_complete(CompletionContextKind::TypeRef)
                self.dyn()->advance(T::SkipNL::After)
                self.dyn()->nl_pop()
                return false
            }

            if self._close_generic_args() {
                return true
            }

            var arg = Types::ChainType::GenericArg{}
            arg.name       = &null
            arg.name_range = SourceRange::invalid()

            // named argument: `Ident :` but NOT `Ident ::` (which starts a scoped path)
            if self.dyn()->check(TokenKind::LitIdentifier)
                && self.dyn()->check_peek(TokenKind::OpColon)
                && !self.dyn()->check_peek(TokenKind::OpColonColon) {
                var name_ptr   = self.dyn()->current_ptr()
                var name_range = name_ptr->range
                self.dyn()->advance()                 // consume identifier
                self.dyn()->advance(T::SkipNL::After) // consume `:`

                arg.name = NamedIdentExpr::create(
                    self.dyn()->ctx,
                    name_range,
                    *name_ptr,
                )

                arg.name_range = name_range
            }

            // speculatively parse the argument as a type. if it parses cleanly
            // but stops on an operator/postfix (not a `,`/`>`/`>>` terminator),
            // the argument was actually a value expression that begins
            // with a type-shaped token (`foo()`, `N + 1`); rewind and reparse it
            // as a value. literals/prefix-op values are already handled inside
            // parse_type via the gen_arg fall-through, so this only catches
            // identifier-led value exprs. a clean name parse emits no
            // diagnostics, so the rollback is side-effect free.
            // `<..T>`: `..` for the expansion's `...`, before it as well.
            // A range cannot stand in a generic argument list.
            var has_slip = false
            var slip     = Token()
            if self.dyn()->check(TokenKind::OpRange)
                && self.dyn()->check_peek(TokenKind::LitIdentifier) {
                has_slip = true
                slip     = self.dyn()->current()
                self.dyn()->advance() // consume `..`
            }

            var saved        = self.dyn()->tentative_begin()
            var ty:   *Type? = self.parse_generic_arg(true, paren_value)
            if ty == &null {
                self.dyn()->diag->report(
                    DiagID::S049E,
                    start_range.start,
                    "expected type argument in generic parameter list",
                ).first(start_range)->emit()
                self._sync_generic_args()
                self.dyn()->nl_pop()
                return false
            }

            if is_recovery(ty) {
                self._sync_generic_args()
                self.dyn()->nl_pop()
                return false
            }

            // parse_type can leave the cursor parked ON a newline. check()
            // does NOT see through newlines even with nl_depth > 0 (only
            // advance() skips them), so without this the comma/closer checks
            // below test the newline token and wrongly fall through to the
            // "expected ',' or '>'" error -> whole generic list bails -> the
            // tentative guard rolls back -> `Lookup < string` reparses as `<`.
            // not while a nested `>>` owes this list its `>`: the list closed
            // with it, and the newline after it is the caller's.
            if !self.owes_close() {
                self.dyn()->advance(T::SkipNL::Only) // skip NLs, do not move past real tokens
            }

            // `<T..>`: `..` for the expansion's `...`. Taken before the
            // value-continuation check, which would read it as a range.
            if !has_slip
                && self.dyn()->check(TokenKind::OpRange)
                && (self.dyn()->check_peek(TokenKind::OpComma)
                    || self.dyn()->check_peek(TokenKind::OpGreater)
                    || self.dyn()->check_peek(TokenKind::OpGreaterGreater)) {
                has_slip = true
                slip     = self.dyn()->current()
                self.dyn()->advance() // consume `..`
            }

            if has_slip {
                var want = slip.range.start // `T..`: only the spelling is wrong
                if slip.range.start.raw() < unwrap!(ty)->range.start.raw() {
                    want = unwrap!(ty)->range.end
                }

                self.dyn()->report_pack_slip(slip, want, unwrap!(ty)->range, false)
                ty = Types::PackExpansionType::create(
                    self.dyn()->ctx,
                    slip.range | unwrap!(ty)->range,
                    unwrap!(ty),
                )
            }

            // skip the value-continuation check when a nested generic already
            // consumed our closing `>>` (owes_close()): the list is
            // closing, so a trailing operator like the `=` of a var initializer
            // (`var v: Array<Foo<i32>> = ...`) is NOT part of this argument.
            if !self.owes_close() && self.dyn()->at_value_expr_continuation() {
                self.dyn()->tentative_rollback(saved)
                ty = self._parse_generic_value_arg()

                if ty == &null || is_recovery(ty) {
                    self._sync_generic_args()
                    self.dyn()->nl_pop()
                    return false
                }

                self.dyn()->advance(T::SkipNL::Only) // skip NLs after the value expr
            }

            arg.ty = ty
            out->push_back(arg)

            // a nested generic consumed `>>` and with it our `>`: the list
            // is closed, so a `,` after it belongs to whatever holds the
            // type. Asked BEFORE the comma, or `f(k: *vec<vec<u8>>, b:
            // *vec<u8>)` read `, b: *vec<u8>` as more arguments of the
            // outer `vec` (S049E).
            if self.pay_close() {
                return true
            }

            if self.dyn()->check(TokenKind::OpComma) {
                self.dyn()->advance(T::SkipNL::After) // consume `,`

                // trailing comma before closer
                if self._close_generic_args() {
                    return true
                }

                continue
            }

            // a nested generic consumed >> and left a > for us
            if self.pay_close() {
                return true
            }

            if !self.dyn()->check(TokenKind::OpGreater)
                && !self.dyn()->check(TokenKind::OpGreaterGreater)
                && !self.dyn()->splits_close() {
                self.dyn()->diag->report(
                    DiagID::S049E,
                    self.dyn()->prev().range.start,
                    "expected ',' or '>' after type argument in generic parameter list",
                ).first(self.dyn()->prev().range)->emit()
                self._sync_generic_args()
                self.dyn()->nl_pop()
                return false
            }
        }

        self.dyn()->nl_pop()
        return false // EOF inside the list
    }

    /// a generic argument outside an argument list: the default of a generic
    /// value parameter (`<eval N: usize = CAP * 2>`) and an argument of a
    /// specialization (`class <> S<Point { x: 1 }>`). The `,` or `>` of the
    /// list it is in ends it.
    fn parse_lone_generic_arg(self) -> *Type? {
        var saved        = self.dyn()->tentative_begin()
        var ty:   *Type? = self.parse_generic_arg(false)
        if ty == &null
            || is_recovery(ty)
            || self.owes_close()
            || !self.dyn()->at_value_expr_continuation() {
            return ty
        }

        // a type only as far as the operator: `N + 1`, `foo()`
        self.dyn()->tentative_rollback(saved)
        return self._parse_generic_value_arg()
    }

    /// one generic argument, a type or a value (`Array<i32, 12>`). Every
    /// generic argument list (type and expression position, a
    /// specialization's pattern) reads its arguments here.
    ///
    /// With `paren_value`, a `(`-led argument is a grouped or tuple type
    /// only when its contents parse as a type, else a value expression
    /// (`Arr<(2 + 1)>`). Without it a `(`-led argument must be a type.
    /// A list parsed on speculation (a member's `<`, a name with no
    /// verdict) passes false: there `x.f < (1) || y > (2)` must fail as
    /// generic arguments and stay a comparison, and a `(`-led value would
    /// let `(1) || y` stand as the argument. A tuple or a list is a value
    /// there too (literal_arg).
    fn parse_generic_arg(self, skip_newline: bool, paren_value: bool = true) -> *Type? {
        // `[1.0, 2.0]`, a lane vector's value; `[i32, 4]` is a type's slip
        var open = self.dyn()->check(TokenKind::OpLParen)
            || self.dyn()->check(TokenKind::OpLSquare)
                && !is_primitive_type_word(self.dyn()->ig_peek_kind())
        if open && (paren_value || self.literal_arg()) && !self._bracket_arg_is_type(skip_newline) {
            return self._parse_generic_value_arg()
        }

        return self.parse_type(false, skip_newline, true)
    }

    /// probes whether the argument at the cursor, led by a `(` or `[`,
    /// parses as a type up to its closer: `(N + 1)` parses as far as `N`.
    /// One with no closer is a type. Silent and never committed: the guard
    /// rewinds to the opener on return, and the caller reparses a type for
    /// real so its own diagnostics (a missing `)`) are still reported.
    priv fn _bracket_arg_is_type(self, skip_newline: bool) -> bool {
        type ASTTentativeGuard = T::TentativeGuard

        var square = self.dyn()->check(TokenKind::OpLSquare)
        var close  = self._bracket_end()
        if square && close == 0 {
            return true
        }

        var t             = ASTTentativeGuard(self.dyn())
        var probe: *Type? = self.parse_type(false, skip_newline, true)
        return probe != &null && !is_recovery(probe) && self.dyn()->c_idx > close
    }

    /// whether the bracket at the cursor is a tuple's, a list's or a struct
    /// literal's and ends an argument of the list, so the `,` or the closer
    /// follows it (`q.pick<i32, (3, 1.5)>()`). Read as comparisons that is
    /// `(3, 1.5) > ()`, so a list on speculation takes the value. `(1)` is no
    /// tuple: `g(x.f < (1), y > (2))` holds two comparisons.
    fn literal_arg(self) -> bool {
        var at  = self.dyn()->c_idx
        var end = self._bracket_end()
        if end == 0 || end + 1 >= self.dyn()->span.size() {
            return false
        }

        var after = self.dyn()->resolve_kind_deep(self.dyn()->span.get(end + 1))
        if after != TokenKind::OpGreater
            && after != TokenKind::OpGreaterGreater
            && after != TokenKind::OpComma {
            return false
        }

        if !self.dyn()->check(TokenKind::OpLParen) {
            return true
        }

        var nest: u32 = 0
        for var i: usize = at; i < end; ++i {
            var k = self.dyn()->resolve_kind_deep(self.dyn()->span.get(i))
            if k == TokenKind::OpLParen || k == TokenKind::OpLSquare || k == TokenKind::OpLBrace {
                nest += 1
            } else if k == TokenKind::OpRParen
                || k == TokenKind::OpRSquare
                || k == TokenKind::OpRBrace {
                nest -= 1
            } else if k == TokenKind::OpComma && nest == 1 {
                return true
            }
        }

        return false
    }

    /// index of the closer of the `(`, `[` or `{` at the cursor, 0 when it has
    /// none.
    priv fn _bracket_end(self) -> usize {
        var want = if (self.dyn()->check(TokenKind::OpLSquare)) => (TokenKind::OpRSquare)
                   else => if (self.dyn()->check(TokenKind::OpLBrace)) => (TokenKind::OpRBrace)
                           else => TokenKind::OpRParen
        var nest: u32 = 0
        var n         = self.dyn()->span.size()
        for var i: usize = self.dyn()->c_idx; i < n; ++i {
            var k = self.dyn()->resolve_kind_deep(self.dyn()->span.get(i))
            if k == TokenKind::OpLParen || k == TokenKind::OpLSquare || k == TokenKind::OpLBrace {
                nest += 1
            } else if k == TokenKind::OpRParen
                || k == TokenKind::OpRSquare
                || k == TokenKind::OpRBrace {
                nest -= 1
                if nest == 0 {
                    return if k == want => i else => 0
                }
            }
        }

        return 0
    }

    /// a value generic argument: an expression that stops at the list's
    /// `,` and at the `>` / `>>` that closes it (ExprParse::angle_closes).
    priv inline fn _parse_generic_value_arg(self) -> *Type? {
        return self._parse_type_expr(
            self.dyn()->stop_on(T::ExprStopKind::StopAngle).plus(
                T::ExprStopKind::StopComma,
            ),
        )
    }

    /// at the list's closer, `>` or `>>`: consumes it, pops the
    /// list's newline guard and returns true. A `>>` also closes the
    /// enclosing list, which owe_close records for it.
    priv inline fn _close_generic_args(self) -> bool {
        if self.dyn()->splits_close() {
            self._split_close()
            return true
        }

        if self.dyn()->check(TokenKind::OpGreaterGreater) {
            self.close_shift()
            return true
        }

        if !self.dyn()->check(TokenKind::OpGreater) {
            return false
        }

        self.dyn()->nl_pop()
        self.dyn()->advance_raw()
        return true
    }

    /// closes the list with the `>` that starts the `>=` or `>>=` under the
    /// cursor: the token is narrowed in place to what is left (`=` or `>=`),
    /// which the list around it, or the caller, reads next. Warned once per
    /// token as written, with the space that spells it plainly.
    priv fn _split_close(self) {
        var tok   = self.dyn()->current_ptr()
        var n     = self.dyn()->_token_splits.size()
        var whole = n == 0 || self.dyn()->_token_splits[n - 1].tok != tok
        if whole {
            var width: u32 = if (tok->kind == TokenKind::OpGreaterEqual) => 2 else => 3
            var b = self.dyn()->diag->report(
                DiagID::S118W,
                tok->range.start,
                "'" + (if (width == 2) => ">="
                       else => ">>=") + "' closes the generic list and then reads as '=': separate them",
            )

            b.first(tok->range)
            b.insert(
                tok->range.start.with_offset(width - 1),
                " ",
                "put a space before '='",
            )

            b.emit()
        }

        self.dyn()->narrow_token(
            if (tok->kind == TokenKind::OpGreaterEqual) => TokenKind::OpEqual
            else => TokenKind::OpGreaterEqual,
        )

        self.dyn()->nl_pop()
    }

    /// synchronizes past a malformed generic argument list.
    ///
    /// skips tokens tracking nested `<`/`>` pairs until the list's
    /// own closer or a statement-level delimiter is found.
    priv inline fn _sync_generic_args(self) {
        var depth: u32 = 1

        // No token budget: the scan ends at the closer, at a statement-level
        // delimiter or at EOF. A token cap is not safe: it parks the cursor
        // mid-construct, and a caller loop then makes no progress (a 30-deep
        // `A<A<...>>` list followed by a second one hangs that way).
        while !self.dyn()->is_eof() {
            var k = self.dyn()->ig_kind()

            if k == TokenKind::OpLess {
                ++depth
            } else if k == TokenKind::OpGreater {
                if depth <= 1 {
                    self.dyn()->advance()
                    return
                }

                --depth
            } else if k == TokenKind::OpGreaterGreater {
                if depth <= 2 {
                    self.dyn()->advance()
                    return
                }

                depth -= 2
            } else if k == TokenKind::OpSemicolon
                || k == TokenKind::OpRParen
                || k == TokenKind::OpRSquare
                || k == TokenKind::OpRBrace {
                return // don't consume caller owns these
            }

            self.dyn()->advance()
        }
    }

    /// parses a constant-expression for an array bound, e.g. the `N` in
    /// `[T; N]`.
    ///
    /// delegates to the full expression parser so any value expression
    /// is accepted as a bound: integer literals (`[T; 4]`), const names
    /// (`[T; N]`), and folded operands (`[T; sizeof i32]`,
    /// `[T; N + 1]`). `StopSquare|StopComma` keeps `parse_expr` from
    /// consuming the closing `]` or a stray `,` (the caller diagnoses
    /// the comma case). Whether the bound is a compile-time constant is
    /// a semantic question deferred to sema; the parser only builds the
    /// expression node.
    ///
    /// ### Returns
    /// the size expression node, or `&null` if no expression could be
    /// parsed.
    priv inline fn _parse_const_expr(self) -> *Expr? {
        var expr = self.dyn()->parse_expr(
            self.dyn()->stop_on(T::ExprStopKind::StopSquare).plus(
                T::ExprStopKind::StopComma,
            ),
        )

        if expr == &null {
            self.dyn()->report_tok(
                DiagID::S055E,
                self.dyn()->current_ptr(),
                "expected constant expression for array size",
            )

            return &null
        }

        return expr
    }

    // The set's type spelled out, not T::ExprStop: a signature naming a
    // member of T is instantiated while T (the CRTP parser) is incomplete.
    priv inline fn _parse_type_expr(self, stop: FlagSet<ExprStopBit, u8>) -> *Type? {
        var expr: *Expr? = self.dyn()->parse_expr(stop)
        if expr == &null {
            self.dyn()->report_tok(
                DiagID::S053E,
                self.dyn()->current_ptr(),
                "expected a type or value expression",
            )

            return &null
        }

        if is_recovery(expr) {
            // the wrapped expr is itself a recovery node; create_error already
            // marks the TypeExpr as an error type. (no propagate_flags here: it
            // takes *Type/*Type and the child is an *Expr.)
            return Types::TypeExpr::create_error(self.dyn()->ctx, expr->range)
        }

        var te = Types::TypeExpr::create(self.dyn()->ctx, expr->range, unwrap!(expr))
        return te
    }

    priv inline fn _parse_nullable_type(self, ty: *Type?) -> *Types::NullableType? {
        // cur token is `?`
        var end_range = self.dyn()->current_ptr()->range
        if self.dyn()->check(TokenKind::OpQuestionQuestion) {
            self.dyn()->diag->report(
                DiagID::S055E,
                end_range.start,
                "unexpected '??' after type, did you mean to write a nullable type with a single '?'?",
            ).first(end_range)->emit()
            self._sync_type(SyncCtx::TopLevel, 0, 0, 0, true)
            return Types::NullableType::create_error(self.dyn()->ctx, end_range)
        }

        self.dyn()->advance() // consume '?'

        if ty == &null {
            self.dyn()->diag->report(
                DiagID::I002F,
                end_range.start,
                "Fatal compiler bug, please raise an issue on our github at "
                "https://github.com/kairolang/kairo/issues "
                "along with the code to reproduce it",
            ).emit()
            return &null
        }

        if is_recovery(ty) {
            var err_nt = Types::NullableType::create_error(
                self.dyn()->ctx,
                ty->range | end_range,
            )

            Types::propagate_flags(err_nt, unwrap!(ty))
            return err_nt
        }

        // `(T?)?` is a real type, Null<Null<T>> (Compiler/Spec/Nullables.md#nested-nullables):
        // it is warned about and never collapsed. A collapse here would make
        // the written type disagree with the same type reached by generic
        // substitution (`V?` with `V = T?`), which never collapses.
        if isa<Types::NullableType>(ty) {
            var b = self.dyn()->diag->report(
                DiagID::S055W,
                end_range.start,
                "nested nullable '(T?)?': legal and distinct from 'T?', but rarely what you want",
            )

            b.first(end_range)
            b.note(
                ty->range.start,
                "outside generic code this is usually a mistake; a single '?' is one level of null",
            )

            b.emit()
        }

        if !is_null_addr(self.dyn()->tu) {
            self.dyn()->tu->has_nullable_type = true
        }

        var nt = Types::NullableType::create(
            self.dyn()->ctx,
            ty->range | end_range,
            unwrap!(ty),
        )

        return nt
    }
}




/*
[x] ChainType
[ ] GenericParamType
[ ] SubstGenericParamType
[x] TypeOfType // typeof TypeExpr
[x] VariadicPackType
[x] PackExpansionType
[x] PointerType
[x] TupleType
[x] FixedArrayType
[x] VectorType
[x] MapType
[x] SetType
[x] FunctionPointerType
[ ] InferredType
[ ] CXXLValueRefType
[ ] CXXRValueRefType
[ ] OpaqueFFIType
[ ] TypeExpr
[ ] SelfType
*/
