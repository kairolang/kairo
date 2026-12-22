/// --- The Kairo Project --------------------------- Sema/Lower/Tuple.k --- ///
///
/// A tuple is its arity's lang record. This pass makes the tree say
/// so where ExprTyper left the tuple-shaped nodes: a literal
/// becomes the record's initializer, an index step becomes the field
/// it already names, a destructuring becomes one local per binder.
/// TupleAssignDesugar, run by NameResolution, is the other half of
/// destructuring: `(a, b) = e` becomes hidden binders and plain
/// assignments, so this pass lowers its binders like written ones.
///
///   \detail
///     TypeResolve canonicalized every `(A, B)` to `record(Tuple2, [A, B])`,
///     so no canonical here is a TupleType and nothing after T has to know a
///     tuple from a struct. Three nodes still carry the written shape:
///
///       (a, b)                 TupleLiteralExpr       ->  Tuple2<A, B>{ ._0 = a, ._1 = b }
///       t.1                    Step target TupleIndex ->  Step target Name, bound to `_1`
///       var (x, _, z) = e      DestructuringDeclStmt  ->  T& __kairo_tupK = e;         (an lvalue; const T& to a const one)
///                                                         T __kairo_tupK = e;          (a prvalue)
///                                                         X x = __kairo_tupK._0;
///                                                         Z z = __kairo_tupK._2;
///       var {r, g} = c         (a struct)             ->  the same, each binder reading the field of its name
///
///     The literal's fields are in declaration order, which is written
///     order, so SequenceLowering has nothing to reorder. EmitIR renders the
///     initializer as it renders any record's (_init): the record has no
///     constructor, so it is an aggregate. The index step was bound to its
///     FieldDecl by MemberTyping; this pass only gives it a name to spell.
///
///   \par Destructuring
///     An lvalue is read through a reference (of the value's own constness,
///     so a `*x` binder can point into a mutable one), so the elements are
///     copied once, out of the original. A prvalue is bound by value
///     (elided) and each element is MOVED out of the local, since nothing
///     else reads it: `var (a, b) = make()` moves a move-only element rather
///     than failing to copy it. A `*x` binder takes the element's address,
///     which is stable for the enclosing scope either way.
///
///   \par Not lowered here
///     A tuple literal that is a match's scrutinee is left for MatchLowering,
///     which binds each element as its own column and never builds the
///     tuple. A `for (k, v) in m` binder list is IterLowering's, by the same
///     shape as the destructuring here.
///
///   Phase: LOWER, after CopyMoveLowering (a destructured value's `T&&`
///   cast is on the node this pass keeps as the local's initializer) and
///   before OperatorLowering (an operator on `t.0` sees a field path).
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

import AST::ExprFacts::strip_parens
import AST::LangItems::tuple_field_name
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    QUAL_CONST,
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FieldDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CastMode,
    InitField,
    ListLiteralExpr,
    MatchExpr,
    NamedInitializerExpr,
    TupleLiteralExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    Binding,
    BindingShorthand,
    DeclStmt,
    DestructureKind,
    DestructuringDeclStmt,
    ExpressionStmt,
    MatchStmt,
}
import AST::Visitor::ASTWriter::ASTWriter
import Location::SourceRange::SourceRange
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// The statement `(a, b) = e`, rewritten before names are bound:
///
///     (a, b) = f()    ->    { var (x, y) = f(); a = x; b = y }
///
/// with hidden `x` and `y`. Every part of the value is in a hidden local
/// before the first place is written, so `(a, b) = (b, a)` swaps, and each
/// write is an ordinary assignment: its checks, its move and the old
/// value's destructor are those of `a = x`. A literal tuple is taken apart
/// element by element, and an element made of literals alone is assigned
/// as written, so it takes its place's type as in `a = 0`. `_` writes
/// nothing; a nested tuple of places takes its part apart the same way.
pub class TupleAssignDesugar {
    priv var _sc:     *SemaContext
    priv var _synth:  LowerSynth
    priv var _eq:     Token        ///< the written `=`
    priv var _values: [*Stmt]      ///< the hidden locals, in written order
    priv var _writes: [*Stmt]      ///< the assignments, in written order

    fn TupleAssignDesugar(self, sc: *SemaContext, eq: Token) {
        self._sc    = sc
        self._synth = LowerSynth(sc)
        self._eq    = eq
    }

    /// The block that does the statement `s`; null when `s` is no
    /// assignment to a tuple of places.
    pub static fn rewrite(sc: *SemaContext, s: *Stmt) -> *Stmt? {
        var *es? = dyn_cast<ExpressionStmt>(s)
        if es == &null || is_null_addr(es->expr) {
            return &null
        }

        var *asg? = dyn_cast<AssignOperatorExpr>(es->expr)
        if asg == &null || asg->op_token.kind != TokenKind::OpEqual {
            return &null
        }

        var *places? = dyn_cast_if_present<TupleLiteralExpr>(
            strip_parens(asg->lhs),
        )

        if places == &null || places->elements.size() < 2 {
            return &null
        }

        var d = TupleAssignDesugar(sc, asg->op_token)
        d._split(places, asg->rhs)
        for var i: usize = 0; i < d._writes.size(); ++i {
            d._values.push(d._writes[i])
        }

        return d._synth.block(s->range, d._values)
    }

    priv fn _split(self, places: *TupleLiteralExpr, value: *Expr) {
        var *lit? = dyn_cast_if_present<TupleLiteralExpr>(strip_parens(value))
        var count = places->elements.size()
        // Another arity is left to the typing of the whole value.
        if lit == &null || lit->elements.size() != count {
            self._destructure(places, value)
            return
        }

        for var i: usize = 0; i < count; ++i {
            var *place  = places->elements[i]
            var *elem   = lit->elements[i]
            var *inner? = dyn_cast<TupleLiteralExpr>(place)
            if inner != &null {
                self._split(inner, elem)
                continue
            }

            var discard = self._is_discard(place)
            if TupleAssignDesugar::_literals_only(elem) {
                if !discard {
                    self._write(place, elem)
                }

                continue
            }

            var *vd = self._hidden(elem->range)
            vd->init = elem
            self._values.push(DeclStmt::create(self._sc->ctx, elem->range, vd))
            if !discard {
                self._write(place, self._read(vd, elem->range))
            }
        }
    }

    /// `var (x, _, y) = value` with hidden binders, then the write of each.
    priv fn _destructure(self, places: *TupleLiteralExpr, value: *Expr) {
        var count = places->elements.size()

        var bindings: llvm::SmallVector<Binding, 4>
        for var i: usize = 0; i < count; ++i {
            var b = Binding{}
            b.name       = &null
            b.range      = places->elements[i]->range
            b.is_discard = self._is_discard(places->elements[i])
            if !b.is_discard {
                var *vd = self._hidden(value->range)
                b.name = NamedIdentExpr::create(
                    self._sc->ctx,
                    value->range,
                    vd->name,
                )

                b.decl = vd
            }

            bindings.push_back(b)
        }

        var *node = DestructuringDeclStmt::create(
            self._sc->ctx,
            value->range,
            DestructureKind::Assign,
            value,
            false,
        )

        node->bindings.from_buf(bindings.data(), bindings.size(), self._sc->ctx)
        self._values.push(node)

        for var i: usize = 0; i < count; ++i {
            var *b = node->bindings.get(i)
            if b->is_discard {
                continue
            }

            var *place  = places->elements[i]
            var *read   = self._read(unwrap!(b->decl), value->range)
            var *inner? = dyn_cast<TupleLiteralExpr>(place)
            if inner != &null {
                self._split(inner, read)
            } else {
                self._write(place, read)
            }
        }
    }

    priv fn _hidden(self, at: SourceRange) -> *VariableDecl {
        var *vd = VariableDecl::create(
            self._sc->ctx,
            at,
            self._synth.fresh(at, "asg"),
            StorageClass::Var,
        )

        vd->is_implicit = true
        return vd
    }

    /// An unbound use of `vd`: NameResolution binds it like a written one.
    priv fn _read(self, vd: *VariableDecl, at: SourceRange) -> *Expr {
        return NamedIdentExpr::create(self._sc->ctx, at, vd->name)
    }

    priv fn _write(self, place: *Expr, value: *Expr) {
        var *asg = AssignOperatorExpr::create(
            self._sc->ctx,
            place->range,
            place,
            value,
            self._eq,
        )

        self._writes.push(
            ExpressionStmt::create(self._sc->ctx, place->range, asg),
        )
    }

    priv fn _is_discard(self, place: *Expr) -> bool {
        var *id? = dyn_cast<NamedIdentExpr>(place)
        return id != &null && self._sc->ctx->get_spelling(unwrap!(id)->name) == "_"
    }

    /// `e` reads no variable and calls nothing, so it may be evaluated
    /// after places are written.
    static fn _literals_only(e: *Expr) -> bool {
        var *x? = strip_parens(e)
        if x == &null {
            return false
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(x)
        if u != &null {
            var k = u->op_token.kind
            return (k == TokenKind::OpMinus || k == TokenKind::OpTilde || k == TokenKind::OpExclaim)
                && TupleAssignDesugar::_literals_only(u->operand)
        }

        var *bin? = dyn_cast<BinaryOperatorExpr>(x)
        if bin != &null {
            return TupleAssignDesugar::_literals_only(bin->lhs)
                && TupleAssignDesugar::_literals_only(bin->rhs)
        }

        var *tup? = dyn_cast<TupleLiteralExpr>(x)
        if tup != &null {
            for var i: usize = 0; i < tup->elements.size(); ++i {
                if !TupleAssignDesugar::_literals_only(tup->elements[i]) {
                    return false
                }
            }

            return true
        }

        var *list? = dyn_cast<ListLiteralExpr>(x)
        if list != &null {
            for var i: usize = 0; i < list->elements.size(); ++i {
                if !TupleAssignDesugar::_literals_only(list->elements[i]) {
                    return false
                }
            }

            return list->repeat_count == &null
                || TupleAssignDesugar::_literals_only(unwrap!(list->repeat_count))
        }

        var *str? = dyn_cast<StringLiteralExpr>(x)
        if str != &null {
            return str->parts.size() == 0
        }

        return isa<IntegerLiteralExpr>(x)
            || isa<FloatingLiteralExpr>(x)
            || isa<BooleanLiteralExpr>(x)
            || isa<CharacterLiteralExpr>(x)
            || isa<NullLiteralExpr>(x)
    }
}

pub class TupleLowering derives ASTWriter<TupleLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth

    /// The scrutinee of the match being rewritten, parens stripped, or null.
    /// A tuple literal there is MatchLowering's (file header).
    priv var _scrutinee: *Expr? = null

    fn TupleLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Tuple)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<TupleLowering>::run(self, run_tu)
    }

    /// # literals

    fn transform_tuple_literal_expr(self, n: *TupleLiteralExpr) -> *Expr {
        // Children first: a nested tuple is lowered on its own.
        var *out = ASTWriter<TupleLowering>::transform_tuple_literal_expr(
            self,
            n,
        )

        // `()` is the unit value, a `void`, not a tuple: EmitIR spells it.
        if n->is_poisoned() || n->type_ == &null || n->elements.size() == 0 {
            return out
        }

        if (n) == self._scrutinee {
            return out
        }

        var *t? = canon_unqual(n->type_)
        if !self.tu.is_tuple(t) {
            kairo::std::ice_fail(
                "TupleLowering: a tuple literal whose type is not a Tuple record; TypeResolve canonicalizes every tuple to one",
            )
        }

        var count = n->elements.size()
        if self.tu.tuple_arity(t) != count {
            kairo::std::ice_fail(
                "TupleLowering: literal arity differs from its type's; LiteralTyping::type_tuple_literal gate failure",
            )
        }

        var *init = NamedInitializerExpr::create(self.ctx, n->range, &null)

        var fields = self.list_builder<InitField>()
        for var i: usize = 0; i < count; ++i {
            var *e   = n->elements[i]
            var *fd? = self.tu.tuple_field(t, i)
            if fd == &null {
                kairo::std::ice_fail(
                    "TupleLowering: Tuple record with fewer fields than its arity; TupleRecords minted it wrong",
                )
            }

            var f = InitField{}
            f.name = self.synth.ident(e->range, self.tu.decl_name(fd))

            // A numeric element converted to the tuple's numeric element
            // type (LiteralTyping::type_tuple_literal, ExprTyper's
            // check_convertible) is written as the conversion: a braced
            // initializer refuses a narrowing one (`int` into `double`). A
            // record element's conversion (`op as`) is OperatorLowering's.
            var *et        = self.tu.tuple_elems(t)[i]
            var ev: *Type? = null
            if e->type_ != &null {
                ev = canon_unqual(self.tu.as_value(e->type_))
            }

            if ev != &null
                && !is_null_addr(et)
                && !et->is_dependent()
                && self.tu.is_numeric(et)
                && self.tu.is_numeric(ev)
                && ev != canon_unqual(et) {
                e = self.synth.cast_to(e->range, e, et, CastMode::Default)
            }

            f.value      = e
            f.range      = e->range
            f.field_decl = fd
            fields.push(f)
        }

        fields.freeze_into(&init->fields)
        init->adopt_sema(n)
        return init
    }

    /// # index steps

    /// `t.1` -> the field step `._1`. MemberTyping bound `resolved_decl` to
    /// the FieldDecl and typed the step; the step only lacked a name to
    /// spell, since an ordinal is not an identifier. Rewritten in place: the
    /// node keeps its identity for every record keyed on it (move_sites).
    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        var *out = ASTWriter<TupleLowering>::transform_chain_expr(self, n)

        if n->is_poisoned() {
            return out
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if is_null_addr(st) || !st->is_tuple_index() {
                continue
            }

            // A step off a dependent value (`self.dyn()->sig().0`, a duck
            // generic's result) has no tuple type to bind a field in: the
            // instance knows it. Spelled as the field `_N` every tuple
            // record has (tuple_field_name), left unbound like any other
            // dependent member step (EmitIR::_dependent_step). So is one in a
            // value argument or an array length (`Buf<PAIR.0>`): nothing
            // types that expression, its value is in the type already. A
            // typed step that is unbound with no dependence behind it is
            // still a Sema gap.
            var nm_s: string
            if st->resolved_decl == &null {
                if n->type_ != &null && !n->is_instantiation_dependent() {
                    kairo::std::ice_fail(
                        "TupleLowering: a tuple index step with no field; MemberTyping binds it",
                    )
                }

                nm_s = tuple_field_name(st->index as usize)
            } else {
                nm_s = self.tu.decl_name(st->resolved_decl)
            }

            var nm  = self.synth.ident(st->range, nm_s)
            var *id = NamedIdentExpr::create(self.ctx, st->range, nm)
            id->resolved_decl = st->resolved_decl
            st->name          = id
            st->target        = ChainExpr::StepTarget::Name
        }

        return out
    }

    /// # destructuring

    fn transform_destructuring_decl_stmt(self, n: *DestructuringDeclStmt) -> [*Stmt] {
        var out = ASTWriter<TupleLowering>::transform_destructuring_decl_stmt(
            self,
            n,
        )

        if is_null_addr(n->value) || n->value->is_poisoned() || n->value->type_ == &null {
            return out
        }

        var by_name = n->kind_ == DestructureKind::Struct
        var *t?     = canon_unqual(self.tu.as_value(n->value->type_))
        var elems   = self.tu.tuple_elems(t)
        if by_name {
            if !self.tu.is_named_struct(self.tu.record_decl(t)) {
                kairo::std::ice_fail(
                    "TupleLowering: a struct destructuring of a value that is no struct; StmtTyping gate failure",
                )
            }
        } else {
            if !self.tu.is_tuple(t) {
                kairo::std::ice_fail(
                    "TupleLowering: destructuring a value that is not a Tuple record; StmtTyping::_bind_list gate failure",
                )
            }

            if elems.size() != n->bindings.size() {
                kairo::std::ice_fail(
                    "TupleLowering: binder count differs from the arity; StmtTyping::_bind_list gate failure",
                )
            }
        }

        var stmts: [*Stmt]

        // The value, once. An lvalue is read in place through a reference
        // of its own constness (a `*x` binder takes a field's address, and
        // `*i32` cannot point into a `const`); a prvalue is bound by value
        // and moved out of below.
        var by_ref = n->value->is_lvalue()
        var *lt?   = t
        if by_ref {
            var *rt? = if (canon_has_const(n->value->type_)) => (self.sc->types->qualified(
                           t,
                           QUAL_CONST,
                       ))
                       else => t
            lt = self.sc->types->cxx_lref(rt)
        }

        var *tmp = self.synth.local(n->range, "tup", lt, n->value)
        stmts.push(DeclStmt::create(self.ctx, n->range, tmp))

        for var i: usize = 0; i < n->bindings.size(); ++i {
            var *b = n->bindings.get(i)
            if is_null_addr(b) || b->is_discard || b->decl == &null {
                continue
            }

            var *bd? = dyn_cast_if_present<VariableDecl>(b->decl)
            if bd == &null {
                kairo::std::ice_fail(
                    "TupleLowering: a binder whose decl is not a variable",
                )
            }

            if bd->type_ == &null {
                kairo::std::ice_fail(
                    "TupleLowering: untyped binder; StmtTyping::_bind_one gate failure",
                )
            }

            var fd:  *FieldDecl? = null
            var ety: *Type?      = null
            if by_name {
                fd = self.tu.field_named(
                    self.tu.record_decl(t),
                    self.sc->ctx->get_spelling(unwrap!(b->name)->name),
                )

                if fd == &null {
                    kairo::std::ice_fail(
                        "TupleLowering: a struct binder with no field; StmtTyping gate failure",
                    )
                }

                var *fty? = unwrap!(fd)->type_
                if fty == &null || fty->canonical == &null {
                    kairo::std::ice_fail(
                        "TupleLowering: a struct field with no type; StmtTyping gate failure",
                    )
                }

                ety = canon_unqual(
                    Substitution(self.sc).member_through(
                        t,
                        canon_unqual(fty->canonical),
                    ),
                )
            } else {
                fd  = self.tu.tuple_field(t, i)
                ety = if (i < elems.size()) => (elems[i]) else => &null
                if fd == &null {
                    kairo::std::ice_fail(
                        "TupleLowering: Tuple record with fewer fields than its arity",
                    )
                }
            }

            var *place = self.synth.field_of(
                b->range,
                self.synth.use_of(tmp, b->range, Expr::ValueCategory::LValue),
                fd,
                ety,
            )

            var as_ptr = b->shorthand.has(BindingShorthand::Pointer)
            if as_ptr {
                bd->init = self.synth.addr_of(place)
            } else if by_ref {
                bd->init = place
            } else {
                bd->init = self._moved(place)
            }

            bd->init = self.synth.binder_converted(bd, bd->init)

            stmts.push(DeclStmt::create(self.ctx, b->range, bd))
        }

        return stmts
    }

    /// An element of a by-value local nothing else reads: moved into its
    /// binder. A record only; a scalar or pointer copies as cheaply.
    priv fn _moved(self, place: *Expr) -> *Expr {
        var *c? = canon_unqual(place->type_)
        if !self.synth.is_class_value(c) {
            return place
        }

        return self.synth.rref(place->range, place, c)
    }

    /// # match scrutinees

    fn transform_match_stmt(self, n: *MatchStmt) -> [*Stmt] {
        var *saved? = self._scrutinee
        self._scrutinee = self.tu.strip_parens(n->scrutinee)
        var out = ASTWriter<TupleLowering>::transform_match_stmt(self, n)
        self._scrutinee = saved
        return out
    }

    fn transform_match_expr(self, n: *MatchExpr) -> *Expr {
        var *saved? = self._scrutinee
        self._scrutinee = self.tu.strip_parens(n->scrutinee)
        var *out = ASTWriter<TupleLowering>::transform_match_expr(self, n)

        self._scrutinee = saved
        return out
    }
}
