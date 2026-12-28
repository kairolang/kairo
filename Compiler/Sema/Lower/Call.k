/// --- The Kairo Project ---------------------------- Sema/Lower/Call.k --- ///
///
/// Every call becomes one positional argument list in parameter
/// order: named arguments placed, defaults filled, packs gathered.
///
///   \detail
///     X placed every argument (`CallExpr::arg_map`, parallel to the callee's
///     parameters, `self` in slot 0) and this pass makes the tree say so:
///
///       f(b: g(), a: h())      ({ var t0 = g(); var t1 = h(); f(t1, t0); })
///       f(1)                   f(1, __kairo_default_f_b())
///       print("a", "b", end: ' ')
///                              print(["a", "b"], ' ', __kairo_default_print_spacing())
///       v.push(x)              untouched (arg_map [self, 0])
///
///   \par Defaults are nullary thunks
///     A parameter's default becomes `fn __kairo_default_<fn>_<param>() -> P
///     { return <default> }`, carrying the callee's generic parameters
///     (dependent defaults are template bodies). Beside a free function it is
///     a free function; for a method, a static member of the same type, so a
///     private static is reachable; for an extension member, a member of the
///     same extension. A default cannot read a parameter or `self` (StmtTyping,
///     SC106E), which is what makes it nullary.
///
///     One thunk per ENTITY and parameter index, not per declaration: defaults
///     accumulate across a redecl chain (RedeclMerge admits one per index), so
///     the thunk is minted from whichever link wrote it and stamped on that
///     index's ParamDecl in every link. It is spliced beside the link that
///     wrote the default. A default is never written on an out-of-line
///     definition (RedeclMerge, R056E), so every method thunk splices beside
///     its in-class declaration. Minted on first need: a call above
///     its callee in the file mints it early, and the callee's own visit
///     splices it.
///
///     The default expression is MOVED into the thunk (`default_val` is null
///     afterwards): one node, one parent. Every later reader goes through
///     `default_thunk` or TypeUtil::param_default. Nothing re-types it per
///     instance (Compiler/Spec/Generics.md#decisions): a generic thunk is one C++ template like the
///     body it came from.
///
///     An imported C++ default (`has_default`, no expression) has no thunk:
///     a trailing one is omitted and clang applies it, the one headroom this
///     layer gives clang, on purpose. One before a passed slot cannot be
///     omitted: it is passed the constant clang folded it to
///     (ParamDecl::cxx_default); X rejects the call when it did not fold
///     (SC107E).
///
///   \par Order
///     Explicit arguments evaluate left to right as written; defaults after
///     every explicit argument, in parameter order. SequenceLowering (next)
///     orders impure operands left to right as they sit in the rebuilt list,
///     so this pass binds explicit arguments to locals, in SOURCE order,
///     exactly when the rebuilt list would put an impure one after another
///     impure or state-reading one written later (or a state-reading one
///     after an impure one written later: `f(b: setg(), a: g)` must read
///     `g` after setg() wrote it), or either after a thunk call. Every impure
///     or state-reading argument is bound then; bound, they are names (pure,
///     state free), and what remains for SequenceLowering is the thunk calls,
///     which are already in parameter order. "Reads state" and the binding
///     are SeqPlan's, the ones SequenceLowering uses (SeqPlan::reads_state,
///     SeqPlan::hoist_value): a place or a value whose type cannot be copied
///     is borrowed, never copied. A call whose result is a reference, or
///     one C++ decides per instance, is not wrapped: those keep C++'s
///     order, the same documented hole SequenceLowering has.
///
///     A local another argument writes by name (an assignment, `++`, a
///     move, a method that changes it) reads state for the rest, so
///     `f(b: ({ x = 5; 2; }), a: x)` reads 5 (SeqPlan::beside).
///
///   \par Packs
///     A pack is a `Slice<E>` by value. Its contiguous run of arguments
///     becomes a ListLiteralExpr of that type, FullExpr storage, slice ctor
///     bound; ListLiteralLowering gives it its array. The array lives to the
///     end of the full-expression; a callee that retains the slice is AMT's
///     escape clause. A TYPE pack (`fn <...T> f(...xs: T)`) is a C++
///     parameter pack instead: its run stays in place, one argument per
///     element, and CallTyping's instance carries each element's type.
///
///   \par Postcondition
///     No NamedArgExpr; every call's arguments in parameter order, `self`
///     excluded when bound to a receiver; `arg_map` empty; every parameter
///     has an argument except trailing imported C++ defaults. A call a
///     lowering MINTED (empty arg_map) and left short is an ICE here, unless
///     what it lacks are Kairo defaults (a length's `f()`, never typed by
///     overload resolution): those get their thunks; EmitIR
///     re-checks the count. A call typed as dependent has no arg_map and is
///     left as written until M2.
///
///   Phase: LOWER, after OperatorLowering and FStringLowering, before
///   SequenceLowering.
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

import AST::ASTSupport::create_empty_frozen_list
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_as_declared,
    decl_extension_of,
    decl_generic_params,
    decl_is_ctor,
    param_is_type_pack,
}
import AST::ExprFacts::callee_binds_receiver
import AST::LangItems::{
    LowerTargets,
    PreambleHelper,
    WellKnownType,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    CxxDefaultKind,
    FieldDecl,
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions::{
    CallExpr,
    CastMode,
    ListLiteralExpr,
    ListStorage,
    NamedArgExpr,
    NamedInitializerExpr,
    ParenExpr,
    StmtExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    ExpressionStmt,
    ReturnStmt,
}
import AST::Node::Types::{
    FunctionPointerType,
    GenericParamType,
    strip_nullables,
}
import AST::VisibilityFacts::pin_stem
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Location::FullSourceLocation::FullSourceLocation
import Sema::Check::BaseInit::base_init_ctor_of
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Sequence::{
    SeqPlan,
    SequenceLowering,
}
import Sema::Lower::Unit::UnitLowering
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token

/// One default: minted once per (entity, parameter index).
pub class ThunkSlot {
    pub var entity:  *Decl?         = null  ///< the callee's representative.
    pub var index:   usize          = 0     ///< into params, `self` included.
    pub var thunk:   *FunctionDecl? = null
    pub var carrier: *FunctionDecl? = null  ///< the link that wrote the default.
    pub var home:    *ParamDecl?    = null  ///< its parameter that wrote it.
    pub var spliced: bool           = false
    fn ThunkSlot(self) { }
}

pub enum PlanKind derives u8 {
    Arg = 0, ///< an explicit argument, `index` into args.
    Thunk, ///< a Kairo default, `index` into f->params.
    Omit, ///< an imported C++ default: nothing emitted.
    Folded, ///< an imported C++ default before a passed slot: its folded constant, `index` into f->params.
    Pack, ///< args[index .. index + len) as one slice.
}

pub class PlanSlot {
    pub var kind:  PlanKind    = PlanKind::Arg
    pub var param: *ParamDecl? = null
    pub var index: usize       = 0
    pub var len:   usize       = 0
    fn PlanSlot(self) { }
}

/// `a` is a raw function and `declared` is a bare `T` or `T?` of the callee's:
/// what `T` is at the use decides whether a `fn` value is made of it.
fn _open_fn_value(a: *Expr?, declared: *Type?) -> bool {
    if a == &null || declared == &null || declared->canonical == &null {
        return false
    }

    var *h? = dyn_cast_if_present<FunctionPointerType>(canon_unqual(a->type_))
    return h != &null
        && h->is_raw
        && isa_and_present<GenericParamType>(
            canon_unqual(strip_nullables(canon_unqual(declared->canonical))),
        )
}

pub class CallLowering derives ASTWriter<CallLowering> {
    pub var  sc:       *SemaContext
    priv var tu:       TypeUtil
    priv var synth:    LowerSynth
    priv var seq:      SeqPlan         ///< SequenceLowering's state facts and binding rule.
    priv var unit:     UnitLowering    ///< its rules, for a `void` default's thunk and call.
    priv var _slots:   [ThunkSlot]
    priv var _entered: [*FunctionDecl] ///< every function whose own walk has begun.

    // Never transferred: a pass is built where it runs. ASTWriter is
    // copyable, which a non-transferable class may derive and a move-only
    // one may not.
    @copy fn CallLowering(self, const other: Self) = delete
    @move fn CallLowering(self, other: Self) = delete

    fn CallLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
        self.seq   = SeqPlan(sc)
        self.unit  = UnitLowering(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Call)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<CallLowering>::run(self, run_tu)
        for var i: usize = 0; i < self._slots.size(); ++i {
            var *s = &self._slots[i]
            if s->spliced {
                continue
            }

            // Minted for a callee whose default is written in ANOTHER TU
            // that had not been lowered yet (whole-tree, cycle groups): that
            // TU's own walk places it (transform_function_decl, below).
            if NameLookup::ctx_of(s->carrier) != self.sc->ctx {
                continue
            }

            var full: FullSourceLocation = self.sc->ctx->sm->get_line_col(
                unwrap!(s->carrier)->range.start,
            )

            kairo::std::ice_fail(
                f"CallLowering: a default thunk was minted for '{self.tu.decl_name(s->entity)}' parameter {s->index}, but the declaration that wrote the default ({full.path.full_path()}:{full.line}:{full.column}) was never visited",
            )
        }
    }

    /// # declarations: mint and splice

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        self._entered.push(n)
        // Params (their defaults), then the body: a call inside either is
        // lowered before this function's own thunks are minted from them.
        var saved = self.seq.enter_fn(n)
        var out   = ASTWriter<CallLowering>::transform_function_decl(self, n)
        self.seq.leave_fn(saved)
        if n->is_poisoned() {
            return out
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_pack {
                self._pack_type(p)
            }

            if p->default_val != &null {
                self._thunk_for(n, i)
            }
        }

        for var i: usize = 0; i < self._slots.size(); ++i {
            var *s = &self._slots[i]
            if s->carrier != n || s->spliced {
                continue
            }

            s->spliced = true
            if s->home != &null {
                unwrap!(s->home)->default_thunk_placed = true
            }

            if n->is_out_of_line() {
                self._append_member(n, s->thunk)
            } else {
                out.push(unwrap!(s->thunk))
            }
        }

        // A thunk another TU minted from this declaration's default, before
        // this TU was lowered (it moved the default out, so no slot here
        // names it): placed here, where the default is written.
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p)
                || p->default_thunk == &null
                || !p->default_thunk_home
                || p->default_thunk_placed {
                continue
            }

            p->default_thunk_placed = true
            var *th = cast<FunctionDecl>(unwrap!(p->default_thunk))
            if n->is_out_of_line() {
                self._append_member(n, th)
            } else {
                out.push(th)
            }
        }

        return out
    }

    /// The thunk for `f`'s parameter `i`, minting it on first need.
    priv fn _thunk_for(self, f: *FunctionDecl, i: usize) -> *FunctionDecl {
        var *own = f->params[i]
        if !is_null_addr(own) && own->default_thunk != &null {
            return cast<FunctionDecl>(unwrap!(own->default_thunk))
        }

        var *p? = self.tu.param_default(f, i)
        if p == &null {
            kairo::std::ice_fail(
                "CallLowering: arg_map says 'use the default' for a parameter with none; OverloadResolution invariant",
            )
        }

        if p->default_thunk != &null { // another TU minted it.
            return cast<FunctionDecl>(unwrap!(p->default_thunk))
        }

        if p->default_val == &null {
            kairo::std::ice_fail(
                "CallLowering: an imported C++ default reached thunk minting; it is omitted, never called",
            )
        }

        var *carrier? = self._link_of(f, p)
        if carrier == &null {
            kairo::std::ice_fail(
                "CallLowering: the default's parameter is in no link of the callee's chain",
            )
        }

        // The shell first, stamped on every link, so a default that calls its
        // own function finds the thunk instead of minting a second one.
        var *th = self._mint(f, carrier, p, i)
        var s   = ThunkSlot()
        s.entity  = NameLookup::representative(f)
        s.index   = i
        s.thunk   = th
        s.carrier = carrier
        s.home    = p
        self._slots.push(s)

        p->default_thunk_home = true
        var *v? = p->default_val
        p->default_val = &null // moved: one node, one parent.
        if !self._was_entered(carrier) { // lower it now; the carrier's walk will find it moved.
            v = self.transform_expr(v)
        }

        self._fill(th, unwrap!(v))
        return th
    }

    priv fn _was_entered(self, f: *FunctionDecl) -> bool {
        for var i: usize = 0; i < self._entered.size(); ++i {
            if self._entered[i] == f {
                return true
            }
        }

        return false
    }

    priv fn _chain(self, f: *FunctionDecl) -> [*Decl] {
        var links: [*Decl]
        NameLookup::collect_chain(f, &links)
        if links.size() == 0 {
            links.push(f)
        }

        return links
    }

    priv fn _link_of(self, f: *FunctionDecl, p: *ParamDecl) -> *FunctionDecl? {
        var links = self._chain(f)
        for var k: usize = 0; k < links.size(); ++k {
            var *g? = dyn_cast<FunctionDecl>(links[k])
            if g != &null && self.tu.param_index(g, p) != usize::MAX {
                return g
            }
        }

        return &null
    }

    /// The bodyless thunk, named, placed, stamped on every link.
    priv fn _mint(self,
                  f:       *FunctionDecl,
                  carrier: *FunctionDecl,
                  p:       *ParamDecl,
                  i:       usize) -> *FunctionDecl {
        if f->is_operator {
            kairo::std::ice_fail(
                "CallLowering: a default on an operator; OperatorSignatureCheck rejects it",
            )
        }

        var *rep = cast<FunctionDecl>(
            unwrap!(NameLookup::representative(f)),
        )

        // Where it lives. Out of line: the owner type, never the file.
        var sem: *DeclContext? = carrier->semantic_dc
        var lex: *DeclContext? = carrier->lexical_dc
        if carrier->is_out_of_line() {
            lex = sem
        }

        var at = if (p->default_val != &null) => (unwrap!(p->default_val)->range) else => p->range
        // a `_` param's thunk is named by position, or two clash
        var name = LowerTargets::default_thunk(
            self.tu.decl_name(f),
            LowerTargets::param_spelling(
                self.tu.param_name(p),
                p->index as usize,
            ),
        ) + self._ordinal(f)

        // The ordinal counts one file's overloads; another file of a pinned
        // module may overload `f` with a default of the same name.
        var *cctx? = NameLookup::ctx_of(carrier)
        if cctx != &null {
            name += LowerTargets::in_file(pin_stem(cctx->tu))
        }

        var nt = self.synth.ident_for(carrier, at, name) // `at` is in the carrier's file.

        var *th = FunctionDecl::create_synth(self.ctx, at, nt, sem)
        th->semantic_dc    = sem
        th->lexical_dc     = lex
        th->visibility     = VisibilityKind::Public
        th->is_implicit    = true
        th->generic_params = rep->generic_params // the SAME list: its GenericParamDecls are the defaults' T.
        th->return_type    = p->type_

        var links = self._chain(f)
        for var k: usize = 0; k < links.size(); ++k {
            var *g? = dyn_cast<FunctionDecl>(links[k])
            if g == &null || i >= g->params.size() || is_null_addr(g->params[i]) {
                continue
            }

            g->params[i]->default_thunk      = th
            g->params[i]->no_backend_default = self._unit_from(g, i)
        }

        return th
    }

    /// A `void` parameter at `i` or after: no backend default for `i`
    /// (ParamDecl::no_backend_default).
    priv fn _unit_from(self, g: *FunctionDecl, i: usize) -> bool {
        for var k: usize = i; k < g->params.size(); ++k {
            var *q = g->params[k]
            if !is_null_addr(q) && !q->is_pack && self.tu.is_void(self.tu.param_value_type(q)) {
                return true
            }
        }

        return false
    }

    /// `{ return <v> }`.
    priv fn _fill(self, th: *FunctionDecl, v: *Expr) {
        var *ret = ReturnStmt::create(self.ctx, v->range, v)
        self.unit.drop_unit_return(ret)
        var *body = CompoundStmt::create(self.ctx, v->range)
        var b     = self.list_builder<*Stmt>()
        b.push(ret)
        b.freeze_into(&body->body)
        th->body_block = body
    }

    /// A default written on `fn C::g(...)`: its thunk would be a member of C.
    /// Unreachable: RedeclMerge rejects such a default (R056E) and clears it.
    priv fn _append_member(self, carrier: *FunctionDecl, th: *FunctionDecl?) {
        kairo::std::ice_fail(
            "CallLowering: a default on an out-of-line definition reached lowering; RedeclMerge (R056E) clears it",
        )
    }

    /// `_<k>` when `f`'s name cell holds more than one entity; "" otherwise.
    priv fn _ordinal(self, f: *FunctionDecl) -> string {
        var *dc?  = f->semantic_dc
        var *lex? = f->lexical_dc
        if lex != &null && lex->dc_kind == DeclContextKind::Extension {
            dc = lex
        }

        if dc == &null {
            return ""
        }

        var name = self.tu.decl_name(f)
        var ctor = decl_is_ctor(f, self.sc->ctx)
        var cell = if (ctor) => (self.sc->lookup.in_context(
                       dc,
                       DeclName::ctor(),
                   ))
                   else => self.sc->lookup.in_context(
                       dc,
                       DeclName::ident(
                           self.sc->imm_table()->intern_ident_copy(name),
                       ),
                       name,
                   )

        if !cell.found() {
            return ""
        }

        var *me?          = NameLookup::representative(decl_as_declared(f)) // lookup holds a tagged ctor, not its form
        var reps: [*Decl]
        var at            = (0 as usize)
        for var i: usize = 0; i < unwrap!(cell.cell)->size(); ++i {
            var *r?  = NameLookup::representative(unwrap!(cell.cell)->get(i))
            var seen = false
            for var k: usize = 0; k < reps.size(); ++k {
                if reps[k] == r {
                    seen = true
                    break
                }
            }

            if seen {
                continue
            }

            if r == me {
                at = reps.size()
            }

            reps.push(unwrap!(r))
        }

        if reps.size() <= 1 {
            return ""
        }

        return LowerTargets::default_thunk_ordinal(at + 1)
    }

    /// A pack parameter's C++ type, stamped once. Null for a dependent element.
    priv fn _pack_type(self, p: *ParamDecl) -> *Type? {
        if p->pack_type == &null {
            p->pack_type = self.tu.param_value_type(p)
        }

        return p->pack_type
    }

    /// # calls

    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *out = ASTWriter<CallLowering>::transform_call_expr(self, n) // arguments first.
        if n->is_poisoned() {
            return out
        }

        var *f? = self._callee(n)
        if n->arg_map.size() == 0 {
            if f == &null {
                return out
            }

            if !n->is_instantiation_dependent() && self._check_positional(n, f) {
                out = self._rewrite(n, f)
            }

            self._fn_args(n, f)
            return out
        }

        // A helper's arguments, in the order written (AtomicLowering::_method_call).
        if n->helper_call != PreambleHelper::None {
            return self._rewrite(n, &null)
        }

        if f == &null {
            kairo::std::ice_fail(
                "CallLowering: arg_map on a call with no function callee",
            )
        }

        out = self._rewrite(n, f)
        self._fn_args(n, f)
        return out
    }

    /// `Slot<fn(i32) -> i32> { v: twice }`: a field takes a function as a
    /// parameter does (_fn_value).
    fn transform_named_initializer_expr(self, n: *NamedInitializerExpr) -> *Expr {
        var *out = ASTWriter<CallLowering>::transform_named_initializer_expr(
            self,
            n,
        )

        for var i: usize = 0; i < n->fields.size(); ++i {
            var *fi  = n->fields.get(i)
            var *fd? = dyn_cast_if_present<FieldDecl>(fi->field_decl)
            if fi->value == &null || fd == &null || !_open_fn_value(fi->value, fd->type_) {
                continue
            }

            var sub = Substitution(self.sc)
            sub.bind_from_record(canon_unqual(n->type_))
            fi->value = self._fn_value(
                unwrap!(fi->value),
                sub.substitute(canon_unqual(unwrap!(fd->type_)->canonical)),
            )
        }

        return out
    }

    /// The arguments of `n`, in `f`'s parameter order, that _fn_value
    /// converts.
    priv fn _fn_args(self, n: *CallExpr, f: *FunctionDecl) {
        // a base constructor called by name is given its `self`
        var bound = self._receiver_bound(n) && base_init_ctor_of(n) == &null
        var at: usize = 0
        for var i: usize = 0; i < f->params.size() && at < n->args.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self && bound {
                continue
            }

            // a type pack's run is one argument per element
            if p->is_pack {
                return
            }

            var *a = n->args[at]
            if _open_fn_value(a, p->type_) {
                (*n->args.get(at)) = self._fn_value(a, self._param_at(n, f, p))
            }

            at += 1
        }
    }

    /// `a`, a raw function (a name, a closure with no capture, an `unsafe
    /// fn` value), cast to `want` when that is a nullable `fn`; `a` itself for
    /// any other `want`. C++ takes one conversion at an argument, and raw to
    /// `fn` to nullable is two.
    priv fn _fn_value(self, a: *Expr, want: *Type?) -> *Expr {
        var *w? = canon_unqual(self.tu.nullable_inner(want))
        if w == &null || !isa<FunctionPointerType>(w) || cast<FunctionPointerType>(w)->is_raw {
            return a
        }

        return self.synth.cast_to(
            a->range,
            a,
            canon_unqual(want),
            CastMode::Default,
        )
    }

    priv fn _callee(self, n: *CallExpr) -> *FunctionDecl? {
        if n->ctor_decl != &null {
            return dyn_cast_if_present<FunctionDecl>(n->ctor_decl)
        }

        if n->functor_op != &null {
            return dyn_cast_if_present<FunctionDecl>(n->functor_op)
        }

        var *c = n->callee
        while !is_null_addr(c) && isa<ParenExpr>(c) {
            c = cast<ParenExpr>(c)->inner
        }

        if !is_null_addr(c) && isa<NamedIdentExpr>(c) {
            return dyn_cast_if_present<FunctionDecl>(
                cast<NamedIdentExpr>(c)->resolved_decl,
            )
        }

        if !is_null_addr(c) && isa<ChainExpr>(c) {
            var *ch = cast<ChainExpr>(c)
            if ch->steps.size() == 0 {
                return &null
            }

            return dyn_cast_if_present<FunctionDecl>(
                ch->steps.get(ch->steps.size() - 1)->resolved_decl,
            )
        }

        return &null
    }

    /// `x.m(...)` or a constructor: `self` is bound, not an argument. A
    /// constructor is recognised by the DECL, not by how the call names it:
    /// X's ctor calls carry ctor_decl, but every lowering that mints one
    /// (LowerSynth::ctor_call, ListLiteralLowering, OperatorLowering's
    /// _ctor_cast) names the ctor directly.
    priv fn _receiver_bound(self, n: *CallExpr) -> bool {
        if n->ctor_decl != &null || n->functor_op != &null {
            return true
        }

        var *f? = self._callee(n)
        if f != &null && decl_is_ctor(f, self.sc->ctx) {
            return true
        }

        return callee_binds_receiver(n->callee)
    }

    /// A call an earlier lowering minted is positional and must be whole.
    /// A call no overload resolution typed (the callee of an array length or
    /// a generic value argument, resolved by name only) is positional too,
    /// and short by its Kairo defaults: true gives it an arg_map that places
    /// every argument and marks the rest as defaults, for _rewrite.
    priv fn _check_positional(self, n: *CallExpr, f: *FunctionDecl) -> bool {
        if f->ffi_c_variadic {
            return false
        }

        var bound        = self._receiver_bound(n)
        var need:  usize = 0
        var tail:  usize = 0
        var dtail: usize = 0
        var plain        = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self && bound {
                continue
            }

            need += 1
            plain = plain && !p->is_pack
            if p->has_default && p->default_thunk == &null {
                tail += 1
            } else {
                tail = 0
            }

            if p->has_default || p->default_val != &null || p->default_thunk != &null {
                dtail += 1
            } else {
                dtail = 0
            }
        }

        if n->args.size() + tail < need && n->args.size() + dtail >= need && plain {
            var named = false
            for var i: usize = 0; i < n->args.size(); ++i {
                named = named || isa<NamedArgExpr>(n->args[i])
            }

            if !named {
                var am     = ListBuilder<i32>(self.ctx)
                var k: i32 = 0
                for var i: usize = 0; i < f->params.size(); ++i {
                    var *p = f->params[i]
                    if is_null_addr(p) {
                        am.push(-2)
                    } else if p->is_self && bound {
                        am.push(-2)
                    } else if (k as usize) < n->args.size() {
                        am.push(k)
                        k += 1
                    } else {
                        am.push(-1)
                    }
                }

                am.freeze_into(&n->arg_map)
                return true
            }
        }

        // Not ICE_IF with the callee's name: its message is built whether or
        // not it fires, and an operator's `name` is the empty Token, which
        // asserts when spelled.
        if n->args.size() + tail < need {
            kairo::std::ice_fail(
                "CallLowering: a call minted by an earlier Lower/ pass is short of arguments; the pass that minted it must supply every one",
            )
        }

        return false
    }

    /// `f` is null for a helper, which has neither packs nor defaults.
    priv fn _rewrite(self, n: *CallExpr, f: *FunctionDecl?) -> *Expr {
        var np = if (f != &null) => (f->params.size()) else => n->arg_map.size()
        if n->arg_map.size() != np {
            kairo::std::ice_fail(
                "CallLowering: arg_map is not parallel to the callee's parameters",
            )
        }

        var vals: [*Expr]
        var used: [u8]
        var named         = false
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a = n->args[i]
            if isa<NamedArgExpr>(a) {
                a     = cast<NamedArgExpr>(a)->value
                named = true
            }

            vals.push(a)
            used.push(0)
        }

        // (a) the plan, and whether it is the identity.
        var plan:    [PlanSlot]
        var identity            = !named
        var next:    i32        = 0
        for var i: usize = 0; i < np; ++i {
            var *p? = &null as *ParamDecl?
            if f != &null {
                p = f->params[i]
            }

            var m = n->arg_map[i]
            if m == (-2 as i32) {
                continue
            }

            var s = PlanSlot()
            s.param = p
            if p != &null && p->is_pack {
                identity = false
                s.kind   = PlanKind::Pack
                if m != (-1 as i32) {
                    s.index = (m as usize)
                    s.len   = (n->pack_len as usize)
                    for var k: usize = 0; k < s.len; ++k {
                        used[s.index + k] = 1
                    }
                }
            } else if m == (-1 as i32) {
                identity = false
                s.kind = if (self._imported_default(unwrap!(f), i)) => (PlanKind::Omit)
                         else => PlanKind::Thunk
                s.index = i
            } else {
                if m != next {
                    identity = false
                }

                s.kind        = PlanKind::Arg
                s.index       = (m as usize)
                used[s.index] = 1
                next          = m + 1
            }

            plan.push(s)
        }

        // C++ omits only trailing arguments: an omitted C++ default before a
        // slot that is passed takes the constant clang folded it to. An
        // empty type pack passes nothing, so it does not end the tail.
        var tail = true
        for var i = plan.size(); i > 0; --i {
            var *s = &plan[i - 1]
            if s->kind == PlanKind::Omit {
                if !tail {
                    var *pd? = self.tu.param_default(unwrap!(f), s->index)
                    if pd == &null || unwrap!(pd)->cxx_default.kind == CxxDefaultKind::None {
                        kairo::std::ice_fail(
                            "CallLowering: an argument follows an omitted C++ default that did not fold; OverloadResolution should have rejected it (SC107E)",
                        )
                    }

                    s->kind = PlanKind::Folded
                }
            } else if s->kind != PlanKind::Pack || s->len > 0 || !param_is_type_pack(s->param) {
                tail = false
            }
        }

        if identity {
            self._clear(n)
            return n
        }

        // (b) would the rebuilt order evaluate anything out of source order?
        // An effect may not move ahead of an earlier effect or state read, a
        // state read not ahead of an earlier effect, and neither may run
        // after a thunk call (defaults run last, and a default may write).
        // A local one argument writes by name is state for the others.
        var beside_saved     = self.seq.beside(vals)
        var need_bind        = false
        var last_fx:     i32 = -1
        var last_st:     i32 = -1
        var saw_thunk        = false
        for var i: usize = 0; i < plan.size(); ++i {
            var *s = &plan[i]
            if s->kind == PlanKind::Thunk {
                saw_thunk = true
                continue
            }

            if s->kind == PlanKind::Omit || s->kind == PlanKind::Folded {
                continue
            }

            var len = if (s->kind == PlanKind::Pack) => (s->len) else => (1)
            for var k: usize = 0; k < len; ++k {
                var at = (s->index + k) as i32
                var fx = !LowerSynth::pure(vals[s->index + k])
                if !fx && !self.seq.reads_state(vals[s->index + k]) {
                    continue
                }

                if saw_thunk || at < last_fx || (fx && at < last_st) {
                    need_bind = true
                }

                if fx && at > last_fx {
                    last_fx = at
                }

                if at > last_st {
                    last_st = at
                }
            }
        }

        var stmts = self.list_builder<*Stmt>()
        var wrap  = need_bind && self._sequenceable(n)
        if wrap {
            // One past the last value that can move the storage a place ahead
            // of it lies in: every value that runs code is bound here, so
            // such a place is formed in the call (SeqPlan::late).
            var moves: usize = 0
            for var k: usize = 0; k < vals.size(); ++k {
                if vals[k]->type_ != &null && !self.seq.quiet(vals[k]) {
                    moves = k + 1
                }
            }

            // Operand zero is the receiver: it evaluates first as written, so it
            // is bound first if it has effects.
            var *ch? = dyn_cast<ChainExpr>(n->callee)
            if ch != &null
                && ch->base != &null
                && self._receiver_bound(n)
                && ch->steps.size() > 0
                && !LowerSynth::pure(ch->base)
                && unwrap!(ch->base)->type_ != &null {
                var *b = unwrap!(ch->base)
                ch->base = self.seq.hoist_value(
                    b,
                    &stmts,
                    false,
                    self.seq.recv_place(b),
                    "carg",
                    moves > 0,
                )
            }

            // Whether each argument's parameter takes it by reference; a
            // pack element and a C `...` argument are values.
            // `lends`: the parameter only refers to it (SeqPlan::passed).
            var lrefs: [u8]
            var lends: [u8]
            for var k: usize = 0; k < vals.size(); ++k {
                lrefs.push(0)
                lends.push(0)
            }

            var points = self.seq.leaves_address(n)

            for var i: usize = 0; i < plan.size(); ++i {
                var *s = &plan[i]
                if s->kind == PlanKind::Arg
                    && s->param != &null
                    && (self.seq.lref_param(unwrap!(s->param), false)
                        || self.seq.fills(vals[s->index])) {
                    lrefs[s->index] = 1
                }

                if (s->kind == PlanKind::Arg || s->kind == PlanKind::Pack)
                    && s->param != &null
                    && self.seq.refers(unwrap!(s->param), true, points) {
                    var run = if (s->kind == PlanKind::Pack) => s->len else => 1
                    for var k: usize = 0; k < run; ++k {
                        lends[s->index + k] = 1
                    }
                }
            }

            for var k: usize = 0; k < vals.size(); ++k {
                if vals[k]->type_ == &null
                    || (LowerSynth::pure(vals[k]) && !self.seq.reads_state(vals[k])) {
                    continue
                }

                var array = self.seq.only_lent(vals[k])
                vals[k] = self.seq.hoist_value(
                    vals[k],
                    &stmts,
                    true,
                    self.seq.arg_place(vals[k], lrefs[k] != 0),
                    "carg",
                    k + 1 < moves,
                )

                self.seq.passed(vals[k], array || lends[k] != 0)
            }
        }

        self.seq.end_beside(beside_saved)

        // (c) rebuild in parameter order; (d) the C `...` tail after it.
        var out = self.list_builder<*Expr>()
        for var i: usize = 0; i < plan.size(); ++i {
            var *s = &plan[i]
            match s->kind {
                case PlanKind::Arg {
                    out.push(vals[s->index])
                } case PlanKind::Thunk {
                    out.push(self._thunk_call(n, unwrap!(f), s))
                } case PlanKind::Omit {
                    0
                } case PlanKind::Folded {
                    out.push(self._folded_arg(n, unwrap!(f), s))
                } case PlanKind::Pack {
                    // A type pack is a C++ parameter pack: its run stays one
                    // argument per element, in place (param_is_type_pack).
                    if param_is_type_pack(s->param) {
                        for var k: usize = 0; k < s->len; ++k {
                            out.push(vals[s->index + k])
                        }
                    } else {
                        out.push(self._pack(n, unwrap!(f), s, vals))
                    }
                }
            }
        }

        for var k: usize = 0; k < vals.size(); ++k {
            if used[k] == 0 {
                out.push(vals[k])
            }
        }

        out.freeze_into(&n->args)
        self._clear(n)

        if !wrap {
            return n
        }

        stmts.push(ExpressionStmt::create(self.ctx, n->range, n))

        var *body = CompoundStmt::create(self.ctx, n->range)
        stmts.freeze_into(&body->body)
        var *se = StmtExpr::create(self.ctx, n->range, body)
        se->type_          = n->type_
        se->value_category = Expr::ValueCategory::RValue
        se->expr_flags     = n->expr_flags
        return se
    }

    /// An imported C++ default: clang applies it, so the argument is omitted.
    priv fn _imported_default(self, f: *FunctionDecl, i: usize) -> bool {
        var *p? = self.tu.param_default(f, i)
        return p != &null && p->has_default && p->default_val == &null && p->default_thunk == &null
    }

    /// The constant a skipped C++ default folded to (ParamDecl::cxx_default),
    /// typed as the parameter. A constant has no effect, so passing it in
    /// place keeps "defaults run after every explicit argument" true.
    priv fn _folded_arg(self, n: *CallExpr, f: *FunctionDecl, s: *PlanSlot) -> *Expr {
        var *pd? = self.tu.param_default(f, s->index)
        if pd == &null || s->param == &null || unwrap!(s->param)->type_ == &null {
            kairo::std::ice_fail(
                "CallLowering: a folded C++ default has no parameter type",
            )
        }

        var *d  = &unwrap!(pd)->cxx_default
        var *ty = unwrap!(unwrap!(s->param)->type_)
        match d->kind {
            case CxxDefaultKind::Int {
                var v = d->int_v.mag
                if d->int_v.neg {
                    v = (~v) + 1
                }

                return self.synth.typed_int_literal(n->range, v, ty)
            } case CxxDefaultKind::Bool {
                return self.synth.bool_literal(n->range, d->int_v.mag != 0)
            } case CxxDefaultKind::Float {
                return self.synth.float_literal(n->range, d->float_v, ty)
            } case CxxDefaultKind::Null {
                var *z = NullLiteralExpr::create(self.ctx, n->range, true)
                z->type_          = ty
                z->value_category = Expr::ValueCategory::RValue
                return z
            } default {
                kairo::std::ice_fail(
                    "CallLowering: a C++ default that did not fold",
                )
            }
        }

        return n
    }

    /// `__kairo_default_f_x()`, resolved, typed, and for a generic callee
    /// registered as its own instance so EmitIR spells the arguments and
    /// EmitPlan homes it.
    priv fn _thunk_call(self, n: *CallExpr, f: *FunctionDecl, s: *PlanSlot) -> *Expr {
        var *th    = self._thunk_for(f, s->index)
        var *tctx? = NameLookup::ctx_of(th)
        if tctx == &null {
            tctx = self.ctx
        }

        var *head = NamedIdentExpr::create(
            self.ctx,
            n->range,
            self.synth.ident(n->range, tctx->get_spelling(th->name)),
        )

        head->resolved_decl = th

        var *call = CallExpr::create(self.ctx, n->range, head)

        var none = self.list_builder<*Expr>()
        none.freeze_into(&call->args)
        call->value_category = Expr::ValueCategory::RValue
        call->qualifier      = self._qualifier(n, f)

        // A thunk in a generic extension is a member of the same scope, so
        // its C++ template parameters are the extension's, then its own:
        // the member's instance arguments, in the same order. Nothing in a
        // nullary call deduces them, so they are always spelled.
        var *ie?        = n->instance
        var *pt?        = canon_unqual(unwrap!(unwrap!(s->param)->type_)->canonical)
        var *ext?       = decl_extension_of(th)
        var ext_generic = ext != &null && decl_generic_params(ext).size() > 0
        if th->generic_params.size() > 0 || ext_generic {
            if ie != &null {
                call->instance = self.sc->instances->instance_for(
                    th,
                    unsafe &ie->args,
                    self.sc->ctx->fid,
                    tctx,
                )

                pt = self._subst(pt, ie->args)
            } else if n->dep_args.size() > 0 {
                // In a generic body with args still naming the body's params
                // there's no instance to register: the thunk takes the same
                // dependent args (same order as an instance's), each instance
                // of the body substitutes them, and EmitIR spells them.
                var da: [*Type]
                var b           = self.list_builder<*Type>()
                for var k: usize = 0; k < n->dep_args.size(); ++k {
                    da.push(n->dep_args[k])
                    b.push(n->dep_args[k])
                }

                b.freeze_into(&call->dep_args)
                pt = self._subst(pt, da)
            } else {
                kairo::std::ice_fail(
                    "CallLowering: a generic callee's default on a call with neither an instance nor dependent arguments (a pack or an unbound generic parameter)",
                )
            }
        }

        // Null when still dependent: SequenceLowering then declines to hoist
        // it rather than declare a local of a type the call site cannot spell.
        call->type_ = pt
        if self.tu.is_void(pt) {
            return self.unit.unit_after(call)
        }

        return call
    }

    /// `T` -> the call's argument for it; null when that is still dependent
    /// (a generic body's own param), and for anything else dependent.
    priv fn _subst(self, t: *Type?, const args: [*Type]) -> *Type? {
        if t == &null || !t->is_dependent() {
            return t
        }

        if isa<GenericParamType>(t) {
            var *g = cast<GenericParamType>(t)
            if (g->param_index as usize) < args.size() {
                var *a = args[g->param_index as usize]
                if !a->is_dependent() {
                    return a
                }
            }
        }

        return &null
    }

    /// The receiver's record when the callee's owner is generic: a thunk is a
    /// static member of a class template and needs `Box<i32>::` to be named,
    /// and a pack parameter over the owner's parameter reads its element there.
    priv fn _qualifier(self, n: *CallExpr, f: *FunctionDecl) -> *Type? {
        if !self._generic_owner(f) {
            return &null
        }

        var *rec? = self._receiver_record(n)
        if rec == &null {
            kairo::std::ice_fail(
                "CallLowering: a defaulted parameter of a generic type's method, called through `::`; the thunk's owner arguments cannot be named",
            )
        }

        return rec
    }

    /// The receiver's record when the callee's owner is generic and the call
    /// spells that record; null otherwise.
    priv fn _owner_record(self, n: *CallExpr, f: *FunctionDecl) -> *Type? {
        if !self._generic_owner(f) {
            return &null
        }

        return self._receiver_record(n)
    }

    priv fn _generic_owner(self, f: *FunctionDecl) -> bool {
        var *dc? = f->semantic_dc
        if dc == &null || !dc->is_type_scope() || dc->dc_kind == DeclContextKind::Extension {
            return false
        }

        return decl_generic_params(NameLookup::representative(dc->dc_owner)).size() != 0
    }

    /// The record a call's receiver names, or null when the call does not
    /// spell one (`put(1, 2)` from inside the class, a free function).
    priv fn _receiver_record(self, n: *CallExpr) -> *Type? {
        if n->ctor_decl != &null {
            return canon_unqual(n->type_)
        }

        // `Box<i32>::make()`: CallTyping recorded the record it named.
        if n->qualifier != &null {
            return n->qualifier
        }

        // `s(a)` through `op ()`: the callee is the receiver.
        if n->functor_op != &null {
            return self._object(n->callee->type_)
        }

        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 {
            return &null
        }

        var last = ch->steps.size() - 1
        if ch->steps.get(last)->access_kind == ChainExpr::AccessKind::ColonColon {
            // `Base<i32>::m(self)`, `Base<i32>::Base(self)`: the first
            // argument, as the base that declares the member.
            var *f? = self._callee(n)
            if f == &null || !f->is_method() || n->args.size() == 0 {
                return &null
            }

            return Substitution(self.sc).declaring_record(
                self._object(n->args[0]->type_),
                f,
            )
        }

        return self._object(
            if (last == 0) => (unwrap!(ch->base)->type_)
            else => ch->steps.get(last - 1)->resolved_type,
        )
    }

    /// The object type a receiver of type `t` reaches: through a reference,
    /// a nullable and one pointer.
    priv fn _object(self, t: *Type?) -> *Type? {
        var *rt? = self.tu.strip_nullable(self.tu.as_value(t))
        var *pe? = self.tu.pointee(rt)
        return canon_unqual(if (pe != &null) => (pe) else => rt)
    }

    /// The pack run as a `Slice<E>` literal; ListLiteralLowering builds it.
    priv fn _pack(self,
                  n:          *CallExpr,
                  f:          *FunctionDecl,
                  s:          *PlanSlot,
                  const vals: [*Expr]) -> *Expr {
        var *pt? = self._pack_type(unwrap!(s->param))
        if pt == &null {
            kairo::std::ice_fail(
                "CallLowering: a one-type pack over a dependent element (`...xs: U`, U not a pack); not lowered yet",
            )
        }

        pt = self._pack_at(n, f, unwrap!(s->param), unwrap!(pt))

        var *lit = ListLiteralExpr::create(self.ctx, n->range)
        var b    = self.list_builder<*Expr>()
        for var k: usize = 0; k < s->len; ++k {
            b.push((vals)[s->index + k])
        }

        b.freeze_into(&lit->elements)
        lit->type_          = pt
        lit->value_category = Expr::ValueCategory::RValue
        lit->storage        = ListStorage::Pack
        lit->slice_ctor     = self._slice(unwrap!(pt))
        lit->owner_ctor = &null
        return lit
    }

    /// `pt`, the slice of a generic function's `...xs: T` (`Slice<T>`, T the
    /// callee's own, or its class's), at this call: the element T is what the
    /// call's instance binds, or in a generic body the arguments it still
    /// names, or what the receiver's record binds for a class parameter.
    /// `pt` as it is when the call binds none.
    priv fn _pack_at(self, n: *CallExpr, f: *FunctionDecl, p: *ParamDecl, pt: *Type) -> *Type {
        if !pt->is_dependent() {
            return pt
        }

        var *sl? = self.tu.slice_of(self._param_at(n, f, p))
        return if (sl != &null) => unwrap!(sl) else => pt
    }

    /// The type of `f`'s parameter `p` at this call, through what the
    /// call's instance (or, in a generic body, the arguments it still names)
    /// and the receiver's record bind; null when they leave it open.
    priv fn _param_at(self, n: *CallExpr, f: *FunctionDecl, p: *ParamDecl) -> *Type? {
        var args: [*Type]
        var *ie?          = n->instance
        if ie != &null {
            args = ie->args.copy()
        } else {
            for var k: usize = 0; k < n->dep_args.size(); ++k {
                args.push(n->dep_args[k])
            }
        }

        var *rec? = self._owner_record(n, f)
        if args.size() == 0 && rec == &null {
            return &null
        }

        var sub = Substitution(self.sc)
        if args.size() != 0 {
            sub.bind_instance_args(f, args, true)
        }

        if rec != &null {
            sub.bind_from_record(rec)
        }

        return sub.substitute(canon_unqual(unwrap!(p->type_)->canonical))
    }

    /// `Slice(data, len)` of the slice type `slice_ty`: a const element's is
    /// the `Slice<const T>` specialization's.
    priv fn _slice(self, slice_ty: *Type) -> *Decl {
        var *ctor? = self.tu.lang_ctor(WellKnownType::Slice, 2, false, slice_ty)
        if ctor == &null {
            kairo::std::ice_fail(
                "CallLowering: the Slice lang item has no (data, len) constructor",
            )
        }

        return unwrap!(ctor)
    }

    priv fn _clear(self, n: *CallExpr) {
        n->arg_map  = create_empty_frozen_list<i32>()
        n->pack_len = 0
    }

    /// # wrapping

    /// The block may stand where `n` stood: SequenceLowering's rule. A
    /// record result leaves the block by C++17's guaranteed elision.
    priv fn _sequenceable(self, n: *CallExpr) -> bool {
        return !SequenceLowering::ref_result(n) && !SequenceLowering::dependent_result(n)
    }
}
