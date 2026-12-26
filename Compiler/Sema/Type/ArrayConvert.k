/// --- The Kairo Project --------------------- Sema/Type/ArrayConvert.k --- ///
///
/// The statements an array built from a value of another length stands for.
///
///   \detail
///     `var a = s as [T; e]` and `var a = s.to_arr()` become ordinary Kairo
///     ahead of the declaration, whose initializer is then a repeat literal:
///
///       const src: [const T;] = s
///       const need: usize = sizeof [u8; e]
///       if src.size() != need {
///           panic ArraySizeError{have: src.size(), need: need}
///       }
///       var pos: usize = 0
///       var a = [copy(src[pos++]); need]
///
///     `sizeof [u8; e]` is `e` read once as a length: a negative one stops
///     the program, as it does in a declaration. `s` is bound first when it
///     is a temporary vector. `to_arr()` needs no `need` and no test: the
///     length is `src.size()`. The same test guards `var a: [T; n] = [...]`
///     with a run-time `n`, whose elements are built where they end up.
///
///     The nodes are untyped and their names bound. StmtTyping::_build_array
///     decides what is built and types them, so every later pass reads them
///     as statements the program wrote, and the panic is the function's own.
///
///   Phase: X, from StmtTyping.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::strip_parens
import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_has_volatile,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    InitField,
    ListLiteralExpr,
    NamedInitializerExpr,
    SizeOfExpr,
    SubscriptExpr,
    TypeCastExpr,
    TypeOfExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    ConditionalStmt,
    DeclStmt,
    PanicStmt,
}
import AST::Node::Types::FixedArrayType
import AST::Visitor::ASTWriter::ListBuilder
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Location::SourceRange::SourceRange
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::SemaContext
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// The member that copies a sequence into an array of its own length.
pub fn to_array_name() -> string {
    return "to_arr"
}

/// `e` is `x.to_arr()` or `p->to_arr()` with no declaration bound to the
/// name: the call, else null.
pub fn to_array_call(sc: *SemaContext, e: *Expr?) -> *CallExpr? {
    var *c? = dyn_cast_if_present<CallExpr>(strip_parens(e))
    if c == &null || c->is_poisoned() || c->args.size() != 0 || is_null_addr(c->callee) {
        return &null
    }

    var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(c->callee))
    if ch == &null || ch->is_poisoned() || ch->base == &null || ch->steps.size() == 0 {
        return &null
    }

    var *st    = ch->steps.get(ch->steps.size() - 1)
    var *name? = st->name
    if name == &null
        || name->is_poisoned()
        || st->resolved_decl != &null
        || st->candidate_cell != &null
        || st->generic_args.size() > 0
        || st->access_kind != ChainExpr::AccessKind::Dot
            && st->access_kind != ChainExpr::AccessKind::Arrow {
        return &null
    }

    return if (sc->ctx->get_spelling(name->name) == to_array_name()) => (c) else => &null
}

/// `e` is `x as [T; n]`: the cast, else null.
pub fn to_array_cast(e: *Expr?) -> *TypeCastExpr? {
    var *c? = dyn_cast_if_present<TypeCastExpr>(strip_parens(e))
    if c == &null || c->is_poisoned() || c->mode != CastMode::Default || is_null_addr(c->target) {
        return &null
    }

    var *t? = dyn_cast_if_present<FixedArrayType>(c->target->canonical)
    return if (t != &null && !t->is_incomplete) => (c) else => &null
}

/// `a` and `b` read the same value when nothing runs between them: the same
/// names, fields and `size()` calls, joined by the same operators.
///
/// With `places` they name the same place in one statement, and the targets of
/// pointers, elements and literals match too. That is no proof of an equal
/// value, so a length test is never skipped on it. A volatile target or
/// element is another read each time.
pub fn same_read(sc: *SemaContext, a0: *Expr?, b0: *Expr?, places: bool = false) -> bool {
    var *a? = strip_parens(a0)
    var *b? = strip_parens(b0)
    if a == &null || b == &null || a->kind != b->kind {
        return false
    }

    var *an? = dyn_cast_if_present<NamedIdentExpr>(a)
    if an != &null {
        return an->resolved_decl != &null
            && an->resolved_decl == cast<NamedIdentExpr>(unwrap!(b))->resolved_decl
    }

    var *ac? = dyn_cast_if_present<ChainExpr>(a)
    if ac != &null {
        var *bc = cast<ChainExpr>(unwrap!(b))
        return ac->steps.size() == bc->steps.size()
            && same_path(sc, unwrap!(ac), bc, ac->steps.size(), places)
    }

    var *aa? = dyn_cast_if_present<CallExpr>(a)
    if aa != &null {
        var *x? = size_of_what(sc, aa)
        var *y? = size_of_what(sc, cast<CallExpr>(unwrap!(b)))
        return x != &null
            && y != &null
            && x->steps.size() == y->steps.size()
            && same_path(sc, unwrap!(x), unwrap!(y), x->steps.size(), places)
    }

    var *ao? = dyn_cast_if_present<BinaryOperatorExpr>(a)
    if ao != &null {
        var *bo = cast<BinaryOperatorExpr>(unwrap!(b))
        return ao->op_token.kind == bo->op_token.kind
            && ao->resolved_op == &null
            && bo->resolved_op == &null
            && same_read(sc, ao->lhs, bo->lhs, places)
            && same_read(sc, ao->rhs, bo->rhs, places)
    }

    if !places || a->type_ != &null && canon_has_volatile(unwrap!(a->type_)->canonical) {
        return false
    }

    var *au? = dyn_cast_if_present<UnaryOperatorExpr>(a)
    if au != &null {
        var *bu = cast<UnaryOperatorExpr>(unwrap!(b))
        return _is_deref(unwrap!(au)) && _is_deref(bu) && same_read(sc, au->operand, bu->operand, true)
    }

    var *ax? = dyn_cast_if_present<SubscriptExpr>(a)
    if ax != &null {
        var *bx = cast<SubscriptExpr>(unwrap!(b))
        return ax->resolved_op == &null
            && bx->resolved_op == &null
            && same_read(sc, ax->base, bx->base, true)
            && same_read(sc, ax->index, bx->index, true)
    }

    // Two spellings of one number are not matched, nor is a literal no text
    // of the program wrote.
    var *al? = dyn_cast_if_present<IntegerLiteralExpr>(a)
    if al != &null {
        var text = sc->ctx->get_spelling(al->token)
        return text.size() > 0
            && text == sc->ctx->get_spelling(cast<IntegerLiteralExpr>(unwrap!(b))->token)
    }

    return false
}

/// `*p` with no operator of the program behind it.
priv fn _is_deref(u: *UnaryOperatorExpr) -> bool {
    return u->is_prefix() && u->op_token.kind == TokenKind::OpStar && u->resolved_op == &null
}

/// Whether an expression reads a place, or a path that goes on from it
/// (`head->next` reads `head`). Its address, its type and a closure's body
/// read nothing where the expression runs.
class PlaceReadScan derives RecursiveASTVisitor<PlaceReadScan> {
    /// The place was read.
    pub var  found:  bool         = false
    priv var _sc:    *SemaContext
    priv var _place: *Expr

    fn PlaceReadScan(self, sc: *SemaContext, place: *Expr) {
        self._sc    = sc
        self._place = place
    }

    fn visit_expr(self, e: *Expr) -> bool {
        if self.found || is_null_addr(e) || isa<ClosureExpr>(e) || isa<TypeOfExpr>(e) {
            return false
        }

        if isa<UnaryOperatorExpr>(e)
            && cast<UnaryOperatorExpr>(e)->op_token.kind == TokenKind::OpAmp {
            self._addressed(cast<UnaryOperatorExpr>(e)->operand)
            return false
        }

        var *whole? = dyn_cast_if_present<ChainExpr>(e)
        var *part?  = dyn_cast_if_present<ChainExpr>(strip_parens(self._place))
        self.found = same_read(self._sc, e, self._place, true)
            || whole != &null
                && part != &null
                && whole->steps.size() > part->steps.size()
                && same_path(self._sc, unwrap!(whole), unwrap!(part), part->steps.size(), true)
        return !self.found
    }

    /// `&x` does not read `x`, but it does read each pointer and index on the
    /// way to it: `cur` in `&cur->inner`, `p` in `&*p`, `n` in `&a[n]`.
    priv fn _addressed(self, x0: *Expr) {
        var *x? = strip_parens(x0)
        if x == &null || self.found || isa<NamedIdentExpr>(x) {
            return
        }

        if isa<UnaryOperatorExpr>(x) {
            self.dispatch_expr(cast<UnaryOperatorExpr>(x)->operand)
            return
        }

        var *ax? = dyn_cast_if_present<SubscriptExpr>(x)
        if ax != &null {
            var *bt? = ax->base->type_
            if bt != &null && isa_and_present<FixedArrayType>(canon_unqual(unwrap!(bt)->canonical)) {
                self._addressed(ax->base)
            } else {
                self.dispatch_expr(ax->base)
            }

            self.dispatch_expr(ax->index)
            return
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch == &null || ch->base == &null || ch->steps.size() == 0 {
            self.dispatch_expr(x)
            return
        }

        var *part? = dyn_cast_if_present<ChainExpr>(strip_parens(self._place))
        var n      = if (part != &null) => (part->steps.size()) else => 0
        if n > 0
            && n < ch->steps.size()
            && ch->steps.get(n)->access_kind == ChainExpr::AccessKind::Arrow
            && same_path(self._sc, unwrap!(ch), unwrap!(part), n, true) {
            self.found = true
        } else if ch->steps.get(0)->access_kind == ChainExpr::AccessKind::Arrow {
            self.dispatch_expr(ch->base)
        } else {
            self._addressed(unwrap!(ch->base))
        }
    }
}

/// Running `e` reads the place `place` names, as far as the text shows it: a
/// read through another name of the place is not seen.
pub fn reads_place(sc: *SemaContext, e: *Expr, place: *Expr) -> bool {
    var scan = PlaceReadScan(sc, place)
    scan.dispatch_expr(e)
    return scan.found
}

/// `e` is `x.size()`, `x` the same read as `of`.
pub fn is_size_of(sc: *SemaContext, e: *Expr?, of: *Expr) -> bool {
    var *ch? = size_of_what(sc, dyn_cast_if_present<CallExpr>(strip_parens(e)))
    if ch == &null {
        return false
    }

    var n = ch->steps.size() - 1
    if n == 0 {
        return same_read(sc, ch->base, of)
    }

    var *path? = dyn_cast_if_present<ChainExpr>(strip_parens(of))
    return path != &null && path->steps.size() == n && same_path(sc, unwrap!(ch), unwrap!(path), n)
}

/// The base and the first `n` steps of `a` and `b` name the same places.
priv fn same_path(sc:     *SemaContext,
                  a:      *ChainExpr,
                  b:      *ChainExpr,
                  n:      usize,
                  places: bool = false) -> bool {
    for var i: usize = 0; i < n; ++i {
        var *x = a->steps.get(i)
        var *y = b->steps.get(i)
        if x->resolved_decl == &null
            || x->resolved_decl != y->resolved_decl
            || x->access_kind != y->access_kind {
            return false
        }
    }

    return same_read(sc, a->base, b->base, places)
}

/// `c` is `x.size()`: its callee `x.size`, else null.
priv fn size_of_what(sc: *SemaContext, c: *CallExpr?) -> *ChainExpr? {
    if c == &null || c->args.size() != 0 || is_null_addr(c->callee) {
        return &null
    }

    var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(c->callee))
    if ch == &null || ch->steps.size() == 0 {
        return &null
    }

    var *n? = ch->steps.get(ch->steps.size() - 1)->name
    return if (n != &null && sc->ctx->get_spelling(n->name) == "size") => (ch) else => &null
}

/// The statements one array needs ahead of it, in order, in `lead`.
pub class ArrayConvert {
    pub var  lead:   [*Stmt]
    priv var _sc:    *SemaContext
    priv var _synth: LowerSynth
    /// What the program wrote, where every node minted here is.
    priv var _at: SourceRange
    /// Keeps the names of two arrays in one block apart.
    priv var _n: usize

    fn ArrayConvert(self, sc: *SemaContext, at: SourceRange, n: usize) {
        self._sc    = sc
        self._synth = LowerSynth(sc)
        self._at    = at
        self._n     = n
    }

    /// `const <hint>: ty = init`, `ty` null for the type of `init`.
    pub fn bind(self,
                const hint: string,
                ty:         *Type?,
                init:       *Expr,
                storage:    StorageClass = StorageClass::Const) -> *VariableDecl {
        var *vd = self._synth.local(self._at, f"{hint}{self._n}_", ty, init)
        vd->storage     = storage
        vd->is_implicit = true
        self.lead.push(DeclStmt::create(self._sc->ctx, self._at, vd))
        return vd
    }

    pub fn at(self) -> SourceRange {
        return self._at
    }

    pub fn use(self, v: *VariableDecl) -> *Expr {
        return self._named(v, v->name)
    }

    pub fn number(self, n: u64) -> *Expr {
        return self._synth.int_literal(self._at, n, BuiltinKind::USize)
    }

    /// `v.size()`.
    pub fn size(self, v: *VariableDecl) -> *Expr {
        return self._call(self._member(self.use(v), "size"))
    }

    /// `const need: usize = sizeof [u8; e]`, the length `e` read once.
    pub fn length(self, e: *Expr) -> *VariableDecl {
        var *u8_t = unwrap!(self._sc->builtin(BuiltinKind::U8))
        var *t    = FixedArrayType::create(self._sc->ctx, self._at, u8_t, e)
        t->runtime_extent = true
        t->canonical      = self._sc->types->runtime_array(u8_t)
        return self.bind(
            "arrlen",
            self._sc->builtin(BuiltinKind::USize),
            SizeOfExpr::create(self._sc->ctx, self._at, t),
        )
    }

    /// `if have != need { panic ArraySizeError{have: have, need: need} }`,
    /// `error` the struct. Each operand is given twice: a node has one
    /// parent.
    pub fn check(self, error: *Decl, have: *Expr, have2: *Expr, need: *Expr, need2: *Expr) {
        var *ctx = self._sc->ctx
        var *e = NamedInitializerExpr::create(
            ctx,
            self._at,
            self._named(error, self._synth.ident(self._at, "ArraySizeError")),
        )

        var fields = ListBuilder<InitField>(ctx)
        fields.push(self._field("have", have2))
        fields.push(self._field("need", need2))
        fields.freeze_into(&e->fields)
        var body: [*Stmt]
        body.push(PanicStmt::create(ctx, self._at, e))
        self.lead.push(
            ConditionalStmt::create(
                ctx,
                self._at,
                BinaryOperatorExpr::create(
                    ctx,
                    self._at,
                    have,
                    need,
                    self._synth.punct(self._at, TokenKind::OpExclaimEqual),
                ),
                self._synth.block(self._at, body),
                &null,
            ),
        )
    }

    /// `[src[pos++]; count]`, each element through `copy` when it is not
    /// null.
    pub fn elements(self, src: *VariableDecl, copy: *Decl?, count: *Expr) -> *ListLiteralExpr {
        var *ctx = self._sc->ctx
        var *pos = self.bind(
            "arrpos",
            self._sc->builtin(BuiltinKind::USize),
            self.number(0),
            StorageClass::Var,
        )

        var x: *Expr = SubscriptExpr::create(
            ctx,
            self._at,
            self.use(src),
            UnaryOperatorExpr::create(
                ctx,
                self._at,
                self.use(pos),
                self._synth.punct(self._at, TokenKind::OpPlusPlus),
                UnaryOperatorExpr::Fix::Postfix,
            ),
        )

        if copy != &null {
            var *c = self._call(
                self._named(unwrap!(copy), self._synth.ident(self._at, "copy")),
            )

            var args = ListBuilder<*Expr>(ctx)
            args.push(x)
            args.freeze_into(&c->args)
            x = c
        }

        var *l = ListLiteralExpr::create(ctx, self._at)
        var xs = ListBuilder<*Expr>(ctx)
        xs.push(x)
        xs.freeze_into(&l->elements)
        l->repeat_count = count
        return l
    }

    /// What the conversion copies: of `x.to_arr()` (`call`), or of `x as
    /// [T; e]` (`as_`) when `call` is null.
    pub fn source(self, call: *CallExpr?, as_: *TypeCastExpr?) -> *Expr {
        if call != &null {
            return self.receiver(unwrap!(call))
        }

        return unwrap!(as_)->operand
    }

    /// The receiver of `x.to_arr()` (`x`) or `p->to_arr()` (`*p`).
    pub fn receiver(self, c: *CallExpr) -> *Expr {
        var *ctx = self._sc->ctx
        var *ch  = cast<ChainExpr>(unwrap!(strip_parens(c->callee)))
        var n    = ch->steps.size() - 1
        var *x   = unwrap!(ch->base)
        var arrow = ch->steps.get(n)->access_kind == ChainExpr::AccessKind::Arrow
        if n > 0 {
            var *path = ChainExpr::create(ctx, ch->range, ch->base)
            var steps = ListBuilder<ChainExpr::Step>(ctx)
            for var i: usize = 0; i < n; ++i {
                steps.push(*ch->steps.get(i))
            }

            steps.freeze_into(&path->steps)
            x = path
        }

        return if (!arrow) => (x)
               else => UnaryOperatorExpr::create(
                   ctx,
                   self._at,
                   x,
                   self._synth.punct(self._at, TokenKind::OpStar),
                   UnaryOperatorExpr::Fix::Prefix,
               )
    }

    priv fn _named(self, d: *Decl, name: Token) -> *Expr {
        var *id = NamedIdentExpr::create(self._sc->ctx, self._at, name)
        id->resolved_decl = d
        return id
    }

    /// `x.<name>`, the member left for the typer to find.
    priv fn _member(self, x: *Expr, const name: string) -> *Expr {
        var *chain = ChainExpr::create(self._sc->ctx, self._at, x)
        var st     = ChainExpr::Step()
        st.name = NamedIdentExpr::create(
            self._sc->ctx,
            self._at,
            self._synth.ident(self._at, name),
        )

        st.target        = ChainExpr::StepTarget::Name
        st.range         = self._at
        st.access_kind   = ChainExpr::AccessKind::Dot
        st.resolved_decl = &null
        st.resolved_type = &null
        var steps = ListBuilder<ChainExpr::Step>(self._sc->ctx)
        steps.push(st)
        steps.freeze_into(&chain->steps)
        return chain
    }

    priv fn _call(self, callee: *Expr) -> *CallExpr {
        return CallExpr::create(self._sc->ctx, self._at, callee)
    }

    priv fn _field(self, const name: string, value: *Expr) -> InitField {
        return InitField { name: self._synth.ident(self._at, name), value: value, range: self._at }
    }
}
