/// --- The Kairo Project ---------------------- Sema/Resolve/ValueRun.k --- ///
///
///   TypeResolution, part: bodies run at compile time. A constructor in a
///   generic value argument, and every eval function it calls, is run over
///   value nodes: the argument is the object it leaves. The frames, the
///   expressions that read or write one, the statements, and the ValueOracle
///   Sema asks for it.
///
///   \par Boundary
///     _vx (TypeResolve.k) is the walk: it comes here for an expression while a
///     body runs, and an expression that a frame means nothing to goes back to
///     _vx_node. Values are folded and fitted by ValueSlot and ConstEval.
///     Reports nothing: _run_fail keeps the first reason for the argument's
///     diagnostic.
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
ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::DeclContext::DeclContext
import AST::Context::DepLog::dep_log_current
import AST::Context::InstantiationRegistry::{
    BuiltValue,
    ValueOracle,
}
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
}
import AST::DeclFacts::{
    decl_fields,
    decl_generic_params,
    decl_is_imported,
    decl_is_instance,
    decl_methods,
    peel_ref,
}
import AST::ExprFacts::{
    strip_parens,
    value_arms_of,
}
import AST::LangItems::{
    LowerTargets,
    tuple_field_name,
}
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    AlignOfExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    EvalExpr,
    IfExpr,
    ImplicitBoundaryCastExpr,
    ListLiteralExpr,
    MatchExpr,
    NamedArgExpr,
    NamedInitializerExpr,
    RangeExpr,
    SizeOfExpr,
    StmtExpr,
    SubscriptExpr,
    TupleLiteralExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::Patterns::{
    AlternationPattern,
    ConstructorPattern,
    LiteralPattern,
    RangePattern,
    UnresolvedConstructorPattern,
    WildcardPattern,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    BreakStmt,
    CompoundStmt,
    ConditionalStmt,
    ContinueStmt,
    DeclStmt,
    EvalTaken,
    ExpressionStmt,
    IndexedForStmt,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
    LabeledStmt,
    LoopStmt,
    MatchCase,
    MatchStmt,
    PanicStmt,
    RangedForStmt,
    ReturnStmt,
    RuntimeAssertStmt,
    StaticAssertStmt,
    SwitchDispatchStmt,
    UnsafeBlockStmt,
    WhileLoopStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    ChainType,
    FixedArrayType,
    GenericParamType,
    TypeExpr,
    ValueOp,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::named_call_arg_value
import AST::ZeroSized::plain_enum_zero_sized
import Location::SourceRange::SourceRange
import Sema::Check::ConstEval::ConstEval
import Sema::Check::ValueSlot::{
    LIST_MAX,
    SlotMiss,
    ValueSlot,
}
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::NameResolution::LocalScope
import Sema::Resolve::TypeResolve::TypeResolution
import Sema::SemaContext::SemaContext
import Sema::Type::Conversion::{
    Conversion,
    float_suffix_kind,
    untyped_float_kind,
    untyped_int_kind,
}
import Sema::Type::LaneForm::LaneFormKind
import Sema::Type::LaneRules::lane_query_kind
import Sema::Type::OverloadResolution::{
    ARG_C_VARARG,
    ARG_PACK_TAIL,
    ArgInfo,
    OverloadResolution,
    OvlOutcome,
    float_number_text,
    int_literal_own,
    literal_expr_shape_of,
    literal_shape_of,
    literals_kind,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// A parameter or local of a body the value walk runs.
pub class RunVar {
    pub var d: *Decl? = null
    pub var t: *Type? = null
    pub var v: *Type? = null
    /// The object a constructor builds: its parts (ValueSlot::parts), null
    /// before each is set. `v` is unused then.
    pub var open:  bool     = false
    pub var parts: [*Type?]
    pub var bases: usize    = 0     ///< how many of `parts` are bases.
    /// A reference local of a lowered body: the variable it names, and the
    /// part of it. usize::MAX for a variable of its own.
    pub var of:      usize   = usize::MAX
    pub var of_path: [usize]

    pub fn RunVar(self) { }
}

/// A body the value walk runs (TypeResolution::_run_enter).
pub class RunFrame {
    /// The function, or the constant whose initializer is read.
    pub var d:    *Decl?   = null
    pub var inst: *Type?   = null ///< the record its type parameters are read through.
    pub var home: *Decl?   = null ///< _vx_home where it was called.
    pub var args: [*Type]         ///< its own generic arguments.
    pub var vars: [RunVar]
    pub var ret:  *Type?   = null
    pub var out:  *Type?   = null ///< what it returned.
    pub var to:   string          ///< the label a break, continue or jump leaves for.
    /// The type of the object `self` is a part of: a method of a base runs on
    /// the base's part, and `self`'s own type does not say what overrides.
    pub var whole: *Type? = null
    /// The types its blocks declare, the innermost block last.
    pub var ltypes: [LocalScope]
    /// _run_static's answers: an expression has one type in one body.
    pub var types: llvm::DenseMap<u64, unsafe *Type>

    pub fn RunFrame(self) { }
}

/// What an assignment writes: variable `ix` of the frame, then part `path[0]`
/// of it, part `path[1]` of that, and so on.
priv class RunPlace {
    pub var ix:   usize   = 0
    pub var path: [usize]
    pub var t:    *Type?  = null ///< the type of what is there.

    pub fn RunPlace(self) { }
}

/// What a call of a run body, or of an argument, calls.
pub class RunCall {
    pub var f:    *Declarations::FunctionDecl? = null
    pub var made: *Type?                       = null ///< the record a constructor call builds.
    pub var inst: *Type?                       = null ///< the record `f` is named through.
    pub var own:  [*Type] ///< its explicit generic arguments.
    pub var at:   [usize] ///< for each argument the parameter it fills, `self` not counted.
    pub var path: [usize] ///< the bases from the receiver's type to `inst`.
    pub var wide: bool                         = false ///< picked among several by its arguments' types.

    pub fn RunCall(self) { }
}

/// The walk's outcome so far, kept aside while something else is tried.
pub class RunHeld {
    pub var bad:   bool        = false
    pub var open:  bool        = false
    pub var wrong: bool        = false
    pub var at:    SourceRange = SourceRange::invalid()
    pub var why:   string

    pub fn RunHeld(self) { }
}

/// How a statement of a run body ended.
priv enum RunFlow derives u8 {
    Next = 0,
    Break,
    Continue,
    Return,
    Jump, ///< to label RunFrame::to, in a lowered body.
    Stop, ///< it has no value at compile time (_run_fail).
}

extend TypeResolution {
    /// ValueOracle::build, for a walk that is new.
    pub fn build_value(self, v: *TypeExpr, out: *BuiltValue) -> *Type? {
        self._running = true
        var *r? = self._run_value(v->range, v)
        out->depends = r == &null && (self._run_open || v->is_dependent())
        out->at      = self._run_at
        out->why     = self._run_why.copy()
        out->early   = self._run_early
        out->wrong   = self._run_bad && self._run_wrong
        return r
    }

    /// The walk stops at `at`. `wrong`: nothing else can compute it either
    /// (BuiltValue::wrong).
    prot fn _run_fail(self, at: SourceRange, const why: string, wrong: bool = false) -> *Type? {
        if !self._run_bad && !self._run_open {
            self._run_bad   = true
            self._run_wrong = wrong
            self._run_at    = at
            self._run_why   = why.copy()
        }

        return &null
    }

    /// The instance decides what `v` is where a body needs its value; else it
    /// has none.
    priv fn _run_unknown(self, at: SourceRange, v: *Type, const why: string) -> *Type? {
        if v->is_dependent() && !self._run_bad {
            self._run_open = true
            return &null
        }

        return self._run_fail(at, why)
    }

    priv fn _run_top(self) -> *RunFrame {
        return &self._run[self._run.size() - 1]
    }

    /// Counts `n` steps; false past --cmax-const-eval-steps.
    priv fn _run_step(self, at: SourceRange, n: u64 = 1) -> bool {
        var *o  = unwrap!(self.sc->value_oracle)
        var max = self.sc->opts.max_const_eval_steps
        o->steps += n
        if o->steps > (max as u64) {
            self._run_fail(
                at,
                f"it takes more than {max} steps (--cmax-const-eval-steps)",
            )

            return false
        }

        return true
    }

    /// Opens a frame for function or constant `d` named through record `inst`;
    /// false when calls are too deep. _run_leave closes it.
    priv fn _run_enter(self, at: SourceRange, d: *Decl, inst: *Type?) -> bool {
        // shortcut: the walk recurses on the native stack, so the flag's
        // default is also the most it can be; a heap of frames lifts that
        var *o  = unwrap!(self.sc->value_oracle)
        var max = self.sc->opts.max_const_eval_depth
        if max > 512 {
            max = 512
        }

        if o->depth >= (max as u32) {
            self._run_fail(
                at,
                f"it calls more than {max} deep (--cmax-const-eval-depth)",
            )

            return false
        }

        // the argument's value is read from this body
        var unsafe *deps = dep_log_current()
        if deps != &null {
            deps->body(d as usize as u64)
        }

        o->depth += 1
        var fr = RunFrame()
        fr.d          = d
        fr.inst       = inst
        fr.home       = self._vx_home
        self._vx_home = &null
        self._run.push(fr)
        return true
    }

    priv fn _run_leave(self) {
        self._vx_home = self._run_top()->home
        self._run.pop()
        unwrap!(self.sc->value_oracle)->depth -= 1
    }

    /// Canonical `t`, written in the running body, at the arguments the body
    /// runs with. `t` itself outside one.
    prot fn _run_sub(self, t: *Type?) -> *Type? {
        if t == &null || !self._running || self._run.size() == 0 {
            return t
        }

        var *fr = self._run_top()
        return self._run_through(t, fr->d, fr->inst, &fr->args)
    }

    /// Canonical `t`, written in `d`, read through record `inst` and `d`'s
    /// own generic arguments `own`.
    priv fn _run_through(self, t: *Type?, d: *Decl?, inst: *Type?, own: *[*Type]) -> *Type? {
        if t == &null {
            return &null
        }

        var sub = Substitution(self.sc)
        if inst != &null {
            sub.bind_from_record(inst)
        }

        if d != &null && own->size() > 0 {
            sub.bind_params(unwrap!(d), decl_generic_params(d), *own)
            var *rep? = NameLookup::representative(d)
            if rep != &null && rep != d {
                sub.bind_params(unwrap!(rep), decl_generic_params(d), *own)
            }
        }

        var *s? = sub.substitute(t)
        return if (s != &null) => (s) else => t
    }

    /// Type `t` as the running body writes it. A body above its first use in
    /// the file is read before the walk gets to it.
    prot fn _run_type(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *c?    = t->canonical
        var *home? = self._vx_scope()
        if c == &null && home != &null && !t->is_poisoned() {
            c = self._demand(t, false, home)
        } else if c == &null && !t->is_poisoned() {
            c = self.resolve(t)
        }

        if c == &null {
            self._run_early = true
            return self._run_fail(t->range, "this type is not known here yet")
        }

        return self._run_sub(c)
    }

    /// Sets the walk's outcome aside; _run_resume puts it back. With `keep`, what
    /// waits for the instance still does.
    prot fn _run_hold(self) -> RunHeld {
        var h = RunHeld()
        h.bad          = self._run_bad
        h.open         = self._run_open
        h.wrong        = self._run_wrong
        h.at           = self._run_at
        h.why          = self._run_why.copy()
        self._run_bad  = false
        self._run_open = false
        return h
    }

    prot fn _run_resume(self, h: *RunHeld, keep: bool = false) {
        self._run_bad   = h->bad
        self._run_open  = h->open || keep && self._run_open && !h->bad
        self._run_wrong = h->wrong
        self._run_at    = h->at
        self._run_why   = h->why.copy()
    }

    /// Resolves what a value of record type `t` is read by: its bases, and
    /// the types of its stored fields and theirs. A record below its first
    /// use in the file is read before the walk gets to it.
    prot fn _run_ready(self, t: *Type, depth: u32 = 0) {
        var tu   = TypeUtil(self.sc)
        var *rd? = tu.record_decl(t)
        if rd == &null || depth > 32 {
            return
        }

        if depth == 0 {
            self._ready_bases(rd, 0)
        }

        var slot   = ValueSlot(self.sc)
        var *body? = self.sc->record_body(t)
        var fields = slot.fields_of(t)
        for var i: usize = 0; i < fields.size(); ++i {
            self._demand(
                fields[i]->type_,
                false,
                if (body != &null) => (body) else => rd,
            )
        }

        var bases = slot.bases_of(t)
        for var i: usize = 0; i < bases.size(); ++i {
            self._run_ready(bases[i], depth + 1)
        }
    }

    /// ValueOracle::laid_out, for a walk that is new: the types of record
    /// `t`'s stored fields and of the records they hold are resolved, or
    /// plain enum `t` has its word. False leaves the size unread: an import
    /// cycle's file or an undecided `eval if` holds a part of it, it has no
    /// body, or it is read from itself.
    pub fn laid_out(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        while isa_and_present<FixedArrayType>(c) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        if !isa_and_present<RecordType>(c) {
            return c != &null
        }

        var *d? = NameLookup::representative(cast<RecordType>(unwrap!(c))->decl)
        if d == &null || decl_is_imported(d) || decl_is_instance(d) || self.sc->only_forward(d) {
            return false
        }

        // the number is read from this body
        var unsafe *deps = dep_log_current()
        if deps != &null {
            deps->body(d as usize as u64)
        }

        var *en? = dyn_cast<Declarations::EnumDecl>(d)
        if en != &null {
            return self._enum_word_known(unwrap!(en))
        }

        for var i: usize = 0; i < self.sc->measuring.size(); ++i {
            if self.sc->measuring[i] == d {
                return false
            }
        }

        if self.sc->eval_branches.pending_in(NameLookup::context_of(d)) {
            return false
        }

        self.sc->measuring.push(unwrap!(d))
        var ok     = true
        var fields = decl_fields(d)
        for var i: usize = 0; ok && i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() {
                continue
            }

            var *ft? = self._demand(f->type_, false, d)
            ok = ft != &null && !unwrap!(f->type_)->waits_for_fold() && self.laid_out(ft)
        }

        self.sc->measuring.pop()
        return ok
    }

    /// Plain enum `en`'s word is picked, here when the walk has not reached
    /// the enum.
    /// shortcut: one with a written discriminant and no `derives` has none
    /// until its values are typed, so its size stays a form in a type; needs
    /// the discriminants computed in type resolution
    priv fn _enum_word_known(self, en: *Declarations::EnumDecl) -> bool {
        if en->is_adt {
            return false
        }

        if en->underlying != &null {
            return self._demand(en->underlying, false, en) != &null
        }

        if en->backing == &null && !self._foreign(en) {
            self._merge_enum_open(en)
            self._pick_enum_backing(en)
        }

        return en->backing != &null || plain_enum_zero_sized(en)
    }

    /// `t` is a type operators over it are computed at: a number, `bool`,
    /// `char` or `byte`.
    priv fn _run_plain(self, t: *Type?) -> bool {
        return ValueSlot(self.sc).scalar_type(t)
    }

    /// `v` in a place of type `want`, as an initializer there converts.
    prot fn _run_fit(self, at: SourceRange, v0: *Type, want: *Type?) -> *Type? {
        var slot = ValueSlot(self.sc)
        var ce   = ConstEval(self.sc)
        var *w?  = canon_unqual(want)
        var *v   = v0
        var *e?  = dyn_cast<TypeExpr>(v)
        if w == &null {
            return v
        }

        // an argument a call's node holds for a parameter (ValueSlot::_later)
        if e != &null
            && e->is_value
            && e->vop == ValueOp::Cast
            && e->vtok == TokenKind::OpLBrace
            && (!v->is_dependent() || unwrap!(e->vty)->is_dependent()) {
            v = e->vops[0]
            e = dyn_cast<TypeExpr>(v)
        }

        if e != &null && e->vop == ValueOp::Str && w == canon_unqual(ce.tu.string_type()) {
            return v
        }

        // `f32` to `f64`
        var *ft? = slot.type_of(v)
        if ft != &null
            && ft != w
            && ce.tu.is_float(ft)
            && ce.tu.is_float(w)
            && Conversion(self.sc).convertible(unwrap!(ft), w) {
            var ops: [*Type]
            ops.push(v)
            v = ce.value_node(
                ValueOp::Cast,
                TokenKind::TkUnknown,
                &null,
                unsafe &ops,
                w,
            )
        }

        var *o? = slot.fit_part(v, w)
        if o == &null {
            if slot.miss == SlotMiss::Run {
                return self._run_fail(slot.run_at, slot.run_why)
            }

            return self._run_unknown(at, v, f"this is {slot.why}")
        }

        return o
    }

    /// Value node `v` with the calls and constants in it computed: what is
    /// left is a literal, an object of those, or an expression over the
    /// generic parameters of the argument. Null when one has no value.
    priv fn _run_value(self, at: SourceRange, v: *Type) -> *Type? {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null
            || !e->is_value
            || !e->is_computed()
            || e->vop == ValueOp::Str
            || e->is_float() {
            return v
        }

        if e->vop == ValueOp::Decl {
            return self._run_const(at, unwrap!(e))
        }

        if e->vop == ValueOp::Call {
            return if (isa_and_present<Declarations::FunctionDecl>(e->vdecl)) => (self._run_call(
                       at,
                       unwrap!(e),
                   ))
                   else => self._run_object(at, unwrap!(e))
        }

        if e->vop == ValueOp::LaneCount || e->vop == ValueOp::SizeOf || e->vop == ValueOp::AlignOf {
            return if (v->is_dependent()) => (v)
                   else => self._run_fail(at, "a size the backend decides")
        }

        var slot         = ValueSlot(self.sc)
        var ops: [*Type]
        for var i: usize = 0; i < e->vops.size(); ++i {
            var *o? = self._run_value(at, e->vops[i])
            if o == &null {
                return &null
            }

            ops.push(o)
        }

        if e->vop == ValueOp::Member || e->vop == ValueOp::Element {
            return self._run_known(at, slot.part(unwrap!(e), unsafe &ops))
        }

        if e->vop == ValueOp::Cast && e->vtok == TokenKind::OpLBrace {
            return if (v->is_dependent()) => (v) else => self._run_fit(at, ops[0], e->vty)
        }

        return self._run_known(
            at,
            ConstEval(self.sc).value_node(
                e->vop,
                e->vtok,
                e->vdecl,
                unsafe &ops,
                e->vty,
                e->vmag,
            ),
        )
    }

    /// `v`, what an operator gave: one over values that did not fold has none
    /// (a division by zero).
    priv fn _run_known(self, at: SourceRange, v: *Type) -> *Type? {
        var *e? = dyn_cast<TypeExpr>(v)
        if e != &null
            && !v->is_dependent()
            && e->is_computed()
            && e->vop != ValueOp::List
            && e->vop != ValueOp::Str
            && !e->is_float()
            && !isa_and_present<Declarations::EnumVariantDecl>(e->vdecl) {
            return if (ValueSlot(self.sc).divides_by_zero(v)) => (self._run_fail(
                       at,
                       "this divides by zero",
                       true,
                   ))
                   else => self._run_fail(
                       at,
                       "this has no value at compile time",
                   )
        }

        return v
    }

    /// The value of the eval constant node `e` names; an enum variant is its
    /// own.
    priv fn _run_const(self, at: SourceRange, e: *TypeExpr) -> *Type? {
        if isa_and_present<Declarations::EnumVariantDecl>(e->vdecl) {
            return e
        }

        var *vd? = dyn_cast_if_present<Declarations::VariableDecl>(e->vdecl)
        var *fd? = dyn_cast_if_present<Declarations::FieldDecl>(e->vdecl)
        var init: *Expr? = null
        var ty:   *Type? = null
        if vd != &null {
            init = vd->init
            ty   = vd->type_
        } else if fd != &null {
            init = fd->init
            ty   = fd->type_
        }

        // lowering leaves a field's initializer folded or in a thunk
        var moved = init == &null && fd != &null && fd->init_fold != Declarations::FieldFold::None
        // an `eval for` binding: each copy has its own
        if init == &null && !moved {
            self._run_open = !self._run_bad
            return &null
        }

        if !self._run_enter(at, unwrap!(e->vdecl), e->vty) {
            return &null
        }

        var *w? = if (ty != &null) => (self._run_type(ty)) else => self._run_static(init, &null)
        var v: *Type? = null
        if ty == &null || w != &null {
            v = if moved => (self._vx_default(unwrap!(fd), w)) else => self._run_expr(init, w)
        }

        v = if (v != &null) => (self._run_fit(at, unwrap!(v), w)) else => &null

        self._run_leave()
        return v
    }

    /// What the eval function call `e` gives.
    priv fn _run_call(self, at: SourceRange, e: *TypeExpr) -> *Type? {
        var *f             = cast<Declarations::FunctionDecl>(unwrap!(e->vdecl))
        var own:  [*Type]
        var args: [*Type?]
        for var i: usize = 0; i < e->vops.size(); ++i {
            if i < (e->vmag as usize) {
                own.push(e->vops[i])
                continue
            }

            // an argument from outside a body is computed first
            var *a? = self._run_value(at, e->vops[i])
            if a == &null {
                return &null
            }

            args.push(a)
        }

        return self._run_fn(at, f, e->vty, &own, &args, &null, &null)
    }

    /// Runs `f`, named through record `inst`, with its own generic arguments
    /// `own` and `args`, null for a parameter left to its default: what it
    /// returns. `me` is the receiver of a method, a part of an object of type
    /// `whole`, and what the method leaves in it.
    priv fn _run_fn(self,
                    at:    SourceRange,
                    f0:    *Declarations::FunctionDecl,
                    inst:  *Type?,
                    own:   *[*Type],
                    args:  *[*Type?],
                    me:    *RunVar?,
                    whole: *Type?) -> *Type? {
        var *f = self._run_body_of(f0)
        var nm = self.sc->ctx->get_spelling(f->name)
        // a default lowering moved out of a parameter list is a call of its own
        if !f->has_eval_body() && !LowerTargets::is_default_thunk(nm) {
            // callable from eval, and computed by the backend, not here
            if f->is_eval_callable() {
                return self._run_fail(
                    at,
                    f"'{nm}' is callable from eval, but it is not computed here",
                )
            }

            return self._run_fail(at, f"'{nm}' is not an 'eval' function")
        }

        // shortcut: a call node whose arguments were not known where it was
        // written stays the backend's; deducing here needs value nodes' types
        if decl_generic_params(f).size() != own->size() {
            return self._run_fail(
                at,
                f"the generic arguments of '{nm}' are not written out",
            )
        }

        if !self._run_enter(at, f, inst) {
            return &null
        }

        var *fr = self._run_top()
        fr->whole = whole
        for var i: usize = 0; i < own->size(); ++i {
            fr->args.push((*own)[i])
        }

        if me != &null {
            var v = RunVar()
            v.d = me->d
            v.t = me->t
            v.v = me->v
            fr->vars.push(v)
        }

        var ok          = self._run_params(at, f, args) && self._run_body(at, f)
        var out: *Type? = null
        if ok {
            out = self._run_top()->out
            if out == &null && (me == &null || self._run_top()->ret != &null) {
                self._run_fail(at, f"'{nm}' gives no value")
            }

            if me != &null {
                me->v = self._run_top()->vars[0].v
            }
        }

        self._run_leave()
        return out
    }

    /// The declaration of `f` that has its body.
    priv fn _run_body_of(self, f: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        if f->body_kind != Declarations::FnBodyKind::None {
            return f
        }

        var *r? = dyn_cast_if_present<Declarations::FunctionDecl>(
            NameLookup::representative(f),
        )

        return if (r != &null) => (unwrap!(r)) else => f
    }

    /// Binds the parameters of `f`, the innermost frame's, to `args` and the
    /// rest to their defaults.
    priv fn _run_params(self,
                        at:   SourceRange,
                        f:    *Declarations::FunctionDecl,
                        args: *[*Type?]) -> bool {
        var k: usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self {
                if self._run_top()->vars.size() == 0 {
                    self._run_fail(at, "this method is called on no object")
                    return false
                }

                continue
            }

            var nm = self.sc->ctx->get_spelling(p->name)
            if p->is_pack || p->mode == ParamMode::Inout {
                self._run_fail(
                    p->range,
                    f"parameter '{nm}' takes no value that is copied in",
                )

                return false
            }

            var *w? = self._run_type(p->type_)
            if w == &null {
                return false
            }

            var v:  *Type? = null
            var vat        = at
            if k < args->size() && (*args)[k] != &null {
                v = (*args)[k]
            } else {
                v = if (p->default_val != &null) => (self._vx(p->default_val, w))
                    else => self._vx_thunk(p->default_thunk, w)
                vat = p->range
                if v == &null {
                    self._run_fail(
                        vat,
                        f"parameter '{nm}' has no default computed here",
                    )

                    return false
                }
            }

            k += 1
            v = self._run_fit(vat, unwrap!(v), w)
            if v == &null {
                return false
            }

            var x = RunVar()
            x.d = p
            x.t = w
            x.v = v
            self._run_top()->vars.push(x)
        }

        if k < args->size() {
            self._run_fail(at, "this call has too many arguments")
            return false
        }

        return true
    }

    /// Runs the body of `f` in the innermost frame.
    priv fn _run_body(self, at: SourceRange, f: *Declarations::FunctionDecl) -> bool {
        if f->return_type != &null {
            var *rt? = self._run_type(f->return_type)
            if rt == &null {
                return false
            }

            if !ConstEval(self.sc).tu.is_void(rt) {
                self._run_top()->ret = rt
            }
        }

        if f->body_kind == Declarations::FnBodyKind::Expr && f->body_expr != &null {
            var *v? = self._vx(f->body_expr, self._run_top()->ret)
            return v != &null && self._run_returns(unwrap!(f->body_expr)->range, unwrap!(v))
        }

        if f->body_kind != Declarations::FnBodyKind::Block || f->body_block == &null {
            self._run_fail(
                at,
                f"'{self.sc->ctx->get_spelling(f->name)}' has no body to read here",
            )

            return false
        }

        self._run_seek = false
        var fl = self._run_block(unwrap!(f->body_block))
        self._run_seek = false
        if fl != RunFlow::Next && fl != RunFlow::Return && fl != RunFlow::Stop {
            self._run_fail(at, "a jump in this body has no target here")
            return false
        }

        return fl != RunFlow::Stop
    }

    /// Leaves `v` as the innermost frame's result.
    priv fn _run_returns(self, at: SourceRange, v: *Type) -> bool {
        var *fr = self._run_top()
        var *o? = self._run_fit(at, v, fr->ret)
        self._run_top()->out = o
        return o != &null
    }

    /// The object constructor call `e` builds.
    priv fn _run_object(self, at: SourceRange, e: *TypeExpr) -> *Type? {
        var slot = ValueSlot(self.sc)
        var *t? = if (e->vty != &null) => (canon_unqual(e->vty)) else => slot.record_of(e->vdecl)
        if t == &null {
            return self._run_fail(
                at,
                f"the generic arguments of '{ConstEval(self.sc).tu.decl_name(e->vdecl)}' are not written out",
            )
        }

        self._run_ready(unwrap!(t))
        var *m? = self._run_pick(at, unwrap!(t), e)
        if m == &null {
            return &null
        }

        var args: [*Type?]
        for var i: usize = 0; i < e->vops.size(); ++i {
            var *a? = self._run_value(at, e->vops[i])
            if a == &null {
                return &null
            }

            args.push(a)
        }

        return self._run_ctor(at, unwrap!(t), m, &args)
    }

    /// The constructors of record type `t` that take `n` arguments, `eval` or
    /// not: an overload is picked among all of them.
    priv fn _run_ctors(self, t: *Type, n: usize, out: *[*Decl]) {
        var *body?                               = self.sc->record_body(t)
        var all:   [*Declarations::FunctionDecl]
        self._vx_ctors(
            if (body != &null) => (body) else => TypeUtil(self.sc).record_decl(t),
            n,
            &all,
            true,
        )

        for var i: usize = 0; i < all.size(); ++i {
            out->push(all[i])
        }
    }

    /// The constructor of `t` call node `e` selects. Several are told apart by
    /// the types its arguments' nodes carry (TypeResolution::_vx_args).
    priv fn _run_pick(self,
                      at: SourceRange,
                      t:  *Type,
                      e:  *TypeExpr) -> *Declarations::FunctionDecl? {
        var tu           = TypeUtil(self.sc)
        var n            = e->vops.size()
        var all: [*Decl]
        self._run_ctors(t, n, &all)
        if all.size() == 0 {
            self._run_fail(
                at,
                f"'{tu.str(t)}' has no 'eval' constructor that takes {n} arguments",
            )

            return &null
        }

        if all.size() == 1 {
            return self._run_body_of(cast<Declarations::FunctionDecl>(all[0]))
        }

        var infos: [ArgInfo]
        for var i: usize = 0; i < n; ++i {
            var a = ArgInfo()
            a.range = at
            a.ty    = ValueSlot(self.sc).value_type(e->vops[i])
            // a number alone: what each constructor takes there, if one type
            for var k: usize = 0; k < all.size() && a.ty == &null; ++k {
                var c = RunCall()
                c.f    = cast<Declarations::FunctionDecl>(all[k])
                c.inst = t
                var *p?   = canon_unqual(self._run_param(&c, i))
                var first = RunCall()
                first.f    = cast<Declarations::FunctionDecl>(all[0])
                first.inst = t
                if p == &null || p != canon_unqual(self._run_param(&first, i)) {
                    break
                }

                if k + 1 == all.size() {
                    a.ty = p
                }
            }

            if a.ty == &null {
                self._run_fail(
                    at,
                    f"more than one constructor of '{tu.str(t)}' takes these arguments",
                )

                return &null
            }

            infos.push(a.copy())
        }

        var c = RunCall()
        c.inst = t
        return if (self._run_resolve(at, &infos, &all, tu.decl_name(tu.record_decl(t)), true, t, &c)) => (
                   self._run_body_of(unwrap!(c.f)))
               else => &null
    }

    /// The object of type `t` constructor `m` builds from `args` (_run_fn):
    /// the node braces give, a part for each base and each stored field. Null
    /// `m`: the constructor a record that declares none has.
    priv fn _run_ctor(self,
                      at:   SourceRange,
                      t:    *Type,
                      m:    *Declarations::FunctionDecl?,
                      args: *[*Type?],
                      own:  *[*Type]? = null) -> *Type? {
        var slot = ValueSlot(self.sc)
        var tu   = TypeUtil(self.sc)
        self._run_ready(t)
        if m != &null && !m->is_eval() {
            return self._run_fail(
                at,
                f"the constructor of '{tu.str(t)}' this calls is not 'eval'",
            )
        }

        var parts: [*Type]
        slot.parts(t, &parts)
        var fields = slot.fields_of(t)
        var bases  = slot.bases_of(t)
        if parts.size() != bases.size() + fields.size() {
            self._run_early = true
            return self._run_fail(
                at,
                f"a field of '{tu.str(t)}' has a type that is not known here yet",
            )
        }

        for var i: usize = 0; i < bases.size(); ++i {
            var bad        = ""
            var b:  *Decl? = null
            slot.structural(bases[i], &bad, &b, 1)
            if bad.size() > 0 {
                return self._run_fail(
                    at,
                    f"its base '{tu.str(bases[i])}' is no compile-time value: {bad}",
                )
            }
        }

        if !self._run_enter(
            at,
            if (m != &null) => (unwrap!(m) as *Decl) else => unwrap!(tu.record_decl(t)),
            t,
        ) {
            return &null
        }

        self._run_top()->whole = t
        for var i: usize = 0; own != &null && i < own->size(); ++i {
            self._run_top()->args.push((*own)[i])
        }

        var me = RunVar()
        me.t     = t
        me.open  = true
        me.bases = bases.size()
        for var i: usize = 0; m != &null && i < m->params.size(); ++i {
            var *p = m->params[i]
            if !is_null_addr(p) && p->is_self {
                me.d = p
            }
        }

        // a base is built where the body first reads it, or by its own call
        for var i: usize = 0; i < bases.size(); ++i {
            me.parts.push(&null)
        }

        // A field the body never sets keeps its default, and the body may set
        // one element of an array: the defaults come first. One with none is
        // unset, an error only if it stays so.
        for var i: usize = 0; i < fields.size(); ++i {
            me.parts.push(
                self._run_default(at, fields[i], parts[bases.size() + i]),
            )
        }

        self._run_top()->vars.push(me)
        var ok = !self._run_open
            && (m == &null
                || self._run_params(at, unwrap!(m), args) && self._run_body(at, unwrap!(m)))
        var *out? = if ok => (self._run_whole(at, 0)) else => &null
        self._run_leave()
        return out
    }

    /// The object of type `t` built from nothing, as a base no call builds is.
    priv fn _run_plain_ctor(self, at: SourceRange, t: *Type) -> *Type? {
        var none: [*Type?]
        var all:  [*Decl]
        self._run_ready(t)
        self._run_ctors(t, 0, &all)
        if all.size() == 1 {
            return self._run_ctor(
                at,
                t,
                self._run_body_of(cast<Declarations::FunctionDecl>(all[0])),
                &none,
            )
        }

        var tu   = TypeUtil(self.sc)
        var *rd? = tu.record_decl(t)
        var ms   = decl_methods(rd)
        for var i: usize = 0; i < ms.size(); ++i {
            if !is_null_addr(ms[i]) && tu.decl_name(ms[i]) == tu.decl_name(rd) {
                return self._run_fail(
                    at,
                    f"'{tu.str(t)}' has no constructor that takes no arguments",
                )
            }
        }

        return self._run_ctor(at, t, &null, &none)
    }

    /// The default of field `f`, of type `t`; null when it has none here.
    priv fn _run_default(self, at: SourceRange, f: *Declarations::FieldDecl, t: *Type) -> *Type? {
        var held  = self._run_hold()
        var saved = self._vx_enter()
        self._running = true
        var *v? = self._vx_default(f, t)
        v = if (v != &null) => (self._run_fit(at, unwrap!(v), t)) else => &null
        self._vx_leave(&saved)
        self._run_resume(&held, true)
        return v
    }

    /// What stands for a part that is not set yet, in a list whose others are.
    priv fn _run_none(self) -> *Type {
        var none: [*Type]
        return self.sc->types->value_expr(
            ValueOp::Decl,
            TokenKind::TkUnknown,
            &null,
            unsafe &none,
            &null,
        )
    }

    /// `v`, or a part of it, is not set (_run_none).
    priv fn _run_unset(self, v: *Type) -> bool {
        var *e? = dyn_cast<TypeExpr>(v)
        if e == &null || !e->is_value {
            return false
        }

        if e->vop == ValueOp::Decl {
            return e->vdecl == &null
        }

        for var i: usize = 0; e->vop == ValueOp::List && i < e->vops.size(); ++i {
            if self._run_unset(e->vops[i]) {
                return true
            }
        }

        return false
    }

    /// An object of type `t` no part of which was written: an array or a
    /// struct with its defaults, the parts without one not set.
    priv fn _run_blank(self, at: SourceRange, t: *Type?) -> *Type {
        var *c? = canon_unqual(t)
        if c == &null {
            return self._run_none()
        }

        var held = self._run_hold()
        var *z?  = self._vx_zero(c, 0)
        z = if (z != &null) => (self._run_fit(at, unwrap!(z), c)) else => &null
        self._run_resume(&held, true)
        if z != &null {
            return unwrap!(z)
        }

        var slot         = ValueSlot(self.sc)
        var ops: [*Type]
        var *a?          = dyn_cast<FixedArrayType>(c)
        if a != &null && a->has_number() && a->size_bits <= LIST_MAX {
            var *x = self._run_blank(at, a->element)
            for var i: u64 = 0; i < a->size_bits; ++i {
                ops.push(x)
            }

            return slot.list_of(unsafe &ops, unwrap!(c))
        }

        var *rd?         = TypeUtil(self.sc).record_decl(c)
        var all: [*Decl]
        self._run_ctors(unwrap!(c), 0, &all)
        var parts: [*Type]
        if !isa_and_present<Declarations::StructDecl>(rd)
            || all.size() > 0
            || !slot.parts(unwrap!(c), &parts) {
            return self._run_none()
        }

        var fields = slot.fields_of(unwrap!(c))
        for var i: usize = 0; i < fields.size() && i < parts.size(); ++i {
            var *d? = self._run_default(at, fields[i], parts[i])
            ops.push(if (d != &null) => (unwrap!(d)) else => self._run_blank(at, parts[i]))
        }

        return slot.list_of(unsafe &ops, unwrap!(c))
    }

    /// Builds base `k` of open object `ix` of the innermost frame when nothing
    /// has.
    priv fn _run_based(self, at: SourceRange, ix: usize, k: usize) -> bool {
        var *x = &self._run_top()->vars[ix]
        if !x->open || k >= x->bases || x->parts[k] != &null {
            return true
        }

        var *b? = self._run_plain_ctor(at, ValueSlot(self.sc).bases_of(unwrap!(x->t))[k])
        self._run_top()->vars[ix].parts[k] = b
        return b != &null
    }

    /// Open object `ix` of the innermost frame as one value.
    priv fn _run_whole(self, at: SourceRange, ix: usize) -> *Type? {
        for var i: usize = 0; i < self._run_top()->vars[ix].bases; ++i {
            if !self._run_based(at, ix, i) {
                return &null
            }
        }

        var slot         = ValueSlot(self.sc)
        var *x           = &self._run_top()->vars[ix]
        var *t           = unwrap!(x->t)
        var ops: [*Type]
        for var i: usize = 0; i < x->parts.size(); ++i {
            var *p? = x->parts[i]
            if p == &null || self._run_unset(unwrap!(p)) {
                var fields = slot.fields_of(t)
                return self._run_fail(
                    at,
                    f"field '{self.sc->ctx->get_spelling(fields[i - x->bases]->name)}' is not set",
                )
            }

            ops.push(p)
        }

        return slot.list_of(unsafe &ops, t)
    }

    /// # what its calls call

    /// The type of parameter `k` of `c`'s callee, `self` not counted, read
    /// through the arguments of the call; null for a pack or none.
    prot fn _run_param(self, c: *RunCall, k: usize) -> *Type? {
        var *p? = self._run_param_decl(c, k)
        if p == &null || p->is_pack {
            return &null
        }

        return self._run_through(
            self._demand(p->type_, false, unwrap!(c->f)),
            unwrap!(c->f),
            c->inst,
            &c->own,
        )
    }

    priv fn _run_param_decl(self, c: *RunCall, k: usize) -> *Declarations::ParamDecl? {
        var n:  usize = 0
        var *f?       = c->f
        for var i: usize = 0; f != &null && i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if n == k {
                return p
            }

            n += 1
        }

        return &null
    }

    /// Picks the callee of `call` among `cands`, to `c`, with the parameter each
    /// argument from `skip` on fills. The one candidate, or overload
    /// resolution's as CallTyping asks it: `method` and `recv` are its
    /// has_receiver and receiver. False, reported, when it is not known here.
    prot fn _run_select(self,
                        call:   *CallExpr,
                        skip:   usize,
                        cands:  *[*Decl],
                        method: bool,
                        recv:   *Type?,
                        c:      *RunCall) -> bool {
        var named = false
        for var i: usize = skip; i < call->args.size(); ++i {
            named = named || named_call_arg_value(call->args[i]) != &null
        }

        if cands->size() == 1
            && !named
            && isa<Declarations::FunctionDecl>((*cands)[0])
            && !self._run_deduces((*cands)[0], c) {
            c->f = cast<Declarations::FunctionDecl>((*cands)[0])
            for var i: usize = skip; i < call->args.size(); ++i {
                c->at.push(i - skip)
            }

            return true
        }

        var infos: [ArgInfo]
        if !self._run_infos(call, skip, &infos) {
            return false
        }

        var nm = TypeUtil(self.sc).decl_name((*cands)[0])
        return self._run_resolve(
            call->range,
            &infos,
            cands,
            nm,
            method,
            recv,
            c,
        )
    }

    /// Function `f`, called with the generic arguments `c` has so far,
    /// leaves some to its call's arguments.
    prot fn _run_deduces(self, f: *Decl, c: *RunCall) -> bool {
        return decl_generic_params(f).size() > c->own.size()
    }

    /// The arguments of `call` from `skip` on, as overload resolution reads
    /// them, pushed to `infos`. False, reported, when one has no type here.
    priv fn _run_infos(self, call: *CallExpr, skip: usize, infos: *[ArgInfo]) -> bool {
        for var i: usize = skip; i < call->args.size(); ++i {
            var *v? = named_call_arg_value(call->args[i])
            var *x  = if (v != &null) => (unwrap!(v)) else => call->args[i]
            var a   = ArgInfo()
            a.expr  = x
            a.range = x->range
            if v != &null {
                a.name = self.sc->ctx->get_spelling(
                    cast<NamedArgExpr>(call->args[i])->name,
                )
            }

            var *s? = strip_parens(x)
            if isa_and_present<ListLiteralExpr>(s) || isa_and_present<TupleLiteralExpr>(s) {
                // its elements wait for the parameter (list_literal_shape)
                self._run_fail(
                    x->range,
                    "which overload takes this list is not known here",
                )

                return false
            }

            if !literal_shape_of(self.sc->ctx, x, &a) && !literal_expr_shape_of(x, &a) {
                a.ty = self._run_static(x, &null)
                a.cat = if (self._run_placed(x)) => (Expr::ValueCategory::LValue)
                        else => Expr::ValueCategory::RValue
                if a.ty == &null {
                    self._run_fail(
                        x->range,
                        "the type of this argument is not known here",
                    )

                    return false
                }
            }

            infos->push(a.copy())
        }

        return true
    }

    /// Overload resolution of `infos` over `cands`, reporting nothing of its
    /// own (OverloadResolution::resolve), to `c`.
    priv fn _run_resolve(self,
                         at:       SourceRange,
                         infos:    *[ArgInfo],
                         cands:    *[*Decl],
                         const nm: string,
                         method:   bool,
                         recv:     *Type?,
                         c:        *RunCall) -> bool {
        self._run_demand_params(cands)
        if !self._run_step(at, 16 * (cands->size() as u64)) {
            return false
        }

        var conv = Conversion(self.sc)
        var ovl  = OverloadResolution(self.sc, &conv)
        for var i: usize = 0; i < c->own.size(); ++i {
            ovl.explicit_args.push(c->own[i])
        }

        self.sc->diag->push_suppress()
        var r = ovl.resolve(
            unsafe (cands as unsafe *[*Decl]),
            unsafe (infos as unsafe *[ArgInfo]),
            method,
            at,
            nm,
            recv,
        )

        self.sc->diag->pop_suppress()
        if r.outcome != OvlOutcome::Selected || r.decl == &null {
            self._run_fail(at, f"which '{nm}' this calls is not known here")
            return false
        }

        // the deduced ones are named as written ones are: `idz(6)` is
        // `idz<i32>(6)` to the run and to the backend
        if self._run_deduces(unwrap!(r.decl), c) {
            var own: [*Type]
            if !r.ded.bound_args(unwrap!(r.decl), &own) {
                self._run_fail(
                    at,
                    f"the generic arguments of '{nm}' are not known here",
                )

                return false
            }

            c->own = std::move(own)
        }

        c->f = r.decl
        for var i: usize = 0; i < infos->size(); ++i {
            var k = if (i < r.arg_to_param.size()) => (r.arg_to_param[i]) else => ARG_PACK_TAIL
            if k == ARG_PACK_TAIL || k == ARG_C_VARARG {
                self._run_fail(
                    at,
                    f"'{nm}' takes a pack, which has no value here",
                )

                return false
            }

            c->at.push(k)
        }

        return true
    }

    /// The parameter types of each of `cands`, resolved for overload
    /// resolution to read.
    priv fn _run_demand_params(self, cands: *[*Decl]) {
        for var i: usize = 0; i < cands->size(); ++i {
            var *f? = dyn_cast<Declarations::FunctionDecl>((*cands)[i])
            for var k: usize = 0; f != &null && k < f->params.size(); ++k {
                if !is_null_addr(f->params[k]) && !f->params[k]->is_self {
                    self._demand(f->params[k]->type_, false, f)
                }
            }
        }
    }

    /// The instance construction `call` of record `rec` builds in a
    /// computed value when its class is a seed (`Outer<i32>::Gin` through
    /// an instance, `Box` with no list outside its own body): its arguments
    /// inferred as an ordinary construction infers them
    /// (OverloadResolution::infer_construction), else as if its list were
    /// complete. `t` is what the callee's names say (_vx_made); returned
    /// as it is when it is no seed. `bad` as _vx_made's.
    prot fn _vx_inferred(self, call: *CallExpr, rec: *Decl?, t: *Type?, bad: *bool) -> *Type? {
        var *rep? = NameLookup::representative(rec)
        if !GenericArgs::is_record_decl(rep)
            || decl_generic_params(rep).size() == 0
            || decl_is_imported(rep) {
            return t
        }

        var *seed? = t
        if seed == &null && isa_and_present<NamedIdentExpr>(strip_parens(call->callee)) {
            var *id = cast<NamedIdentExpr>(unwrap!(strip_parens(call->callee)))
            if id->has_arg_list() {
                return t
            }

            // an `extend`'s current instance is over the block's parameters,
            // which the bare name alone does not say
            seed = GenericArgs::own_pattern(self.sc, rep)
            var *own? = GenericArgs::own_instance(rep, self._selfs)
            if own != &null {
                return if (canon_unqual(own) != seed) => (own) else => t
            }
        }

        var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(seed))
        if rt == &null {
            return t
        }

        var open = false
        for var i: usize = 0; i < rt->args.size(); ++i {
            open = open || GenericArgs::is_own_param(rt->args[i], rep, i)
        }

        if !open {
            return t
        }

        var all: [*Declarations::FunctionDecl]
        self._vx_ctors(rep, call->args.size(), &all, true)
        var cands: [*Decl]
        for var i: usize = 0; i < all.size(); ++i {
            cands.push(all[i])
        }

        var infos: [ArgInfo]
        if cands.size() == 0 || !self._run_infos(call, 0, &infos) {
            return t
        }

        self._run_demand_params(&cands)
        var conv   = Conversion(self.sc)
        var ovl    = OverloadResolution(self.sc, &conv)
        var listed = false
        self.sc->diag->push_suppress()
        var *made? = ovl.infer_construction(
            unsafe (&cands as unsafe *[*Decl]),
            unsafe (&infos as unsafe *[ArgInfo]),
            unwrap!(seed),
            unwrap!(rep),
            call->range,
            TypeUtil(self.sc).decl_name(rep),
            &listed,
        )

        self.sc->diag->pop_suppress()
        if !listed {
            return made
        }

        var none = FrozenList<ChainType::GenericArg>()
        var *full? = self._vx_written_record(
            rep,
            &none,
            call->callee->range,
            bad,
            true,
        )

        if full == &null || rt->outer == &null {
            return full
        }

        var sd = Substitution(self.sc)
        sd.bind_from_record(rt->outer)
        var *sub? = sd.substitute(full)
        return if (sub != &null) => (sub) else => full
    }

    /// What `call` calls, to `c`. False, reported, when that is not known here.
    priv fn _run_target(self, call: *CallExpr, c: *RunCall) -> bool {
        var tu              = TypeUtil(self.sc)
        var checked         = call->type_ != &null
        var cands:  [*Decl]
        var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(call->callee))
        if ch != &null
            && ch->steps.size() > 0
            && ch->steps.get(ch->steps.size() - 1)->access_kind == ChainExpr::AccessKind::Dot {
            var n    = ch->steps.size() - 1
            var *st  = ch->steps.get(n)
            var *rt? = self._run_path_type(unwrap!(ch), n)
            if st->name == &null || rt == &null {
                self._run_fail(
                    call->range,
                    "the type of the object this is called on is not known here",
                )

                return false
            }

            self._run_ready(unwrap!(rt))
            var nm = self._run_field(st)
            if isa_and_present<Declarations::FunctionDecl>(st->resolved_decl) {
                cands.push(unwrap!(st->resolved_decl))
            } else {
                var imm = self.sc->imm_table()->find_ident(nm.copy())
                if imm != u32::MAX {
                    MemberLookup(self.sc).lookup(
                        rt,
                        DeclName::ident(imm),
                        &cands,
                    )
                }
            }

            // written arguments come first: they decide what is deduced
            if !self._run_own(call, c) {
                return false
            }

            if cands.size() == 0
                || !self._run_bound(call, 0, checked, &cands, true, rt, c)
                || !self._run_home(unwrap!(rt), unwrap!(c->f), c, 0) {
                self._run_fail(
                    call->range,
                    f"no method '{nm}' is computed at compile time on this value",
                )

                return false
            }

            return true
        }

        // `P(1, 2)`; a lowered one names the constructor
        var *f?   = self._vx_callee(call)
        var *rec? = self._vx_record_named(call)
        var *low? = if (f != &null) => (self._vx_ctor_owner(unwrap!(f))) else => &null
        if rec != &null || low != &null {
            var *t? = self._run_checked(call)
            if t == &null && rec != &null {
                var bad = false
                t = self._run_sub(self._vx_made(call, rec, &bad))
                if bad {
                    t = &null
                } else if t == &null {
                    t = ValueSlot(self.sc).record_of(rec)
                }
            } else if t == &null {
                t = ValueSlot(self.sc).record_of(low)
            }

            t = canon_unqual(t)
            if t == &null {
                self._run_fail(
                    call->range,
                    f"the generic arguments of '{tu.decl_name(if (rec != &null) => (rec) else => low)}' are not written out",
                )

                return false
            }

            c->made = t
            c->inst = t
            self._run_ready(unwrap!(t))
            if isa_and_present<Declarations::FunctionDecl>(call->ctor_decl) {
                cands.push(unwrap!(call->ctor_decl))
            } else if low != &null {
                cands.push(unwrap!(f))
            } else {
                self._run_ctors(unwrap!(t), call->args.size(), &cands)
            }

            if cands.size() == 0 {
                self._run_fail(
                    call->range,
                    f"'{tu.str(t)}' has no constructor that takes {call->args.size()} arguments",
                )

                return false
            }

            return self._run_bound(call, 0, checked, &cands, true, t, c)
        }

        if f != &null {
            cands.push(unwrap!(f))
        } else {
            self._run_overloads(call, &cands)
        }

        if cands.size() == 0 {
            self._run_fail(
                call->range,
                "the function this calls is not known here",
            )

            return false
        }

        var qbad   = false
        var *qual? = self._vx_qualifier(call->callee, cands[0], &qbad)
        if qbad || !self._run_own(call, c) {
            self._run_fail(
                call->range,
                "a generic argument of this call's path does not resolve",
            )

            return false
        }

        c->inst = self._run_sub(qual)
        if !checked {
            self._run_adl(call, &cands)
        }

        return self._run_bound(call, 0, checked, &cands, false, c->inst, c)
    }

    /// The explicit generic arguments of `call`, at the running body's own.
    priv fn _run_own(self, call: *CallExpr, c: *RunCall) -> bool {
        var own: [*Type]
        if !self._vx_explicit(call->callee, &own) {
            self._run_fail(
                call->range,
                "a generic argument of this call does not resolve",
            )

            return false
        }

        for var i: usize = 0; i < own.size(); ++i {
            c->own.push(unwrap!(self._run_sub(own[i])))
        }

        return true
    }

    /// _run_select, or what a checked body says: its one candidate, and the
    /// parameters CallExpr::arg_map gives until CallLowering has placed them.
    priv fn _run_bound(self,
                       call:    *CallExpr,
                       skip:    usize,
                       checked: bool,
                       cands:   *[*Decl],
                       method:  bool,
                       recv:    *Type?,
                       c:       *RunCall) -> bool {
        var *f? = if (checked && cands->size() == 1) => (dyn_cast<Declarations::FunctionDecl>(
                      (*cands)[0],
                  ))
                  else => &null
        if f == &null
            || call->arg_map.size() != f->params.size()
            || self._run_deduces(unwrap!(f), c) {
            return self._run_select(call, skip, cands, method, recv, c)
        }

        c->f = f
        for var i: usize = skip; i < call->args.size(); ++i {
            c->at.push(usize::MAX)
        }

        var k: usize = 0
        for var i: usize = 0; i < f->params.size(); ++i {
            if is_null_addr(f->params[i]) || f->params[i]->is_self {
                continue
            }

            var a = *call->arg_map.get(i)
            if a >= (skip as i32) && (a as usize) < call->args.size() {
                c->at[a as usize - skip] = k
            }

            k += 1
        }

        return true
    }

    /// The overload set the callee of `call` names, where more than one
    /// function has the name.
    priv fn _run_overloads(self, call: *CallExpr, out: *[*Decl]) {
        var *e?                  = strip_parens(call->callee)
        var cell: *OverloadCell? = null
        if isa_and_present<NamedIdentExpr>(e) {
            cell = cast<NamedIdentExpr>(unwrap!(e))->candidate_cell
        } else if isa_and_present<ChainExpr>(e) && cast<ChainExpr>(unwrap!(e))->steps.size() > 0 {
            var *ch = cast<ChainExpr>(unwrap!(e))
            cell = ch->steps.get(ch->steps.size() - 1)->candidate_cell
        }

        for var i: usize = 0; cell != &null && i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d != &null {
                out->push(unwrap!(d))
            }
        }
    }

    /// The functions argument-dependent lookup adds to `cands`, as
    /// CallTyping::_call_candidates widens an unqualified call.
    priv fn _run_adl(self, call: *CallExpr, cands: *[*Decl]) {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            strip_parens(call->callee),
        )

        if id == &null {
            return
        }

        var scopes: [*DeclContext]
        var ml                     = MemberLookup(self.sc)
        for var i: usize = 0; i < call->args.size(); ++i {
            var *v? = named_call_arg_value(call->args[i])
            var *x  = if (v != &null) => (unwrap!(v)) else => call->args[i]
            var a   = ArgInfo()
            if literal_shape_of(self.sc->ctx, x, &a) || literal_expr_shape_of(x, &a) {
                continue
            }

            var *t? = self._run_static(x, &null)
            if isa_and_present<RecordType>(t) {
                ml.associated_scopes(unwrap!(t), unsafe &scopes)
            }
        }

        var nm  = self.sc->ctx->get_spelling(id->name)
        var imm = self.sc->imm_table()->find_ident(nm.copy())
        if scopes.size() == 0 || imm == u32::MAX {
            return
        }

        var more: [*Decl]
        ml.adl_candidates(
            unsafe &scopes,
            DeclName::ident(imm),
            nm,
            unsafe (cands as unsafe *[*Decl]),
            unsafe &more,
        )

        for var i: usize = 0; i < more.size(); ++i {
            cands->push(more[i])
        }
    }

    /// The record `f` is declared in, `t` or a base of it, to `c->inst`, and
    /// the bases on the way there to `c->path`. False for another's (an
    /// extension).
    priv fn _run_home(self,
                      t:     *Type,
                      f:     *Declarations::FunctionDecl,
                      c:     *RunCall,
                      depth: u32) -> bool {
        var *body? = self.sc->record_body(t)
        var ms = decl_methods(
            if (body != &null) => (body) else => TypeUtil(self.sc).record_decl(t),
        )

        for var i: usize = 0; i < ms.size(); ++i {
            if !is_null_addr(ms[i])
                && (ms[i] == f
                    || NameLookup::representative(ms[i]) == NameLookup::representative(
                        f,
                    )) {
                c->inst = t
                return true
            }
        }

        var bases = ValueSlot(self.sc).bases_of(t)
        for var i: usize = 0; i < bases.size() && depth < 32; ++i {
            c->path.push(i)
            if self._run_home(bases[i], f, c, depth + 1) {
                return true
            }

            c->path.pop()
        }

        return false
    }

    /// How many methods named `nm` record type `t` and its bases declare.
    priv fn _run_named(self, t: *Type, const nm: string, depth: u32 = 0) -> usize {
        var *body? = self.sc->record_body(t)
        var ms = decl_methods(
            if (body != &null) => (body) else => TypeUtil(self.sc).record_decl(t),
        )

        var n: usize = 0
        for var i: usize = 0; i < ms.size(); ++i {
            if !is_null_addr(ms[i]) && self.sc->ctx->get_spelling(ms[i]->name) == nm {
                n += 1
            }
        }

        var bases = ValueSlot(self.sc).bases_of(t)
        for var i: usize = 0; i < bases.size() && depth < 32; ++i {
            n += self._run_named(bases[i], nm, depth + 1)
        }

        return n
    }

    /// The arguments of `call` from `skip` on at the parameters of `c`, to `out`
    /// by parameter, null for one left to its default. They run in the order
    /// they are written in. `me` is the object the callee writes, null for
    /// none.
    priv fn _run_args(self,
                      call: *CallExpr,
                      skip: usize,
                      c:    *RunCall,
                      me:   *RunPlace?,
                      out:  *[*Type?]) -> bool {
        var n: usize = 0
        while self._run_param_decl(c, n) != &null {
            out->push(&null)
            n += 1
        }

        for var i: usize = skip; i < call->args.size(); ++i {
            var *nv? = named_call_arg_value(call->args[i])
            var *x   = if (nv != &null) => (unwrap!(nv)) else => call->args[i]
            var k    = c->at[i - skip]
            if k >= n || unwrap!(self._run_param_decl(c, k))->is_pack {
                self._run_fail(
                    x->range,
                    "this argument has no parameter that is copied in",
                )

                return false
            }

            var *w? = self._run_param(c, k)
            if w == &null {
                self._run_early = true
                self._run_fail(
                    x->range,
                    "the type of its parameter is not known here yet",
                )

                return false
            }

            var *v? = self._run_arg(x, w)
            if v == &null {
                return false
            }

            // a method of a base hands on the whole object: what it calls there
            // is the derived class's
            var ix = self._run_var(strip_parens(x))
            if ix != usize::MAX
                && self._run_is_self(self._run_top()->vars[ix].d)
                && self._run_top()->whole != &null
                && self._run_top()->whole != canon_unqual(
                    self._run_top()->vars[ix].t,
                ) {
                self._run_fail(
                    x->range,
                    f"'self' is a part of a '{TypeUtil(self.sc).str(self._run_top()->whole)}' here, and no value of its own",
                )

                return false
            }

            (*out)[k] = v
            // a `const` parameter of an object is the object itself: what the
            // callee writes to its own is seen through it
            if me != &null
                && unwrap!(self._run_param_decl(c, k))->is_const
                && !self._run_plain(w)
                && self._run_meets(x, unwrap!(me)) {
                self._run_fail(
                    x->range,
                    "this argument is a part of the object the call writes",
                )

                return false
            }
        }

        return true
    }

    /// Argument `x` at parameter type `w`. Only a literal, and arithmetic over
    /// literals, is typed as the parameter; anything else has its own type and
    /// is converted.
    prot fn _run_arg(self, x: *Expr, w: *Type?) -> *Type? {
        var a   = ArgInfo()
        var *s? = strip_parens(x)
        var *l? = dyn_cast_if_present<ListLiteralExpr>(s)
        var waits = literal_shape_of(self.sc->ctx, x, &a)
            || literal_expr_shape_of(x, &a)
            || l != &null && l->repeat_count == &null
            || isa_and_present<TupleLiteralExpr>(s) && self._run_waits(cast<TupleLiteralExpr>(unwrap!(s)))
        var *v? = self._run_expr(x, if (waits) => (w) else => &null)
        return if (v != &null) => (self._run_fit(x->range, unwrap!(v), w)) else => &null
    }

    /// An element of `t` takes its type from where the tuple stands
    /// (LiteralTyping::is_context_typed).
    priv fn _run_waits(self, t: *TupleLiteralExpr) -> bool {
        for var i: usize = 0; i < t->elements.size(); ++i {
            var a   = ArgInfo()
            var *s? = strip_parens(t->elements[i])
            if literal_shape_of(self.sc->ctx, t->elements[i], &a)
                || isa_and_present<ListLiteralExpr>(s)
                || isa_and_present<TupleLiteralExpr>(s) && self._run_waits(cast<TupleLiteralExpr>(unwrap!(s))) {
                return true
            }
        }

        return false
    }

    /// Place expression `x` and `me` share a part. The elements of one array
    /// are taken to.
    priv fn _run_meets(self, x: *Expr, me: *RunPlace) -> bool {
        var path: [usize]
        var all           = true
        if self._run_lead(x, &path, &all) != me->ix {
            return false
        }

        for var i: usize = 0; i < path.size() && i < me->path.size(); ++i {
            if path[i] != me->path[i] {
                return false
            }
        }

        return true
    }

    /// The variable place expression `x` is in, and the fields that lead to
    /// it up to the first index, to `path`; usize::MAX for no place.
    priv fn _run_lead(self, x: *Expr?, path: *[usize], all: *bool) -> usize {
        var *e? = strip_parens(x)
        var ix  = self._run_var(e)
        if e == &null || ix != usize::MAX || !self._run_placed(e) {
            return self._run_root(ix, path)
        }

        if isa<SubscriptExpr>(e) {
            ix   = self._run_lead(cast<SubscriptExpr>(e)->base, path, all)
            *all = false
            return ix
        }

        var *ch = cast<ChainExpr>(e)
        var *t? = self._run_static(ch->base, &null)
        ix = self._run_lead(ch->base, path, all)
        for var i: usize = 0; *all && i < ch->steps.size() && t != &null; ++i {
            var from = path->size()
            if !self._run_find(unwrap!(t), self._run_field(ch->steps.get(i)), path) {
                break
            }

            for var k: usize = from; k < path->size(); ++k {
                t = self._run_part(t, (*path)[k])
            }
        }

        return ix
    }

    /// What the callee of `c` returns; null for nothing, or not known here.
    priv fn _run_gives(self, c: *RunCall) -> *Type? {
        if c->made != &null {
            return c->made
        }

        var *f = self._run_body_of(unwrap!(c->f))
        return self._run_through(
            self._demand(f->return_type, false, f),
            f,
            c->inst,
            &c->own,
        )
    }

    /// # its types

    /// The type a checked body gives `e`, at the arguments the body runs with;
    /// null for one not checked yet.
    priv fn _run_checked(self, e: *Expr) -> *Type? {
        return if (e->type_ != &null) => (canon_unqual(
                   self._run_sub(ConstEval(self.sc).tu.as_value(e->type_)),
               ))
               else => &null
    }

    /// The type `e0` has where `want` is expected; null when it is not known
    /// here. ExprTyper's rules: a body may be read before it is checked, and
    /// arithmetic wraps at its type.
    prot fn _run_static(self, e0: *Expr?, want: *Type?) -> *Type? {
        var *x? = strip_parens(e0)
        if x == &null || x->is_poisoned() {
            return &null
        }

        var *e = unwrap!(x)
        var ix = self._run_var(e)
        if ix != usize::MAX {
            return canon_unqual(self._run_top()->vars[ix].t)
        }

        var key = e as usize as u64
        var *memo = if (self._run.size() > 0) => (&self._run_top()->types) else => &self._run_types
        var hit = memo->find(key)
        if hit != memo->end() {
            var kept: unsafe *Type = hit->second
            return if (kept == &null) => &null else => unsafe (kept as *Type)
        }

        var *t? = self._run_checked(e)
        if t == &null {
            t = canon_unqual(self._run_typing(e, canon_unqual(want)))
        }

        // null too: a chain of operators asks for each of its sides twice
        var keep: unsafe *Type = &null
        if t != &null {
            keep = unsafe (unwrap!(t) as unsafe *Type)
        }

        memo = if (self._run.size() > 0) => (&self._run_top()->types) else => &self._run_types
        memo->try_emplace(key, keep)
        return t
    }

    priv fn _run_typing(self, e: *Expr, want: *Type?) -> *Type? {
        var tu   = TypeUtil(self.sc)
        var slot = ValueSlot(self.sc)
        if isa<IntegerLiteralExpr>(e) || isa<FloatingLiteralExpr>(e) {
            return self._run_number(e, false, want)
        }

        if isa<BooleanLiteralExpr>(e) {
            return tu.builtin(BuiltinKind::Bool)
        }

        if isa<CharacterLiteralExpr>(e) {
            return tu.builtin(BuiltinKind::Char)
        }

        if isa<StringLiteralExpr>(e) {
            return tu.string_type()
        }

        if isa<SizeOfExpr>(e) || isa<AlignOfExpr>(e) {
            return tu.builtin(BuiltinKind::USize)
        }

        if isa<EvalExpr>(e) {
            return self._run_static(cast<EvalExpr>(e)->operand, want)
        }

        if isa<UnsafeExpr>(e) {
            return self._run_static(cast<UnsafeExpr>(e)->operand, want)
        }

        if isa<ImplicitBoundaryCastExpr>(e) {
            return self._run_type(
                cast<ImplicitBoundaryCastExpr>(e)->target_type,
            )
        }

        if isa<TypeCastExpr>(e) {
            var *to = cast<TypeCastExpr>(e)->target
            return if (is_null_addr(to)) => &null else => self._run_type(to)
        }

        if isa<AssignOperatorExpr>(e) {
            return self._run_static(cast<AssignOperatorExpr>(e)->lhs, &null)
        }

        if isa<IfExpr>(e) || isa<MatchExpr>(e) {
            var arms: [*Expr?]
            value_arms_of(e, &arms)
            return self._run_arms(
                &arms,
                arms.size(),
                self._run_down(&arms, want),
            )
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            var k  = TypeResolution::_vx_op(u->op_token.kind)
            if u->resolved_op != &null {
                return &null
            }

            if k == TokenKind::OpExclaim {
                return tu.builtin(BuiltinKind::Bool)
            }

            if k == TokenKind::OpMinus
                && isa_and_present<IntegerLiteralExpr>(strip_parens(u->operand)) {
                return self._run_number(unwrap!(strip_parens(u->operand)), true, want)
            }

            var ud  = k == TokenKind::OpMinus || k == TokenKind::OpPlus || k == TokenKind::OpTilde
            var *t? = self._run_static(u->operand, if ud => want else => &null)
            return if (ud || k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus) => (t)
                   else => &null
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b = cast<BinaryOperatorExpr>(e)
            var k  = TypeResolution::_vx_op(b->op_token.kind)
            if b->resolved_op != &null || !TypeResolution::_vx_folds(k) {
                return &null
            }

            if ValueSlot::gives_bool(k) {
                return tu.builtin(BuiltinKind::Bool)
            }

            var lw: *Type? = null
            var rw: *Type? = null
            self._run_sides(b->lhs, b->rhs, k, want, &lw, &rw)
            var *lt? = self._run_static(b->lhs, lw)
            return if (TypeResolution::_run_shifts(k)) => (lt)
                   else => self._run_join(lt, self._run_static(b->rhs, rw))
        }

        if isa<SubscriptExpr>(e) {
            var *a? = dyn_cast_if_present<FixedArrayType>(
                self._run_static(cast<SubscriptExpr>(e)->base, &null),
            )

            return if (a != &null) => (a->element) else => &null
        }

        if isa<NamedInitializerExpr>(e) {
            return self._vx_struct_type(cast<NamedInitializerExpr>(e))
        }

        if isa<CallExpr>(e) {
            var *call = cast<CallExpr>(e)
            if lane_query_kind(call) == LaneFormKind::LaneCount {
                return tu.builtin(BuiltinKind::USize)
            }

            var c = RunCall()
            return if (self._run_target(call, &c)) => (self._run_gives(&c)) else => &null
        }

        if isa<NamedIdentExpr>(e) {
            return self._run_decl_type(
                cast<NamedIdentExpr>(e)->resolved_decl,
                &null,
            )
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            return self._run_path_type(ch, ch->steps.size())
        }

        // a list: what is expected, or the one type its elements join to
        var items      = create_empty_frozen_list<*Expr>()
        var times: u64 = 1
        var open       = TokenKind::OpLSquare
        if !self._vx_items(e, &items, &times, &open) || times > LIST_MAX {
            return &null
        }

        var tuple = open == TokenKind::OpLParen
        if want != &null && (if tuple => (tu.is_tuple(want)) else => isa<FixedArrayType>(want)) {
            return want
        }

        var ts: [*Type]
        for var i: usize = 0; i < items.size(); ++i {
            var *t? = self._run_static(items[i], &null)
            if t != &null && !tuple && i > 0 {
                t = self._run_join(ts[0], t)
                ts.clear()
            }

            if t == &null {
                return &null
            }

            ts.push(unwrap!(t))
        }

        if ts.size() == 0 {
            return &null
        }

        return if tuple => (tu.tuple_of(&ts))
               else => self.sc->types->array(
                   ts[0],
                   times * (items.size() as u64),
               )
    }

    /// The type number literal `e`, negated under `neg`, has where `want` is
    /// expected (LiteralTyping::type_int_literal, type_float_literal): its own,
    /// else what is expected of a number, else the first default that holds it.
    priv fn _run_number(self, e: *Expr, neg: bool, want: *Type?) -> *Type? {
        var tu  = TypeUtil(self.sc)
        var wk  = tu.kind_of(want)
        var own = BuiltinKind::COUNT
        // an instance's to say
        if want != &null && want->is_dependent() && isa<GenericParamType>(want) {
            return want
        }

        if isa<FloatingLiteralExpr>(e) {
            var *n = cast<FloatingLiteralExpr>(e)
            if n->is_pinned() {
                own = n->pinned_kind as BuiltinKind
            } else if n->imm == &null {
                return &null
            } else if n->has_suffix() {
                own = float_suffix_kind(n->get_suffix_text())
                if own == BuiltinKind::COUNT {
                    return &null
                }
            } else if tu.is_float(want) {
                return want
            } else {
                own = untyped_float_kind(
                    self.sc->ctx,
                    float_number_text(self.sc->ctx, n),
                )
            }

            return if (own == BuiltinKind::COUNT) => &null else => tu.builtin(own)
        }

        var *n = cast<IntegerLiteralExpr>(e)
        own = int_literal_own(n)
        if own == BuiltinKind::COUNT && (n->imm == &null || n->has_suffix()) {
            return &null
        }

        if own == BuiltinKind::COUNT
            && (tu.is_integer(want)
                || tu.is_float(want)
                || wk == BuiltinKind::Char
                || wk == BuiltinKind::Byte) {
            return want
        }

        if own == BuiltinKind::COUNT && n->foreign != u32::MAX {
            own = n->pinned_kind as BuiltinKind
        }

        if own == BuiltinKind::COUNT {
            own = untyped_int_kind(
                n->get_value_lo(),
                n->get_value_hi(),
                n->is_big(),
                neg,
                unwrap!(tu.builtin(BuiltinKind::USize))->size_bits as usize,
                n->big_bits(),
            )
        }

        return if (own == BuiltinKind::COUNT) => &null else => tu.builtin(own)
    }

    /// What each side of operator `k` is typed against where `want` is
    /// expected (OperatorTyping::type_binary): a literal takes the type of a
    /// side that has one.
    priv fn _run_sides(self,
                       lhs:  *Expr,
                       rhs:  *Expr,
                       k:    TokenKind,
                       want: *Type?,
                       lw:   *(*Type?),
                       rw:   *(*Type?)) {
        var la = ArgInfo()
        var ra = ArgInfo()
        var l  = literal_shape_of(self.sc->ctx, lhs, &la)
        var r  = literal_shape_of(self.sc->ctx, rhs, &ra)
        *lw = &null
        *rw = &null
        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
            return
        }

        if TypeResolution::_run_shifts(k) {
            *lw = want
            if l && !r && want == &null {
                var *c? = self._run_static(rhs, &null)
                *lw = if (TypeUtil(self.sc).is_integer(c)) => (c) else => &null
            }

            return
        }

        var *down? = if (!ValueSlot::gives_bool(k)) => (want) else => &null
        *lw = down
        *rw = down
        if l && !r {
            *lw = self._run_static(rhs, down)
        } else if r && !l {
            *rw = self._run_static(lhs, down)
        } else if l && down == &null {
            var both: [*Expr?]
            both.push(lhs)
            both.push(rhs)
            *lw = self._run_meet(&both)
            *rw = *lw
        } else if !l && down == &null {
            *rw = self._run_static(lhs, &null)
        }
    }

    /// The type number literals `es` take together (literals_kind).
    priv fn _run_meet(self, es: *[*Expr?]) -> *Type? {
        var conv = Conversion(self.sc)
        var ovl  = OverloadResolution(self.sc, &conv)
        var k    = literals_kind(&ovl, es)
        return if (k == BuiltinKind::COUNT) => &null else => TypeUtil(self.sc).builtin(k)
    }

    /// What every arm of an `if` or `match` value is typed against
    /// (ControlTyping::_literal_arms_type); null when each takes the type of
    /// those before it.
    priv fn _run_down(self, arms: *[*Expr?], want: *Type?) -> *Type? {
        return if (want != &null) => (want) else => self._run_meet(arms)
    }

    /// The one type of the first `n` of `arms`, typed against `down`.
    priv fn _run_arms(self, arms: *[*Expr?], n: usize, down: *Type?) -> *Type? {
        var t: *Type? = null
        for var i: usize = 0; i < n; ++i {
            var *a? = self._run_static(
                (*arms)[i],
                if (down != &null) => (down) else => t,
            )

            t = if (i == 0) => (a) else => self._run_join(t, a)
            if t == &null {
                return &null
            }
        }

        return t
    }

    /// The one type operands of types `a` and `b` meet at; null for none.
    priv fn _run_join(self, a: *Type?, b: *Type?) -> *Type? {
        return if (a == &null || b == &null) => &null else => Conversion(self.sc).join(a, b)
    }

    /// The type of what `d` names, read through record `qual`: a constant, an
    /// enum variant or a value parameter.
    priv fn _run_decl_type(self, d: *Decl?, qual: *Type?) -> *Type? {
        if d == &null {
            return &null
        }

        var *gp? = dyn_cast<Declarations::GenericParamDecl>(d)
        if gp != &null {
            return if (gp->owner == &null) => &null
                   else => self._run_sub(
                       self._demand(gp->value_type, false, gp->owner),
                   )
        }

        if isa<Declarations::EnumVariantDecl>(d) {
            var *dc? = d->semantic_dc
            return if (dc != &null) => (ValueSlot(self.sc).record_of(dc->dc_owner)) else => &null
        }

        var init: *Expr? = null
        var ty:   *Type? = null
        if isa<Declarations::VariableDecl>(d) {
            init = cast<Declarations::VariableDecl>(d)->init
            ty   = cast<Declarations::VariableDecl>(d)->type_
        } else if isa<Declarations::FieldDecl>(d) {
            init = cast<Declarations::FieldDecl>(d)->init
            ty   = cast<Declarations::FieldDecl>(d)->type_
        }

        var none: [*Type]
        if ty != &null {
            return self._run_through(
                self._demand(ty, false, d),
                &null,
                qual,
                &none,
            )
        }

        if init == &null || !self._running || !self._run_enter(unwrap!(init)->range, unwrap!(d), qual) {
            return &null
        }

        var *t? = self._run_static(init, &null)
        self._run_leave()
        return t
    }

    /// The type of `ch` up to step `count`: the `::` steps that lead it name a
    /// constant, and the rest are fields.
    priv fn _run_path_type(self, ch: *ChainExpr, count: usize) -> *Type? {
        var at        = self._run_scopes(ch, count)
        var t: *Type? = null
        if at == 0 {
            t = self._run_static(ch->base, &null)
        } else {
            var bad = false
            var *d? = self._run_path_decl(ch, at)
            var *qual? = if (at == ch->steps.size()) => (self._vx_qualifier(
                             ch,
                             d,
                             &bad,
                         ))
                         else => &null
            t = if bad => &null else => self._run_decl_type(d, self._run_sub(qual))
        }

        for var i: usize = at; i < count && t != &null; ++i {
            var path: [usize]
            if ch->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot
                || ch->steps.get(i)->name == &null && !ch->steps.get(i)->is_tuple_index()
                || !self._run_find(unwrap!(canon_unqual(t)), self._run_field(ch->steps.get(i)), &path) {
                return &null
            }

            for var k: usize = 0; k < path.size(); ++k {
                t = self._run_part(t, path[k])
            }
        }

        return canon_unqual(t)
    }

    /// How many of the first `count` steps of `ch` are `::` ones that lead it.
    priv fn _run_scopes(self, ch: *ChainExpr, count: usize) -> usize {
        var at: usize = 0
        while at < count && ch->steps.get(at)->access_kind == ChainExpr::AccessKind::ColonColon {
            at += 1
        }

        return at
    }

    /// What the first `at` steps of `ch`, all `::`, name.
    priv fn _run_path_decl(self, ch: *ChainExpr, at: usize) -> *Decl? {
        var *d? = ch->steps.get(at - 1)->resolved_decl
        return if (d != &null) => (d) else => self._path_decl(ch, at)
    }

    /// # its expressions

    /// The variable of the innermost frame `n` names; usize::MAX for none.
    priv fn _run_var(self, e: *Expr?) -> usize {
        var *n? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(e))
        if n == &null || self._run.size() == 0 {
            return usize::MAX
        }

        var *fr = self._run_top()
        var me = n->resolved_decl == &null
            && self.sc->ctx->unwrap_token(n->name).kind == TokenKind::KwSelf
        for var i: usize = fr->vars.size(); i > 0; --i {
            var *d? = fr->vars[i - 1].d
            if d != &null
                && (d == n->resolved_decl
                    || me
                        && isa<Declarations::ParamDecl>(d)
                        && cast<Declarations::ParamDecl>(d)->is_self) {
                return i - 1
            }
        }

        return usize::MAX
    }

    /// Declares `d` of the innermost frame, again in each turn of a loop.
    priv fn _run_let(self, d: *Decl, t: *Type?, v: *Type?, of: *RunPlace? = null) {
        var x = RunVar()
        x.d = d
        x.t = t
        x.v = v
        if of != &null {
            x.of      = of->ix
            x.of_path = of->path.copy()
        }

        var *fr = self._run_top()
        for var i: usize = 0; i < fr->vars.size(); ++i {
            if fr->vars[i].d == d {
                fr->vars[i] = x
                return
            }
        }

        fr->vars.push(x)
    }

    /// The variable `ix` is, or the one it refers to, that one's part
    /// appended to `path`.
    priv fn _run_root(self, ix: usize, path: *[usize]) -> usize {
        if ix == usize::MAX || self._run_top()->vars[ix].of == usize::MAX {
            return ix
        }

        var *x = &self._run_top()->vars[ix]
        for var i: usize = 0; i < x->of_path.size(); ++i {
            path->push(x->of_path[i])
        }

        return x->of
    }

    /// Operator `k` is a shift: of its left side's type.
    prot static fn _run_shifts(k: TokenKind) -> bool {
        return k == TokenKind::OpLessLess || k == TokenKind::OpGreaterGreater
    }

    /// `e0` in the innermost frame, where `want` is expected.
    prot fn _run_expr(self, e0: *Expr?, want: *Type? = null) -> *Type? {
        var *x? = strip_parens(e0)
        if x == &null || x->is_poisoned() {
            return self._vx_fail(e0, "it does not resolve", true)
        }

        var *e = unwrap!(x)
        if !self._run_step(e->range) {
            return &null
        }

        if self._run_placed(e) {
            var p = RunPlace()
            return if (self._run_place(e, &p)) => (self._run_get(e->range, &p)) else => &null
        }

        if isa<IntegerLiteralExpr>(e) || isa<FloatingLiteralExpr>(e) {
            return self._run_literal(e, false, self._run_static(e, want))
        }

        if isa<EvalExpr>(e) {
            return self._run_expr(cast<EvalExpr>(e)->operand, want)
        }

        if isa<UnsafeExpr>(e) {
            return self._run_expr(cast<UnsafeExpr>(e)->operand, want)
        }

        if isa<ImplicitBoundaryCastExpr>(e) {
            var *c  = cast<ImplicitBoundaryCastExpr>(e)
            var *v? = self._run_expr(c->original)
            var *w? = if (v != &null) => (self._run_type(c->target_type)) else => &null
            return if (w != &null) => (self._run_fit(e->range, unwrap!(v), w)) else => &null
        }

        if isa<IfExpr>(e) || isa<MatchExpr>(e) {
            return self._run_choice(e, want)
        }

        if isa<UnaryOperatorExpr>(e) {
            return self._run_unary(cast<UnaryOperatorExpr>(e), want)
        }

        if isa<BinaryOperatorExpr>(e) {
            return self._run_binary(cast<BinaryOperatorExpr>(e), want)
        }

        if isa<AssignOperatorExpr>(e) {
            return self._run_assign(cast<AssignOperatorExpr>(e))
        }

        if isa<TypeCastExpr>(e) {
            return self._run_cast(cast<TypeCastExpr>(e))
        }

        if isa<SubscriptExpr>(e) {
            var *s = cast<SubscriptExpr>(e)
            if s->resolved_op != &null {
                return self._run_fail(
                    e->range,
                    "a user operator is not computed here",
                )
            }

            var read  = false
            var *got? = self._run_byte(s, &read)
            if read {
                return got
            }

            var *usize_t? = TypeUtil(self.sc).builtin(BuiltinKind::USize)
            var *o?       = self._run_expr(s->base)
            var *i? = if (o != &null) => (self._run_expr(s->index, usize_t)) else => &null
            if i == &null {
                return &null
            }

            if unwrap!(i)->is_dependent() {
                return self._run_unknown(s->index->range, unwrap!(i), "this index has no value")
            }

            var slot = ValueSlot(self.sc)
            var *v?  = slot.element(unwrap!(o), unwrap!(i))
            if v == &null {
                return self._run_fail(
                    e->range,
                    f"this is {slot.why}",
                    slot.miss == SlotMiss::Range,
                )
            }

            return self._run_known(e->range, unwrap!(v))
        }

        if isa<CallExpr>(e) {
            return self._run_invoke(cast<CallExpr>(e))
        }

        if isa<StmtExpr>(e) {
            return self._run_tail(cast<StmtExpr>(e), want)
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            return self._run_chain(ch, ch->steps.size())
        }

        if isa<NamedIdentExpr>(e) {
            return self._run_constant(
                e,
                cast<NamedIdentExpr>(e)->resolved_decl,
                &null,
            )
        }

        var items      = create_empty_frozen_list<*Expr>()
        var times: u64 = 1
        var open       = TokenKind::OpLSquare
        if self._vx_items(e, &items, &times, &open) {
            return self._run_list(
                e,
                items,
                times,
                self._run_static(e, want),
                want,
            )
        }

        // `true`, `'a'`, a string, a size, braces
        var *v? = self._vx_node(e)
        return if (v != &null) => (self._run_value(e->range, unwrap!(v))) else => &null
    }

    /// `({ a; b; (v); })`, what another module's body has in place of a
    /// `match` value or of operands with an order to keep: its statements,
    /// then its last one's value. One that ends in no expression has none,
    /// and null is then no failure.
    priv fn _run_tail(self, se: *StmtExpr, want: *Type?) -> *Type? {
        var n = se->body->body.size()
        var *last? = if (n > 0
                         && !is_null_addr(se->body->body[n - 1])) => (dyn_cast<ExpressionStmt>(
                         se->body->body[n - 1],
                     ))
                     else => &null
        var fl = self._run_block(
            se->body,
            if (last != &null) => (n - 1) else => n,
        )

        if fl == RunFlow::Stop {
            return &null
        }

        if fl != RunFlow::Next {
            return self._run_fail(
                se->range,
                "a jump out of this is not run at compile time",
            )
        }

        return if (last != &null) => (self._run_expr(last->expr, want)) else => &null
    }

    /// Number literal `e`, negated under `neg`, at its type `t`.
    priv fn _run_literal(self, e: *Expr, neg: bool, t: *Type?) -> *Type? {
        var *v? = self._vx_node(e)
        var *n? = dyn_cast_if_present<TypeExpr>(v)
        if n == &null {
            return &null
        }

        if t == &null {
            return self._run_fail(
                e->range,
                "this literal has no type that holds it",
            )
        }

        if neg {
            v = self.sc->types->value_arg(n->vmag != 0 && !n->vneg, n->vmag)
        }

        return self._run_fit(e->range, unwrap!(v), t)
    }

    /// List or tuple literal `e` at its type `t`. Elements take the type of
    /// the list only where that was expected, else each has its own first.
    priv fn _run_list(self,
                      e:     *Expr,
                      items: FrozenList<*Expr>,
                      times: u64,
                      t:     *Type?,
                      want:  *Type?) -> *Type? {
        var slot           = ValueSlot(self.sc)
        var parts: [*Type]
        var n              = times * (items.size() as u64)
        if t == &null || times > LIST_MAX || !slot.parts(unwrap!(t), &parts) || parts.size() as u64 != n {
            return self._run_fail(
                e->range,
                "the type of this list is not known at compile time here",
            )
        }

        var given         = canon_unqual(want) == t || e->type_ != &null
        var ops:  [*Type]
        // `[f(); 3]` calls f three times
        for var k: u64 = 0; k < times; ++k {
            for var i: usize = 0; i < items.size(); ++i {
                var *p = parts[ops.size()]
                var *v? = if given => (self._run_expr(items[i], p)) else => self._run_expr(items[i])
                v = if (v != &null) => (self._run_fit(items[i]->range, unwrap!(v), p)) else => &null
                if v == &null {
                    return &null
                }

                ops.push(v)
            }
        }

        return slot.list_of(unsafe &ops, unwrap!(t))
    }

    /// The value of `d`, what `e` names outside the body, read through record
    /// `qual`.
    priv fn _run_constant(self, e: *Expr, d: *Decl?, qual: *Type?) -> *Type? {
        var *v? = self._run_sub(self._vx_name(e, d, qual))
        if v == &null {
            return &null
        }

        // an integer fold of a float constant's initializer is no value of it
        var *n? = dyn_cast<TypeExpr>(unwrap!(v))
        var *t? = self._run_decl_type(d, qual)
        if n != &null
            && n->is_exact()
            && TypeUtil(self.sc).is_float(t)
            && d != &null
            && !isa<Declarations::GenericParamDecl>(d) {
            var none: [*Type]
            v = self.sc->types->value_expr(
                ValueOp::Decl,
                TokenKind::TkUnknown,
                d,
                unsafe &none,
                qual,
            )
        }

        var *r? = self._run_value(e->range, unwrap!(v))
        return if (r != &null && t != &null) => (self._run_fit(e->range, unwrap!(r), t)) else => r
    }

    /// The value of `if` or `match` expression `e`: the arm taken, at the type
    /// all of them have together.
    priv fn _run_choice(self, e: *Expr, want: *Type?) -> *Type? {
        var arms: [*Expr?]
        value_arms_of(e, &arms)
        var at = usize::MAX
        if isa<MatchExpr>(e) {
            var *n = cast<MatchExpr>(e)
            at = self._run_match(e->range, n->scrutinee, &n->cases)
        } else {
            var *n = cast<IfExpr>(e)
            var c  = self._run_truth(n->condition)
            at = 0
            for var i: usize = 0; c == 0 && i < n->else_ifs.size(); ++i {
                c  = self._run_truth(n->else_ifs.get(i)->condition)
                at = i + 1
            }

            if c == 0 {
                at = arms.size() - 1
            } else if c < 0 {
                at = usize::MAX
            }
        }

        if at == usize::MAX {
            return &null
        }

        if arms[at] == &null {
            return self._run_fail(e->range, "this arm gives no value")
        }

        var *down? = self._run_down(&arms, want)
        var *t?    = self._run_static(e, want)
        if t == &null {
            return self._run_fail(
                e->range,
                "the type its arms have together is not known at compile time here",
            )
        }

        var *v? = self._run_expr(
            arms[at],
            if (down != &null) => (down) else => self._run_arms(&arms, at, &null),
        )

        return if (v != &null) => (self._run_fit(e->range, unwrap!(v), t)) else => &null
    }

    /// `x as T`. The operand is typed against T, a number literal at a `char`
    /// against u32 (CastTyping::type_cast).
    priv fn _run_cast(self, c: *TypeCastExpr) -> *Type? {
        var tu = TypeUtil(self.sc)
        var *t? = if (!is_null_addr(c->target)) => (canon_unqual(
                      peel_ref(self._run_type(c->target)),
                  ))
                  else => &null
        if t == &null || c->resolved_op != &null || c->resolved_ctor != &null {
            return self._run_fail(
                c->range,
                "only a cast to an integer, `byte`, `char` or a float type is computed at compile time here",
            )
        }

        var a = ArgInfo()
        var *w? = if (tu.is_builtin(t, BuiltinKind::Char)
                      && literal_shape_of(self.sc->ctx, c->operand, &a)) => (tu.builtin(
                      BuiltinKind::U32,
                  ))
                  else => t
        var *v? = self._run_expr(c->operand, w)
        var *f? = self._run_static(c->operand, w)
        if v == &null {
            return &null
        }

        if f == t {
            return v
        }

        if t->is_dependent() || f == &null || f->is_dependent() {
            return self._run_unknown(
                c->range,
                if (t->is_dependent()) => (unwrap!(t)) else => if (f != &null) => (unwrap!(f)) else => unwrap!(v),
                "the type of this is not known at compile time here",
            )
        }

        if !self._run_plain(t)
            || !self._run_plain(f)
            || tu.is_bool(t)
            || tu.is_float(f) && !tu.is_float(t) {
            return self._run_unknown(
                c->range,
                unwrap!(v),
                f"a cast of a '{tu.str(f)}' to a '{tu.str(t)}' is not computed at compile time here",
            )
        }

        var ops: [*Type]
        ops.push(v)
        return self._run_known(
            c->range,
            ConstEval(self.sc).value_node(
                ValueOp::Cast,
                TokenKind::TkUnknown,
                &null,
                unsafe &ops,
                t,
            ),
        )
    }

    /// `e` is a variable of the frame, or a field or an element of one.
    priv fn _run_placed(self, e0: *Expr?) -> bool {
        var *e? = strip_parens(e0)
        if e == &null || self._run.size() == 0 {
            return false
        }

        if self._run_var(e) != usize::MAX {
            return true
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            return self._run_reads(ch, ch->steps.size()) && self._run_placed(ch->base)
        }

        if isa<SubscriptExpr>(e) {
            var *s = cast<SubscriptExpr>(e)
            return s->resolved_op == &null
                && self._run_placed(s->base)
                && isa_and_present<FixedArrayType>(
                    self._run_static(s->base, &null),
                )
        }

        return false
    }

    /// The first `count` steps of `ch` are fields.
    priv fn _run_reads(self, ch: *ChainExpr, count: usize) -> bool {
        for var i: usize = 0; i < count; ++i {
            var *st = ch->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::Dot
                || st->name == &null && !st->is_tuple_index()
                || st->generic_args.size() > 0 {
                return false
            }
        }

        return ch->base != &null
    }

    /// The field step `st` names.
    priv fn _run_field(self, st: *ChainExpr::Step) -> string {
        return if (st->is_tuple_index()) => (tuple_field_name(st->index as usize))
               else => self.sc->ctx->get_spelling(unwrap!(st->name)->name)
    }

    /// The parts that lead to field `nm` of an object of type `t`, its bases'
    /// fields included, pushed to `path`. False when it has none.
    priv fn _run_find(self, t: *Type, const nm: string, path: *[usize], depth: u32 = 0) -> bool {
        if depth == 0 {
            self._run_ready(t)
        }

        var slot   = ValueSlot(self.sc)
        var bases  = slot.bases_of(t)
        var fields = slot.fields_of(t)
        for var i: usize = 0; i < fields.size(); ++i {
            if self.sc->ctx->get_spelling(fields[i]->name) == nm {
                path->push(bases.size() + i)
                return true
            }
        }

        for var i: usize = 0; i < bases.size() && depth < 32; ++i {
            var in_base: [usize]
            if self._run_find(bases[i], nm, &in_base, depth + 1) {
                path->push(i)
                for var k: usize = 0; k < in_base.size(); ++k {
                    path->push(in_base[k])
                }

                return true
            }
        }

        return false
    }

    /// The type of part `ix` of aggregate type `t`.
    priv fn _run_part(self, t: *Type?, ix: usize) -> *Type? {
        var *c? = canon_unqual(t)
        var *a? = dyn_cast_if_present<FixedArrayType>(c)
        if a != &null {
            return a->element
        }

        var ps: [*Type]
        if c == &null || !ValueSlot(self.sc).parts(unwrap!(c), &ps) || ix >= ps.size() {
            return &null
        }

        return ps[ix]
    }

    /// Part `ix` of `o`, an object of type `t`; null when there is none to name.
    priv fn _run_child(self, o: *Type, t: *Type?, ix: usize) -> *Type? {
        var slot = ValueSlot(self.sc)
        var *l?  = dyn_cast<TypeExpr>(o)
        if l != &null && l->is_value && l->vop == ValueOp::List {
            return if (ix < l->vops.size()) => (l->vops[ix]) else => &null
        }

        var *c? = canon_unqual(t)
        if c == &null || self._run_unset(o) {
            return &null
        }

        if isa<FixedArrayType>(c) {
            return slot.element(o, self.sc->types->value_arg(false, ix as u64))
        }

        var bases  = slot.bases_of(unwrap!(c)).size()
        var fields = slot.fields_of(unwrap!(c))
        return if (ix < bases || ix - bases >= fields.size()) => &null
               else => slot.member(
                   o,
                   self.sc->ctx->get_spelling(fields[ix - bases]->name),
               )
    }

    /// `ch` up to step `count`, which no variable of the frame is: fields of a
    /// constant or of a value that has no name.
    priv fn _run_chain(self, ch: *ChainExpr, count: usize) -> *Type? {
        var at        = self._run_scopes(ch, count)
        var t: *Type? = null
        var o: *Type? = null
        if at == 0 {
            t = self._run_static(ch->base, &null)
            o = self._run_expr(ch->base)
        } else {
            var bad = false
            var *d? = self._run_path_decl(ch, at)
            var *qual? = if (at == ch->steps.size()) => (self._vx_qualifier(
                             ch,
                             d,
                             &bad,
                         ))
                         else => &null
            if bad {
                return self._run_fail(
                    ch->range,
                    "a generic argument of this name's path does not resolve",
                )
            }

            qual = self._run_sub(qual)
            t    = self._run_decl_type(d, qual)
            o    = self._run_constant(ch, d, qual)
        }

        for var i: usize = at; i < count && o != &null; ++i {
            var path: [usize]
            var nm = if (ch->steps.get(i)->name != &null
                         || ch->steps.get(i)->is_tuple_index()) => (self._run_field(
                         ch->steps.get(i),
                     ))
                     else => ""
            if ch->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot
                || t == &null
                || !self._run_find(unwrap!(canon_unqual(t)), nm, &path) {
                return self._run_unknown(
                    ch->range,
                    unwrap!(o),
                    f"the value before '.{nm}' has no such field",
                )
            }

            for var k: usize = 0; k < path.size() && o != &null; ++k {
                var *was = unwrap!(o)
                o = self._run_child(was, t, path[k])
                t = self._run_part(t, path[k])
                if o == &null {
                    return self._run_unknown(
                        ch->range,
                        was,
                        "this object is not written out",
                    )
                }
            }
        }

        return o
    }

    /// `v` as a bool: 1, 0, or -1 when it has no value here.
    priv fn _run_bool(self, at: SourceRange, v: *Type) -> i32 {
        var slot = ValueSlot(self.sc)
        var *b?  = slot.typed(v, unwrap!(ConstEval(self.sc).tu.builtin(BuiltinKind::Bool)))
        if b == &null {
            self._run_fail(at, f"this is {slot.why}")
            return -1
        }

        var *e? = dyn_cast<TypeExpr>(unwrap!(b))
        var *s? = if (e != &null) => (e->scalar()) else => &null
        if s == &null {
            self._run_unknown(at, unwrap!(b), "this has no value at compile time")
            return -1
        }

        return if (s->vmag != 0) => 1 else => 0
    }

    priv fn _run_truth(self, e: *Expr) -> i32 {
        var *v? = self._run_expr(e)
        return if (v != &null) => (self._run_bool(e->range, unwrap!(v))) else => -1
    }

    priv fn _run_unary(self, u: *UnaryOperatorExpr, want: *Type?) -> *Type? {
        var tu = TypeUtil(self.sc)
        var k  = TypeResolution::_vx_op(u->op_token.kind)
        if u->resolved_op == &null && (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus) {
            var p = RunPlace()
            if !self._run_place(u->operand, &p) {
                return &null
            }

            var *ty?  = canon_unqual(p.t)
            var *was? = self._run_get(u->range, &p)
            var *now? = if (was != &null) => (self._run_combine(
                            u->range,
                            if (k == TokenKind::OpPlusPlus) => (TokenKind::OpPlus)
                            else => TokenKind::OpMinus,
                            unwrap!(was),
                            ty,
                            self.sc->types->value_arg(false, 1),
                            ty,
                        ))
                        else => &null
            if now == &null || self._run_store(u->range, &p, unwrap!(now)) == &null {
                return &null
            }

            return if (u->is_prefix()) => (now) else => was
        }

        if !u->is_prefix()
            || u->resolved_op != &null
            || k != TokenKind::OpMinus
                && k != TokenKind::OpPlus
                && k != TokenKind::OpTilde
                && k != TokenKind::OpExclaim {
            return self._run_fail(
                u->range,
                f"'{self.sc->ctx->get_spelling(u->op_token)}' is not computed at compile time here",
            )
        }

        if k == TokenKind::OpExclaim {
            var c = self._run_truth(u->operand)
            return if (c < 0) => &null
                   else => ConstEval(self.sc).scalar_node(
                       BuiltinKind::Bool,
                       if (c == 0) => (1 as u64) else => (0 as u64),
                   )
        }

        var *ty?  = self._run_static(u, want)
        var *lit? = strip_parens(u->operand)
        if k == TokenKind::OpMinus && isa_and_present<IntegerLiteralExpr>(lit) {
            return self._run_literal(unwrap!(lit), true, ty)
        }

        var *x? = self._run_expr(u->operand, want)
        if x == &null {
            return &null
        }

        if ty == &null || ty->is_dependent() || !tu.is_integer(ty) && !tu.is_float(ty) {
            return self._run_unknown(
                u->range,
                if (ty != &null) => (unwrap!(ty)) else => unwrap!(x),
                f"'{self.sc->ctx->get_spelling(u->op_token)}' of a '{tu.str(ty)}' is not computed at compile time here",
            )
        }

        if k == TokenKind::OpPlus {
            return x
        }

        if unwrap!(x)->is_dependent() && tu.is_integer(ty) && tu.int_bits(ty) > 64 {
            return self._run_unknown(u->range, unwrap!(x), "this has no value yet")
        }

        var ops: [*Type]
        ops.push(x)
        return self._run_known(
            u->range,
            ValueSlot(self.sc).arith(ValueOp::Unary, k, unsafe &ops, ty),
        )
    }

    priv fn _run_binary(self, b: *BinaryOperatorExpr, want: *Type?) -> *Type? {
        var k = TypeResolution::_vx_op(b->op_token.kind)
        if b->resolved_op != &null || !TypeResolution::_vx_folds(k) {
            return self._run_fail(
                b->range,
                f"'{self.sc->ctx->get_spelling(b->op_token)}' is not computed at compile time here",
            )
        }

        // The right side of `&&` and `||` is not reached once the left decides.
        if k == TokenKind::OpAmpAmp || k == TokenKind::OpPipePipe {
            var c = self._run_truth(b->lhs)
            if c >= 0 && (c == 1) == (k == TokenKind::OpAmpAmp) {
                c = self._run_truth(b->rhs)
            }

            return if (c < 0) => &null
                   else => ConstEval(self.sc).scalar_node(
                       BuiltinKind::Bool,
                       c as u64,
                   )
        }

        var lw: *Type? = null
        var rw: *Type? = null
        self._run_sides(b->lhs, b->rhs, k, want, &lw, &rw)
        var *l? = self._run_expr(b->lhs, lw)
        var *r? = if (l != &null) => (self._run_expr(b->rhs, rw)) else => &null
        return if (r != &null) => (self._run_combine(
                   b->range,
                   k,
                   unwrap!(l),
                   self._run_static(b->lhs, lw),
                   unwrap!(r),
                   self._run_static(b->rhs, rw),
               ))
               else => &null
    }

    /// `l` `k` `r`, of types `lt` and `rt`: computed at the type they meet at,
    /// a shift at its left side's, as the run time does.
    priv fn _run_combine(self,
                         at: SourceRange,
                         k:  TokenKind,
                         l0: *Type,
                         lt: *Type?,
                         r0: *Type,
                         rt: *Type?) -> *Type? {
        var slot = ValueSlot(self.sc)
        var tu   = TypeUtil(self.sc)
        // a variant is its name here, one name for one value
        var *le? = dyn_cast<TypeExpr>(l0)
        var *re? = dyn_cast<TypeExpr>(r0)
        var same = k == TokenKind::OpEqualEqual || k == TokenKind::OpExclaimEqual
        if same
            && le != &null
            && re != &null
            && isa_and_present<Declarations::EnumVariantDecl>(le->vdecl)
            && isa_and_present<Declarations::EnumVariantDecl>(re->vdecl) {
            return ConstEval(self.sc).scalar_node(
                BuiltinKind::Bool,
                if ((l0 == r0) == (k == TokenKind::OpEqualEqual)) => (1 as u64) else => (0 as u64),
            )
        }

        var shift = TypeResolution::_run_shifts(k)
        var truth = ValueSlot::gives_bool(k)
        var *ty?  = if shift => lt else => self._run_join(lt, rt)
        if lt == &null || rt == &null || ty == &null {
            return self._run_fail(
                at,
                if (lt == &null
                    || rt == &null) => "the type of an operand is not known at compile time here"
                else => "the operands have no common type",
            )
        }

        // the instance says what the operator is, and whether it has a value
        var open = l0->is_dependent() || r0->is_dependent()
        if ty->is_dependent() || rt->is_dependent() || open && !self._run_plain(ty) {
            self._run_open = !self._run_bad
            return &null
        }

        var number = tu.is_integer(ty) || tu.is_float(ty)
        if !self._run_plain(ty)
            || !truth && !number
            || shift && (!tu.is_integer(ty) || !tu.is_integer(rt)) {
            return self._run_fail(
                at,
                f"this operator on a '{tu.str(ty)}' is not computed at compile time here",
            )
        }

        var *l?        = self._run_fit(at, l0, ty)
        var r:  *Type? = r0
        if l == &null {
            return &null
        }

        if !shift {
            r = self._run_fit(at, r0, ty)
        }

        if r == &null {
            return &null
        }

        // one that may have no value is the instance's even where nothing
        // reads its result
        var *by? = dyn_cast<TypeExpr>(unwrap!(r))
        var divide = tu.is_integer(ty) && (k == TokenKind::OpSlash || k == TokenKind::OpPercent)
        if open
            && (divide && (by == &null || !by->is_exact() || by->vmag == 0)
                || !truth && tu.is_integer(ty) && tu.int_bits(ty) > 64) {
            self._run_open = !self._run_bad
            return &null
        }

        var *at_t? = ty
        if truth {
            at_t = &null
        }

        var ops: [*Type]
        ops.push(unwrap!(l))
        ops.push(unwrap!(r))
        return self._run_known(
            at,
            slot.arith(ValueOp::Binary, k, unsafe &ops, at_t),
        )
    }

    priv fn _run_assign(self, a: *AssignOperatorExpr) -> *Type? {
        if a->resolved_op != &null {
            return self._run_fail(
                a->range,
                "a user operator is not computed here",
            )
        }

        // the place first, its index included
        var base = OperatorFacts::compound_base(a->op_token.kind)
        var p    = RunPlace()
        if !self._run_place(a->lhs, &p) {
            return &null
        }

        var *t? = canon_unqual(p.t)
        if base == TokenKind::TkUnknown {
            var *v? = self._run_expr(a->rhs, t)
            return if (v != &null) => (self._run_store(a->range, &p, unwrap!(v))) else => &null
        }

        // The right side is converted to the left's type; a shift's count
        // keeps its own.
        var shift = TypeResolution::_run_shifts(base)
        var *rw?  = t
        if shift && TypeUtil(self.sc).is_builtin(t, BuiltinKind::Byte) {
            rw = &null
        }

        var *l? = self._run_get(a->range, &p)
        var *r? = if (l != &null) => (self._run_expr(a->rhs, rw)) else => &null
        if r == &null {
            return &null
        }

        if !shift && self._run_plain(t) {
            r = self._run_fit(a->range, unwrap!(r), t)
        }

        var *v? = if (r != &null) => (self._run_combine(
                      a->range,
                      base,
                      unwrap!(l),
                      t,
                      unwrap!(r),
                      if shift => (self._run_static(a->rhs, rw)) else => t,
                  ))
                  else => &null

        return if (v != &null) => (self._run_store(a->range, &p, unwrap!(v))) else => &null
    }

    /// Where `e0` is in the innermost frame, to `p`; false, reported, when an
    /// assignment there means nothing at compile time.
    priv fn _run_place(self, e0: *Expr, p: *RunPlace) -> bool {
        var *e? = strip_parens(e0)
        var ix  = self._run_var(e)
        if ix != usize::MAX {
            p->t  = self._run_top()->vars[ix].t
            p->ix = self._run_root(ix, &p->path)
            return true
        }

        if !self._run_placed(e) {
            self._run_fail(
                e0->range,
                "only a variable of this body and its parts are assigned at compile time",
            )

            return false
        }

        if isa_and_present<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(unwrap!(e))
            return self._run_fields(ch, ch->steps.size(), p)
        }

        var *s = cast<SubscriptExpr>(unwrap!(e))
        if !self._run_place(s->base, p) {
            return false
        }

        var tu  = TypeUtil(self.sc)
        var *i? = self._run_expr(s->index, tu.builtin(BuiltinKind::USize))
        if i == &null {
            return false
        }

        var *n? = dyn_cast<TypeExpr>(unwrap!(i))
        if n == &null || !n->is_exact() {
            self._run_unknown(s->index->range, unwrap!(i), "this index has no value")
            return false
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(p->t))
        // An index past a known length reads or writes nothing in any
        // evaluator.
        if a != &null && a->has_number() && (n->vneg || n->vmag >= (a->size_bits as u64)) {
            self._run_fail(
                s->range,
                f"element {tu.str(i)} of a '{tu.str(p->t)}' is not there",
                true,
            )

            return false
        }

        if a == &null || !a->has_number() {
            self._run_unknown(
                s->range,
                if (a != &null) => (unwrap!(a) as *Type) else => unwrap!(i),
                f"element {tu.str(i)} of a '{tu.str(p->t)}' is not there",
            )

            return false
        }

        p->path.push(n->vmag as usize)
        p->t = a->element
        return true
    }

    /// _run_place of `ch` up to step `count`.
    priv fn _run_fields(self, ch: *ChainExpr, count: usize, p: *RunPlace) -> bool {
        if ch->base == &null || !self._run_place(unwrap!(ch->base), p) {
            return false
        }

        for var i: usize = 0; i < count; ++i {
            var nm            = self._run_field(ch->steps.get(i))
            var path: [usize]
            if p->t == &null || !self._run_find(unwrap!(canon_unqual(p->t)), nm, &path) {
                self._run_fail(
                    ch->range,
                    f"'{TypeUtil(self.sc).str(p->t)}' has no field '{nm}'",
                )

                return false
            }

            self._run_down_to(p, &path)
        }

        return true
    }

    /// `p` at part `path` of what is there.
    priv fn _run_down_to(self, p: *RunPlace, path: *[usize]) {
        for var k: usize = 0; k < path->size(); ++k {
            p->path.push((*path)[k])
            p->t = self._run_part(p->t, (*path)[k])
        }
    }

    /// The value at `p`.
    priv fn _run_get(self, at: SourceRange, p: *RunPlace) -> *Type? {
        if self._run_top()->vars[p->ix].open && p->path.size() == 0 {
            return self._run_whole(at, p->ix)
        }

        if p->path.size() > 0 && !self._run_based(at, p->ix, p->path[0]) {
            return &null
        }

        var *x   = &self._run_top()->vars[p->ix]
        var from = if (x->open) => (1 as usize) else => (0 as usize)
        var *o?  = if (x->open) => (x->parts[p->path[0]]) else => x->v
        var *t? = if (x->open) => (self._run_part(x->t, p->path[0])) else => x->t
        for var k: usize = from; k < p->path.size() && o != &null && !self._run_unset_here(o); ++k {
            var *was = unwrap!(o)
            o = self._run_child(was, t, p->path[k])
            t = self._run_part(t, p->path[k])
            if o == &null {
                return self._run_unknown(
                    at,
                    was,
                    "this object is not written out",
                )
            }
        }

        if o == &null || self._run_unset(unwrap!(o)) {
            return self._run_fail(at, "this is read before it is set")
        }

        return o
    }

    /// `o` itself is not set (_run_none).
    priv fn _run_unset_here(self, o: *Type?) -> bool {
        return o == self._run_none()
    }

    /// Writes `v0` to `p`, at its type; what is there then.
    priv fn _run_store(self, at: SourceRange, p: *RunPlace, v0: *Type) -> *Type? {
        var *v? = self._run_fit(at, v0, p->t)
        if v == &null {
            return &null
        }

        if p->path.size() > 0 && !self._run_based(at, p->ix, p->path[0]) {
            return &null
        }

        var *x    = &self._run_top()->vars[p->ix]
        var ix    = p->ix
        var whole = p->path.size() == 0
        if !x->open {
            var *n? = self._run_with(at, x->v, x->t, &p->path, 0, unwrap!(v))
            self._run_top()->vars[ix].v = n
            return if (n != &null) => (v) else => &null
        }

        if !whole {
            var *n? = self._run_with(
                at,
                x->parts[p->path[0]],
                self._run_part(x->t, p->path[0]),
                &p->path,
                1,
                unwrap!(v),
            )

            self._run_top()->vars[ix].parts[p->path[0]] = n
            return if (n != &null) => (v) else => &null
        }

        // `self = other`
        var *l? = dyn_cast<TypeExpr>(unwrap!(v))
        if l == &null || l->vop != ValueOp::List || l->vops.size() != x->parts.size() {
            return self._run_unknown(at, unwrap!(v), "this object is not written out")
        }

        for var i: usize = 0; i < l->vops.size(); ++i {
            self._run_top()->vars[ix].parts[i] = l->vops[i]
        }

        return v
    }

    /// `o0`, of type `t`, with `v` at part `path[k]`, part `path[k + 1]` of that,
    /// and so on.
    priv fn _run_with(self,
                      at:   SourceRange,
                      o0:   *Type?,
                      t:    *Type?,
                      path: *[usize],
                      k:    usize,
                      v:    *Type) -> *Type? {
        if k == path->size() {
            return v
        }

        var *o = if (o0 == &null || self._run_unset_here(o0)) => (self._run_blank(at, t))
                 else => unwrap!(o0)
        if self._run_unset_here(o) {
            return self._run_fail(at, "a part of this is set before it is")
        }

        var *l? = dyn_cast<TypeExpr>(o)
        if l == &null
            || l->vop != ValueOp::List
            || l->vty == &null
            || (*path)[k] >= l->vops.size() {
            return self._run_unknown(at, o, "this object is not written out")
        }

        // shortcut: a write copies the list it is in, and the copy is kept for
        // the build; a list that is written in place until the body ends lifts it
        if !self._run_step(at, l->vops.size() as u64 / 8) {
            return &null
        }

        var *n? = self._run_with(
            at,
            l->vops[(*path)[k]],
            self._run_part(t, (*path)[k]),
            path,
            k + 1,
            v,
        )

        if n == &null {
            return &null
        }

        var ops: [*Type]
        for var i: usize = 0; i < l->vops.size(); ++i {
            ops.push(if (i == (*path)[k]) => (unwrap!(n)) else => l->vops[i])
        }

        return ValueSlot(self.sc).list_of(unsafe &ops, unwrap!(l->vty))
    }

    /// What call `call` of the running body gives; null, with nothing reported,
    /// for a call that returns nothing.
    priv fn _run_invoke(self, call: *CallExpr) -> *Type? {
        if lane_query_kind(call) == LaneFormKind::LaneCount {
            return self._run_sub(self._vx_node(call))
        }

        var read  = false
        var *got? = self._run_reader(call, &read)
        if read {
            return got
        }

        // a string another module lowered
        var *low? = self._vx_callee(call)
        var *str? = if (low != &null) => (self._vx_lowered_string(call, unwrap!(low))) else => &null
        if str != &null {
            return str
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(call->callee))
        var done = false
        var *b? = if (ch != &null && ch->steps.size() > 0) => (self._run_base(
                        call,
                        unwrap!(ch),
                        &done,
                    ))
                    else => &null
        if done {
            return b
        }

        var c = RunCall()
        if !self._run_target(call, &c) {
            return &null
        }

        if ch != &null
            && ch->steps.size() > 0
            && ch->steps.get(ch->steps.size() - 1)->access_kind == ChainExpr::AccessKind::Dot {
            return self._run_method(call, unwrap!(ch), &c)
        }

        var args: [*Type?]
        if !self._run_args(call, 0, &c, &null, &args) {
            return &null
        }

        return if (c.made != &null) => (self._run_ctor(
                   call->range,
                   unwrap!(c.made),
                   self._run_body_of(unwrap!(c.f)),
                   &args,
                   &c.own,
               ))
               else => self._run_fn(
                   call->range,
                   unwrap!(c.f),
                   c.inst,
                   &c.own,
                   &args,
                   &null,
                   &null,
               )
    }

    /// `o.m(args)`: `o` is found first, the arguments run, and the method runs
    /// on what is in `o` then; what it leaves in `self` is written back there.
    priv fn _run_method(self, call: *CallExpr, ch: *ChainExpr, c: *RunCall) -> *Type? {
        var n             = ch->steps.size() - 1
        var placed        = self._run_reads(ch, n) && self._run_placed(ch->base)
        var *rt?          = self._run_path_type(ch, n)
        var *f            = self._run_body_of(unwrap!(c->f))
        var p             = RunPlace()
        var o:     *Type? = null
        if placed {
            if !self._run_fields(ch, n, &p) {
                return &null
            }
        } else {
            o = self._run_chain(ch, n)
            if o == &null {
                return &null
            }
        }

        var me    = RunVar()
        var has   = false
        var holds = false    // the method may write its object
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && f->params[i]->is_self {
                me.d  = f->params[i]
                has   = true
                holds = !f->is_const() && !f->params[i]->is_const
            }
        }

        // `self.m()` in a base's method: a class derived from it may override m
        var *top  = self._run_top()
        var whole = rt
        var own = placed
            && p.path.size() == 0
            && top->vars[p.ix].d != &null
            && self._run_is_self(top->vars[p.ix].d)
        if own && top->whole != &null && top->whole != rt {
            var nm = self._run_field(ch->steps.get(n))
            if self._run_named(unwrap!(top->whole), nm) > self._run_named(unwrap!(rt), nm) {
                return self._run_fail(
                    call->range,
                    f"'{TypeUtil(self.sc).str(top->whole)}' has a '{nm}' of its own, and which one this calls is not computed at compile time here",
                )
            }

            whole = top->whole
        }

        self._run_down_to(&p, &c->path)
        var args:   [*Type?]
        var writes: *RunPlace? = null
        if placed && holds {
            writes = &p
        }

        if !self._run_args(call, 0, c, writes, &args) {
            return &null
        }

        if !has {
            return self._run_fn(
                call->range,
                f,
                c->inst,
                &c->own,
                &args,
                &null,
                &null,
            )
        }

        if placed {
            me.v = self._run_get(call->range, &p)
        } else {
            var *t? = rt
            for var i: usize = 0; i < c->path.size() && o != &null; ++i {
                o = self._run_child(unwrap!(o), t, c->path[i])
                t = self._run_part(t, c->path[i])
            }

            me.v = o
        }

        if me.v == &null {
            return self._run_fail(call->range, "this object is not written out")
        }

        me.t = c->inst
        var *was? = me.v
        var *r? = self._run_fn(
            call->range,
            f,
            c->inst,
            &c->own,
            &args,
            &me,
            whole,
        )

        if self._run_bad || self._run_open {
            return &null
        }

        if placed
            && me.v != was
            && me.v != &null
            && self._run_store(call->range, &p, unwrap!(me.v)) == &null {
            return &null
        }

        return r
    }

    /// `call` is `recv.name()` with no arguments, and the method is callable
    /// from eval (IsEvalCallable): its receiver chain, else null.
    priv fn _run_string_call(self, call: *CallExpr, const name: string) -> *ChainExpr? {
        var *ch? = dyn_cast_if_present<ChainExpr>(strip_parens(call->callee))
        if ch == &null || ch->steps.size() == 0 || call->args.size() != 0 {
            return &null
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        if st->access_kind != ChainExpr::AccessKind::Dot
            || st->name == &null
            || st->generic_args.size() > 0
            || self.sc->ctx->get_spelling(unwrap!(st->name)->name) != name {
            return &null
        }

        var *f? = self._vx_callee(call)
        if f == &null || !f->is_eval_callable() {
            return &null
        }

        return ch
    }

    /// The string `recv` of `recv.name()` is, a literal's bytes
    /// (ValueOp::Str). Null, with the walk stopped, when it has none here.
    priv fn _run_string(self, call: *CallExpr, ch: *ChainExpr) -> *TypeExpr? {
        var n         = ch->steps.size() - 1
        var o: *Type? = null
        if self._run_reads(ch, n) && self._run_placed(ch->base) {
            var p = RunPlace()
            if !self._run_fields(ch, n, &p) {
                return &null
            }

            o = self._run_get(call->range, &p)
        } else {
            o = self._run_chain(ch, n)
        }

        if o == &null {
            return &null
        }

        var *s? = dyn_cast<TypeExpr>(unwrap!(o))
        if s == &null || !s->is_value || s->vop != ValueOp::Str {
            self._run_unknown(
                call->range,
                unwrap!(o),
                "this string has no value at compile time",
            )

            return &null
        }

        return s
    }

    /// `s.size()` and `s.is_empty()` of a string the walk holds, read off
    /// its bytes. `read` is false for any other call.
    priv fn _run_reader(self, call: *CallExpr, read: *bool) -> *Type? {
        *read = false
        var *ch?   = self._run_string_call(call, "size")
        var counts = ch != &null
        if ch == &null {
            ch = self._run_string_call(call, "is_empty")
        }

        if ch == &null {
            return &null
        }

        *read = true
        var *s? = self._run_string(call, unwrap!(ch))
        if s == &null {
            return &null
        }

        if counts {
            return self._run_fit(
                call->range,
                self.sc->types->value_arg(false, unwrap!(s)->vmag),
                TypeUtil(self.sc).builtin(BuiltinKind::USize),
            )
        }

        return ConstEval(self.sc).scalar_node(
            BuiltinKind::Bool,
            if (unwrap!(s)->vmag == (0 as u64)) => (1 as u64) else => (0 as u64),
        )
    }

    /// `s.data()[i]`: a byte of a string the walk holds. The pointer
    /// `data()` returns is never a value here (TypeResolution has no
    /// addresses), so the subscript is read as one step. `read` is false
    /// for any other subscript.
    priv fn _run_byte(self, e: *SubscriptExpr, read: *bool) -> *Type? {
        *read = false
        var *c? = dyn_cast_if_present<CallExpr>(strip_parens(e->base))
        if c == &null {
            return &null
        }

        var *ch? = self._run_string_call(unwrap!(c), "data")
        if ch == &null {
            return &null
        }

        *read = true
        var *s? = self._run_string(unwrap!(c), unwrap!(ch))
        if s == &null {
            return &null
        }

        var tu  = TypeUtil(self.sc)
        var *i? = self._run_expr(e->index, tu.builtin(BuiltinKind::USize))
        if i == &null {
            return &null
        }

        var *n? = dyn_cast<TypeExpr>(unwrap!(i))
        if unwrap!(i)->is_dependent() || n == &null || !n->is_exact() {
            return self._run_unknown(
                e->index->range,
                unwrap!(i),
                "this index has no value",
            )
        }

        // a compile-time string carries its NUL after its length
        if n->vneg || n->vmag > unwrap!(s)->vmag {
            return self._run_fail(
                e->range,
                f"byte {tu.str(i)} of a string of {unwrap!(s)->vmag} bytes is not there",
                true,
            )
        }

        var octet: u8 = 0
        if n->vmag < unwrap!(s)->vmag {
            octet = unwrap!(s)->vbytes[n->vmag as usize]
        }

        return self._run_fit(
            e->range,
            self.sc->types->value_arg(false, octet),
            tu.builtin(BuiltinKind::U8),
        )
    }

    priv fn _run_is_self(self, d: *Decl?) -> bool {
        return isa_and_present<Declarations::ParamDecl>(d) && cast<Declarations::ParamDecl>(unwrap!(d))->is_self
    }

    /// `Base::Base(self, ...)` and `C::C(self, ...)` in a constructor: the base,
    /// or the whole object, built by that call; `done` when `call` is one.
    priv fn _run_base(self, call: *CallExpr, ch: *ChainExpr, done: *bool) -> *Type? {
        for var i: usize = 0; i < ch->steps.size(); ++i {
            if ch->steps.get(i)->access_kind != ChainExpr::AccessKind::ColonColon
                || ch->steps.get(i)->name == &null {
                return &null
            }
        }

        var ix = if (call->args.size() > 0) => (self._run_var(call->args[0])) else => usize::MAX
        if ix == usize::MAX || !self._run_top()->vars[ix].open {
            return &null
        }

        var tu    = TypeUtil(self.sc)
        var nm    = self._run_field(ch->steps.get(ch->steps.size() - 1))
        var *t    = unwrap!(self._run_top()->vars[ix].t)
        var bases = ValueSlot(self.sc).bases_of(t)
        var at    = usize::MAX
        for var i: usize = 0; i < bases.size(); ++i {
            if tu.decl_name(tu.record_decl(bases[i])) == nm {
                at = i
            }
        }

        if at == usize::MAX && tu.decl_name(tu.record_decl(t)) != nm {
            return &null
        }

        *done = true
        if at != usize::MAX && self._run_top()->vars[ix].parts[at] != &null {
            return self._run_fail(
                call->range,
                f"base '{nm}' is read or built before this call",
            )
        }

        var *made          = if (at == usize::MAX) => t else => bases[at]
        var c              = RunCall()
        var cands: [*Decl]
        c.made = made
        c.inst = made
        self._run_ready(made)
        var checked = call->type_ != &null
        var *f? = if (isa_and_present<Declarations::FunctionDecl>(
                      call->ctor_decl,
                  )) => (call->ctor_decl)
                  else => if checked => (ch->steps.get(ch->steps.size() - 1)->resolved_decl)
                          else => &null
        if isa_and_present<Declarations::FunctionDecl>(f) {
            cands.push(unwrap!(f))
        } else {
            self._run_ctors(made, call->args.size() - 1, &cands)
        }

        if cands.size() == 0 {
            return self._run_fail(
                call->range,
                f"'{nm}' has no constructor that takes {call->args.size() - 1} arguments",
            )
        }

        var p = RunPlace()
        p.ix = ix
        if at != usize::MAX {
            p.path.push(at)
        }

        var args: [*Type?]
        if !self._run_bound(call, 1, checked, &cands, true, made, &c)
            || !self._run_args(call, 1, &c, &p, &args) {
            return &null
        }

        var *o? = self._run_ctor(
            call->range,
            made,
            self._run_body_of(unwrap!(c.f)),
            &args,
            &c.own,
        )

        if o == &null {
            return &null
        }

        if at != usize::MAX {
            self._run_top()->vars[ix].parts[at] = o
            return o
        }

        var *l = cast<TypeExpr>(unwrap!(o))
        for var i: usize = 0; i < l->vops.size(); ++i {
            self._run_top()->vars[ix].parts[i] = l->vops[i]
        }

        return o
    }

    /// The arm of `cases` `scrutinee` takes; usize::MAX, reported, for none.
    priv fn _run_match(self,
                       at:        SourceRange,
                       scrutinee: *Expr?,
                       cases:     *FrozenList<MatchCase>) -> usize {
        var *v? = self._run_expr(scrutinee)
        var *t? = self._run_static(scrutinee, &null)
        if v == &null {
            return usize::MAX
        }

        var rest = usize::MAX
        for var i: usize = 0; i < cases->size(); ++i {
            var *c = cases->get(i)
            if c->is_default {
                rest = i
                continue
            }

            var hit: i32 = 0
            for var k: usize = 0; k < c->patterns.size() && hit == 0; ++k {
                hit = self._run_matches(c->patterns[k], unwrap!(v), t)
            }

            if hit == 1 && c->guard != &null {
                hit = self._run_truth(unwrap!(c->guard))
            }

            if hit < 0 {
                return usize::MAX
            }

            if hit == 1 {
                return i
            }
        }

        if rest == usize::MAX {
            self._run_fail(at, "no arm takes this value")
        }

        return rest
    }

    /// Pattern `p` takes `v`, of type `t`: 1, 0, or -1 when that is
    /// not known here.
    priv fn _run_matches(self, p: *AstPattern, v: *Type, t: *Type?) -> i32 {
        if isa<WildcardPattern>(p) {
            return 1
        }

        if isa<AlternationPattern>(p) {
            var *a       = cast<AlternationPattern>(p)
            var hit: i32 = 0
            for var i: usize = 0; i < a->alternatives.size() && hit == 0; ++i {
                hit = self._run_matches(a->alternatives[i], v, t)
            }

            return hit
        }

        if isa<RangePattern>(p) {
            var *r       = cast<RangePattern>(p)
            var hit: i32 = 1
            if r->lo != &null {
                hit = self._run_holds(p->range, TokenKind::OpGreaterEqual, v, t, unwrap!(r->lo))
            }

            if hit == 1 && r->hi != &null {
                hit = self._run_holds(
                    p->range,
                    if (r->is_inclusive) => (TokenKind::OpLessEqual) else => TokenKind::OpLess,
                    v,
                    t,
                    unwrap!(r->hi),
                )
            }

            return hit
        }

        var *e? = dyn_cast<TypeExpr>(v)
        if isa<ConstructorPattern>(p) {
            var *c = cast<ConstructorPattern>(p)
            if c->is_dotted
                && c->subpatterns.size() == 0
                && e != &null
                && isa_and_present<Declarations::EnumVariantDecl>(e->vdecl) {
                return if (TypeUtil(self.sc).decl_name(e->vdecl) == self.sc->ctx->get_spelling(
                           c->dotted_name,
                       )) => 1
                       else => 0
            }

            if c->head != &null && c->subpatterns.size() == 0 {
                return self._run_holds(p->range, TokenKind::OpEqualEqual, v, t, unwrap!(c->head))
            }
        }

        if isa<UnresolvedConstructorPattern>(p) {
            var *c = cast<UnresolvedConstructorPattern>(p)
            if c->head != &null && c->subpatterns.size() == 0 {
                return self._run_holds(p->range, TokenKind::OpEqualEqual, v, t, unwrap!(c->head))
            }
        }

        if isa<LiteralPattern>(p) {
            return self._run_holds(
                p->range,
                TokenKind::OpEqualEqual,
                v,
                t,
                cast<LiteralPattern>(p)->value,
            )
        }

        self._run_unknown(
            p->range,
            v,
            "this pattern is not decided at compile time here",
        )

        return -1
    }

    /// `v`, of type `t`, `k` `e`: 1, 0 or -1 as _run_bool.
    priv fn _run_holds(self, at: SourceRange, k: TokenKind, v: *Type, t: *Type?, e: *Expr) -> i32 {
        var *r? = self._run_expr(e, t)
        var *b? = if (r != &null) => (self._run_combine(
                      at,
                      k,
                      v,
                      t,
                      unwrap!(r),
                      self._run_static(e, t),
                  ))
                  else => &null
        return if (b != &null) => (self._run_bool(at, unwrap!(b))) else => -1
    }

    /// # its statements

    /// The child of `c` that is label RunFrame::to or a block with it in;
    /// usize::MAX when it is elsewhere.
    priv fn _run_label(self, c: *CompoundStmt) -> usize {
        for var i: usize = 0; i < c->body.size(); ++i {
            var *s = c->body[i]
            if is_null_addr(s) {
                continue
            }

            if isa<LabelIntrinsicStmt>(s)
                && self.sc->ctx->get_spelling(
                    cast<LabelIntrinsicStmt>(s)->name,
                ) == self._run_top()->to {
                return i
            }

            if isa<CompoundStmt>(s) && self._run_label(cast<CompoundStmt>(s)) != usize::MAX {
                return i
            }
        }

        return usize::MAX
    }

    /// The types the running bodies declare, as `d` sees them: they are in no
    /// table. The innermost body sees its own, and what is declared inside a
    /// body (a local struct, its methods) those of every body around it.
    prot fn _run_ltypes(self, d: *Decl) {
        var n               = self._run.size()
        var owners: [*Decl]
        var inside          = NameLookup::scope_owners(d->semantic_dc, &owners)
        if n == 0 || !inside && self._run[n - 1].d != d {
            return
        }

        self.ltypes.clear()
        for var i: usize = if inside => 0 else => n - 1; i < n; ++i {
            for var k: usize = 0; k < self._run[i].ltypes.size(); ++k {
                self.ltypes.push(self._run[i].ltypes[k].copy())
            }
        }
    }

    /// Runs the statements of `c`, the first `count` of them, in a scope of
    /// its own.
    priv fn _run_block(self, c: *CompoundStmt, count: usize = usize::MAX) -> RunFlow {
        self._run_top()->ltypes.push(LocalScope())
        var fl = self._run_stmts(c, count)
        self._run_top()->ltypes.pop()
        return fl
    }

    priv fn _run_stmts(self, c: *CompoundStmt, count: usize) -> RunFlow {
        var i = if (self._run_seek) => (self._run_label(c)) else => 0
        while i < c->body.size() && i < count {
            var *s = c->body[i]
            if is_null_addr(s) {
                i += 1
                continue
            }

            var fl = self._run_stmt(s)
            if fl == RunFlow::Jump {
                i = self._run_label(c)
                if i != usize::MAX {
                    continue
                }
            }

            if fl != RunFlow::Next {
                return fl
            }

            i += 1
        }

        return RunFlow::Next
    }

    priv fn _run_stmt(self, s: *Stmt) -> RunFlow {
        if isa<CompoundStmt>(s) {
            return self._run_block(cast<CompoundStmt>(s))
        }

        if isa<LabelIntrinsicStmt>(s) {
            self._run_seek = false
            return RunFlow::Next
        }

        if !self._run_step(s->range) {
            return RunFlow::Stop
        }

        if isa<ExpressionStmt>(s) {
            self._run_expr(cast<ExpressionStmt>(s)->expr)
            return if (self._run_bad || self._run_open) => RunFlow::Stop else => RunFlow::Next
        }

        if isa<DeclStmt>(s) {
            return self._run_decl(s, cast<DeclStmt>(s)->decl)
        }

        if isa<ReturnStmt>(s) {
            var *r = cast<ReturnStmt>(s)
            if r->value == &null {
                return RunFlow::Return
            }

            var *v? = self._run_expr(r->value, self._run_top()->ret)
            return if (v != &null && self._run_returns(s->range, unwrap!(v))) => RunFlow::Return
                   else => RunFlow::Stop
        }

        if isa<ConditionalStmt>(s) {
            var *c = cast<ConditionalStmt>(s)
            var on: i32 =      if (c->eval_taken == EvalTaken::Then) => 1
                          else if (c->eval_taken == EvalTaken::Else) => 0
                          else => self._run_truth(c->cond)
            if on == 1 {
                return self._run_block(c->then_)
            }

            return if (on < 0) => RunFlow::Stop
                   else if (c->else_ == &null) => RunFlow::Next
                   else => self._run_stmt(unwrap!(c->else_))
        }

        if isa<LabeledStmt>(s) {
            var *l = cast<LabeledStmt>(s)
            return self._run_loop(
                l->inner,
                self.sc->ctx->get_spelling(l->label),
            )
        }

        if isa<BreakStmt>(s) {
            var *b = cast<BreakStmt>(s)
            self._run_top()->to = if (b->has_label) => (self.sc->ctx->get_spelling(
                                      b->label,
                                  ))
                                  else => ""
            return RunFlow::Break
        }

        if isa<ContinueStmt>(s) {
            var *b = cast<ContinueStmt>(s)
            self._run_top()->to = if (b->has_label) => (self.sc->ctx->get_spelling(
                                      b->label,
                                  ))
                                  else => ""
            return RunFlow::Continue
        }

        if isa<JumpIntrinsicStmt>(s) {
            return self._run_jump(cast<JumpIntrinsicStmt>(s)->target)
        }

        if isa<SwitchDispatchStmt>(s) {
            return self._run_dispatch(cast<SwitchDispatchStmt>(s))
        }

        if isa<MatchStmt>(s) {
            var *n = cast<MatchStmt>(s)
            var at = self._run_match(s->range, n->scrutinee, &n->cases)
            if at == usize::MAX {
                return RunFlow::Stop
            }

            var *c = n->cases.get(at)
            if c->body != &null {
                return self._run_block(unwrap!(c->body))
            }

            self._run_expr(c->expression)
            return if (self._run_bad || self._run_open) => RunFlow::Stop else => RunFlow::Next
        }

        if isa<UnsafeBlockStmt>(s) {
            return self._run_block(cast<UnsafeBlockStmt>(s)->body)
        }

        if isa<RuntimeAssertStmt>(s) || isa<StaticAssertStmt>(s) {
            var *c = if (isa<RuntimeAssertStmt>(s)) => (cast<RuntimeAssertStmt>(
                         s,
                     )->condition)
                     else => cast<StaticAssertStmt>(s)->condition
            var on = self._run_truth(c)
            if on == 0 {
                self._run_fail(s->range, "this assertion fails", true)
            }

            return if (on == 1) => RunFlow::Next else => RunFlow::Stop
        }

        if isa<PanicStmt>(s) {
            self._run_fail(s->range, "a panic is reached", true)
            return RunFlow::Stop
        }

        return self._run_loop(s, "")
    }

    priv fn _run_jump(self, target: Token) -> RunFlow {
        self._run_top()->to = self.sc->ctx->get_spelling(target)
        self._run_seek      = true
        return RunFlow::Jump
    }

    priv fn _run_dispatch(self, n: *SwitchDispatchStmt) -> RunFlow {
        var *v? = self._run_expr(n->value)
        var *t? = self._run_static(n->value, &null)
        if v == &null {
            return RunFlow::Stop
        }

        for var i: usize = 0; i < n->cases.size(); ++i {
            var *c = n->cases.get(i)
            if c->lo == &null {
                continue
            }

            var one = c->hi == &null
            var hit = self._run_holds(
                n->range,
                if one => (TokenKind::OpEqualEqual) else => TokenKind::OpGreaterEqual,
                unwrap!(v),
                t,
                unwrap!(c->lo),
            )

            if hit == 1 && !one {
                hit = self._run_holds(
                    n->range,
                    TokenKind::OpLessEqual,
                    unwrap!(v),
                    t,
                    unwrap!(c->hi),
                )
            }

            if hit < 0 {
                return RunFlow::Stop
            }

            if hit == 1 {
                return self._run_jump(c->target)
            }
        }

        return if (n->default_stmt != &null) => (self._run_stmt(unwrap!(n->default_stmt)))
               else => self._run_jump(n->default_target)
    }

    priv fn _run_decl(self, s: *Stmt, d: *Decl) -> RunFlow {
        // a type the body declares: what is below it names it
        var imm = self._local_type_imm(d)
        var *fr = self._run_top()
        if imm != u32::MAX && fr->ltypes.size() > 0 {
            fr->ltypes[fr->ltypes.size() - 1].declare(imm, d)
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            return if (self._run_type(
                       cast<Declarations::TypeAliasDecl>(d)->aliased,
                   ) != &null) => RunFlow::Next
                   else => RunFlow::Stop
        }

        if isa<Declarations::StructDecl>(d)
            || isa<Declarations::ClassDecl>(d)
            || isa<Declarations::EnumDecl>(d) {
            return RunFlow::Next
        }

        var *vd? = dyn_cast<Declarations::VariableDecl>(d)
        if vd == &null || vd->is_thread || vd->storage == Declarations::StorageClass::Static {
            self._run_fail(
                s->range,
                "this declaration is not run at compile time",
            )

            return RunFlow::Stop
        }

        // A lowered body's reference local is the place it names: a copy of
        // what is there would miss the stores made through either.
        var *vt? = if (vd->type_ != &null) => (unwrap!(vd->type_)->canonical) else => &null
        var lref = isa_and_present<CXXLValueRefType>(vt)
        if (vd->place_ref || lref) && self._run_placed(vd->init) {
            var p = RunPlace()
            if !self._run_place(unwrap!(vd->init), &p) {
                return RunFlow::Stop
            }

            self._run_let(d, p.t, &null, &p)
            return RunFlow::Next
        }

        var *t? = if (vd->type_ != &null) => (canon_unqual(
                      peel_ref(self._run_type(vd->type_)),
                  ))
                  else => &null
        if vd->type_ != &null && t == &null {
            return RunFlow::Stop
        }

        if vd->init == &null {
            // one with no default is set before it is read
            var *z? = self._vx_zero(t, 0)
            if z != &null {
                z = self._run_fit(s->range, unwrap!(z), t)
            }

            self._run_let(d, t, z)
            return if (self._run_bad || self._run_open) => RunFlow::Stop else => RunFlow::Next
        }

        if t == &null {
            t = self._run_static(vd->init, &null)
        }

        var *v? = self._run_expr(
            vd->init,
            if (vd->type_ != &null) => (t) else => &null,
        )

        if v == &null {
            return RunFlow::Stop
        }

        if t == &null {
            self._run_fail(
                s->range,
                "the type of this variable is not known at compile time here",
            )

            return RunFlow::Stop
        }

        v = self._run_fit(s->range, unwrap!(v), t)
        if v == &null {
            return RunFlow::Stop
        }

        self._run_let(d, t, v)
        return RunFlow::Next
    }

    /// One turn of the loop labelled `own`: true when it goes on, else `fl` is
    /// how the loop ends.
    priv fn _run_turn(self, body: *CompoundStmt, const own: string, fl: *RunFlow) -> bool {
        *fl = self._run_block(body)
        var mine = self._run_top()->to.size() == 0 || self._run_top()->to == own
        if *fl == RunFlow::Continue && mine {
            *fl = RunFlow::Next
        } else if *fl == RunFlow::Break && mine {
            *fl = RunFlow::Next
            return false
        }

        return *fl == RunFlow::Next
    }

    priv fn _run_loop(self, s: *Stmt, const own: string) -> RunFlow {
        var fl = RunFlow::Next
        if isa<WhileLoopStmt>(s) || isa<LoopStmt>(s) {
            var *w? = dyn_cast<WhileLoopStmt>(s)
            var *b = if (w != &null) => (w->body) else => cast<LoopStmt>(s)->body
            while true {
                var on: i32 = if (w != &null) => (self._run_truth(w->cond)) else => 1
                if on != 1 {
                    return if (on == 0) => RunFlow::Next else => RunFlow::Stop
                }

                if !self._run_step(s->range) {
                    return RunFlow::Stop
                }

                if !self._run_turn(b, own, &fl) {
                    return fl
                }
            }
        }

        if isa<IndexedForStmt>(s) {
            var *f = cast<IndexedForStmt>(s)
            if f->init != &null {
                fl = self._run_stmt(unwrap!(f->init))
                if fl != RunFlow::Next {
                    return fl
                }
            }

            while true {
                var on = self._run_truth(f->cond)
                if on != 1 {
                    return if (on == 0) => RunFlow::Next else => RunFlow::Stop
                }

                if !self._run_turn(f->body, own, &fl) {
                    return fl
                }

                self._run_expr(f->update)
                if self._run_bad || self._run_open {
                    return RunFlow::Stop
                }
            }
        }

        if isa<RangedForStmt>(s) {
            return self._run_each(cast<RangedForStmt>(s), own)
        }

        self._run_fail(s->range, "this statement is not run at compile time")
        return RunFlow::Stop
    }

    /// `for x in a..b` and `for x in array`.
    priv fn _run_each(self, n: *RangedForStmt, const own: string) -> RunFlow {
        var fl = RunFlow::Next
        if n->bindings.size() != 1 || !n->bindings.get(0)->shorthand.empty() {
            self._run_fail(
                n->range,
                "this loop's binding is not run at compile time",
            )

            return RunFlow::Stop
        }

        var *b = n->bindings.get(0)
        var t: *Type? = if (b->type_ != &null) => (self._run_type(b->type_)) else => &null
        if b->type_ != &null && t == &null {
            return RunFlow::Stop
        }

        var *it? = strip_parens(n->iterable)
        var *r?  = dyn_cast_if_present<RangeExpr>(it)
        if r == &null {
            return self._run_walk(n, t, own)
        }

        if r->begin == &null || r->end == &null {
            self._run_fail(n->range, "this range has no end")
            return RunFlow::Stop
        }

        var lw: *Type? = null
        var rw: *Type? = null
        self._run_sides(
            unwrap!(r->begin),
            unwrap!(r->end),
            TokenKind::OpLess,
            &null,
            &lw,
            &rw,
        )

        var *lo? = self._run_expr(r->begin, lw)
        var *hi? = if (lo != &null) => (self._run_expr(r->end, rw)) else => &null
        if hi == &null {
            return RunFlow::Stop
        }

        var *et? = self._run_join(
            self._run_static(r->begin, lw),
            self._run_static(r->end, rw),
        )

        if !TypeUtil(self.sc).is_integer(et) {
            self._run_unknown(
                n->range,
                if (et != &null) => (unwrap!(et)) else => unwrap!(lo),
                "only a range of integers is walked at compile time",
            )

            return RunFlow::Stop
        }

        var *at = unwrap!(lo)
        while true {
            var *c? = self._run_combine(
                n->range,
                if (r->is_inclusive) => (TokenKind::OpLessEqual) else => TokenKind::OpLess,
                at,
                et,
                unwrap!(hi),
                et,
            )

            var on = if (c != &null) => (self._run_bool(n->range, unwrap!(c))) else => -1
            if on != 1 {
                return if (on == 0) => RunFlow::Next else => RunFlow::Stop
            }

            if !self._run_binds(n, t, et, at) {
                return RunFlow::Stop
            }

            // `0..=255` of a u8 ends at its last value, not past it
            if !self._run_turn(n->body, own, &fl) || at == unwrap!(hi) {
                return fl
            }

            var *next? = self._run_combine(
                n->range,
                TokenKind::OpPlus,
                at,
                et,
                self.sc->types->value_arg(false, 1),
                et,
            )

            if next == &null {
                return RunFlow::Stop
            }

            at = unwrap!(next)
        }
    }

    /// Starts a turn of `n` with its binder, of written type `t` or else `et`,
    /// at `v`.
    priv fn _run_binds(self, n: *RangedForStmt, t: *Type?, et: *Type?, v: *Type) -> bool {
        var *b  = n->bindings.get(0)
        var *w? = if (t != &null) => (t) else => et
        var *x? = self._run_fit(n->range, v, w)
        if x == &null || !self._run_step(n->range) {
            return false
        }

        if b->decl != &null {
            self._run_let(unwrap!(b->decl), w, x)
        }

        return true
    }

    /// `for x in array`, the binder of written type `t`. An array that is a
    /// place is read there each turn: the body may write what is next.
    priv fn _run_walk(self, n: *RangedForStmt, t: *Type?, const own: string) -> RunFlow {
        var fl            = RunFlow::Next
        var p             = RunPlace()
        var v:     *Type? = null
        var placed        = self._run_placed(n->iterable)
        var *at?          = self._run_static(n->iterable, &null)
        var *a?           = dyn_cast_if_present<FixedArrayType>(at)
        if a == &null || !a->has_number() {
            self._run_unknown(
                n->range,
                if (at != &null) => (unwrap!(at)) else => self._run_none(),
                "only a range and an array are walked at compile time",
            )

            return RunFlow::Stop
        }

        if placed {
            if !self._run_place(unwrap!(n->iterable), &p) {
                return RunFlow::Stop
            }
        } else {
            v = self._run_expr(n->iterable)
            if v == &null {
                return RunFlow::Stop
            }
        }

        for var i: usize = 0; i < (a->size_bits as usize); ++i {
            var x: *Type? = null
            if placed {
                var *was? = p.t
                p.path.push(i)
                p.t = a->element
                x   = self._run_get(n->range, &p)
                p.path.pop()
                p.t = was
            } else {
                x = self._run_child(unwrap!(v), at, i)
            }

            if x == &null {
                self._run_fail(n->range, "this array is not written out")
                return RunFlow::Stop
            }

            if !self._run_binds(n, t, a->element, unwrap!(x)) {
                return RunFlow::Stop
            }

            if !self._run_turn(n->body, own, &fl) {
                return fl
            }
        }

        return RunFlow::Next
    }
}

/// Sema's ValueOracle: each constructor call in a generic value argument is
/// run by a walk of its own (TypeResolution::build_value), whatever phase
/// asks. One per Sema, bound to its SemaContext, which holds it as
/// `value_oracle`.
pub class ValueBuilding derives ValueOracle {
    priv var _sc: *SemaContext? = null

    pub fn ValueBuilding(self) { }

    pub fn bind(self, sc: *SemaContext) {
        self._sc = sc
    }

    pub override fn laid_out(self, t: *Type) -> bool {
        return TypeResolution(unwrap!(self._sc)).laid_out(t)
    }

    pub override fn length(self, e: *Expr, out: *u64) -> bool {
        return TypeResolution(unwrap!(self._sc)).length_of(e, out)
    }

    pub override fn integer(self, e: *Expr, neg: *bool, mag: *u64, out: *BuiltValue) -> bool {
        return TypeResolution(unwrap!(self._sc)).integer_of(e, neg, mag, out)
    }

    pub override fn is_length(self, e: *Expr, extent: *Type) -> bool {
        return TypeResolution(unwrap!(self._sc)).is_length(e, extent)
    }

    pub override fn build(self, v: *TypeExpr, out: *BuiltValue) -> *Type? {
        var *sc = unwrap!(self._sc)
        var key = v as usize as u64
        var hit = sc->built_values.find(key)
        if hit != sc->built_values.end() {
            return unsafe (hit->second as *Type)
        }

        var miss = sc->unbuilt_values.find(key)
        if miss != sc->unbuilt_values.end() {
            var *m = &sc->unbuilt_why[miss->second as usize]
            out->at    = m->at
            out->why   = m->why.copy()
            out->wrong = m->wrong
            return &null
        }

        for var i: usize = 0; i < sc->building_values.size(); ++i {
            if sc->building_values[i] == v {
                out->why = "it needs its own value"
                return &null
            }
        }

        // A value asked for while another runs has the whole budget, and the
        // outer one pays nothing for it: what is left there, or that it ran
        // before, must not decide whether either has a value.
        var steps = self.steps
        self.steps = 0
        sc->building_values.push(v)
        var *r? = TypeResolution(sc).build_value(v, out)
        sc->building_values.pop()
        self.steps = steps
        if r != &null {
            sc->built_values.try_emplace(
                key,
                unsafe (unwrap!(r) as unsafe *Type),
            )
        } else if !out->depends && !out->early && sc->building_values.size() == 0 {
            // only the outermost: the depth a nested one has left, and the
            // values that run around it, are the outer call's
            var m = BuiltValue()
            m.at    = out->at
            m.why   = out->why.copy()
            m.wrong = out->wrong
            sc->unbuilt_values.try_emplace(key, sc->unbuilt_why.size() as u64)
            sc->unbuilt_why.push(m)
        }

        return r
    }
}
