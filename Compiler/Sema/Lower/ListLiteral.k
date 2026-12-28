/// --- The Kairo Project --------------------- Sema/Lower/ListLiteral.k --- ///
///
/// Render every list literal as ExprTyper decided to build it.
///
///   \detail
///     ExprTyper typed the literal as its target, bound the constructors
///     and chose where a slice's backing array lives. This pass decides
///     nothing:
///
///       [T; N]            ->  InitListExpr                       { a, b, c }
///       Slice, FullExpr   ->  Slice(<array prvalue> as *T, N)
///       Slice, Extended   ->  var __kairo_tmpK: [T; N] = { a, b, c };   (spliced before the owner)
///                             Slice(__kairo_tmpK as *T, N)
///       Vector            ->  Vector(Slice(<array prvalue> as *T, N))
///       Vector, empty     ->  Vector()
///       Slice, empty      ->  Slice(&null, 0)
///
///     The array prvalue is an InitListExpr in expression position; C++ gives
///     it the lifetime of the full-expression, which is what FullExpr means.
///     No statement is hoisted for it, so evaluation order and conditional
///     evaluation are the source's.
///
///     Both constructor arguments carry an explicit cast. The callee is the
///     PATTERN's constructor, its parameter types are dependent, and EmitIR's
///     exactness cast skips dependent parameters.
///
///   \par Extended
///     The only case that mints a declaration, in front of the statement
///     that owns the literal: ExprTyper marks a slice literal Extended only
///     where it directly initializes a `var` (and IterLowering, CallLowering
///     and SequenceLowering likewise for the locals they mint), so that is a
///     DeclStmt (or, for a script's deferred binding, the `g = <init>`
///     expression statement ScriptLowering moved the initializer into).
///     Inner backings splice first. A for-init variable has no statement
///     list to splice into and ICEs by name.
///
///     A namespace-scope variable's backing is a namespace-scope variable
///     too, in the owner's scope and spliced ahead of it there (a TU's item
///     list, a module's decl list): C++ initializes namespace-scope
///     variables in definition order within a TU, so it is set before the
///     owner reads it, and it lives as long as the owner. It is named after
///     the owner (`__kairo_slice_s_0`): the owner's name is unique in its
///     namespace, which several files of one module share, and a bare
///     per-file counter there would be a duplicate symbol at link time.
///
///   \par Elements that cannot be copied
///     The backing array is copied out of, so a vector, set or map literal
///     whose elements cannot be copied is built another way, through the
///     members TypeUtil::literal_build names (MoveCheck marks each such
///     literal, SemaContext::built_literals, and records the move of every
///     element):
///
///       var v: [T] = [a, b]   ->  var v: [T] = Vector();
///                                 v.reserve(2); v.push(a); v.push(b);
///       f([a, b])             ->  f(({ var __kairo_litK: [T] = Vector();
///                                      __kairo_litK.reserve(2);
///                                      __kairo_litK.push(a); __kairo_litK.push(b);
///                                      __kairo_litK as T&&; }))
///
///     A set adds with `insert(e)`, a map with `insert(k, v)`. The first
///     form (SemaContext::filled_literals) transfers no container; the
///     second moves it out of the statement expression. An element is the
///     argument of its own call, so a temporary is built in the parameter
///     and a named value is moved into it: nothing is copied.
///
///   \par Postcondition
///     No ListLiteralExpr, SetLiteralExpr or MapLiteralExpr reaches codegen,
///     poisoned ones excepted (the gate stops those), and a `[x; n]` that
///     builds a runtime array local or an array local of a length only the
///     instance knows, RuntimeArrayLowering's to fill. A set
///     literal is `HashSet(<its elements as a slice>)` and a map literal
///     `HashMap(<its entries as a slice of (K, V) tuples>)`, through the
///     same backing as a vector's; empty, each is the default constructor.
///
///   Phase: LOWER, after OperatorLowering.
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

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::DeclContextKind
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::decl_extension_of
import AST::Kind::ExprKind::to_string
import AST::LangItems::{
    PreambleHelper,
    WellKnownType,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    LaneVectorType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FunctionDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    InitField,
    InitListExpr,
    ListLiteralExpr,
    ListStorage,
    MapLiteralExpr,
    NamedInitializerExpr,
    SetLiteralExpr,
    TypeCastExpr,
}
import AST::Node::PrimaryExpressions::NullLiteralExpr
import AST::Node::Statements
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    IndexedForStmt,
}
import AST::Node::Types::FixedArrayType
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Location::SourceRange::SourceRange
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::{
    LiteralBuild,
    TypeUtil,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class ListLiteralLowering derives ASTWriter<ListLiteralLowering> {
    pub var  sc: *SemaContext
    priv var tu: TypeUtil

    /// Backing declarations minted under the DeclStmt being rewritten, in the
    /// order they must run. Drained by the DeclStmt that opened the window.
    priv var _pending: [*Stmt]

    /// True while a DeclStmt that sits in a statement LIST is being rewritten.
    priv var _window: bool = false

    /// True while a for-init is being rewritten: a scalar slot, nothing splices.
    priv var _scalar_slot: bool = false

    /// The namespace-scope variable whose initializer is being rewritten, or
    /// null inside any statement (a lambda body in that initializer is a
    /// statement list of its own again).
    priv var _ns_owner: *VariableDecl? = null

    /// The local `var` whose DeclStmt is being rewritten, or null (an
    /// expression statement, or a statement nested in its initializer).
    priv var _local_owner: *VariableDecl? = null

    /// Namespace-scope backings minted under _ns_owner, in run order.
    priv var _ns_pending: [*Decl]

    /// The statements that fill the local of the DeclStmt being rewritten,
    /// in order. Drained, after that DeclStmt, by the window it opened.
    priv var _fill: [*Stmt]

    /// What _open_window saved.
    struct Window {
        var mark:   usize
        var fill:   usize
        var window: bool           = false
        var scalar: bool           = false
        var owner:  *VariableDecl?
        var local:  *VariableDecl?
    }

    priv var synth: LowerSynth

    // Never transferred: a pass is built where it runs. ASTWriter is
    // copyable, which a non-transferable class may derive and a move-only
    // one may not.
    @copy fn ListLiteralLowering(self, const other: Self) = delete
    @move fn ListLiteralLowering(self, other: Self) = delete

    fn ListLiteralLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::ListLiteral)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<ListLiteralLowering>::run(self, run_tu)
    }

    /// # the statements a backing array can precede

    fn transform_decl_stmt(self, n: *DeclStmt) -> [*Stmt] {
        var w = self._open_window()
        if !is_null_addr(n->decl) && isa<VariableDecl>(n->decl) {
            self._local_owner = cast<VariableDecl>(n->decl)
        }

        var body = ASTWriter<ListLiteralLowering>::transform_decl_stmt(self, n)
        return self._close_window(w, body)
    }

    /// A script's deferred binding (ScriptMode.md#desugaring): its
    /// initializer moved into the synthesized `main` as `g = <init>`, at
    /// main's top level, and the Extended mark it had as a `var`'s
    /// initializer came along. Its backing is a local of main, spliced
    /// ahead of the assignment: main's locals outlive every read of g, and
    /// main's first statement (the teardown `finally`) nulls g on the way
    /// out. Nothing else puts an Extended literal under an expression
    /// statement: the other writers (IterLowering::_extend,
    /// LowerSynth::mark_extended) mark
    /// a literal that initializes a local they mint as a DeclStmt.
    fn transform_expression_stmt(self, n: *Statements::ExpressionStmt) -> [*Stmt] {
        var w = self._open_window()
        var body = ASTWriter<ListLiteralLowering>::transform_expression_stmt(
            self,
            n,
        )

        return self._close_window(w, body)
    }

    /// Enter a statement that sits in a statement list (unless the slot is
    /// a for-init): its Extended backings splice in front of it.
    priv fn _open_window(self) -> Self::Window {
        var w = Self::Window{}
        w.mark            = self._pending.size()
        w.fill            = self._fill.size()
        w.window          = self._window
        w.scalar          = self._scalar_slot
        w.owner           = self._ns_owner
        w.local           = self._local_owner
        self._local_owner = &null
        self._window      = !w.scalar
        self._scalar_slot = false // statements nested in the initializer are lists again.
        self._ns_owner    = &null
        return w
    }

    /// The backings minted under `w`, then `body`, then what fills its local.
    priv fn _close_window(self, w: Self::Window, body: [*Stmt]) -> [*Stmt] {
        self._window      = w.window
        self._scalar_slot = w.scalar
        self._ns_owner    = w.owner
        self._local_owner = w.local

        var out: [*Stmt]
        for var i: usize = w.mark; i < self._pending.size(); ++i {
            out.push(self._pending[i])
        }

        for var i: usize = 0; i < body.size(); ++i {
            out.push(body[i])
        }

        for var i: usize = w.fill; i < self._fill.size(); ++i {
            out.push(self._fill[i])
        }

        while self._pending.size() > w.mark {
            self._pending.pop()
        }

        while self._fill.size() > w.fill {
            self._fill.pop()
        }

        return out
    }

    /// A namespace-scope variable: its backings, then itself. A TU-level
    /// `var` is a DeclStmt item, whose base rewrite fans the list out into
    /// one DeclStmt each; a module's is a decl in its decl list.
    fn transform_variable_decl(self, n: *VariableDecl) -> [*Decl] {
        var *dc? = n->semantic_dc
        if dc == &null
            || (dc->dc_kind != DeclContextKind::TranslationUnit
                && dc->dc_kind != DeclContextKind::Module) {
            return ASTWriter<ListLiteralLowering>::transform_variable_decl(
                self,
                n,
            )
        }

        var mark          = self._ns_pending.size()
        var *saved_owner? = self._ns_owner
        self._ns_owner = n
        var body = ASTWriter<ListLiteralLowering>::transform_variable_decl(
            self,
            n,
        )

        self._ns_owner = saved_owner

        var out: [*Decl]
        for var i: usize = mark; i < self._ns_pending.size(); ++i {
            out.push(self._ns_pending[i])
        }

        for var i: usize = 0; i < body.size(); ++i {
            out.push(body[i])
        }

        while self._ns_pending.size() > mark {
            self._ns_pending.pop()
        }

        return out
    }

    /// The base body, with the init marked as the scalar slot it is.
    fn transform_indexed_for_stmt(self, n: *IndexedForStmt) -> [*Stmt] {
        if n->init != &null {
            var saved = self._scalar_slot
            self._scalar_slot = true
            n->init           = self.transform_stmt_scalar(n->init)
            self._scalar_slot = saved
        }

        if !is_null_addr(n->cond) {
            n->cond = unwrap!(self.transform_expr(n->cond))
        }

        if !is_null_addr(n->update) {
            n->update = unwrap!(self.transform_expr(n->update))
        }

        n->body = cast<CompoundStmt>(unwrap!(self.transform_stmt_scalar(n->body)))
        return self._one_stmt(n)
    }

    /// # the rewrite

    fn transform_list_literal_expr(self, n: *ListLiteralExpr) -> *Expr {
        // Children first: nested literals are already lowered, and an inner
        // Extended backing is already pending ahead of this one.
        var *out = ASTWriter<ListLiteralLowering>::transform_list_literal_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        var *c? = canon_unqual(n->type_)
        if c == &null {
            return out
        }

        // a runtime array local, or `[x; n]` building an array local in a
        // loop: RuntimeArrayLowering builds each element where it ends up
        if isa<FixedArrayType>(c) && (cast<FixedArrayType>(c)->runtime_extent || n->repeat_extent) {
            return out
        }

        if isa<FixedArrayType>(c) || isa<LaneVectorType>(c) {
            return self._init_list(n, c)
        }

        var *elem? = self.tu.container_elem(c)
        if elem == &null {
            kairo::std::ice_fail(
                "ListLiteralLowering: container target with no element type; LiteralTyping invariant violation",
            )
        }

        if self.tu.is_slice(c) {
            return self._slice(n, c, elem)
        }

        if !self.tu.is_vector_like(c) {
            kairo::std::ice_fail(
                "ListLiteralLowering: list literal is not an array, a slice or a vector; LiteralTyping invariant violation",
            )
        }

        // `[x; N]` has no backing array to copy out of: `x` is added once
        // per element (_fill_calls)
        if self._built(n) || n->repeat_count != &null {
            return self._build(
                n,
                WellKnownType::Vector,
                self._exprs(&n->elements),
            )
        }

        if n->owner_ctor == &null {
            kairo::std::ice_fail(
                "ListLiteralLowering: vector literal with no constructor bound; LiteralTyping must bind it",
            )
        }

        var args = self.list_builder<*Expr>()
        if n->elements.size() > 0 {
            var *st? = self.tu.slice_of(elem)
            if st == &null {
                kairo::std::ice_fail(
                    "ListLiteralLowering: the Slice lang item is unbound under a vector literal",
                )
            }

            // A vector copies out before the statement ends: always a temporary.
            n->storage = ListStorage::FullExpr
            args.push(self._slice(n, st, elem))
        }

        return self._ctor_call(
            n->range,
            n->owner_ctor,
            to_string(WellKnownType::Vector),
            &args,
            n->type_,
        )
    }

    /// `{a, b}` -> `HashSet(Slice(<array prvalue>, N))`; `{}` typed as a set
    /// -> `HashSet()`. The set's own constructor inserts in order, so a
    /// repeated element keeps its first place.
    fn transform_set_literal_expr(self, n: *SetLiteralExpr) -> *Expr {
        var *out = ASTWriter<ListLiteralLowering>::transform_set_literal_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        var none = self.list_builder<*Expr>()
        if self.tu.is_map_like(canon_unqual(n->type_)) { // `{}` as a map.
            return self._hashed(
                n->range,
                n->type_,
                WellKnownType::HashMap,
                &null,
                &none,
            )
        }

        var *elem? = self.tu.container_elem(canon_unqual(n->type_))
        if elem == &null {
            kairo::std::ice_fail(
                "ListLiteralLowering: a set literal whose type is not a HashSet; LiteralTyping::type_set_literal invariant violation",
            )
        }

        if self._built(n) {
            return self._build(
                n,
                WellKnownType::HashSet,
                self._exprs(&n->elements),
            )
        }

        var elems = self.list_builder<*Expr>()
        for var i: usize = 0; i < n->elements.size(); ++i {
            elems.push(n->elements[i])
        }

        return self._hashed(
            n->range,
            n->type_,
            WellKnownType::HashSet,
            elem,
            &elems,
        )
    }

    /// `{k: v, ...}` -> `HashMap(Slice(<array of (k, v) tuples>, N))`: one
    /// braced array, so the entries are evaluated in written order, key
    /// before value. `{}` typed as a map -> `HashMap()`.
    fn transform_map_literal_expr(self, n: *MapLiteralExpr) -> *Expr {
        var *out = ASTWriter<ListLiteralLowering>::transform_map_literal_expr(
            self,
            n,
        )

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        var kt: *Type? = null
        var vt: *Type? = null
        if !self.tu.map_key_value(canon_unqual(n->type_), &kt, &vt) {
            kairo::std::ice_fail(
                "ListLiteralLowering: a map literal whose type is not a HashMap; LiteralTyping::type_map_literal invariant violation",
            )
        }

        if self._built(n) {
            var keys: [*Expr]
            var vals: [*Expr]
            for var i: usize = 0; i < n->entries.size(); ++i {
                keys.push(n->entries.get(i)->key)
                vals.push(n->entries.get(i)->value)
            }

            return self._build(n, WellKnownType::HashMap, vals, keys, kt)
        }

        var kv: [*Type]
        kv.push(unwrap!(kt))
        kv.push(unwrap!(vt))
        var *tt? = self.tu.tuple_of(&kv)
        if tt == &null {
            kairo::std::ice_fail(
                "ListLiteralLowering: no Tuple2 record for a map literal's entries; LiteralTyping mints it",
            )
        }

        var elems = self.list_builder<*Expr>()
        for var i: usize = 0; i < n->entries.size(); ++i {
            var *en   = n->entries.get(i)
            var *init = NamedInitializerExpr::create(self.ctx, en->range, &null)

            var fields = self.list_builder<InitField>()
            for var j: usize = 0; j < 2; ++j {
                var *e   = if (j == 0) => (en->key) else => en->value
                var *fd? = self.tu.tuple_field(tt, j)
                if fd == &null {
                    kairo::std::ice_fail(
                        "ListLiteralLowering: Tuple2 record with fewer than two fields",
                    )
                }

                var f = InitField{}
                f.name = self.synth.ident(e->range, self.tu.decl_name(fd))

                f.value      = e
                f.range      = e->range
                f.field_decl = fd
                fields.push(f)
            }

            fields.freeze_into(&init->fields)
            init->type_          = tt
            init->value_category = Expr::ValueCategory::RValue
            elems.push(init)
        }

        return self._hashed(
            n->range,
            n->type_,
            WellKnownType::HashMap,
            tt,
            &elems,
        )
    }

    /// The HashSet / HashMap lang record `ty` built from `elems`: its
    /// default constructor when there are none, else its one-slice
    /// constructor over a full-expression backing array, as a vector's.
    priv fn _hashed(self,
                    at:    SourceRange,
                    ty:    *Type?,
                    k:     WellKnownType,
                    elem:  *Type?,
                    elems: *ListBuilder<*Expr>) -> *Expr {
        var args         = self.list_builder<*Expr>()
        var ctor: *Decl? = null
        if elems->size() == 0 {
            ctor = self.tu.lang_ctor(k, 0, false)
        } else {
            ctor = self.tu.lang_ctor(k, 1, true)
            var *st? = self.tu.slice_of(elem)
            if st == &null {
                kairo::std::ice_fail(
                    "ListLiteralLowering: the Slice lang item is unbound under a set or map literal",
                )
            }

            var *lit = ListLiteralExpr::create(self.ctx, at)
            elems->freeze_into(&lit->elements)
            lit->type_          = st
            lit->value_category = Expr::ValueCategory::RValue
            lit->storage        = ListStorage::FullExpr
            lit->slice_ctor = self.tu.lang_ctor(
                WellKnownType::Slice,
                2,
                false,
                st,
            )

            if lit->slice_ctor == &null {
                kairo::std::ice_fail(
                    "ListLiteralLowering: Slice has no (data, len) constructor",
                )
            }

            args.push(self._slice(lit, st, elem))
        }

        if ctor == &null {
            kairo::std::ice_fail(
                f"ListLiteralLowering: {to_string(k)} has no constructor for a literal (Lib/builtin declares `()` and one taking a slice)",
            )
        }

        return self._ctor_call(at, ctor, to_string(k), &args, ty)
    }

    /// # elements that cannot be copied

    /// MoveCheck marked `n` as built through TypeUtil::literal_build.
    priv fn _built(self, n: *Expr) -> bool {
        return self.sc->built_literals.count(n as usize as u64) != 0
    }

    /// The literal `n`, a lang record `k`, built element by element:
    /// `vals` are the elements, and for a map `keys` are their keys, of
    /// type `kt`. In the local `n` initializes when MoveCheck marked it
    /// so and its DeclStmt sits in a statement list; else in a local of a
    /// statement expression, moved out as its value.
    priv fn _build(self,
                   n:          *Expr,
                   k:          WellKnownType,
                   const vals: [*Expr],
                   const keys: [*Expr] = [],
                   kt:         *Type? = null) -> *Expr {
        var lb = self.tu.literal_build(k)
        self._reserve_inst = &null
        self._add_inst     = &null
        var bound = self.sc->literal_calls.find(n as usize as u64)
        if bound != self.sc->literal_calls.end() {
            lb.reserve         = bound->second.reserve
            lb.add             = bound->second.add
            self._reserve_inst = bound->second.reserve_inst
            self._add_inst     = bound->second.add_inst
        }

        if lb.add == &null {
            kairo::std::ice_fail(
                f"ListLiteralLowering: {to_string(k)} has no by-value member to build a literal through; MoveCheck refuses the literal",
            )
        }

        var none   = self.list_builder<*Expr>()
        var *ty?   = canon_unqual(n->type_)
        var *empty = self._ctor_call(n->range, lb.ctor, to_string(k), &none, ty)

        var fills = self.sc->filled_literals.count(n as usize as u64) != 0
            && self._window
            && self._local_owner != &null
        if fills {
            var into: [*Stmt]
            self._fill_calls(n, lb, self._local_owner, keys, vals, kt, &into)

            for var i: usize = 0; i < into.size(); ++i {
                self._fill.push(into[i])
            }

            return empty
        }

        var stmts = self.list_builder<*Stmt>()
        var *vd   = self.synth.bind(n->range, "lit", ty, empty, &stmts)

        var into: [*Stmt]
        self._fill_calls(n, lb, vd, keys, vals, kt, &into)
        for var i: usize = 0; i < into.size(); ++i {
            stmts.push(into[i])
        }

        stmts.push(
            self._expr_stmt(
                self.synth.rref(
                    n->range,
                    self.synth.use_of(vd, n->range, Expr::ValueCategory::LValue),
                    ty,
                ),
            ),
        )

        return self.synth.stmt_expr(n, &stmts, ty)
    }

    /// `vd.reserve(N)`, then one `add` per element, onto `out`. A map's
    /// key is evaluated before its value: when both have an effect the key
    /// is bound first, the two being arguments of one call.
    priv fn _fill_calls(self,
                        n:          *Expr,
                        lb:         LiteralBuild,
                        vd:         *VariableDecl?,
                        const keys: [*Expr],
                        const vals: [*Expr],
                        kt:         *Type?,
                        out:        *[*Stmt]) {
        var *unit? = self.sc->builtin(BuiltinKind::Void)
        var *rl?   = dyn_cast_if_present<ListLiteralExpr>(n)
        var reps   = rl != &null && unwrap!(rl)->repeat_count != &null
        var count  = if (reps) => (unwrap!(rl)->repeat_n) else => (vals.size() as u64)
        // a count Sema has no number for is read once, ahead of the elements
        var held: *VariableDecl? = null
        if reps && !unwrap!(rl)->repeat_known {
            var *usz? = self.sc->builtin(BuiltinKind::USize)
            var *num  = unwrap!(unwrap!(rl)->repeat_count)
            held = self.synth.local(
                num->range,
                "count",
                usz,
                self.synth.preamble_call(
                    num->range,
                    PreambleHelper::RtaLen,
                    [num],
                    &null,
                    usz,
                    Expr::ValueCategory::RValue,
                ),
            )

            out->push(DeclStmt::create(self.ctx, num->range, unwrap!(held)))
        }

        if lb.reserve != &null {
            var args = self.list_builder<*Expr>()
            self._receiver_first(n->range, unwrap!(vd), lb.reserve, &args)
            args.push(self._amount(n->range, held, count))

            out->push(
                self._expr_stmt(
                    self._built_call(
                        n->range,
                        vd,
                        lb.reserve,
                        self._reserve_inst,
                        &args,
                    ),
                ),
            )
        }

        if reps {
            out->push(
                self._repeat_add(
                    n->range,
                    lb,
                    unwrap!(vd),
                    vals[0],
                    self._amount(n->range, held, count),
                ),
            )

            return
        }

        for var i: usize = 0; i < vals.size(); ++i {
            var *v                  = vals[i]
            var args                = self.list_builder<*Expr>()
            var kd:  *VariableDecl? = null
            self._receiver_first(v->range, unwrap!(vd), lb.add, &args)
            if keys.size() > 0 {
                var *key = keys[i]
                if !self.synth.pure_read(key) && !self.synth.pure_read(v) {
                    kd            = self.synth.local(key->range, "key", kt, key)
                    kd->handed_on = true
                    key = self.synth.rref(
                        key->range,
                        self.synth.use_of(
                            kd,
                            key->range,
                            Expr::ValueCategory::LValue,
                        ),
                        kt,
                    )
                }

                args.push(key)
            }

            args.push(v)
            var *add = self._expr_stmt(
                self._built_call(v->range, vd, lb.add, self._add_inst, &args),
            )

            if kd == &null {
                out->push(add)
                continue
            }

            // The bound key lives for its own entry only.
            var *blk = CompoundStmt::create(self.ctx, v->range)
            var body = self.list_builder<*Stmt>()
            body.push(DeclStmt::create(self.ctx, kd->range, kd))

            body.push(add)
            body.freeze_into(&blk->body)
            out->push(blk)
        }
    }

    /// `[x; count]` into a container: one `vd.add(x)` in a count_loop, `x`
    /// built anew for every element. One node for `x`, never `count` of them.
    priv fn _repeat_add(self,
                        at:    SourceRange,
                        lb:    LiteralBuild,
                        vd:    *VariableDecl,
                        x:     *Expr,
                        count: *Expr) -> *Stmt {
        var args = self.list_builder<*Expr>()
        self._receiver_first(x->range, vd, lb.add, &args)
        args.push(x)
        return self.synth.count_loop(
            at,
            self.synth.counter(at),
            count,
            self._expr_stmt(
                self._built_call(x->range, vd, lb.add, self._add_inst, &args),
            ),
        )
    }

    /// The elements a literal has, a usize: `held`, a count read once, else
    /// the number `count`.
    priv fn _amount(self, at: SourceRange, held: *VariableDecl?, count: u64) -> *Expr {
        return if (held != &null) => (self.synth.use_of(
                   unwrap!(held),
                   at,
                   Expr::ValueCategory::LValue,
               ))
               else => self._cast(
                   at,
                   self.synth.int_literal(at, count, BuiltinKind::USize),
                   self.sc->builtin(BuiltinKind::USize),
               )
    }

    /// The instances of the build's `reserve` and add when LiteralTyping
    /// bound them (SemaContext::literal_calls), for the literal _build is on.
    priv var _reserve_inst: *InstanceEntry? = null
    priv var _add_inst:     *InstanceEntry? = null

    /// A member of an `extend` block is called as ExtensionLowering leaves
    /// it, `m(&vd, args...)`: that pass has run. Pushes `&vd` when `m` is
    /// one, ahead of the arguments the caller pushes next.
    priv fn _receiver_first(self,
                            at:          SourceRange,
                            vd:          *VariableDecl,
                            m:           *Decl?,
                            @inout args: ListBuilder<*Expr>) {
        if decl_extension_of(cast<FunctionDecl>(unwrap!(m))) != &null {
            args.push(
                self.synth.addr_of(
                    self.synth.use_of(vd, at, Expr::ValueCategory::LValue),
                ),
            )
        }
    }

    /// `vd.m(args)` with instance `inst`, in the form _receiver_first
    /// prepared `args` for.
    priv fn _built_call(self,
                        at:          SourceRange,
                        vd:          *VariableDecl?,
                        m:           *Decl?,
                        inst:        *InstanceEntry?,
                        @inout args: ListBuilder<*Expr>) -> *Expr {
        var *unit?        = self.sc->builtin(BuiltinKind::Void)
        var call:  *Expr? = null
        if decl_extension_of(cast<FunctionDecl>(unwrap!(m))) != &null {
            call = self.synth.free_call(at, m, &args, unit)
        } else {
            call = self.synth.member_call(
                at,
                self.synth.use_of(unwrap!(vd), at, Expr::ValueCategory::LValue),
                m,
                &args,
                unit,
            )
        }

        var *c? = dyn_cast_if_present<CallExpr>(call)
        if c != &null && inst != &null {
            c->instance = inst
        }

        return call
    }

    priv fn _exprs(self, l: *FrozenList<*Expr>) -> [*Expr] {
        var out: [*Expr]
        for var i: usize = 0; i < l->size(); ++i {
            out.push((*l)[i])
        }

        return out
    }

    priv fn _expr_stmt(self, e: *Expr) -> *Stmt {
        return Statements::ExpressionStmt::create(self.ctx, e->range, e)
    }

    /// # pieces

    /// The literal's elements as a braced-init-list typed `arr_ty`. The list
    /// is shared, not copied: the literal node is dropped from the tree.
    priv fn _init_list(self, n: *ListLiteralExpr, arr_ty: *Type) -> *InitListExpr {
        var *il = InitListExpr::create(self.ctx, n->range)
        il->elements = n->elements
        il->repeat   = n->repeat_count != &null
        il->repeat_n = n->repeat_n
        il->adopt_sema(n)
        il->type_          = arr_ty
        il->value_category = Expr::ValueCategory::RValue
        return il
    }

    /// `Slice(data, len)` typed `slice_ty`, over the storage X chose.
    priv fn _slice(self, n: *ListLiteralExpr, slice_ty: *Type, elem: *Type?) -> *Expr {
        if n->slice_ctor == &null {
            kairo::std::ice_fail(
                "ListLiteralLowering: slice literal with no constructor bound; LiteralTyping must bind it",
            )
        }

        var count = n->length()
        var *ptr? = self.sc->types->pointer(elem)

        var data: *Expr? = null
        if count == 0 {
            // No zero-length array exists to point at.
            var *nl = NullLiteralExpr::create(self.ctx, n->range, true)
            nl->type_          = ptr
            nl->value_category = Expr::ValueCategory::RValue
            data               = nl
        } else {
            var *arr_ty? = self.sc->types->array(elem, count as u64)
            if arr_ty == &null {
                kairo::std::ice_fail(
                    "ListLiteralLowering: no array canonical for a slice literal's backing",
                )
            }

            var *il            = self._init_list(n, arr_ty)
            var storage: *Expr = il
            if n->storage == ListStorage::Extended {
                storage = self._backing_local(n->range, arr_ty, il)
            }

            data = self._cast(n->range, storage, ptr)
        }

        var *len = self._cast(
            n->range,
            self.synth.int_literal(n->range, count as u64, BuiltinKind::USize),
            self.sc->builtin(BuiltinKind::USize),
        )

        var args = self.list_builder<*Expr>()
        args.push(data)
        args.push(len)
        return self._ctor_call(
            n->range,
            n->slice_ctor,
            to_string(WellKnownType::Slice),
            &args,
            slice_ty,
        )
    }

    /// `var __kairo_tmpK: [T; N] = { ... };` ahead of the owning DeclStmt;
    /// returns the name that refers to it.
    priv fn _backing_local(self, at: SourceRange, arr_ty: *Type, il: *InitListExpr) -> *Expr {
        if self._ns_owner != &null {
            var *gv = self.synth.local(
                at,
                "slice_" + self.tu.decl_name(self._ns_owner) + "_",
                arr_ty,
                il,
            )

            gv->adopt_sema(self._ns_owner)
            gv->is_implicit = true

            self._ns_pending.push(gv)
            return self.synth.use_of(gv, at, Expr::ValueCategory::LValue)
        }

        if !self._window {
            kairo::std::ice_fail(
                "ListLiteralLowering: an Extended slice literal in a for-init; its backing array needs a home this pass cannot give it",
            )
        }

        var *vd = self.synth.local(at, "tmp", arr_ty, il)

        // A `static` (or `thread`) local outlives its frame, and so must
        // what it points at: initialized once, with it. A plain local
        // backing died at the first return, and every later call read
        // through the static slice into a dead frame.
        if self._local_owner != &null && self._local_owner->storage == StorageClass::Static {
            vd->storage   = StorageClass::Static
            vd->is_thread = self._local_owner->is_thread
        }

        self._pending.push(DeclStmt::create(self.ctx, at, vd))

        return self.synth.use_of(vd, at, Expr::ValueCategory::LValue)
    }

    /// An explicit cast to the canonical `to`. EmitIR renders `static_cast`.
    priv fn _cast(self, at: SourceRange, operand: *Expr, to: *Type?) -> *Expr {
        var *c = TypeCastExpr::create(self.ctx, at, operand, to)
        c->type_          = to
        c->value_category = Expr::ValueCategory::RValue
        return c
    }

    /// A constructor call typed `ty`: LowerSynth's, so its post-
    /// SequenceLowering order check sees it. `Slice(data, len)` has at most
    /// one operand with an effect (data; len is a literal), a Vector's one
    /// argument is the Slice, so the check never fires here.
    priv fn _ctor_call(self,
                       at:         SourceRange,
                       ctor:       *Decl?,
                       const name: string,
                       args:       *ListBuilder<*Expr>,
                       ty:         *Type?) -> *Expr {
        return self.synth.ctor_call(at, ctor, name, &*args, ty)
    }
}
