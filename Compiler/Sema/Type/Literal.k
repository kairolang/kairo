/// --- The Kairo Project -------------------------- Sema/Type/Literal.k --- ///
///
/// Literal typing (lattice §5): expected-type-first, defaults of
/// i32 / f64, fit checked AT the literal. Not a conversion and never
/// consults the lattice.
///
///   \detail
///     An unsuffixed integer literal has no type of its own. With an expected
///     type it takes it and the value is range-checked; without one it is i32,
///     widening only when the value does not fit i32. A suffixed literal is
///     typed at the literal and then participates in conversion normally.
///
///     Unary minus on a literal is folded here (`-128` fits i8) through the
///     `negative` argument; OperatorTyping passes it.
///
///     Aggregate literals push the expected element type down and join what
///     comes back up. A list literal takes its target from the expected type:
///     `[T; N]`, Slice or Vector; with none it is `[T; N]`. The constructors a
///     Slice or Vector target is built through are bound here, so the lowering
///     never looks one up.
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

import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::Context::SymbolTable::DeclName
import AST::Context::SymbolTable::OverloadCell
import AST::Context::TranslationUnit::TranslationUnit
import AST::ExprFacts
import AST::Kind::ExprKind::to_string
import AST::LangItems::{
    FMT_ALT,
    FMT_DEBUG,
    FMT_SHIFT_FLAGS,
    FMT_SIGN_PLUS,
    FMT_UPPER,
    FMT_ZERO,
    FormatAlign,
    FormatKind,
    LangMembers,
    WellKnownType,
    fmt_pack_spec,
    fmt_put_name,
    fmt_spec_base,
    fmt_spec_flags,
    fmt_spec_prec1,
    self_formatting_class,
    to_string,
    tuple_record_name,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    builtin_info,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    cast_present,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    IfExpr,
    ListLiteralExpr,
    ListStorage,
    MapLiteralExpr,
    RangeExpr,
    SetLiteralExpr,
    TupleLiteralExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    FormatHole,
    IntegerLiteralExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
}
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Lexer::Immediate::Immediate
import Location::SourceLocation::SourceLocation
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
    moves_on_pass,
}
import Sema::Check::ConstEval::ConstEval
import Sema::Foreign::MacroConst::Report::report_foreign_use
import Sema::Resolve::NameLookup::SemaLookupResult
import Sema::SemaContext::LiteralCalls
import Sema::Type::Conversion::{
    ImplicitRank,
    LiteralRound,
    literal_fits_float,
    literal_fits_int,
    round_literal_at,
    untyped_float_kind,
    untyped_int_kind,
}
import Sema::Type::FormatRule::FormatRule
import Sema::Type::LaneRules::{
    LaneOps,
    as_lane,
    lane_elem_of,
}
import Sema::Type::OverloadResolution::{
    ArgInfo,
    ListShape,
    LitKind,
    OvlCallScope,
    OvlOutcome,
    OvlResult,
    RANGE_HAS_BEGIN,
    RANGE_HAS_END,
}
import Sema::Type::Stmt::TyperFrame
import Support::Ascii::has_word
import Support::NullAddr::unset_ptr
import Support::UTF8View::UTF8View
import Token::Token::Token
import Token::TokenKind::TokenKind

/// A declared slot a value is being typed into (pointers.mdx: `*T` is
/// never null). `root` is the value as written, `written` the slot's type as
/// written (its range is where a fix-it goes; null when the slot has no
/// written type, an inferred one or a canonical from an instance), `owner`
/// the declaration the slot belongs to (null when none: a function value's
/// parameter). ExprTyper keeps the stack (push_null_target); it is
/// declared here, ahead of the mixin that reads it.
pub struct NullTarget {
    var root:    *Expr  = unset_ptr<Expr>()
    var written: *Type?
    var owner:   *Decl?
}

// TODO(DUCK-GENERIC): T uses arg_info, check_convertible, conv, dotted_variant_shape, fail, missing_lang_item, ml, null_compared, null_targets, ovl, poison_only, propagate, ... (16). Stage 0 was duck-typed; bound it or keep `: type`.
pub class <T: type> LiteralTyping {
    @move
    fn LiteralTyping(self, other: Self) = default
    fn LiteralTyping(self) = default
    priv inline fn dyn(self) -> unsafe *T {
        return unsafe ((&self) as *T)
    }

    /// # classification

    /// Fill `a`'s literal shape if `e` is an untyped literal (through parens
    /// and a leading unary minus). Returns true when it is.
    fn literal_shape(self, e_in: *Expr, a: *ArgInfo) -> bool {
        var e   = self.dyn()->tu.strip_parens(e_in)
        var neg = false
        if e != &null && isa_and_present<UnaryOperatorExpr>(e) {
            var u = cast_present<UnaryOperatorExpr>(e)
            if u->is_prefix() && u->op_token.kind == TokenKind::OpMinus {
                neg = true
                e   = self.dyn()->tu.strip_parens(u->operand)
            }
        }

        if e == &null {
            return false
        }

        if isa_and_present<IntegerLiteralExpr>(e) {
            var n = cast_present<IntegerLiteralExpr>(e)
            if n->imm == &null || n->has_suffix() {
                return false
            }

            a->lit      = LitKind::Int
            a->lit_lo   = n->get_value_lo()
            a->lit_hi   = n->get_value_hi()
            a->lit_big  = n->is_big()
            a->lit_bits = n->big_bits()
            a->lit_neg  = neg
            a->lit_text = n->imm->float_text()
            // A resolved C macro is untyped like any literal, but its C type
            // is what C++ ranks an imported overload set by.
            if n->foreign != u32::MAX && n->is_pinned() {
                a->lit_nat       = n->pinned_kind
                a->lit_nat_alias = n->c_alias
            }

            return true
        }

        if isa_and_present<FloatingLiteralExpr>(e) {
            var n = cast_present<FloatingLiteralExpr>(e)
            if n->imm != &null && n->has_suffix() {
                return false
            }

            a->lit = LitKind::Float
            if n->imm != &null {
                a->lit_text = self._float_number_text(n)
            }

            return true
        }

        if !neg && isa_and_present<NullLiteralExpr>(e) {
            a->lit = if (cast_present<NullLiteralExpr>(e)->is_ref) => (LitKind::NullPtr)
                     else => LitKind::Null
            return true
        }

        return false
    }

    /// `e` is integer arithmetic over untyped integer literals only
    /// (`256 * 1024`, `(1 << 20) - 1`): still untyped, so it takes the type
    /// its parameter asks for, as one literal does (primitives.md §5: a
    /// parameter is an expected type). Ranked by its folded value; once
    /// selected, the typer hands the parameter type to every leaf. Only the
    /// argument path reads this: an operand beside a typed one already
    /// gets that type handed down.
    ///
    /// An `if` whose every arm folds so is untyped too (`take(if (ro) => 1
    /// else => 2)`): ranked by its largest arm, which fits wherever every
    /// arm does since none is negative; once selected, type_if_expr hands
    /// the parameter type to each arm, as `var m: u16 = if ...` does.
    fn literal_expr_shape(self, e_in: *Expr, a: *ArgInfo) -> bool {
        var e: *Expr? = self.dyn()->tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        var v: i64 = 0
        if isa_and_present<IfExpr>(e) {
            if !self._fold_if_arms(cast_present<IfExpr>(e), &v) {
                return false
            }
        } else if !isa_and_present<BinaryOperatorExpr>(e) || !self._fold_lit_int(unwrap!(e), &v, 0) {
            return false
        }

        a->lit      = LitKind::Int
        a->lit_neg  = false
        a->lit_lo   = (v as u64)
        a->lit_hi   = 0
        a->lit_big  = false
        a->lit_bits = 0
        return true
    }

    /// The largest arm of `n` when every arm folds (_fold_lit_int); a block
    /// arm or a typed one does not.
    priv fn _fold_if_arms(self, n: *IfExpr, out: *i64) -> bool {
        if n->type_ != &null || n->else_expr == &null {
            return false
        }

        var arms: [*Expr]
        arms.push(n->then_expr)
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            arms.push(n->else_ifs.get(i)->body)
        }

        arms.push(n->else_expr)
        var hi: i64 = 0
        for var i: usize = 0; i < arms.size(); ++i {
            var v: i64 = 0
            if arms[i] == &null || !self._fold_lit_int(arms[i], &v, 0) {
                return false
            }

            if v > hi {
                hi = v
            }
        }

        *out = hi
        return true
    }

    /// Fold `e_in` into `out` when it is untyped integer literals under
    /// builtin binary integer operators, every step non-negative and below
    /// 2^62, so no step overflows i64; anything else is not folded (and
    /// stays the i32 arithmetic it was).
    priv fn _fold_lit_int(self, e_in: *Expr, out: *i64, depth: u32) -> bool {
        if depth > 32 {
            return false
        }

        var e = self.dyn()->tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        var lim: i64 = (1 as i64) << 62
        if isa_and_present<IntegerLiteralExpr>(e) {
            var n = cast_present<IntegerLiteralExpr>(e)
            if n->imm == &null || n->has_suffix() || n->is_big() || n->get_value_hi() != 0 {
                return false
            }

            var lo = n->get_value_lo()
            if lo >= (lim as u64) {
                return false
            }

            *out = (lo as i64)
            return true
        }

        if !isa_and_present<BinaryOperatorExpr>(e) {
            return false
        }

        var b = cast_present<BinaryOperatorExpr>(e)
        if b->resolved_op != &null {
            return false
        }

        var l: i64 = 0
        var r: i64 = 0
        if !self._fold_lit_int(b->lhs, &l, depth + 1)
            || !self._fold_lit_int(b->rhs, &r, depth + 1) {
            return false
        }

        var k        = b->op_token.kind
        var res: i64 = 0
        if k == TokenKind::OpPlus {
            res = l + r
        } else if k == TokenKind::OpMinus {
            res = l - r
        } else if k == TokenKind::OpStar {
            var al = if (l < 0) => (-l) else => l
            var ar = if (r < 0) => (-r) else => r
            if al != 0 && ar >= lim / al {
                return false
            }

            res = l * r
        } else if k == TokenKind::OpSlash || k == TokenKind::OpPercent {
            if r == 0 {
                return false
            }

            res = if (k == TokenKind::OpSlash) => (l / r) else => l % r
        } else if k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater {
            if r < 0 || r > 62 || l < 0 {
                return false
            }

            if k == TokenKind::OpGreaterGreater {
                res = l >> r
            } else {
                if l >= lim >> r {
                    return false
                }

                res = l << r
            }
        } else if k == TokenKind::OpAmp {
            res = l & r
        } else if k == TokenKind::OpPipe {
            res = l | r
        } else if k == TokenKind::OpCaret {
            res = l ^ r
        } else {
            return false
        }

        // Never negative: each leaf takes the parameter's type once
        // selected, so an unsigned one would see a value its ranking never
        // saw (`-(4) + 8` at a usize is SC075E at the `4`).
        if res >= lim || res < 0 {
            return false
        }

        *out = res
        return true
    }

    fn is_untyped_literal(self, e: *Expr) -> bool {
        var a = ArgInfo()
        return self.literal_shape(e, &a)
    }

    /// `e` is an untyped literal from a resolved C macro (through parens and
    /// a leading minus): it has a C type of its own to fall back on.
    fn is_c_macro_literal(self, e: *Expr) -> bool {
        var a = ArgInfo()
        return self.literal_shape(e, &a) && a.lit_nat != 255
    }

    /// `e` has no type of its own: whatever it is typed against decides it.
    /// The shapes arg_info defers to selection: an untyped scalar literal
    /// (`1`, `-1`, `2.5`, `null`, `&null`), a list literal, `.V`, or a
    /// tuple literal with an element that is one of these. Until
    /// something gives one an expected type, its type is a default (`i32`,
    /// `f64`, `[i32; N]`) or an error (SC123E).
    /// OperatorTyping reads it to type the OTHER operand first. Pure: unlike
    /// list_literal_shape it records no shapes.
    fn is_context_typed(self, e_in: *Expr) -> bool {
        if self.is_untyped_literal(e_in) {
            return true
        }

        var e: *Expr? = self.dyn()->tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        if isa_and_present<ListLiteralExpr>(e) {
            var *l = cast_present<ListLiteralExpr>(e)
            return l->type_ == &null && !l->is_poisoned()
        }

        if isa_and_present<TupleLiteralExpr>(e) {
            var *t = cast_present<TupleLiteralExpr>(e)
            if t->type_ != &null || t->is_poisoned() {
                return false
            }

            for var i: usize = 0; i < t->elements.size(); ++i {
                if self.is_context_typed(t->elements[i]) {
                    return true
                }
            }

            return false
        }

        var a = ArgInfo()
        return self.dyn()->dotted_variant_shape(unwrap!(e), &a)
    }

    /// A list, set or map literal in ARGUMENT position is ranked by shape and
    /// typed after selection, as an untyped scalar literal is (§5): it takes
    /// the parameter's type, and its elements the parameter's element (key,
    /// value) types. A map's shapes are its entries' key and value in turn.
    /// So is a tuple literal with an element that waits (is_context_typed):
    /// typed alone, `(null, 2)` has no type for its `null` and `(1, 2)` is a
    /// `(i32, i32)` that no `(u8, u8)` takes.
    /// Kept out of literal_shape because is_untyped_literal feeds operand
    /// unification, which a collection has no part in.
    ///
    /// A literal a parent already typed is not deferred; its type is fixed.
    fn list_literal_shape(self, e_in: *Expr, a: *ArgInfo) -> bool {
        var e: *Expr? = self.dyn()->tu.strip_parens(e_in)
        if e == &null || unwrap!(e)->type_ != &null || unwrap!(e)->is_poisoned() {
            return false
        }

        var elems: [*Expr]
        if isa_and_present<ListLiteralExpr>(e)
            && cast_present<ListLiteralExpr>(e)->repeat_count != &null {
            return false // `[x; n]` is typed on its own: its length is the count, not its one element
        } else if isa_and_present<ListLiteralExpr>(e) {
            var *l = cast_present<ListLiteralExpr>(e)
            a->lit = LitKind::List
            for var i: usize = 0; i < l->elements.size(); ++i {
                elems.push(l->elements[i])
            }
        } else if isa_and_present<SetLiteralExpr>(e) {
            var *s = cast_present<SetLiteralExpr>(e)
            a->lit = LitKind::Set
            for var i: usize = 0; i < s->elements.size(); ++i {
                elems.push(s->elements[i])
            }
        } else if isa_and_present<MapLiteralExpr>(e) {
            var *m = cast_present<MapLiteralExpr>(e)
            a->lit = LitKind::Map
            for var i: usize = 0; i < m->entries.size(); ++i {
                var *en = m->entries.get(i)
                elems.push(en->key)
                elems.push(en->value)
            }
        } else if isa_and_present<TupleLiteralExpr>(e) {
            // Every element typed has a type of its own and the literal
            // converts after selection (tuple_literal_fits); asked first so
            // no element is typed here before its parameter is known.
            if !self.is_context_typed(unwrap!(e)) {
                return false
            }

            var *t = cast_present<TupleLiteralExpr>(e)
            a->lit = LitKind::Tuple
            for var i: usize = 0; i < t->elements.size(); ++i {
                elems.push(t->elements[i])
            }
        } else {
            return false
        }

        // The children are collected first and appended in one run: typing an
        // element can itself append (a nested list literal), and the range
        // this ArgInfo names has to be contiguous.
        var kids: [ListShape]
        for var i: usize = 0; i < elems.size(); ++i {
            var el: ArgInfo = self.dyn()->arg_info(elems[i])
            if el.dependent {
                a->dependent = true
            }

            var sh = ListShape()
            sh.lit      = el.lit
            sh.lit_lo   = el.lit_lo
            sh.lit_hi   = el.lit_hi
            sh.lit_big  = el.lit_big
            sh.lit_bits = el.lit_bits
            sh.lit_neg  = el.lit_neg
            sh.lit_name = el.lit_name.copy()
            sh.lit_text = el.lit_text.copy()
            sh.ty       = el.ty
            sh.kids_lo  = el.elems_lo
            sh.kids_n   = el.elems_n
            kids.push(sh)
        }

        // typed: a generic base's body resolves members by name
        var shapes: *[ListShape] = &self.dyn()->ovl.list_shapes
        a->elems_lo = shapes->size()
        a->elems_n  = kids.size()
        for var i: usize = 0; i < kids.size(); ++i {
            shapes->push(kids[i].copy())
        }

        return true
    }

    /// A range literal whose bounds are untyped integer literals (`1..3`,
    /// `2..`, `..=4`, `..`) in ARGUMENT position is ranked by shape and typed
    /// after selection, as one integer literal is (§5): it takes the element
    /// type of the range its parameter asks for, where typed on its own it
    /// is a `Range<i32>` that no `Range<usize>` accepts. A range with a
    /// typed bound has that bound's type and is no shape. `lit_bits` holds
    /// which bounds are written (RANGE_HAS_BEGIN, RANGE_HAS_END) and the
    /// element range their shapes, in that order.
    fn range_literal_shape(self, e_in: *Expr, a: *ArgInfo) -> bool {
        var e = self.dyn()->tu.strip_parens(e_in)
        if e == &null || !isa_and_present<RangeExpr>(e) {
            return false
        }

        var n = cast_present<RangeExpr>(e)
        if n->type_ != &null || n->is_poisoned() || n->as_index {
            return false
        }

        var kids: [ListShape]
        var form: u32         = 0
        var ends: [*Expr?]
        ends.push(n->begin)
        ends.push(n->end)
        for var i: usize = 0; i < ends.size(); ++i {
            if ends[i] == &null {
                continue
            }

            var *end = unwrap!(ends[i])
            var el   = ArgInfo()
            if !self.literal_shape(end, &el) && !self.literal_expr_shape(end, &el) {
                return false
            }

            if el.lit != LitKind::Int {
                return false
            }

            var sh = ListShape()
            sh.lit      = el.lit
            sh.lit_lo   = el.lit_lo
            sh.lit_hi   = el.lit_hi
            sh.lit_big  = el.lit_big
            sh.lit_bits = el.lit_bits
            sh.lit_neg  = el.lit_neg
            kids.push(sh)
            form |= if (i == 0) => (RANGE_HAS_BEGIN) else => RANGE_HAS_END
        }

        a->lit      = LitKind::Range
        a->lit_bits = form
        var shapes: *[ListShape] = &self.dyn()->ovl.list_shapes
        a->elems_lo = shapes->size()
        a->elems_n  = kids.size()
        for var i: usize = 0; i < kids.size(); ++i {
            shapes->push(kids[i].copy())
        }

        return true
    }

    /// # integers

    fn type_int_literal(self, n: *IntegerLiteralExpr, expected: *Type?, negative: bool) -> *Type? {
        if n->imm == &null {
            self.dyn()->fail(
                n,
                DiagID::SC073E,
                "integer literal has no immediate data",
            )

            return &null
        }

        // Minted (`u64::MAX`): its type is fixed, and its value is right by
        // construction, the magnitude of a MIN under its `-` included. A C
        // macro's pinned kind is only its default: in context it converts
        // as an unsuffixed literal does (below).
        if n->is_pinned() && n->foreign == u32::MAX {
            return self.dyn()->tu.builtin(n->pinned_kind as BuiltinKind)
        }

        // A C macro use reports on its first read (report_foreign_use); one
        // that failed has no value and no type, and its error is the one
        // error for the mistake.
        if n->foreign != u32::MAX && !report_foreign_use(self.dyn()->sc, n) {
            n->poison()
            return &null
        }

        var usize_t: *Type? = self.dyn()->tu.builtin(BuiltinKind::USize)

        var pb = unwrap!(usize_t)->size_bits as usize

        // suffixed: typed at the literal.
        if n->has_suffix() {
            // The lexer's width is only a width when the suffix was `iN` /
            // `uN`: for any other text it fell back to the value's minimum
            // width, so `1f32` was silently an i8. Read the text.
            var sfx = n->get_suffix_text()
            var k   = BuiltinKind::COUNT
            if n->is_pointer_sized() {
                k = if (n->is_unsigned()) => (BuiltinKind::USize) else => BuiltinKind::ISize
            } else if self._suffix_width(sfx, 'i' as u8, ('I' as u8)) != 0
                || self._suffix_width(sfx, 'u' as u8, ('U' as u8)) != 0 {
                k = self._int_kind(n->get_bits(), n->is_unsigned())
            } else {
                // A float suffix on an integer body: `5f32` is the f32 5.
                var fk = self._float_suffix_kind(sfx)
                if fk != BuiltinKind::COUNT {
                    if !self._float_fits(
                        n,
                        n->imm->float_text(),
                        n->get_source_text(),
                        fk,
                    ) {
                        return &null
                    }

                    return self.dyn()->tu.builtin(fk)
                }
            }

            if k == BuiltinKind::COUNT {
                self.dyn()->fail(
                    n,
                    DiagID::SC074E,
                    f"unknown integer literal suffix '{n->get_suffix_text()}'",
                )

                return &null
            }

            if !literal_fits_int(
                n->get_value_lo(),
                n->get_value_hi(),
                n->is_big(),
                negative,
                k,
                pb,
                n->big_bits(),
            ) {
                self.dyn()->fail(
                    n,
                    DiagID::SC075E,
                    f"literal does not fit in '{builtin_info(k)->spelling}'",
                )

                return &null
            }

            return self.dyn()->tu.builtin(k)
        }

        // expected-type-first.
        var target: *Type? = self.dyn()->tu.strip_nullable(expected)
        var tk             = self.dyn()->tu.kind_of(target)
        if tk != BuiltinKind::COUNT {
            if builtin_info(tk)->is_integer() {
                if !literal_fits_int(
                    n->get_value_lo(),
                    n->get_value_hi(),
                    n->is_big(),
                    negative,
                    tk,
                    pb,
                    n->big_bits(),
                ) {
                    self.dyn()->fail(
                        n,
                        DiagID::SC075E,
                        f"literal '{n->get_source_text()}' does not fit in '{builtin_info(tk)->spelling}'",
                    )

                    return &null
                }

                return target
            }

            if builtin_info(tk)->is_float() {
                if !self._float_fits(
                    n,
                    n->imm->float_text(),
                    n->get_source_text(),
                    tk,
                ) {
                    return &null
                }

                return target
            }

            // C's `char` takes an untyped literal only where both of its
            // possible signednesses agree, 0..=127: `buf[i] == 0`, `c < 65`.
            if tk == BuiltinKind::Char {
                if literal_fits_int(
                    n->get_value_lo(),
                    n->get_value_hi(),
                    n->is_big(),
                    negative,
                    tk,
                    pb,
                    n->big_bits(),
                ) {
                    return target
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC075E,
                    f"literal '{n->get_source_text()}' is not a Unicode scalar value, so it does not fit in 'char': only 0 through 0xD7FF and 0xE000 through 0x10FFFF do",
                )

                return &null
            }

            if tk == BuiltinKind::CChar {
                if literal_fits_int(
                    n->get_value_lo(),
                    n->get_value_hi(),
                    n->is_big(),
                    negative,
                    tk,
                    pb,
                    n->big_bits(),
                ) {
                    return target
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC075E,
                    f"literal '{n->get_source_text()}' does not fit in 'c_char' on every target: only 0 through 127 do, whether C's char is signed or not",
                )

                return &null
            }

            if tk == BuiltinKind::CWChar {
                if literal_fits_int(
                    n->get_value_lo(),
                    n->get_value_hi(),
                    n->is_big(),
                    negative,
                    tk,
                    pb,
                    n->big_bits(),
                ) {
                    return target
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC075E,
                    f"literal '{n->get_source_text()}' does not fit in 'c_wchar' on every target: only 0 through 0xFFFF do, as wchar_t is 16 bits on Windows",
                )

                return &null
            }

            if tk == BuiltinKind::CChar16 || tk == BuiltinKind::CChar8 || tk == BuiltinKind::Byte {
                if literal_fits_int(
                    n->get_value_lo(),
                    n->get_value_hi(),
                    n->is_big(),
                    negative,
                    tk,
                    pb,
                    n->big_bits(),
                ) {
                    return target
                }

                self.dyn()->fail(
                    n,
                    DiagID::SC075E,
                    f"literal '{n->get_source_text()}' does not fit in '{builtin_info(tk)->spelling}'",
                )

                return &null
            }
        }

        // default for a C macro: its C type, which already holds its value
        // (`DEV_MASK!` is 0xFFFFFFFF, a u32 as in C, not an i64).
        if n->foreign != u32::MAX {
            return self.dyn()->tu.builtin(n->pinned_kind as BuiltinKind)
        }

        // default: i32, widening only when it does not fit.
        var dk = untyped_int_kind(
            n->get_value_lo(),
            n->get_value_hi(),
            n->is_big(),
            negative,
            pb,
            n->big_bits(),
        )

        if dk != BuiltinKind::COUNT {
            return self.dyn()->tu.builtin(dk)
        }

        self.dyn()->fail(
            n,
            DiagID::SC075E,
            "integer literal is too large for any integer type without a suffix",
        )

        return &null
    }

    priv fn _int_kind(self, bits: u16, unsigned_: bool) -> BuiltinKind {
        match bits {
            case 8 {
                return if (unsigned_) => (BuiltinKind::U8) else => BuiltinKind::I8
            } case 16 {
                return if (unsigned_) => (BuiltinKind::U16) else => BuiltinKind::I16
            } case 32 {
                return if (unsigned_) => (BuiltinKind::U32) else => BuiltinKind::I32
            } case 64 {
                return if (unsigned_) => (BuiltinKind::U64) else => BuiltinKind::I64
            } case 128 {
                return if (unsigned_) => (BuiltinKind::U128) else => BuiltinKind::I128
            } case 256 {
                return if (unsigned_) => (BuiltinKind::U256) else => BuiltinKind::I256
            } case 512 {
                return if (unsigned_) => (BuiltinKind::U512) else => BuiltinKind::I512
            } default {
                return BuiltinKind::COUNT
            }
        }
    }

    /// # floats

    fn type_float_literal(self, n: *FloatingLiteralExpr, expected: *Type?) -> *Type? {
        if n->imm == &null {
            self.dyn()->fail(
                n,
                DiagID::SC073E,
                "float literal has no immediate data",
            )

            return &null
        }

        if n->is_pinned() {
            return self.dyn()->tu.builtin(n->pinned_kind as BuiltinKind)
        }

        if n->has_suffix() {
            // From the text, not the lexer's width: an unknown suffix left
            // that at its f64 default, so `1.5bf16` and `1.5xyz` were f64.
            var k = self._float_suffix_kind(n->get_suffix_text())
            if k == BuiltinKind::COUNT {
                self.dyn()->fail(
                    n,
                    DiagID::SC074E,
                    f"unknown float literal suffix '{n->get_suffix_text()}'",
                )

                return &null
            }

            if !self._float_fits(
                n,
                self._float_number_text(n),
                n->get_source_text(),
                k,
            ) {
                return &null
            }

            return self.dyn()->tu.builtin(k)
        }

        var target: *Type? = self.dyn()->tu.strip_nullable(expected)
        if target != &null && self.dyn()->tu.is_float(unwrap!(target)) {
            var tk = self.dyn()->tu.kind_of(target)
            if !self._float_fits(
                n,
                self._float_number_text(n),
                n->get_source_text(),
                tk,
            ) {
                return &null
            }

            return target
        }

        var text = self._float_number_text(n)
        var uk   = untyped_float_kind(self.dyn()->sc->ctx, text)
        self._warn_rounded(n, text, n->get_source_text(), uk)
        return self.dyn()->tu.builtin(uk)
    }

    /// `n`'s number text (FloatData::number_text), or "" when it has no
    /// body to read, which literal_fits_float leaves unchecked.
    priv fn _float_number_text(self, n: *FloatingLiteralExpr) -> string {
        if !n->imm->body.is_valid() {
            return ""
        }

        var sep = false
        return n->imm->number_text(self.dyn()->sc->ctx->sm, &sep)
    }

    /// A literal must fit the float it takes (primitives.mdx, Floating-Point):
    /// SC075E at `n` (written `src`) when `text` rounds to an infinity at `k`.
    /// One that fits is still reported when it does not keep its value
    /// (_warn_rounded).
    priv fn _float_fits(self,
                        n:          *Expr,
                        const text: string,
                        const src:  string,
                        k:          BuiltinKind) -> bool {
        if !literal_fits_float(text, k, false) {
            self.dyn()->fail(
                n,
                DiagID::SC075E,
                f"literal '{src}' does not fit in '{builtin_info(k)->spelling}': it rounds to infinity",
            )

            return false
        }

        self._warn_rounded(n, text, src, k)
        return true
    }

    /// A literal is rounded once, to its type, and the backend gets that
    /// rounded value. A nonzero literal too small for its type becomes 0.0,
    /// which is warned about, with a fix-it writing that 0.0 in the literal's
    /// own suffix so the type stays. Any other rounding is silent: a decimal
    /// fraction no binary float holds (0.1), an integer the type does not
    /// hold exactly (65519 is 65504 at f16). An integer literal never
    /// rounds to 0.
    priv fn _warn_rounded(self, n: *Expr, const text: string, const src: string, k: BuiltinKind) {
        if round_literal_at(text, k) != LiteralRound::Zero {
            return
        }

        var zero = "0.0"
        if isa_and_present<FloatingLiteralExpr>(n) {
            var fl = cast_present<FloatingLiteralExpr>(n)
            if fl->has_suffix() {
                zero += fl->get_suffix_text()
            }
        }

        var ty = builtin_info(k)->spelling.copy()
        var b = self.dyn()->sc->diag->report(
            DiagID::SC490W,
            n->range.start,
            f"literal '{src}' rounds to 0.0 at '{ty}': it is too small for '{ty}'",
        )

        b.first(n->range)
        b.fix(n->range, zero, "write the value it rounds to")
        b.emit()
    }

    /// The N of a suffix spelled `<lead>N` (`lead` or `up`, then N, all
    /// decimal digits), or 0 when `sfx` is not one.
    priv fn _suffix_width(self, const sfx: string, lead: u8, up: u8) -> u32 {
        if sfx.size() < 2 {
            return 0
        }

        var c0 = sfx.data()[0]
        if c0 != lead && c0 != up {
            return 0
        }

        var w: u32 = 0
        for var i: usize = 1; i < sfx.size(); ++i {
            var c = sfx.data()[i]
            if c < ('0' as u8) || c > ('9' as u8) {
                return 0
            }

            w = w * 10 + ((c - ('0' as u8)) as u32)
            if w > 65535 {
                return 0
            }
        }

        return w
    }

    /// `fN` for a float width Kairo has, or `bf16`; COUNT for anything else.
    priv fn _float_suffix_kind(self, const sfx: string) -> BuiltinKind {
        if sfx == "bf16" || sfx == "BF16" {
            return BuiltinKind::BF16
        }

        var w = self._suffix_width(sfx, 'f' as u8, ('F' as u8))
        if w == 0 {
            return BuiltinKind::COUNT
        }

        return self._float_kind(w)
    }

    priv fn _float_kind(self, bits: u32) -> BuiltinKind {
        match bits {
            case 16 {
                return BuiltinKind::F16
            } case 32 {
                return BuiltinKind::F32
            } case 64 {
                return BuiltinKind::F64
            } case 80 {
                return BuiltinKind::F80
            } case 128 {
                return BuiltinKind::F128
            } case 256 {
                return BuiltinKind::F256
            } case 512 {
                return BuiltinKind::F512
            } default {
                return BuiltinKind::COUNT
            }
        }
    }

    /// # the rest

    /// Every literal but a byte string is a `string`. A plain one gets its
    /// constructor bound; a format one gets, per hole, everything
    /// FStringLowering needs to mint without a lookup: the kind, the
    /// conversion, the packed spec.
    fn type_string_literal(self, n: *StringLiteralExpr, expected: *Type?) -> *Type? {
        if n->is_bytes() {
            return self._type_byte_literal(n)
        }

        var s: *Type? = self.dyn()->tu.string_type()
        if s == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::String))
            return &null
        }

        n->string_ctor = self._lang_ctor(WellKnownType::String, 3, false)
        if n->string_ctor == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::String))
            return &null
        }

        // A suffix is never ignored: it names a literal operator or it is an
        // error. Ignoring it would type `"hi"_len` as `string` and
        // silently call nothing.
        // On a chain the suffix is the whole chain's, whichever segment
        // spells it (_chain_suffix).
        if n->imm != &null {
            var sfx  = n->get_suffix()
            var good = true
            if n->has_next() {
                good = self._chain_suffix(n, &sfx)
            }

            if !good {
                self.dyn()->poison_only(n)
                return &null
            }

            if sfx.range.is_valid() {
                return self._type_string_udl(n, sfx)
            }
        }

        if !n->is_format() {
            return s
        }

        if n->imm == &null {
            self.dyn()->fail(
                n,
                DiagID::SC073E,
                "format string literal has no immediate data",
            )

            return &null
        }

        if !self._type_format_literal(n, unwrap!(s)) {
            self.dyn()->poison_only(n)
            return &null
        }

        return s
    }

    /// `b"..."` is a `[const u8;]`: a view of its bytes, which nothing
    /// writes through. Its own type whatever is expected; the conversions
    /// from there are a slice's. StringLowering builds it with the
    /// constructor bound here, `Slice(data, len)`.
    priv fn _type_byte_literal(self, n: *StringLiteralExpr) -> *Type? {
        var unsafe *elem = self.dyn()->sc->types->qualified(
            self.dyn()->tu.builtin(BuiltinKind::U8),
            QUAL_CONST,
        )

        var unsafe *s = self.dyn()->tu.slice_of(elem)
        n->bytes_ctor = self._lang_ctor(WellKnownType::Slice, 2, false)
        if s == &null || n->bytes_ctor == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::Slice))
            return &null
        }

        return s
    }

    /// The suffix of the chain `n` heads, into `out` (an invalid token
    /// when no segment has one); false after an error. C++'s rule:
    /// a suffix on any segment is the whole joined string's, so `"12"
    /// "3"_km` is `"123"_km`, and segments that spell DIFFERENT suffixes
    /// are an error (SC277E), since no one of them can be meant for all.
    /// Every chain with a suffix warns (SC276W), the head's as much as a
    /// later one's: read either way, a suffix that looks like a segment's is
    /// the whole string's. A chain with an f segment is SC074E in
    /// _type_string_udl whichever segment spells it, so it is not warned.
    priv fn _chain_suffix(self, n: *StringLiteralExpr, out: *Token) -> bool {
        var        first: unsafe *Immediate::StringData = &null
        var unsafe *last                                = n->imm
        var        segs:  usize                         = 0
        var unsafe *seg                                 = n->imm
        while seg != &null {
            segs = segs + 1
            last = seg
            if seg->suffix.range.is_valid() {
                if first == &null {
                    first = seg
                } else {
                    var a = n->ctx->get_spelling(first->suffix.range)
                    var b = n->ctx->get_spelling(seg->suffix.range)
                    if a != b {
                        var e = self.dyn()->sc->diag->report(
                            DiagID::SC277E,
                            seg->suffix.range.start,
                            f"segments of one string literal have different suffixes '{a}' and '{b}'; a suffix applies to the whole joined string, so it can have only one",
                        )

                        e.first(seg->suffix.range, f"'{b}' here")
                        e.second(first->suffix.range, f"'{a}' here")
                        e.note(
                            DiagID::SC277N,
                            first->suffix.range.start,
                            f"'{a}' is spelled here; keep one suffix, on any segment",
                        )

                        e.emit()
                        return false
                    }
                }
            }

            seg = n->next_segment(seg)
        }

        if first == &null {
            return true
        }

        (*out) = first->suffix
        if n->is_format() {
            return true
        }

        var sfx = n->ctx->get_spelling(first->suffix.range)
        var w = self.dyn()->sc->diag->report(
            DiagID::SC276W,
            first->suffix.range.start,
            f"the literal suffix '{sfx}' applies to the whole string joined from these {segs} segments, not only to the segment it is written on",
        )

        w.first(first->suffix.range, f"suffix of all {segs} segments")
        var joined = self._join_chain(n, last, sfx)
        if !joined.is_empty() {
            var at = SourceRange(
                self._segment_start(n->imm),
                self._segment_end(last),
            )

            w.fix(at, joined.copy(), "join the segments into one literal")
        } else {
            w.fix(
                "write the string as one literal, with the suffix after its closing quote",
            )
        }

        w.emit()
        return true
    }

    /// The chain's text as ONE literal carrying `sfx`, or "" when the
    /// segments cannot be joined by text alone: a segment the compiler made
    /// (stringify!, file!: no source body), an f segment (its holes), one
    /// whose prefix differs from the head's (`"a" r"\n"` decodes `\n` two
    /// ways), or a triple-quoted one (its own line rules).
    priv fn _join_chain(self,
                        n:         *StringLiteralExpr,
                        last:      unsafe *Immediate::StringData,
                        const sfx: string) -> string {
        var unsafe *head = n->imm
        var        body  = ""
        var unsafe *seg  = head
        while seg != &null {
            if seg->has_owned_text() || (!seg->body.is_valid()) {
                return ""
            }

            if seg->prefix_kind.has(Immediate::TextPrefixKind::Format)
                || seg->prefix_kind.bits != head->prefix_kind.bits {
                return ""
            }

            if !self._single_quoted(n, seg) {
                return ""
            }

            // `"\1" "2"` is two bytes; joined, `"\12"` is one: an octal
            // escape takes up to three digits (Lexing.md), so a segment that
            // ends in a shorter one cannot be glued to a leading digit.
            var text = n->ctx->get_spelling(seg->body)
            if (!head->prefix_kind.has(Immediate::TextPrefixKind::Raw))
                && self._open_octal(body)
                && text.size() > 0
                && text.data()[0] >= ('0' as u8)
                && text.data()[0] <= ('7' as u8) {
                return ""
            }

            body = body + text
            seg  = n->next_segment(seg)
        }

        var pre = ""
        if head->prefix.range.is_valid() {
            pre = n->ctx->get_spelling(head->prefix.range)
        }

        return pre + "\"" + body + "\"" + sfx
    }

    /// `seg` is written `"..."`: one quote on each side of its body. Read
    /// at the closing side, which a triple-quoted body ends in three of: the
    /// byte before a head's opening quote may be the start of the file.
    priv fn _single_quoted(self,
                           n:   *StringLiteralExpr,
                           seg: unsafe *Immediate::StringData) -> bool {
        var open = n->ctx->get_spelling(
            SourceRange::from_bounds(seg->body.start.with_offset(-1), 1u32),
        )

        var close = n->ctx->get_spelling(
            SourceRange::from_bounds(seg->body.end, 2u32),
        )

        return open.size() == 1
            && open.data()[0] == ('"' as u8)
            && close.size() >= 1
            && close.data()[0] == ('"' as u8)
            && (close.size() == 1 || close.data()[1] != ('"' as u8))
    }

    /// `text` ends in an octal escape of fewer than three digits: a
    /// backslash an even run of backslashes does not escape, then one or two
    /// of 0-7.
    priv fn _open_octal(self, const text: string) -> bool {
        var n             = text.size()
        var digits: usize = 0
        while digits < 3
            && digits < n
            && text.data()[n - 1 - digits] >= ('0' as u8)
            && text.data()[n - 1 - digits] <= ('7' as u8) {
            digits = digits + 1
        }

        if digits == 0 || digits >= 3 || digits >= n {
            return false
        }

        var k              = n - 1 - digits
        var slashes: usize = 0
        while slashes <= k && text.data()[k - slashes] == ('\\' as u8) {
            slashes = slashes + 1
            if slashes > k {
                break
            }
        }

        return slashes % 2 == 1
    }

    /// Where `seg`'s text starts: its prefix, else its opening quote.
    priv fn _segment_start(self, seg: unsafe *Immediate::StringData) -> SourceLocation {
        if seg->prefix.range.is_valid() {
            return seg->prefix.range.start
        }

        return seg->body.start.with_offset(-1)
    }

    /// Where `seg`'s text ends: after its suffix, else its closing quote.
    priv fn _segment_end(self, seg: unsafe *Immediate::StringData) -> SourceLocation {
        if seg->suffix.range.is_valid() {
            return seg->suffix.range.end
        }

        return seg->body.end.with_offset(1)
    }

    /// `"..."_x`: the imported C++ `operator""_x(const char *, size_t)`, found
    /// the way C++ finds it for a literal at file scope (unqualified, so the
    /// global namespace and what the file imported). The literal is typed as
    /// the operator's return type and StringLowering makes it the call. Kairo
    /// has no spelling for declaring one, so an unknown suffix is SC074E.
    priv fn _type_string_udl(self, n: *StringLiteralExpr, sfx_tok: Token) -> *Type? {
        var sfx = n->ctx->get_spelling(sfx_tok.range)
        if n->is_format() {
            self.dyn()->fail(
                n,
                DiagID::SC074E,
                f"a format string cannot take the literal suffix '{sfx}'",
            )

            return &null
        }

        var imm = self.dyn()->sc->imm_table()->intern_ident_copy(
            "operator\"\"" + sfx,
        )

        var file_tu: *TranslationUnit? = self.dyn()->sc->tu
        var r: SemaLookupResult = self.dyn()->sc->lookup.unqualified(
            unwrap!(file_tu),
            DeclName::ident(imm),
        )

        if r.found() {
            var ocell: *OverloadCell = unwrap!(r.cell)
            for var i: usize = 0; i < ocell->size(); ++i {
                var f: *FunctionDecl? = dyn_cast_if_present<FunctionDecl>(
                    ocell->get(i),
                )

                if f != &null && unwrap!(f)->params.size() == 2 && unwrap!(f)->return_type != &null {
                    n->udl_op = ocell->get(i)
                    var frt: *Type? = f->return_type
                    return unwrap!(frt)->canonical
                }
            }
        }

        self.dyn()->fail(
            n,
            DiagID::SC074E,
            f"unknown literal suffix '{sfx}': no literal operator with it is declared; import a C++ `operator\"\"{sfx}(const char *, size_t)`",
        )

        return &null
    }

    fn type_char_literal(self, n: *CharacterLiteralExpr, expected: *Type?) -> *Type {
        var b: *Type? = self.dyn()->tu.builtin(BuiltinKind::Char)
        return unwrap!(b)
    }

    fn type_bool_literal(self, n: *BooleanLiteralExpr, expected: *Type?) -> *Type {
        var b: *Type? = self.dyn()->tu.builtin(BuiltinKind::Bool)
        return unwrap!(b)
    }

    /// `null` needs a nullable expected type; `&null` a pointer (or nullable
    /// pointer). Neither has a type of its own to fall back on.
    fn type_null_literal(self, n: *NullLiteralExpr, expected_in: *Type?) -> *Type? {
        // A C++ reference parameter (`push_back(const T?&)` of an imported
        // `vector<T?>`) binds the null's temporary: the null is a value of
        // the type referred to. Whether that type may bind there is the
        // conversion's question, asked after this one.
        var expected: *Type? = expected_in
        var *ec?             = canon_unqual(expected_in)
        if ec != &null && (isa<CXXLValueRefType>(ec) || isa<CXXRValueRefType>(ec)) {
            var next_expected: *Type? = self.dyn()->tu.as_value(ec)
            expected = unwrap!(next_expected)
        }

        if n->is_ref {
            // Passed to C++ where a `std::nullptr_t` is wanted (a deduced
            // forwarding reference, or the parameter itself): `&null` is the
            // nullptr that type holds.
            if expected != &null && self.dyn()->tu.is_nullptr_t(unwrap!(expected)) {
                return expected
            }

            // A raw function pointer (`unsafe fn(A) -> R`, every imported C
            // callback type) is a pointer that may hold the null address
            // (`run(&null, 3)` for a C `run(cb_t, int)`); `pointee` of a
            // function pointer is empty, so it is asked for by shape.
            var *fpt? = canon_unqual(expected)
            if fpt != &null
                && isa<FunctionPointerType>(fpt)
                && cast<FunctionPointerType>(fpt)->is_raw {
                return expected
            }

            if self.dyn()->tu.pointee(self.dyn()->tu.strip_nullable(expected)) != &null {
                // A safe `*T` is never null (pointers.mdx), so `&null` has
                // nowhere to go in one: only a `*T?` (as that nullable's
                // null) or an `unsafe *T` holds it. A comparison operand is
                // not stored, so `p == &null` stays the comparison it is.
                var safe = self.dyn()->tu.nullable_inner(unwrap!(expected)) == &null
                    && !self.dyn()->tu.is_unsafe_ptr(expected)
                if safe && (n) != self.dyn()->null_compared {
                    self._null_into_safe_pointer(n, expected)
                    return &null
                }

                return expected
            }

            self.dyn()->fail(
                n,
                DiagID::SC076E,
                "cannot infer the pointer type of '&null' here; annotate the target",
            )

            return &null
        }

        if self.dyn()->tu.nullable_inner(expected) != &null {
            return expected
        }

        self.dyn()->fail(
            n,
            DiagID::SC076E,
            "cannot infer the type of 'null' here; annotate the target with a nullable type",
        )

        return &null
    }

    /// `&null` typed into the safe pointer `to`. The slot it lands in is
    /// the innermost null target whose value `n` is: its declaration gets
    /// the note, and its written type the fix-it `*T?`, the pointer that
    /// may be absent. `unsafe *T` is named in the note rather than offered:
    /// it drops the tracking, which is not a choice a fix-it should make.
    priv fn _null_into_safe_pointer(self, n: *NullLiteralExpr, to: *Type?) {
        var *e = n
        if e->is_poisoned() {
            return
        }

        var ts = self.dyn()->tu.str(to)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC259E,
            n->range.start,
            f"'&null' cannot be stored in '{ts}': a safe pointer is never null",
        )

        b.first(n->range, "the null address")
        var why = f"a pointer that may be absent is '{ts}?', and a raw pointer that may hold '&null' is 'unsafe {ts}'"
        var slot:    *NullTarget?  = null
        var targets: *[NullTarget] = &self.dyn()->null_targets
        var i                      = targets->size()
        while i > 0 {
            i -= 1
            if self._value_of((*targets)[i].root, e) {
                slot = &(*targets)[i]
                break
            }
        }

        var w:     *Type? = if (slot != &null) => (slot->written) else => &null
        var owner: *Decl? = if (slot != &null) => (slot->owner) else => &null
        self.note_nullable_slot(&b, DiagCode(DiagID::I900N), w, owner, ts, why)

        b.emit()
        e->poison()
    }

    /// The note at the slot `owner` declares with the written type `w`
    /// ("'p' is declared '*T' here; " then `why`) and the fix-it that makes
    /// it the nullable `ts?`. When `w` is null or was not written there is
    /// nothing to point at: the same words go in a note without a location.
    /// `code` is the note's own code.
    fn note_nullable_slot(self,
                          b:          *DiagBuilder,
                          const code: DiagCode,
                          w:          *Type?,
                          owner:      *Decl?,
                          const ts:   string,
                          const why:  string) {
        if w == &null || !w->range.is_valid() {
            b->note(
                code,
                f"'{ts}' is a safe pointer, which always points at something; {why}",
            )

            return
        }

        var who = if (owner == &null) => ("the slot") else => f"'{self.dyn()->tu.decl_name(owner)}'"
        var what = if (isa_and_present<FunctionDecl>(owner)) => ("is declared to return")
                   else => "is declared"
        b->note(code, w->range.start, f"{who} {what} '{ts}' here; {why}")
        b->insert(w->range.end, "?", f"make the pointer nullable: '{ts}?'")
    }

    /// `e` is the value `root` produces, through parentheses, the arms
    /// of an `if` expression, and the fallback of a `??`: the shapes whose
    /// result IS one of their operands, so the operand lands in the slot.
    priv fn _value_of(self, root: *Expr, e: *Expr) -> bool {
        var r = self.dyn()->tu.strip_parens(root)
        if r == &null {
            return false
        }

        if r == e {
            return true
        }

        var ie: *IfExpr? = dyn_cast_if_present<IfExpr>(r)
        if ie != &null {
            if self._value_of(ie->then_expr, e) || self._value_of(ie->else_expr, e) {
                return true
            }

            for var j: usize = 0; j < ie->else_ifs.size(); ++j {
                if self._value_of(ie->else_ifs.get(j)->body, e) {
                    return true
                }
            }

            return false
        }

        var bo: *BinaryOperatorExpr? = dyn_cast_if_present<BinaryOperatorExpr>(
            r,
        )

        if bo != &null && bo->op_token.kind == TokenKind::OpQuestionQuestion {
            return self._value_of(bo->rhs, e)
        }

        return false
    }

    fn type_list_literal(self, n: *ListLiteralExpr, expected: *Type?) -> *Type? {
        var ex: *Type? = canon_unqual(self.dyn()->tu.strip_nullable(expected))
        // A lane vector or mask: exactly N elements, each typed against the
        // lane type (`bool` for a mask), evaluated in order.
        var *lane_v? = as_lane(ex)
        if lane_v != &null {
            var *le? = lane_elem_of(self.dyn()->sc, unwrap!(lane_v))
            var bad  = false
            for var i: usize = 0; i < n->elements.size(); ++i {
                var t: *Type? = self.dyn()->type_of(n->elements[i], le)
                if t == &null || !self.dyn()->check_convertible(n->elements[i], le) {
                    bad = true
                }
            }

            // `[x; n]` as lanes: typed, and refused by FeatureGate
            if n->repeat_count != &null {
                self.dyn()->type_of(unwrap!(n->repeat_count), &null)
            }

            if n->repeat_count == &null
                && LaneOps(self.dyn()->sc, &self.dyn()->tu).literal_count(
                    n,
                    unwrap!(lane_v),
                    n->elements.size(),
                ) || bad {
                self.dyn()->poison_only(n)
                return &null
            }

            return ex
        }

        var elem_expected: *Type? = self.dyn()->tu.container_elem(ex)
        var elem:          *Type? = elem_expected
        var hole:          *Expr? = null
        for var i: usize = 0; i < n->elements.size(); ++i {
            var t: *Type? = self.dyn()->type_of(n->elements[i], elem_expected)
            if t == &null {
                if hole == &null {
                    hole = n->elements[i]
                }

                continue
            }

            // An array element is an array initialized from this element:
            // a list literal, never a copy (reject_array_copy).
            if elem_expected != &null && self.reject_array_copy(n->elements[i], elem_expected) {
                continue
            }

            if elem_expected != &null {
                self.dyn()->check_convertible(n->elements[i], elem_expected)
                continue
            }

            var j: *Type? = self.dyn()->conv.join(elem, t)
            if j == &null {
                self.dyn()->fail(
                    n->elements[i],
                    DiagID::SC077E,
                    f"list element of type '{self.dyn()->tu.str(t)}' does not match the earlier element type '{self.dyn()->tu.str(elem)}'",
                )

                self.dyn()->poison_only(n)
                return &null
            }

            elem = unwrap!(j)
        }

        if hole != &null {
            self._lift_hole(n, hole)
            return &null
        }

        var count = n->elements.size()
        // `[x; n]`: n elements; a count Sema cannot compute makes a runtime
        // array (none when the target fixes the type)
        var run_count = false
        if n->repeat_count != &null {
            var *rc   = unwrap!(n->repeat_count)
            var *rct? = self.dyn()->type_of(rc, &null)
            if rct == &null || rc->is_poisoned() {
                self.dyn()->poison_only(n)
                return &null
            }

            if !self.dyn()->tu.is_integer(rct) {
                self.dyn()->fail(
                    rc,
                    DiagID::SC407E,
                    f"the count of '[x; n]' must be an integer; this is '{self.dyn()->tu.str(rct)}'",
                )

                self.dyn()->poison_only(n)
                return &null
            }

            var ce = ConstEval(self.dyn()->sc)
            var c  = ce.eval_int(rc)
            if c.ok && !c.overflow && !c.neg && ce.const_decl == &null {
                count           = c.mag as usize
                n->repeat_n     = c.mag
                n->repeat_known = true
            } else {
                run_count = true
            }
        }

        if elem == &null {
            if count == 0 {
                self.dyn()->fail(
                    n,
                    DiagID::SC078E,
                    "cannot infer the element type of an empty list; annotate the target",
                )
            }

            return &null
        }

        // `[v; n]` copies a place into every element: a value that cannot be
        // copied cannot be one (write `[make(); n]`, built once per element)
        if n->repeat_count != &null
            && n->elements.size() == 1
            && n->elements[0]->is_lvalue()
            && (moves_on_pass(self.dyn()->sc, elem)
                || lifecycle_of(self.dyn()->sc)->facts_of_type(elem).copyable == LifecycleTri::No) {
            self.dyn()->fail(
                n->elements[0],
                DiagID::SC408E,
                f"'{self.dyn()->tu.str(elem)}' is not Copyable; '[x; n]' copies 'x' into each element",
            )

            self.dyn()->poison_only(n)
            return &null
        }

        // A runtime array's length, and a run-time count, are checked
        // against each other where the declaration runs.
        if ex != &null
            && isa<FixedArrayType>(ex)
            && (cast<FixedArrayType>(ex)->runtime_extent || run_count) {
            return ex
        }

        // `[T; N]`: the literal IS the array, element for element.
        if ex != &null && isa<FixedArrayType>(ex) && !cast<FixedArrayType>(ex)->is_incomplete {
            // `[T; N]` over a value parameter: its length is checked per
            // instance (ExtentInstanceCheck).
            var msg = self.dyn()->tu.list_extent_error(
                cast<FixedArrayType>(ex),
                count,
            )

            if msg != "" {
                self.dyn()->fail(n, DiagID::SC079E, msg)
                return &null
            }

            return ex
        }

        // `[T;]`: a view over a backing array ListLiteralLowering provides.
        if ex != &null && self.dyn()->tu.is_slice(ex) {
            if !self._bind_slice_ctor(n) {
                return &null
            }

            return ex
        }

        // `[T]`: an owner, built from that same view. Empty is the default ctor.
        if ex != &null && self.dyn()->tu.is_vector_like(ex) {
            if count == 0 || self.dyn()->sc->well_known->two_word() {
                // The two-word Vector has no constructor from a slice: its
                // literal is the empty vector filled element by element
                // (ListLiteralLowering), so the elements are moved in.
                n->owner_ctor = self._lang_ctor(WellKnownType::Vector, 0, false)
            } else {
                if !self._bind_slice_ctor(n) {
                    return &null
                }

                n->owner_ctor = self._lang_ctor(WellKnownType::Vector, 1, true)
            }

            if n->owner_ctor == &null {
                self.dyn()->missing_lang_item(
                    n,
                    to_string(WellKnownType::Vector),
                )

                return &null
            }

            if count > 0
                && !self._bind_literal_build(
                    n,
                    WellKnownType::Vector,
                    ex,
                    self.dyn()->tu.container_elem(ex),
                    &null,
                ) {
                return &null
            }

            return ex
        }

        // No container target: the literal's own type.
        if count == 0 {
            self.dyn()->fail(
                n,
                DiagID::SC078E,
                "cannot infer the type of an empty list here; annotate the target as '[T;]' or '[T]'",
            )

            return &null
        }

        if run_count {
            return self.dyn()->sc->types->runtime_array(elem)
        }

        return self.dyn()->sc->types->array(elem, count as u64)
    }

    /// The two-word library builds the non-empty literal `n`, a lang
    /// record `k` of type `ct`, as the empty container filled element by
    /// element: bind `reserve` and the add (`push(a)`, `insert(a)`,
    /// `insert(a, b)`) on `ct`, as a written call would be, into
    /// SemaContext::literal_calls. True on the other library, which copies
    /// the elements out of a backing array instead.
    priv fn _bind_literal_build(self,
                                n:  *Expr,
                                k:  WellKnownType,
                                ct: *Type?,
                                a:  *Type?,
                                b:  *Type?) -> bool {
        if !self.dyn()->sc->well_known->two_word() || ct == &null || a == &null {
            return true
        }

        var lc              = LiteralCalls{}
        var recv: *Type?    = canon_unqual(self.dyn()->tu.strip_nullable(ct))
        var cap:  [ArgInfo]
        var ci              = ArgInfo()
        ci.ty    = self.dyn()->tu.builtin(BuiltinKind::USize)
        ci.range = n->range
        cap.push(ci)
        self._bind_member(
            n,
            unwrap!(recv),
            "reserve",
            &cap,
            &lc.reserve,
            &lc.reserve_inst,
        )

        var elems: [ArgInfo]
        var ea               = ArgInfo()
        ea.ty    = canon_unqual(a)
        ea.range = n->range
        elems.push(ea)
        if b != &null {
            var eb = ArgInfo()
            eb.ty    = canon_unqual(b)
            eb.range = n->range
            elems.push(eb)
        }

        if !self._bind_member(
            n,
            unwrap!(recv),
            if (k == WellKnownType::Vector) => ("push") else => "insert",
            &elems,
            &lc.add,
            &lc.add_inst,
        ) {
            self.dyn()->missing_lang_item(n, to_string(k))
            return false
        }

        self.dyn()->sc->literal_calls[n as usize as u64] = lc
        return true
    }

    /// The member `name` of `recv` that takes `args`, with its instance.
    priv fn _bind_member(self,
                         at:         *Expr,
                         recv:       *Type,
                         const name: string,
                         args:       *[ArgInfo],
                         out:        *(*Decl?),
                         inst:       *(*InstanceEntry?)) -> bool {
        var cands: [*Decl]
        var imm = self.dyn()->sc->imm_table()->intern_ident_copy(name.copy())
        self.dyn()->ml.lookup(recv, DeclName::ident(imm), &cands)
        if cands.size() == 0 {
            return false
        }

        // The literal is typed against its parameter after the enclosing
        // call has set its explicit generic arguments (`f<i32>([1, 2])`);
        // read here they made `reserve` "take 0 generic argument(s), and 1
        // were written".
        var r = OvlResult()
        {
            var _ctx = OvlCallScope(&self.dyn()->ovl)
            _ctx.own_call()
            r = self.dyn()->ovl.resolve(
                &cands,
                args,
                true,
                at->range,
                name.copy(),
                recv,
            )
        }

        if r.outcome != OvlOutcome::Selected {
            return false
        }

        r.ded.bind_from_record(recv)
        self.dyn()->call_result_type(unwrap!(r.decl), &r)
        *out  = unwrap!(r.decl)
        *inst = r.instance
        return true
    }

    priv fn _bind_slice_ctor(self, n: *ListLiteralExpr) -> bool {
        n->slice_ctor = self._lang_ctor(WellKnownType::Slice, 2, false)
        if n->slice_ctor == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::Slice))
            return false
        }

        return true
    }

    /// A lang record's constructor BY SHAPE: `nparams` non-self parameters,
    /// and for `from_slice` the single one is a Slice. Found through the lang
    /// item, never by name.
    priv fn _lang_ctor(self, k: WellKnownType, nparams: usize, from_slice: bool) -> *Decl? {
        return self.dyn()->tu.lang_ctor(k, nparams, from_slice)
    }

    priv fn _type_format_literal(self, n: *StringLiteralExpr, s: *Type) -> bool {
        // Every chained segment's holes: `"a" f"{x}"` keeps its hole
        // facts on the second segment, not on imm.
        if n->hole_count() != n->parts.size() {
            kairo::std::ice_fail(
                "LiteralTyping: lexer hole facts not parallel to the parser's parts",
            )
        }

        var fb = self.dyn()->sc->well_known->get(WellKnownType::FmtBuf)
        if fb == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::FmtBuf))
            return false
        }

        n->fmt_ctor = self._lang_ctor(WellKnownType::FmtBuf, 1, false)
        n->fmt_text = self._lang_method(
            WellKnownType::FmtBuf,
            LangMembers::fmtbuf_text(),
        )

        n->fmt_finish = self._lang_method(
            WellKnownType::FmtBuf,
            LangMembers::fmtbuf_finish(),
        )

        n->fmt_len = self._lang_method(
            WellKnownType::String,
            LangMembers::string_size(self.dyn()->sc->well_known->two_word()),
        )

        if n->fmt_ctor == &null
            || n->fmt_text == &null
            || n->fmt_finish == &null
            || n->fmt_len == &null {
            self.dyn()->missing_lang_item(n, to_string(WellKnownType::FmtBuf))
            return false
        }

        var ok                = true
        var out: [FormatHole]
        for var i: usize = 0; i < n->parts.size(); ++i {
            var *e        = n->parts[i]
            var t: *Type? = self.dyn()->type_of(e, &null)
            var hs        = n->hole_spec(i)
            if e->is_poisoned() {
                ok = false
                continue
            }

            if t == &null {
                // Untyped and not poisoned: a member result through a `: type`
                // parameter. Only the instance knows what it is.
                if !self._defer_hole(n, e, &null, hs.spec, hs.doc, &out) {
                    ok = false
                }

                continue
            }

            // A nullable place the analysis proved is formatted as its value
            // (Compiler/Spec/Nullables.md#narrowed-reads). Unproven, it stays the nullable, which has no
            // formatter yet (SC081E below): not the nullness error, since
            // formatting a `T?` itself may well become legal.
            t = self.dyn()->value_if_proven(e, t)

            var h = FormatHole{}
            h.kind     = FormatKind::None
            h.spec     = 0
            h.put      = &null
            h.conv     = &null
            h.cast_to  = &null
            h.by_addr  = false
            h.doc      = hs.doc
            h.deferred = false

            var repr: *Decl? = null
            var conv: *Decl? = null
            if !self._classify_hole(e, unwrap!(t), &h, &repr, &conv) {
                ok = false
                continue
            }

            if h.deferred {
                if !self._defer_hole(n, e, t, hs.spec, hs.doc, &out) {
                    ok = false
                }

                continue
            }

            if !self._parse_spec(n, hs.spec, h.kind, unwrap!(t), &h.spec) {
                ok = false
                continue
            }

            // A record: user repr, then user `op as`, then the address form.
            if h.kind == FormatKind::None {
                var debug = (fmt_spec_flags(h.spec) & FMT_DEBUG) != 0
                h.conv = FormatRule::ranked(repr, conv, debug)
                if h.conv != &null {
                    h.kind = FormatKind::String
                    var rule = self._fmt_rule()
                    if !rule.conv_takes(e->range, unwrap!(t), unwrap!(h.conv)) {
                        ok = false
                        continue
                    }
                }

                // A struct prints its fields, a text padded as one as an
                // address is; C++ picks each field's put, as for a hole whose
                // type only an instance knows (LowerTargets::fmt_dyn).
                var v: *Type? = self.dyn()->tu.as_value(unwrap!(t))
                if h.conv == &null && v != &null && self._fmt_rule().prints_fields(unwrap!(v)) {
                    if !self._address_spec_ok(n, hs.spec, unwrap!(t), h.spec, "the text of a struct's fields") {
                        ok = false
                        continue
                    }

                    // `?` asked for the repr form, which the fields are:
                    // its flag would make the padded text a quoted string
                    h.spec     = h.spec & ~((FMT_DEBUG as u64) << FMT_SHIFT_FLAGS)
                    h.deferred = true
                    h.dep      = &null
                    out.push(h)
                    continue
                }

                if h.conv == &null {
                    h.kind    = FormatKind::Ptr
                    h.by_addr = true
                    h.cast_to = self.dyn()->tu.builtin(BuiltinKind::USize)
                }

                // parsed as text while the kind was open; the address has no precision to apply
                if h.kind == FormatKind::Ptr && !self._address_spec_ok(n, hs.spec, unwrap!(t), h.spec, "an address") {
                    ok = false
                    continue
                }
            }

            // f256 / f512 / f8e4m3 / f8e5m2 format themselves
            // (self_formatting_class): the hole calls the class's fmt_put_ on
            // the value. Its lang item is bound: the file names the type, so
            // it imports the class's file (Preprocessor::_add_wide_floats).
            var wk = self_formatting_class(h.kind)
            if wk != WellKnownType::COUNT {
                h.put      = self._lang_method(wk, LangMembers::fmt_put_self())
                h.on_value = true
                if h.put == &null {
                    self.dyn()->missing_lang_item(n, to_string(wk))
                    ok = false
                    continue
                }

                out.push(h)
                continue
            }

            h.put = self._lang_method(
                WellKnownType::FmtBuf,
                fmt_put_name(h.kind),
            )

            if h.put == &null {
                // FIXME(CONST-EVAL-FOLD): put_f80 is out of the builtin root until
                // it can be declared per target; every other row is always there.
                if h.kind == FormatKind::F80 {
                    self.dyn()->fail(
                        e,
                        DiagID::SC081E,
                        "an 'f80' value cannot be formatted yet; convert it with 'as f64' first",
                    )
                } else {
                    self.dyn()->missing_lang_item(
                        n,
                        to_string(WellKnownType::FmtBuf),
                    )
                }

                ok = false
                continue
            }

            out.push(h)
        }

        if !ok {
            return false
        }

        var holes: unsafe *FormatHole = &null
        if out.size() > 0 {
            holes = unsafe (unwrap!(out.data_mut()) as unsafe *FormatHole)
        }

        n->fmt_holes.from_buf(holes, out.size(), self.dyn()->sc->ctx)
        return true
    }

    /// A hole whose value's type is a generic body's: recorded deferred, its
    /// put left to the instance (FormatHole::deferred). The body is emitted
    /// once, as a C++ template, so the choice is C++'s at each instance
    /// (LowerTargets::fmt_dyn), as a duck member call is clang's, and
    /// an instance whose value has no formatter is an error at that
    /// instance (ExtentInstanceCheck, from `t`, the type classified here;
    /// null for an untyped member result, which only C++ sees). A spec
    /// is parsed per kind, which this hole does not have: refused.
    priv fn _defer_hole(self,
                        n:          *StringLiteralExpr,
                        e:          *Expr,
                        t:          *Type?,
                        spec:       SourceRange,
                        doc:        SourceRange,
                        @inout out: [FormatHole]) -> bool {
        if spec.is_valid() {
            self.dyn()->fail(
                e,
                DiagID::SC080E,
                "a format spec on a value whose type is generic is not supported yet; format it without a spec, or convert it first",
            )

            return false
        }

        var h = FormatHole{}
        h.kind     = FormatKind::None
        h.spec     = 0
        h.put      = &null
        h.conv     = &null
        h.cast_to  = &null
        h.by_addr  = false
        h.doc      = doc
        h.deferred = true
        h.dep      = t
        out.push(h)
        return true
    }

    /// The concrete hole's rule (FormatRule) over this typer's lookups.
    priv fn _fmt_rule(self) -> FormatRule {
        return FormatRule(
            self.dyn()->sc,
            &self.dyn()->tu,
            &self.dyn()->ml,
            &self.dyn()->ovl,
        )
    }

    /// FormatRule::classify for the hole `e` of type `t`, its refusal
    /// reported at `e`.
    priv fn _classify_hole(self,
                           e:    *Expr,
                           t:    *Type,
                           h:    *FormatHole,
                           repr: *(*Decl?),
                           conv: *(*Decl?)) -> bool {
        var v: *Type? = self.dyn()->tu.as_value(t)
        if v == &null {
            return false
        }

        var why  = ""
        var rule = self._fmt_rule()
        if !rule.classify(unwrap!(v), h, repr, conv, &why) {
            if why != "" {
                self.dyn()->fail(e, DiagID::SC081E, why)
            }

            return false
        }

        return true
    }

    /// A lang record's method by NAME, spelled into that record's own TU.
    priv fn _lang_method(self, k: WellKnownType, const name: string) -> *Decl? {
        return self.dyn()->tu.lang_member(k, name.copy(), true)
    }

    /// # format specs
    ///
    ///   spec := [[fill] align] ['+'] ['#'] ['0'] [width] ['.' precision] [type] | '?'
    ///   align := '<' | '>' | '^'      type := 'x' | 'X' | 'o' | 'b' | 'e' | 'E'
    ///
    /// Parsed here, packed into one word (LangItems::fmt_pack_spec), validated
    /// against the hole's kind. Reported at the spec's own bytes.

    priv fn _is_align(self, b: u8) -> bool {
        return b == ('<' as u8) || b == ('>' as u8) || b == ('^' as u8)
    }

    priv fn _align_code(self, b: u8) -> u64 {
        if b == ('<' as u8) {
            return FormatAlign::Left as u8
        }

        if b == ('>' as u8) {
            return FormatAlign::Right as u8
        }

        return FormatAlign::Center as u8
    }

    priv fn _spec_error(self,
                        n:             *StringLiteralExpr,
                        at:            SourceRange,
                        const spelled: string,
                        t:             *Type,
                        const why:     string) -> bool {
        self.dyn()->sc->diag->report(
            DiagID::SC036E,
            at.start,
            f"invalid format spec '{spelled}' for a value of type '{self.dyn()->tu.str(t)}': {why}",
        ).first(at)->emit()
        return false
    }

    priv fn _parse_spec(self,
                        n:    *StringLiteralExpr,
                        at:   SourceRange,
                        kind: FormatKind,
                        t:    *Type,
                        out:  *u64) -> bool {
        *out = 0
        if !at.is_valid() {
            return true
        }

        var view    = self.dyn()->sc->ctx->sm->get_view(at)
        var p       = view.data()
        var len     = view.size()
        var spelled = self.dyn()->sc->ctx->sm->get_text(at)

        var is_int = (kind as u8) >= (FormatKind::I8 as u8)
            && (kind as u8) <= (FormatKind::USize as u8)
        var is_float = (kind as u8) >= (FormatKind::F8E4M3 as u8)
            && (kind as u8) <= (FormatKind::F512 as u8)
        var is_text = kind == FormatKind::String
            || kind == FormatKind::Char
            || kind == FormatKind::Bool
        var is_rec = kind == FormatKind::None

        if len == 1 && p[0] == ('?' as u8) {
            *out = fmt_pack_spec(0, 0, 0, 0, 0, FMT_DEBUG)
            return true
        }

        var width:   u64   = 0
        var prec1:   u64   = 0
        var fill:    u64   = 0
        var align:   u64   = 0
        var base:    u64   = 0
        var flags:   u64   = 0
        var type_ch: u8    = 0
        var i:       usize = 0

        var first = UTF8View::decode_utf8(p, len)
        if first.len > 0 && first.len < len && self._is_align(p[first.len]) {
            fill  = (first.chr as u64)
            align = self._align_code(p[first.len])
            i     = first.len + 1
        } else if len > 0 && self._is_align(p[0]) {
            align = self._align_code(p[0])
            i     = 1
        }

        if i < len && p[i] == ('+' as u8) {
            flags |= (FMT_SIGN_PLUS)
            i += 1
        } else if i < len && p[i] == ('-' as u8) {
            return self._spec_error(
                n,
                at,
                spelled,
                t,
                "'-' is the default sign; remove it",
            )
        }

        if i < len && p[i] == ('#' as u8) {
            flags |= (FMT_ALT)
            i += 1
        }

        if i < len && p[i] == ('0' as u8) {
            flags |= (FMT_ZERO)
            i += 1
        }

        while i < len && p[i] >= ('0' as u8) && p[i] <= ('9' as u8) {
            width = width * 10 + ((p[i] - ('0' as u8)) as u64)
            if width > 0xFFFF {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "width is limited to 65535",
                )
            }

            i += 1
        }

        if i < len && p[i] == ('.' as u8) {
            i += 1
            var digits: usize = 0
            var prec:   u64   = 0
            while i < len && p[i] >= ('0' as u8) && p[i] <= ('9' as u8) {
                prec = prec * 10 + ((p[i] - ('0' as u8)) as u64)
                if prec > 0xFFFE {
                    return self._spec_error(
                        n,
                        at,
                        spelled,
                        t,
                        "precision is limited to 65534",
                    )
                }

                i += 1
                digits += 1
            }

            if digits == 0 {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "'.' must be followed by a precision",
                )
            }

            prec1 = prec + 1
        }

        if i < len {
            type_ch = p[i]
            match type_ch {
                case 0x78 /* 'x' */ {
                    base = 1
                } case 0x58 /* 'X' */ {
                    base = 1
                    flags |= (FMT_UPPER)
                } case 0x6f /* 'o' */ {
                    base = 2
                } case 0x62 /* 'b' */ {
                    base = 3
                } case 0x65 /* 'e' */ {
                    base = 1
                } case 0x45 /* 'E' */ {
                    base = 1
                    flags |= (FMT_UPPER)
                } default {
                    var tail = string(
                        unsafe ((spelled.data() as unsafe *const u8) + i) as *const u8,
                        spelled.size() - i,
                    )

                    return self._spec_error(
                        n,
                        at,
                        spelled,
                        t,
                        f"'{tail}' is not a format type",
                    )
                }
            }

            i += 1
        }

        if i < len {
            return self._spec_error(
                n,
                at,
                spelled,
                t,
                "unexpected characters after the format type",
            )
        }

        // Per kind.
        if is_int {
            if prec1 != 0 {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "precision applies to floats and strings",
                )
            }

            if type_ch == ('e' as u8) || type_ch == ('E' as u8) {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "'e' applies to floats",
                )
            }
        } else if is_float {
            if type_ch == ('x' as u8)
                || type_ch == ('X' as u8)
                || type_ch == ('o' as u8)
                || type_ch == ('b' as u8) {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "an integer base applies to integers",
                )
            }

            if (flags & (FMT_ALT as u64)) != 0 {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "'#' applies to integers",
                )
            }
        } else if kind == FormatKind::Byte {
            if prec1 != 0
                || type_ch != 0
                || (flags & ((FMT_SIGN_PLUS as u64) | (FMT_ZERO as u64))) != 0 {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "a byte takes width, alignment and '#' only",
                )
            }
        } else if is_text || is_rec {
            if type_ch != 0
                || (flags & ((FMT_SIGN_PLUS as u64) | (FMT_ALT as u64) | (FMT_ZERO as u64))) != 0 {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "text takes width, alignment and precision only",
                )
            }

            if prec1 != 0 && kind != FormatKind::String && !is_rec {
                return self._spec_error(
                    n,
                    at,
                    spelled,
                    t,
                    "precision applies to floats and strings",
                )
            }
        }

        *out = fmt_pack_spec(width, prec1, fill, align, base, flags)
        if kind == FormatKind::Ptr {
            return self._address_spec_ok(n, at, t, *out, "an address")
        }

        return true
    }

    /// An address hole (a pointer, or a record printed by its address) pads
    /// its text by width, fill and alignment and has nothing else to apply:
    /// SC036E names the first other part `spec` holds. So does a struct
    /// printing its fields; `what` names which the hole prints.
    priv fn _address_spec_ok(self,
                             n:          *StringLiteralExpr,
                             at:         SourceRange,
                             t:          *Type,
                             spec:       u64,
                             const what: string) -> bool {
        var flags = fmt_spec_flags(spec)
        var part  = ""
        if fmt_spec_prec1(spec) != 0 {
            part = "precision"
        } else if fmt_spec_base(spec) != 0 || (flags & (FMT_UPPER as u64)) != 0 {
            part = "a format type"
        } else if (flags & (FMT_SIGN_PLUS as u64)) != 0 {
            part = "'+'"
        } else if (flags & (FMT_ALT as u64)) != 0 {
            part = "'#'"
        } else if (flags & (FMT_ZERO as u64)) != 0 {
            part = "'0'"
        } else {
            return true
        }

        return self._spec_error(
            n,
            at,
            self.dyn()->sc->ctx->sm->get_text(at),
            t,
            f"{what} takes width, fill and alignment only; {part} does not apply",
        )
    }

    /// # list storage

    /// A slice literal that directly initializes a `var` gets a backing array
    /// in that var's scope, and so does every slice literal nested in it.
    fn mark_list_storage(self, init: *Expr) {
        if !self.dyn()->tu.is_slice_literal(init) {
            return
        }

        var n = cast_present<ListLiteralExpr>(self.dyn()->tu.strip_parens(init))
        n->storage = ListStorage::Extended
        for var i: usize = 0; i < n->elements.size(); ++i {
            self.mark_list_storage(n->elements[i])
        }
    }

    /// The positions with no scope to extend a backing array into. A callee
    /// that stores a slice argument past the call is judged at the call, by
    /// GeneratorEscapeCheck through the callee's summary (ParamEscapes).
    /// `to` is the slice the value lands in: a temporary array (`mk().arr`,
    /// `f()` returning `[T; N]`) viewed there dangles as a literal does.
    /// Null for a position that only takes a literal. `stored` false: the
    /// value is read before the temporary dies (a `yield`), so a pointer
    /// from one (reject_temp_conv_pointer) is allowed there, as in an argument.
    fn reject_slice_literal(self,
                            e:          *Expr,
                            const what: string,
                            to:         *Type?         = null,
                            stored:     bool           = true,
                            stmt_at:    SourceLocation = SourceLocation::invalid()) -> bool {
        if !self.dyn()->tu.is_slice_literal(e) {
            return to != &null
                && (self.reject_temp_array_view(e, to, what)
                    || stored && self.reject_temp_conv_pointer(e, to, stmt_at))
        }

        self.dyn()->fail(
            self.dyn()->tu.strip_parens(e),
            DiagID::SC082E,
            f"a list literal {what} is a view of a temporary array and would outlive it; use '[T]' to own the elements, or bind the literal to a 'var' first",
        )

        return true
    }

    /// A non-lvalue array or vector viewed as the slice `to`: the view
    /// points into a temporary that dies at the end of the full-expression,
    /// so only an argument or an operand may view one. A `var` initializer
    /// lands here directly, since a literal there is extended and an array
    /// or a vector is not.
    fn reject_temp_array_view(self, e_in: *Expr, to: *Type?, const what: string) -> bool {
        if !self.dyn()->tu.views_temp_storage(e_in, to) {
            return false
        }

        // parens keep the inner type; no unwrap! of a dyn() call here, the seed's codegen dies on it
        var kind: string = if (self.dyn()->tu.is_vector_like(e_in->type_)) => ("vector")
                           else => "array"
        self.dyn()->fail(
            self.dyn()->tu.strip_parens(e_in),
            DiagID::SC082E,
            f"a view of a temporary {kind} {what} would outlive the {kind}; keep the {kind} in a 'var' that outlives the view, or use '[T]' to own the elements",
        )

        return true
    }

    /// `e_in`, a temporary of a type with a destructor, converted to the
    /// pointer or borrowed view `to` by an `@implicit op as`: the pointer points into an
    /// object that dies at the end of the full-expression. Only an argument
    /// may take one; the stored positions (the reject_slice_literal callers
    /// and a `var` initializer) land here. A type whose destructor hangs on
    /// a generic parameter is the instance's to judge. `stmt_at`: the first
    /// token of the statement the value is in, where the caller knows it;
    /// the fix-it binds the temporary to a `var` above it.
    fn reject_temp_conv_pointer(self,
                                e_in:    *Expr,
                                to:      *Type?,
                                stmt_at: SourceLocation = SourceLocation::invalid()) -> bool {
        var e: *Expr? = self.dyn()->tu.strip_parens(e_in)
        if e == &null || e->is_poisoned() || e->type_ == &null || !ExprFacts::is_temporary(e) {
            return false
        }

        var tv: *Type? = canon_unqual(self.dyn()->tu.as_value(to))
        if tv == &null {
            return false
        }

        var is_ptr = self.dyn()->tu.pointee(self.dyn()->tu.strip_nullable(tv)) != &null
        if !is_ptr && !self.dyn()->tu.is_borrowed_view(tv) {
            return false
        }

        var noun: string = if (is_ptr) => ("pointer") else => "view"

        var fu: *Type? = canon_unqual(self.dyn()->tu.as_value(e->type_))
        if fu == &null
            || fu == tv
            || self.dyn()->conv.implicit_builtin(fu, tv) != ImplicitRank::None {
            return false
        }

        var conv: *FunctionDecl? = self.dyn()->conv.implicit_op(unwrap!(fu), tv)
        if conv == &null {
            return false
        }

        var facts = lifecycle_of(self.dyn()->sc)->facts_of_type(fu)
        if facts.trivial_dtor != LifecycleTri::No {
            return false
        }

        var src = self.dyn()->tu.str(fu)
        var b = self.dyn()->sc->diag->report(
            DiagID::SC491E,
            e->range.start,
            f"the '{self.dyn()->tu.str(tv)}' this temporary '{src}' converts to would outlive it; the temporary is destroyed at the end of the statement",
        )

        b.first(e->range, f"temporary converted to a {noun} here")
        b.note(conv->range.start, f"'{src}' converts through this 'op as'")->child_first(
            conv->range,
        )

        b.note(
            e->range.start,
            f"bind the temporary to a 'var' first and convert that; the {noun} stays valid while the 'var' lives",
        )

        self._bind_temp_fixit(&b, e, stmt_at)
        b.emit()
        e->poison()
        return true
    }

    /// reject_temp_conv_pointer's fix-it: `var tmp = <e>` on its own line
    /// above the statement at `stmt_at`, and `tmp` for `e`. Only when the
    /// statement starts its line: after other code a line insert would
    /// split the line's first statement.
    priv fn _bind_temp_fixit(self, b: *DiagBuilder, e: *Expr, stmt_at: SourceLocation) {
        if !stmt_at.is_valid() {
            return
        }

        var sm:  *SourceManager = self.dyn()->sc->ctx->sm
        var col                 = sm->get_line_col(stmt_at).column
        var line                = sm->get_full_line(stmt_at)
        if col == 0 || line.size() < col - 1 {
            return
        }

        var indent = ""
        for var i: usize = 0; i + 1 < col; ++i {
            var c = line.data()[i]
            if c != (' ' as u8) && c != ('\t' as u8) {
                return
            }

            indent.push(c)
        }

        var name = self._unused_local_name("tmp")
        if name.is_empty() {
            return
        }

        var text = self.dyn()->sc->ctx->get_spelling(e->range)
        b->insert(
            stmt_at,
            f"var {name} = {text}\n{indent}",
            "bind the temporary to a 'var' first",
        )

        b->fix(e->range, name, f"convert '{name}'")
    }

    /// `base`, else `base2`, `base3`, ...: the first that the enclosing
    /// function's text never names and no file-scope declaration takes, so
    /// a `var` of that name inserted in the body neither clashes with nor
    /// shadows anything the body reads. Empty when none of the first 99 is free.
    priv fn _unused_local_name(self, const base: string) -> string {
        var body                  = ""
        var frames: *[TyperFrame] = &self.dyn()->frames
        var n                     = frames->size()
        for var i: usize = 0; i < n; ++i {
            var fdecl: *FunctionDecl? = (*frames)[n - 1 - i].fn_decl
            if fdecl != &null {
                body = self.dyn()->sc->ctx->get_spelling(fdecl->range)
                break
            }
        }

        var file_tu: *TranslationUnit? = self.dyn()->sc->tu
        for var k: usize = 1; k < 100; ++k {
            var name: string = if (k == 1) => (base.copy()) else => f"{base}{k}"
            if has_word(body, name) {
                continue
            }

            if file_tu != &null {
                var imm = self.dyn()->sc->imm_table()->intern_ident_copy(
                    name.copy(),
                )

                var r: SemaLookupResult = self.dyn()->sc->lookup.unqualified(
                    unwrap!(file_tu),
                    DeclName::ident(imm),
                )

                if r.found() {
                    continue
                }
            }

            return name
        }

        return ""
    }

    /// `v` initializes or (`assign`) is assigned to an array of type `t`,
    /// declared as `written`, and one of them is a runtime array: a fixed
    /// and a runtime array bind only through `as` (SC414E, with the edit),
    /// and a runtime array is never copied or assigned, since it is no
    /// value (SC083E). True when `v` was rejected.
    fn reject_runtime_array_copy(self,
                                 v:       *Expr,
                                 t:       *Type?,
                                 written: *Type? = null,
                                 assign:  bool = false) -> bool {
        if !assign && v->type_ != &null && ExprFacts::array_length_kinds_differ(v->type_, t) {
            var *sm = self.dyn()->sc->ctx->sm
            var src = sm->get_text(v->range)
            // a runtime target is spelled as written: its canonical has no length
            var tn = if (written != &null && written->range.is_valid()) => (sm->get_text(
                         written->range,
                     ))
                     else => self.dyn()->tu.str(t)
            var b = self.dyn()->sc->diag->report(
                DiagID::SC414E,
                v->range.start,
                f"'{src}' is '{self.dyn()->tu.str(v->type_)}' and the target is '{tn}': convert with '{src} as {tn}', which throws on a length mismatch",
            )

            b.first(v->range)
            b.insert(
                v->range.end,
                f" as {tn}",
                "convert with 'as', which checks the length",
            )

            b.emit()
            v->poison()
            return true
        }

        var *rt? = if (ExprFacts::runtime_array_of(t) != &null) => (t) else => v->type_
        if ExprFacts::runtime_array_of(rt) == &null {
            return false
        }

        self.dyn()->fail(
            v,
            DiagID::SC083E,
            f"'{self.dyn()->tu.str(rt)}' is not copyable",
        )

        return true
    }

    /// An array is initialized from a list literal and from nothing else:
    /// copying one is not an initialization C++ has. A variable's
    /// initializer and an aggregate initializer's field value both land
    /// here; true when `value` was rejected.
    fn reject_array_copy(self, value: *Expr, t: *Type?, written: *Type? = null) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || !isa<FixedArrayType>(c) {
            return false
        }

        var v: *Expr? = self.dyn()->tu.strip_parens(value)
        if v == &null || v->is_poisoned() || isa<ListLiteralExpr>(v) {
            return false
        }

        if self.reject_runtime_array_copy(unwrap!(v), t, written) {
            return true
        }

        self.dyn()->fail(
            v,
            DiagID::SC083E,
            "an array is not copyable; initialize it from a list literal, or view the source through a slice or a pointer",
        )

        return true
    }

    fn type_set_literal(self, n: *SetLiteralExpr, expected: *Type?) -> *Type? {
        // `{}` parses as a set; against a map target it is the empty map.
        var target: *Type? = self.dyn()->tu.strip_nullable(expected)
        if n->elements.size() == 0 && target != &null && self.dyn()->tu.is_map_like(target) {
            return canon_unqual(target)
        }

        var elem_expected: *Type? = self.dyn()->tu.container_elem(
            self.dyn()->tu.strip_nullable(expected),
        )

        var elem: *Type? = elem_expected
        var hole: *Expr? = null
        for var i: usize = 0; i < n->elements.size(); ++i {
            var t: *Type? = self.dyn()->type_of(n->elements[i], elem_expected)
            if t == &null {
                if hole == &null {
                    hole = n->elements[i]
                }

                continue
            }

            if elem_expected != &null {
                self.dyn()->check_convertible(n->elements[i], elem_expected)
                continue
            }

            var j: *Type? = self.dyn()->conv.join(elem, t)
            if j == &null {
                self.dyn()->fail(
                    n->elements[i],
                    DiagID::SC077E,
                    "set elements do not share a type",
                )

                self.dyn()->poison_only(n)
                return &null
            }

            elem = unwrap!(j)
        }

        if hole != &null {
            self._lift_hole(n, hole)
            return &null
        }

        if elem == &null {
            if n->elements.size() == 0 {
                self.dyn()->fail(
                    n,
                    DiagID::SC078E,
                    "cannot infer the element type of an empty set; annotate the target",
                )
            }

            return &null
        }

        var unsafe *st = self.dyn()->tu.set_of(elem)
        if n->elements.size() > 0
            && !self._bind_literal_build(
                n,
                WellKnownType::HashSet,
                st,
                elem,
                &null,
            ) {
            return &null
        }

        return st
    }

    fn type_map_literal(self, n: *MapLiteralExpr, expected: *Type?) -> *Type? {
        var ek: *Type? = null
        var ev: *Type? = null
        self.dyn()->tu.map_key_value(
            self.dyn()->tu.strip_nullable(expected),
            &ek,
            &ev,
        )

        var k:    *Type? = ek
        var v:    *Type? = ev
        var hole: *Expr? = null
        for var i: usize = 0; i < n->entries.size(); ++i {
            var *en        = n->entries.get(i)
            var kt: *Type? = self.dyn()->type_of(en->key, ek)
            var vt: *Type? = self.dyn()->type_of(en->value, ev)
            if kt == &null && hole == &null {
                hole = en->key
            }

            if vt == &null && hole == &null {
                hole = en->value
            }

            if kt == &null || vt == &null {
                continue
            }

            if ek != &null {
                self.dyn()->check_convertible(en->key, ek)
            } else if kt != &null {
                var j = self.dyn()->conv.join(k, kt)
                if j == &null {
                    self.dyn()->fail(
                        en->key,
                        DiagID::SC077E,
                        "map keys do not share a type",
                    )

                    self.dyn()->poison_only(n)
                    return &null
                }

                k = j
            }

            if ev != &null {
                self.dyn()->check_convertible(en->value, ev)
            } else if vt != &null {
                var j = self.dyn()->conv.join(v, vt)
                if j == &null {
                    self.dyn()->fail(
                        en->value,
                        DiagID::SC077E,
                        "map values do not share a type",
                    )

                    self.dyn()->poison_only(n)
                    return &null
                }

                v = j
            }
        }

        if hole != &null {
            self._lift_hole(n, hole)
            return &null
        }

        if k == &null || v == &null {
            if n->entries.size() == 0 {
                self.dyn()->fail(
                    n,
                    DiagID::SC078E,
                    "cannot infer the key and value types of an empty map; annotate the target",
                )
            }

            return &null
        }

        // ListLiteralLowering builds the entries as `(K, V)` tuples: mint the
        // Tuple2 instance here, while instances are still being registered.
        if n->entries.size() > 0 {
            var kv: [*Type]
            kv.push(k)
            kv.push(v)
            self.dyn()->tu.tuple_of(&kv)
        }

        var unsafe *mt = self.dyn()->tu.map_of(k, v)
        if n->entries.size() > 0 && !self._bind_literal_build(n, WellKnownType::HashMap, mt, k, v) {
            return &null
        }

        return mt
    }

    /// An aggregate literal whose element came back untyped takes the
    /// element's outcome: poisoned with it, or unknown with it. Returning null
    /// without one of those leaves the literal in no terminal state, which
    /// finish() treats as a typer bug. A child that is neither (a type- or
    /// module-denoting expr used as a value) has no diagnostic of its own, so
    /// it gets one here.
    priv fn _lift_hole(self, n: *Expr, child: *Expr) {
        if self.dyn()->propagate(n, child) {
            return
        }

        self.dyn()->fail(
            child,
            DiagID::SC094E,
            "this element has no value type",
        )

        self.dyn()->poison_only(n)
    }

    fn type_tuple_literal(self, n: *TupleLiteralExpr, expected: *Type?) -> *Type? {
        // `()`: the unit value. There is no empty tuple type.
        if n->elements.size() == 0 {
            return self.dyn()->tu.builtin(BuiltinKind::Void)
        }

        var ex: *Type? = canon_unqual(self.dyn()->tu.strip_nullable(expected))
        // An expected tuple of the same arity types each element; any other
        // expectation is left for the conversion check at the use.
        var have_expected = ex != &null
            && self.dyn()->tu.is_tuple(ex)
            && self.dyn()->tu.tuple_arity(ex) == n->elements.size()
        var ex_elems         = self.dyn()->tu.tuple_elems(ex)
        var elems:   [*Type]
        var hole:    *Expr?  = null
        // Every element converted to the expected tuple's: the literal is a
        // value of that tuple, element by element (`(&k, &v)` against
        // `(*const K, *V)`), and TupleLowering builds it as one.
        var converted = have_expected
        for var i: usize = 0; i < n->elements.size(); ++i {
            var e_exp: *Type? = if (have_expected) => (ex_elems[i]) else => &null
            var t:     *Type? = self.dyn()->type_of(n->elements[i], e_exp)
            if t == &null {
                if hole == &null {
                    hole = n->elements[i]
                }

                continue
            }

            if e_exp != &null && !self.dyn()->check_convertible(n->elements[i], e_exp) {
                converted = false
            }

            // A dependent element passes check_convertible unasked; only a
            // conversion the lattice decides over the parameters (`*K` to
            // `*const K`) retypes the literal.
            if converted
                && unwrap!(e_exp)->is_dependent()
                && self.dyn()->conv.implicit(n->elements[i]->type_, e_exp) == ImplicitRank::None {
                converted = false
            }

            // A tuple element is a value: an imported `T&`/`T&&` result
            // (`(d, cxx::std::move(c))`) is a tuple of the T it refers to,
            // not of a reference type that no `(A, T)` target accepts, and a
            // field read through `const self` is a tuple of K, not of
            // `const K`: `Tuple2<const K, const V>` converts to no `(K, V)`.
            var ec: *Type? = canon_unqual(t)
            if ec != &null
                && (isa_and_present<CXXLValueRefType>(ec)
                    || isa_and_present<CXXRValueRefType>(ec)) {
                ec = canon_unqual(self.dyn()->tu.as_value(ec))
            }

            if ec != &null {
                t = ec
            }

            elems.push(t)
        }

        if hole != &null {
            self._lift_hole(n, hole)
            return &null
        }

        if converted {
            return ex
        }

        var t: *Type? = self.dyn()->tu.tuple_of(&elems)
        if t == &null {
            self.dyn()->missing_lang_item(n, tuple_record_name(elems.size()))
            return &null
        }

        return t
    }
}
