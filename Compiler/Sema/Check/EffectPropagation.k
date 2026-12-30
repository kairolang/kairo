/// --- The Kairo Project --------------- Sema/Check/EffectPropagation.k --- ///
///
/// Infer the panic set of every function and closure (Compiler/Spec/Panic.md#effect-sets).
///
///   \detail
///     A panicking body's set is the union of what it raises (`panic X`
///     adds X's type) and what its callees' sets leave after the `try`
///     arms around the call discharge them (§2.1). A body declared with
///     `panic(E1, E2)` has its set fixed; one with a bare `panic` has it
///     inferred here; a body with no specifier has the empty set.
///
///     Three pieces, one per job:
///       - the set helpers: a set is canonical (§1.3): each type its
///         canonical, unqualified, once, in canonical_set's order;
///       - PanicWalk, the walker over ONE body: every site that may panic,
///         what reaches each enclosing `try`, and what leaves the body.
///         PanicEffectChecking reads the same walk to report;
///       - EffectTable, the solve: every bare-`panic` body of a group of
///         TUs, iterated to a fixpoint (§2.5). Sets only grow and are
///         bounded by the types the bodies name, so it terminates. It is
///         the barrier (§2.2): a callee is always in its caller's import
///         closure, so the driver groups the graph by import cycle (one TU
///         where there is none), registers a group once every TU of it is
///         Typed, solves, and only then lets any of them go on to
///         PanicEffectChecking (Compiler/Spec/Pipeline.md, "The Typed barrier"). With
///         no driver table, PanicEffectChecking builds one for its own TU.
///
///     A set that cannot be known says nothing: a callee whose TU stopped
///     before Typed, an undefined bare-`panic` prototype, an `async`
///     `panic` function, one with a `<T: type>` parameter (each gated
///     where it is declared). A call to it adds nothing and is never
///     reported unhandled. A `where` group's set is the union of its
///     members' (§2.8).
///
///     Generics (Compiler/Spec/Generics.md#decisions/D5): a generic body's set is computed once,
///     at its definition, like any other: what it raises, its concrete
///     callees' sets, and the DECLARED sets of the bound requirements it
///     calls, and may name its own type parameters. A call reads its
///     callee's set AT THE CALL (panic_call_set): a requirement's at the
///     bound's arguments (the declaring instance), a generic function's at
///     the call's arguments, a generic record's method at its receiver's.
///     Nothing is inferred per instance. A recursion at ever-larger type
///     arguments would grow a set forever; past a nesting depth it stops,
///     Diverged, and is reported.
///
///     The canonical ORDER is the type-id order (§1.3): by type id, as PanicTypeIds
///     orders a formed `Panic<...>`, so the set a body is checked against
///     and the result type PanicLowering forms from it are one list. Stable
///     run to run, so every message naming a set reads the same.
///
///   Phase: CHECK (the solve runs at the Typed barrier; see Sema.k)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::ConformanceRow
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
    decl_implements,
    decl_is_ctor,
    decl_is_generic,
    decl_is_imported,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    object_arg,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::WellKnownType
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
    canon_has_const,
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
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    SubscriptExpr,
    TryCatchExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    PanicStmt,
    RangedForStmt,
    TryCatchStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FunctionPointerType,
    NullableType,
    OpaqueFFIType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Location::SourceRange::SourceRange
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    MethodNames,
    SemaContext,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::PanicSets::PanicSets
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// # sets

/// `a` before `b` in the canonical order (Compiler/Spec/Panic.md#canonical-sets): by type id,
/// ties (a collision, itself an error where the set is formed) by the
/// spelling key (PanicTypeIds::order), so a set here and the `Panic<...>`
/// PanicLowering forms from it list their types alike. A type with no id
/// (dependent, a reference: never in a formed set) orders by spelling, then
/// by address.
pub fn pset_before(tu: *TypeUtil, a: *Type, b: *Type) -> bool {
    if !is_null_addr(tu->sc) {
        var ps = PanicSets(tu->sc)
        var ia = ps.type_id(a)
        var ib = ps.type_id(b)
        if ia != (0 as u32) && ib != (0 as u32) {
            if ia != ib {
                return ia < ib
            }

            var ka = ps.type_key(a)
            var kb = ps.type_key(b)
            if ka != kb {
                return ka < kb
            }
        }
    }

    var sa = tu->str(a)
    var sb = tu->str(b)
    if sa != sb {
        return sa < sb
    }

    return (a as usize as u64) < (b as usize as u64)
}

/// `t` is in `s` (canonical, unqualified on both sides).
pub fn pset_has(s: *[*Type], t: *Type?) -> bool {
    for var i: usize = 0; i < s->size(); ++i {
        if (*s)[i] == t {
            return true
        }
    }

    return false
}

/// Insert `t` into `s` where the order puts it; false when it was there.
pub fn pset_add(tu: *TypeUtil, s: *[*Type], t_in: *Type?) -> bool {
    if t_in == &null {
        return false
    }

    var *t? = canon_unqual(t_in)
    if t == &null {
        return false
    }

    if pset_has(s, t) {
        return false
    }

    var at: usize = s->size()
    for var i: usize = 0; i < s->size(); ++i {
        if pset_before(tu, t, (*s)[i]) {
            at = i
            break
        }
    }

    s->push(t)
    var j = s->size() - 1
    while j > at {
        (*s)[j] = (*s)[j - 1]
        j -= 1
    }

    (*s)[at] = t
    return true
}

/// The canonical set of a written list (`panic(E1, E2)`): false when an
/// element did not resolve, so the set is not known.
pub fn canonical_set(tu: *TypeUtil, written: *FrozenList<*Type>, out: *[*Type]) -> bool {
    for var i: usize = 0; i < written->size(); ++i {
        var *w = (*written)[i]
        if is_null_addr(w) || w->canonical == &null || w->is_poisoned() {
            return false
        }

        pset_add(tu, out, w->canonical)
    }

    return true
}

/// `'A', 'B' and 'C'`: a set as a message names it.
pub fn pset_names(tu: *TypeUtil, s: *[*Type]) -> string {
    var out = ""
    for var i: usize = 0; i < s->size(); ++i {
        if i > 0 {
            if i + 1 == s->size() {
                out += " and "
            } else {
                out += ", "
            }
        }

        out += "'" + tu->str((*s)[i]) + "'"
    }

    return out
}

/// `A, B`: a set as the source spells it, for a fix-it.
pub fn pset_spelling(tu: *TypeUtil, s: *[*Type]) -> string {
    var out = ""
    for var i: usize = 0; i < s->size(); ++i {
        if i > 0 {
            out += ", "
        }

        out += tu->str((*s)[i])
    }

    return out
}

/// # what a callee may panic with

/// What a set query found.
pub enum PanicKnown derives u8 {
    No = 0,  ///< it does not panic.
    Set,     ///< it panics with the set written to `out`.
    Unknown, ///< nobody can tell (file header): say nothing.
    /// Its set names a generic parameter this call does not bind (no bound
    /// declares the requirement, no argument fills the parameter): the set
    /// at the call is not known. Reported at the call (SC116E), never read
    /// as a set.
    Unbound,
}

/// The function a redeclaration chain's facts are read from: its
/// definition when it has one, else `f` itself.
pub fn panic_home(f: *Declarations::FunctionDecl?) -> *Declarations::FunctionDecl? {
    if f == &null {
        return f
    }

    var unsafe *d = f->definition()
    if d != &null {
        return unsafe (d as *Declarations::FunctionDecl)
    }

    return f
}

/// A function some enclosing declaration of which is generic (a template,
/// a member of one, or an extension of one): its set may name a type
/// parameter, and C++ orders it per instance.
pub fn panic_in_generic(d_in: *Decl) -> bool {
    var *d? = d_in
    for var depth: u32 = 0; d != &null && depth < 64; ++depth {
        if decl_generic_params(d).size() > 0 {
            return true
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return false
        }

        d = dc->owner_decl()
    }

    return false
}

/// A function some enclosing declaration of which has a `<T: type>`
/// parameter: the C++-checked regime, whose body is typed as
/// written and checked by clang per instance. A set there cannot be closed
/// at the definition: a call through `T` is unresolved, so it would add
/// nothing whatever it panics with, so a panic in one stays SC116E.
pub fn panic_in_duck(d_in: *Decl) -> bool {
    var *d? = d_in
    for var depth: u32 = 0; d != &null && depth < 64; ++depth {
        var gps = decl_generic_params(d)
        for var i: usize = 0; i < gps.size(); ++i {
            if !is_null_addr(gps[i])
                && gps[i]->kind_bound == Declarations::GenericParamKindBound::Duck {
                return true
            }
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return false
        }

        d = dc->owner_decl()
    }

    return false
}

/// Any constructor (a transfer one included) or the destructor: they never
/// panic (PanicEffectChecking reports a `panic` on one), so
/// a call of one adds nothing, whatever it was marked.
pub fn panic_lifecycle_fn(tu: *TypeUtil, f: *Declarations::FunctionDecl?) -> bool {
    if f == &null {
        return false
    }

    if f->transfer != Declarations::TransferKind::NotTransfer {
        return true
    }

    if f->is_operator {
        return f->op_token.size() > 0 && f->op_token[0].kind == TokenKind::KwFinally
    }

    if !f->is_method() {
        return false
    }

    var *dc? = f->semantic_dc
    if dc == &null || !dc->is_type_scope() || dc->dc_owner == &null {
        return false
    }

    return tu->decl_name(f) == tu->decl_name(dc->dc_owner)
}

/// One function's own set, a `where` member's included (its body's).
pub fn panic_set_of_member(tu:         *TypeUtil,
                           f_in:       *Declarations::FunctionDecl?,
                           @inout out: [*Type]) -> PanicKnown {
    if f_in == &null {
        return PanicKnown::Unknown
    }

    // A `where` group is one redeclaration chain whose links are distinct
    // bodies: a member's facts are its own, never the chain's.
    var *f? = if (f_in->where_lead != &null) => (f_in) else => panic_home(f_in)
    if !unwrap!(f)->is_panic() && !f_in->is_panic() {
        return PanicKnown::No
    }

    if panic_lifecycle_fn(tu, f) {
        return PanicKnown::No
    }

    if unwrap!(f)->panic_state == Declarations::PanicSetState::Final {
        for var i: usize = 0; i < unwrap!(f)->panic_eff.size(); ++i {
            out.push(unwrap!(f)->panic_eff[i])
        }

        return if (out.size() > 0) => (PanicKnown::Set) else => PanicKnown::No
    }

    if unwrap!(f)->panic_state == Declarations::PanicSetState::Unknown
        || unwrap!(f)->panic_state == Declarations::PanicSetState::Diverged {
        return PanicKnown::Unknown
    }

    // Declared: the set is the declaration, whatever the body does (a body
    // breaking it is reported at the body).
    if unwrap!(f)->has_panic_set() {
        var s: [*Type]
        if !canonical_set(tu, &unwrap!(f)->panic_set, &s) {
            return PanicKnown::Unknown
        }

        for var i: usize = 0; i < s.size(); ++i {
            out.push(s[i])
        }

        return PanicKnown::Set
    }

    // A bare `panic` nobody solved: no body here, or a TU that stopped.
    return PanicKnown::Unknown
}

/// The final set of `f_in` into `out`. A `where` group is one function
/// to its callers, bound to its lead: its set is the union of its members'
/// (Compiler/Spec/Panic.md#crashes-are-not-panics), each member's its own body's.
pub fn panic_set_of_fn(tu:   *TypeUtil,
                       f_in: *Declarations::FunctionDecl?,
                       out:  *[*Type]) -> PanicKnown {
    if f_in == &null {
        return PanicKnown::Unknown
    }

    var *lead? = f_in->where_lead
    if lead != &null && lead->where_group.size() > 0 {
        var any = false
        for var i: usize = 0; i < lead->where_group.size(); ++i {
            var s: [*Type]
            var k          = panic_set_of_member(tu, lead->where_group[i], &s)
            if k == PanicKnown::Unknown {
                return PanicKnown::Unknown
            }

            for var j: usize = 0; j < s.size(); ++j {
                pset_add(tu, out, s[j])
                any = true
            }
        }

        return if (any) => (PanicKnown::Set) else => PanicKnown::No
    }

    return panic_set_of_member(tu, f_in, &*out)
}


/// # a callee's set at the call

/// `f` is a generator: its return type is written `-> yield T`. Asked of
/// the type, since `is_generator` is set where the body is typed and a
/// prototype has none.
pub fn panic_generator(tu: *TypeUtil, f: *Declarations::FunctionDecl?) -> bool {
    return f != &null && (f->is_generator || tu->is_generator_return(f->return_type))
}

/// The function a call selected, or null (CallLowering's rule).
pub fn panic_callee_fn(c: *CallExpr) -> *Declarations::FunctionDecl? {
    return dyn_cast_if_present<Declarations::FunctionDecl>(
        callee_decl(
            c,
            FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl).plus(
                CalleeOpt::FunctorOp,
            ).plus(CalleeOpt::StepName),
        ),
    )
}

/// The generator a `for` loop makes and drives: the `op in` it selected,
/// or the generator function its iterable calls (`out_call` is that
/// call). A panic in that generator leaves through the loop. Null over
/// anything else, a generator held in a variable included.
pub fn panic_loop_generator(tu:       *TypeUtil,
                            n:        *RangedForStmt,
                            out_call: *(*CallExpr?)) -> *Declarations::FunctionDecl? {
    *out_call = &null
    if n->is_eval {
        return &null
    }

    if n->iter_op != &null {
        var *opf? = dyn_cast_if_present<Declarations::FunctionDecl>(n->iter_op)
        return if (panic_generator(tu, opf)) => (opf) else => &null
    }

    var *x? = tu->strip_parens(n->iterable)
    if x == &null || !isa<CallExpr>(x) || x->is_poisoned() {
        return &null
    }

    var *f? = panic_callee_fn(cast<CallExpr>(x))
    if !panic_generator(tu, f) {
        return &null
    }

    *out_call = cast<CallExpr>(x)
    return f
}

/// The handle a generator that may panic with `set` returns, whose element
/// is `elem`: `PanicYield<elem, E...>` with the set in its canonical order
/// (the order of a `Panic` result's). Null when the item is unbound or no
/// set is given.
pub fn panic_yield_of(tu: *TypeUtil, elem: *Type?, set: *[*Type]) -> *Type? {
    if elem == &null || set->size() == 0 {
        return &null
    }

    var args: [*Type]
    args.push(unwrap!(tu->sc->builtin(BuiltinKind::Void)))
    for var i: usize = 0; i < set->size(); ++i {
        args.push((*set)[i])
    }

    if !PanicSets(tu->sc).canonicalize(&args) {
        return &null
    }

    var a: [*Type]
    a.push(unwrap!(elem))
    for var i: usize = 1; i < args.size(); ++i {
        a.push(args[i])
    }

    return tu->sc->lang_record(WellKnownType::PanicYield, &a)
}

/// What a call of `f` returns, `rt` being the result read at the call: for
/// a generator whose panic set is declared (an override's being its base's,
/// panic_gen_set), the handle that carries the set,
/// `PanicYield<T, E...>` over the element of its `Yield<T>`; `rt` for every
/// other function, an `eval` generator, and a set that is inferred. Such a
/// call cannot panic, its steps do (Compiler/Spec/Panic.md#generators); a
/// `fn` value of the generator has this result and no set. A set that names
/// a parameter gives a handle that does too, read at the call like the rest
/// of the result, then put back in order (panic_yield_canonical).
pub fn panic_gen_handle(tu: *TypeUtil, f: *Declarations::FunctionDecl, rt: *Type?) -> *Type? {
    if rt == &null
        || f->is_eval()
        || !panic_generator(tu, f)
        || !tu->is_lang(rt, WellKnownType::Yield) {
        return rt
    }

    var set: [*Type]
    if !panic_gen_set(tu, f, &set) {
        return rt
    }

    var args = tu->record_args(rt)
    if args.size() == 0 {
        return rt
    }

    var *h? = panic_yield_of(tu, args[0], &set)
    return if (h != &null) => (h) else => rt
}

/// The set the handle of generator `f` carries, into `out`. An override
/// returns its base method's result whatever its own set, and a conformer
/// the requirement's (Compiler/Spec/Panic.md#generators), so its handle
/// carries that method's set, read through the base or interface it meets
/// it at; any other generator's is its declared set. False when that set is
/// not declared.
pub fn panic_gen_set(tu: *TypeUtil, f: *Declarations::FunctionDecl, out: *[*Type]) -> bool {
    var bt:    *Type? = null
    var *base?        = panic_gen_base(tu, f, &bt)
    if base != &null && panic_generator(tu, base) {
        var raw: [*Type]
        if !panic_gen_set(tu, unwrap!(base), &raw) {
            return false
        }

        var sub = Substitution(tu->sc)
        if bt != &null {
            sub.bind_from_record(bt)
        }

        for var i: usize = 0; i < raw.size(); ++i {
            var *t = raw[i]
            if bt != &null && panic_dep(t) {
                var *x? = sub.substitute(t)
                if x == &null {
                    return false
                }

                t = x
            }

            pset_add(tu, out, t)
        }

        return true
    }

    if !f->has_panic_set() {
        return false
    }

    return canonical_set(tu, &f->panic_set, out)
}

/// `t` with its set in the canonical order again when it is a handle: a
/// substitution can reorder a set that named parameters, or make two of its
/// elements one, and every former of one set must name one type.
pub fn panic_yield_canonical(tu: *TypeUtil, t: *Type?) -> *Type? {
    if !tu->is_lang(t, WellKnownType::PanicYield) {
        return t
    }

    var args         = tu->record_args(t)
    var set: [*Type]
    for var i: usize = 1; i < args.size(); ++i {
        set.push(args[i])
    }

    var *h? = panic_yield_of(tu, args[0], &set)
    return if (h != &null) => (h) else => t
}

/// The panic set a `PanicYield<T, E...>` `t` carries, into `out`; false when
/// `t` is no such handle.
pub fn panic_handle_set(tu: *TypeUtil, t: *Type?, out: *[*Type]) -> bool {
    if !tu->is_lang(t, WellKnownType::PanicYield) {
        return false
    }

    var args = tu->record_args(t)
    for var i: usize = 1; i < args.size(); ++i {
        pset_add(tu, out, args[i])
    }

    return true
}

/// `f` is `next` of a `PanicYield`: a step of the generator a handle holds,
/// which may panic with the handle's set (panic_call_set).
pub fn panic_yield_step(tu: *TypeUtil, f: *Declarations::FunctionDecl?) -> bool {
    var *nx? = tu->lang_member(WellKnownType::PanicYield, "next", true)
    if f == &null || nx == &null {
        return false
    }

    return tu->pattern_of(unsafe (f as *Decl)) == nx
}

/// The handle a `for` loop drives when it is neither a generator function's
/// call nor a record's `op in` (panic_loop_generator): a variable, a field or
/// a call of a function that returns one. Null over anything else.
pub fn panic_loop_handle(tu: *TypeUtil, n: *RangedForStmt) -> *Type? {
    if n->is_eval || n->iter_op != &null || n->iterable == &null {
        return &null
    }

    var call: *CallExpr? = null
    if panic_loop_generator(tu, n, &call) != &null {
        return &null
    }

    var *t? = panic_recv_value(tu, unwrap!(n->iterable)->type_)
    return if (tu->is_lang(t, WellKnownType::PanicYield)) => (t) else => &null
}

/// `t` has a component that names a type parameter.
pub fn panic_dep(t: *Type?) -> bool {
    return t != &null && (t->is_dependent() || t->is_instantiation_dependent())
}

/// `t`'s value type: a pointer, a reference and a nullable stripped (a
/// receiver read through `->`, `?.`).
pub fn panic_recv_value(tu: *TypeUtil, t_in: *Type?) -> *Type? {
    if t_in == &null {
        return &null
    }

    var *t? = canon_unqual(t_in)
    for var guard: u32 = 0; t != &null && guard < 8; ++guard {
        if isa<PointerType>(t) {
            t = canon_unqual(cast<PointerType>(t)->pointee)
            continue
        }

        if isa<CXXLValueRefType>(t) {
            t = canon_unqual(cast<CXXLValueRefType>(t)->referee)
            continue
        }

        if isa<CXXRValueRefType>(t) {
            t = canon_unqual(cast<CXXRValueRefType>(t)->referee)
            continue
        }

        if isa<NullableType>(t) {
            t = canon_unqual(cast<NullableType>(t)->inner)
            continue
        }

        break
    }

    return t
}

/// The receiver a call is made through: `r` of `r.m()` / `r->m()`, the
/// value `f` of `f(x)` through its `op ()`, or the first argument of a
/// `::`-qualified method call (`I::m(x)`). Null for a free call.
pub fn panic_call_receiver(tu: *TypeUtil,
                           c:  *CallExpr?,
                           f:  *Declarations::FunctionDecl?) -> *Type? {
    if c == &null {
        return &null
    }

    var *e? = tu->strip_parens(c->callee)
    if c->functor_op != &null {
        return if (e != &null) => (panic_recv_value(tu, e->type_)) else => &null
    }

    if e != &null && isa<ChainExpr>(e) {
        var *ch = cast<ChainExpr>(e)
        var n   = ch->steps.size()
        if n > 0 {
            var *last = ch->steps.get(n - 1)
            if last->access_kind != ChainExpr::AccessKind::ColonColon {
                if n >= 2 {
                    return panic_recv_value(
                        tu,
                        ch->steps.get(n - 2)->resolved_type,
                    )
                }

                if ch->base != &null {
                    return panic_recv_value(tu, unwrap!(ch->base)->type_)
                }

                return &null
            }
        }
    }

    var *obj? = object_arg(c, f)
    // shortcut: a construction answers its first argument, which is not its
    // object. Null is right, once a generic constructor's by-value parameter
    // is handed over as a function's is (MoveCheck::_pass_dest)
    if f != &null && c->ctor_decl != &null && c->args.size() > 0 {
        obj = c->args[0]
    }

    return if (obj != &null) => (panic_recv_value(tu, obj->type_)) else => &null
}

/// The record `r` is, or derives, whose pattern is `owner`, read through
/// `r`'s arguments hop by hop (`class D derives Box<i32>`: a `d.get()`
/// reaches Box's method at `Box<i32>`); null when none is.
pub fn panic_base_at(tu: *TypeUtil, r_in: *Type?, owner: *Decl?, depth: u32) -> *Type? {
    if r_in == &null || depth > 32 {
        return &null
    }

    var *r? = canon_unqual(r_in)
    if r == &null || !isa<RecordType>(r) {
        return &null
    }

    var *rd? = tu->record_decl(r)
    if rd == &null {
        return &null
    }

    if NameLookup::representative(tu->pattern_of(rd)) == owner {
        return r
    }

    var *body? = tu->sc->record_body(r)
    if body == &null
        || !isa_and_present<Declarations::ClassDecl>(
            NameLookup::representative(body),
        ) {
        return &null
    }

    var *cd = cast<Declarations::ClassDecl>(unwrap!(NameLookup::representative(body)))

    for var i: usize = 0; i < cd->derives_list.size(); ++i {
        var *e = cd->derives_list.get(i)
        if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
            continue
        }

        var *b? = canon_unqual(e->base->canonical)
        if panic_dep(b) {
            var sub = Substitution(tu->sc)
            sub.bind_from_record(r)
            var *x? = sub.substitute(b)
            if x != &null {
                b = canon_unqual(x)
            }
        }

        var *hit? = panic_base_at(tu, b, owner, depth + 1)
        if hit != &null {
            return hit
        }
    }

    return &null
}

/// `owner`'s type parameters, each still unbound in `d`, bound to
/// itself: a call inside the generic that names its own members at its own
/// parameters (`self.m()` in `Box<T>`, `f(x)` recursing at `T`) reads the
/// callee's set as written.
pub fn panic_bind_self(tu: *TypeUtil, d: *Deduction, owner_in: *Decl?) {
    if owner_in == &null {
        return
    }

    var *owner? = NameLookup::representative(owner_in)
    var gps     = decl_generic_params(owner)
    for var i: usize = 0; i < gps.size(); ++i {
        var *gp = gps[i]
        if is_null_addr(gp) {
            continue
        }

        if gp->is_pack {
            if !d->pack_open(owner, gp->index) {
                d->push_pack(
                    owner,
                    gp->index,
                    tu->sc->types->generic_param(owner, gp->index, true),
                )
            }

            continue
        }

        if d->lookup(owner, gp->index) == &null {
            d->bind(
                owner,
                gp->index,
                tu->sc->types->generic_param(owner, gp->index, false),
            )
        }
    }
}

/// `f`'s own (and its extension's) type parameters from what the call
/// chose: the instance's arguments, or the dependent arguments a call in a
/// generic body records (Substitution::bind_instance_args).
pub fn panic_bind_args(tu: *TypeUtil,
                       d:  *Deduction,
                       f:  *Declarations::FunctionDecl,
                       c:  *CallExpr?) {
    if c == &null {
        return
    }

    var args: [*Type]
    var *ie?          = c->instance
    if ie != &null {
        for var i: usize = 0; i < ie->args.size(); ++i {
            args.push(ie->args[i])
        }
    } else {
        for var i: usize = 0; i < c->dep_args.size(); ++i {
            args.push(c->dep_args[i])
        }
    }

    d->bind_instance_args(f, args, true)
}

/// Bind what `f`'s set may name, for the call `c` through receiver `recv`
/// (either may be null): false when a requirement's declaring interface
/// is not found (no bound, no qualifier declares it).
pub fn panic_bind_call(tu:   *TypeUtil,
                       d:    *Deduction,
                       f:    *Declarations::FunctionDecl,
                       c:    *CallExpr?,
                       recv: *Type?) -> bool {
    var *dc? = f->semantic_dc
    var *owner? = if (dc != &null && dc->owner_decl() != &null) => (NameLookup::representative(
                      dc->owner_decl(),
                  ))
                  else => null
    if owner != &null && isa<Declarations::InterfaceDecl>(owner) {
        // A requirement means its declared set at the interface's arguments
        // the call goes through (Compiler/Spec/Generics.md#substitution): a written qualifier, or the
        // receiver's first bound that declares it.
        var di: *Type? = null
        if c != &null && c->witness_iface != &null {
            di = d->declaring_instance(f, c->witness_iface)
        }

        if di == &null && recv != &null {
            var bs = Substitution(tu->sc).bound_ifaces(recv)
            for var i: usize = 0; i < bs.size() && di == &null; ++i {
                di = d->declaring_instance(f, bs[i])
            }

            // A concrete receiver conforming to a generic interface is the
            // row's instance: the bound list of a concrete type is empty.
        }

        if di != &null {
            d->bind_from_record(di)
        } else if decl_generic_params(owner).size() > 0 {
            return false
        }

        panic_bind_args(tu, d, f, c)
        panic_bind_self(tu, d, f)
        return true
    }

    if owner != &null && isa<Declarations::ExtensionDecl>(owner) {
        // A generic extension's parameters are those its target names
        // (`extend <K, V> HashMap<K, V>`): read off the receiver's record
        // for that target, which no record's pattern is the extension for.
        var *ext        = cast<Declarations::ExtensionDecl>(owner)
        var tgt: *Type? = null
        if ext->target != &null && unwrap!(ext->target)->canonical != &null {
            tgt = canon_unqual(unwrap!(ext->target)->canonical)
        }

        if tgt != &null && isa<RecordType>(tgt) && decl_generic_params(owner).size() > 0 {
            var *td?        = tu->record_decl(tgt)
            var r:   *Type? = null
            if td != &null {
                r = panic_base_at(
                    tu,
                    panic_recv_value(tu, recv),
                    NameLookup::representative(tu->pattern_of(td)),
                    0,
                )
            }

            if r != &null && isa<RecordType>(r) {
                d->bind_extension_of(f, cast<RecordType>(r))
            }
        }
    } else if owner != &null && decl_generic_params(owner).size() > 0 {
        var *r? = panic_base_at(tu, panic_recv_value(tu, recv), owner, 0)
        if r != &null {
            d->bind_from_record(r)
        }

        panic_bind_self(tu, d, owner)
    }

    var *x? = decl_extension_of(f)
    panic_bind_args(tu, d, f, c)
    if x != &null {
        panic_bind_self(tu, d, x)
    }

    panic_bind_self(tu, d, f)
    return true
}

/// `f`'s set as the call `c` (through receiver `recv`) sees it: `f`'s
/// final set with every type parameter it names read at the call's
/// arguments. A concrete set is `f`'s own. Unbound when a parameter
/// it names is not bound here.
pub fn panic_call_set(tu:   *TypeUtil,
                      f:    *Declarations::FunctionDecl,
                      c:    *CallExpr?,
                      recv: *Type?,
                      out:  *[*Type]) -> PanicKnown {
    // A step of a generator handle: its set is the handle's.
    if panic_yield_step(tu, f) {
        panic_handle_set(tu, recv, &*out)
        return if (out->size() > 0) => (PanicKnown::Set) else => PanicKnown::No
    }

    // An override's or a conformer's steps carry its handle's set, the
    // base's or the requirement's.
    var raw: [*Type]
    var k            = PanicKnown::Set
    var bt:  *Type?  = null
    if !(panic_generator(tu, f)
        && panic_gen_base(tu, f, &bt) != &null
        && panic_gen_set(tu, f, &raw)) {
        raw.clear()
        k = panic_set_of_fn(tu, f, &raw)
    }

    if k != PanicKnown::Set {
        return k
    }

    var dep = false
    for var i: usize = 0; i < raw.size(); ++i {
        if panic_dep(raw[i]) {
            dep = true
        }
    }

    if !dep {
        for var i: usize = 0; i < raw.size(); ++i {
            pset_add(tu, out, raw[i])
        }

        return PanicKnown::Set
    }

    var d = Deduction(tu->sc, &null)
    if !panic_bind_call(tu, &d, f, c, recv) {
        return PanicKnown::Unbound
    }

    for var i: usize = 0; i < raw.size(); ++i {
        var *s? = d.substitute(raw[i])
        if s == &null {
            return PanicKnown::Unbound
        }

        pset_add(tu, out, s)
    }

    return PanicKnown::Set
}

/// `t` read through `f`'s call `c` (panic_call_set's bindings): a
/// callee's dependent panic result as this call receives it, or null when
/// a parameter it names is not bound here. A requirement's `Self` is `recv`.
/// With no call (the `op in` a loop selects) the receiver alone binds.
pub fn panic_call_type(tu:   *TypeUtil,
                       f:    *Declarations::FunctionDecl,
                       c:    *CallExpr?,
                       recv: *Type?,
                       t:    *Type?) -> *Type? {
    if t == &null || !panic_dep(t) {
        return t
    }

    var d = Deduction(tu->sc, &null)
    if !panic_bind_call(tu, &d, f, c, recv) {
        return &null
    }

    var *x? = d.substitute(t)
    // Self before the interface's parameters: in a generic interface it is
    // `I<E>`, which they would turn into an instance that is not Self. What
    // `recv` names is the caller's, and stays.
    var *s? = d.through_receiver(f, recv, t)
    if x == &null || s == t {
        return x
    }

    d.keep_unbound = true
    return d.substitute(s)
}

/// How deeply `t` nests types (a record's arguments, a pointee): the
/// solve's guard against a recursion at ever-larger arguments.
pub fn panic_type_depth(t: *Type?, budget: u32) -> u32 {
    if t == &null || budget == 0 {
        return 0
    }

    var *c? = canon_unqual(t)
    if c == &null {
        return 0
    }

    if isa<PointerType>(c) {
        return 1 + panic_type_depth(cast<PointerType>(c)->pointee, budget - 1)
    }

    if isa<NullableType>(c) {
        return 1 + panic_type_depth(cast<NullableType>(c)->inner, budget - 1)
    }

    if isa<RecordType>(c) {
        var *r     = cast<RecordType>(c)
        var m: u32 = 0
        for var i: usize = 0; i < r->args.size(); ++i {
            var x = panic_type_depth(r->args[i], budget - 1)
            if x > m {
                m = x
            }
        }

        return 1 + m
    }

    return 1
}

/// How a parameter reaches C++, for matching an override against the method
/// it overrides: C++ compares the declared parameter types (top-level cv
/// dropped), so a Kairo `x: D` (by value; ParamPassInference leaves an
/// override alone) does not override a C++ `const D&` (SI8), while a Kairo
/// `const x: D` (Speller::_param_type: `const D&`) does. 0 by value, 1
/// `T&`, 2 `T&&`; `inner_const` is the referee's const.
pub fn override_param_shape(p: *Declarations::ParamDecl, t: *Type?, inner_const: *bool) -> u8 {
    *inner_const = false
    var *c? = canon_unqual(t)
    if c != &null && isa<CXXLValueRefType>(c) {
        var *r = cast<CXXLValueRefType>(c)->referee
        *inner_const = !is_null_addr(r)
            && (canon_has_const(r) || r->canonical != &null && canon_has_const(r->canonical))
        return 1
    }

    if c != &null && isa<CXXRValueRefType>(c) {
        return 2
    }

    if p->mode == ParamMode::Inout {
        *inner_const = p->is_const
        return 1
    }

    if p->mode == ParamMode::Move {
        return 2
    }

    if p->is_const
        && c != &null
        && (c->kind == TypeKind::RecordType || c->kind == TypeKind::GenericParamType) {
        *inner_const = true
        return 1
    }

    return 0
}

/// The type a parameter's C++ type is about: the referee of a C++ reference,
/// else the parameter's own type, unqualified either way.
pub fn override_param_core(t: *Type?) -> *Type? {
    var *c? = canon_unqual(t)
    if c != &null && isa<CXXLValueRefType>(c) {
        return canon_unqual(cast<CXXLValueRefType>(c)->referee)
    }

    if c != &null && isa<CXXRValueRefType>(c) {
        return canon_unqual(cast<CXXRValueRefType>(c)->referee)
    }

    return c
}

/// `x` (the override's) and `y` (the base's, typed `yt` after the base's
/// arguments) are the same C++ parameter type: one C++ function on this
/// target (TypeUtil::cxx_same, as R052E asks), so `*T` over an `unsafe *T`
/// virtual overrides it, as clang will make it do, and `*T?` does not.
pub fn override_param_same(tu: *TypeUtil,
                           x:  *Declarations::ParamDecl,
                           y:  *Declarations::ParamDecl,
                           yt: *Type?) -> bool {
    var xc = false
    var yc = false
    var xs = override_param_shape(x, unwrap!(x->type_)->canonical, &xc)
    var ys = override_param_shape(y, yt, &yc)
    if xs != ys || xc != yc {
        return false
    }

    var *a? = override_param_core(unwrap!(x->type_)->canonical)
    var *b? = override_param_core(yt)
    return a != &null && b != &null && tu->cxx_same(a, b, true)
}

/// The `virtual`, `override` and `final` methods of `bc`, filed by name.
priv fn virtual_names_of(tu: *TypeUtil, bc: *Declarations::ClassDecl) -> *MethodNames {
    var *names = &tu->sc->virtual_names
    var n      = bc->methods.size()
    if names->has(bc, n) {
        return names
    }

    names->begin(bc, n)
    for var i = n; i > 0; --i {
        var *b = bc->methods[i - 1]
        if is_null_addr(b)
            || b->abi != Declarations::AbiKind::Virtual
                && b->abi != Declarations::AbiKind::Override
                && !b->is_final() {
            continue
        }

        names->add(bc, overridden_name(tu, b), i - 1)
    }

    return names
}

/// The name an override is matched by. An operator has no name to spell
/// (FunctionDecl::name): it is matched by its symbol.
priv fn overridden_name(tu: *TypeUtil, m: *Declarations::FunctionDecl) -> string {
    return if (m->is_operator) => (OperatorFacts::symbol(m)) else => tu->decl_name(m)
}

/// `b` is a method `m` may meet, as an override of a virtual or a
/// conformer of a requirement: the same kind (operator or not), name `nm`
/// (overridden_name), arity, receiver constness and `unsafe`, and each
/// parameter one C++ type (override_param_same), `b`'s read through `sub`
/// when `generic`. `loose`: name and arity only.
priv fn same_method_shape(tu:       *TypeUtil,
                          m:        *Declarations::FunctionDecl,
                          b:        *Declarations::FunctionDecl,
                          const nm: string,
                          sub:      *Substitution,
                          generic:  bool,
                          loose:    bool) -> bool {
    if b->is_operator != m->is_operator {
        return false
    }

    if b->params.size() != m->params.size() {
        return false
    }

    if overridden_name(tu, b) != nm {
        return false
    }

    if loose {
        return true
    }

    // `const self` beside a plain-`self` virtual is another method
    // (classes-inheritance.mdx), as in C++, where a const member
    // never overrides a non-const one: CallConvCheck's
    // overrides_virtual then wrote `override` on it, and clang
    // dropped the declaration. The loop below skips the
    // `self` parameters, so the receiver is compared here.
    if m->is_const() != b->is_const() {
        return false
    }

    // `unsafe` is an overload axis (unsafe.mdx): an unsafe method
    // never overrides a safe virtual nor a safe one an unsafe, as
    // `const self` above
    if m->is_unsafe() != b->is_unsafe() {
        return false
    }

    for var p: usize = 0; p < m->params.size(); ++p {
        var *x = m->params[p]
        var *y = b->params[p]
        if is_null_addr(x) || is_null_addr(y) {
            return false
        }

        if x->is_self || y->is_self {
            continue
        }

        if x->type_ == &null || y->type_ == &null || unwrap!(y->type_)->canonical == &null {
            return false
        }

        var *yt? = unwrap!(y->type_)->canonical
        // a type nested in the base is the instance's: `Sink<f64>::Row`
        if generic && (panic_dep(yt) || unwrap!(yt)->in_generic_owner()) {
            var *ys? = sub->substitute(yt)
            if ys != &null {
                yt = ys
            }
        }

        if !override_param_same(tu, x, y, yt) {
            return false
        }
    }

    return true
}

/// The record whose methods and bases `bt`, a base as a class derives it,
/// has: the specialization that serves the instance, Kairo's or C++'s, else
/// the primary template. Clang completes a closed C++ instance, where
/// `typename Id<T>::type` is a type and a nested `Mode` is this instance's
/// own; its types are Kairo's spelling of the arguments (TypeImport), and
/// where two arguments are one C++ type, TypeUtil::cxx_same reads them as one.
/// `known` is false when another record may serve `bt` than the one
/// answered: its arguments are still open, or clang could not complete it.
priv fn base_body(tu: *TypeUtil, bt: *Type, known: *bool) -> *Decl? {
    var *d? = tu->record_decl(bt)
    if bt->is_dependent() || bt->is_instantiation_dependent() {
        *known = !specialized(tu, bt)
    } else {
        *known = !MemberLookup::filled_by_clang(d) || MemberLookup::ensure_filled(tu->sc, d)
    }

    return NameLookup::representative(tu->sc->record_body(bt))
}

/// Some instance of the generic record `bt` names may have a body other
/// than its primary's. The registry holds no C++ specialization over a value
/// or a template argument, which imports as an opaque type.
priv fn specialized(tu: *TypeUtil, bt: *Type) -> bool {
    var *p? = NameLookup::representative(tu->pattern_of(tu->record_decl(bt)))
    var specs: [*Decl]
    if !is_null_addr(tu->sc->instances) {
        tu->sc->instances->specs_of(p, &specs)
    }

    if specs.size() > 0 {
        return true
    }

    if !decl_is_imported(p) {
        return false
    }

    var gps = decl_generic_params(p)
    for var i: usize = 0; i < gps.size(); ++i {
        if gps[i]->is_const_param {
            return true
        }
    }

    var args = tu->record_args(bt)
    for var i: usize = 0; i < args.size(); ++i {
        if isa_and_present<OpaqueFFIType>(canon_unqual(args[i])) {
            return true
        }
    }

    return false
}

/// `loose`: name and arity only, the parameter types unread: the base
/// method an `override` was meant for when no parameter list matches (SI8).
/// `out_open` is set when some base's methods cannot be read here (a type
/// parameter, an unresolved or imported base): a null result then does not
/// prove that no base declares the method. `finals`: the nearest `final`
/// method that has a slot to lock instead; one that is not virtual itself
/// and has no virtual above it has none, and `m` overrides another base's.
/// `known_only`, which `finals` implies, is for a caller that refuses `m`:
/// a base another specialization may serve (base_body) is passed over.
pub fn overridden_at(tu:         *TypeUtil,
                     cd:         *Declarations::ClassDecl,
                     m:          *Declarations::FunctionDecl,
                     out_base:   *(*Type?),
                     loose:      bool,
                     out_open:   *bool,
                     finals:     bool = false,
                     known_only: bool = false) -> *Declarations::FunctionDecl? {
    *out_open = false
    // A constructor not written `override` or `virtual` replaces nothing.
    if m->abi != Declarations::AbiKind::Override
        && m->abi != Declarations::AbiKind::Virtual
        && decl_is_ctor(m, tu->sc->ctx) {
        return &null
    }

    var nm   = overridden_name(tu, m)
    var seen = llvm::DenseSet<u64>()
    var todo = llvm::SmallVector<*Type, 2>()
    var sub  = Substitution(tu->sc)
    // Instances walked. A base cycle whose arguments grow (SC002E) has no
    // last one, so past a limit an instance is not read, nor its bases.
    var instances: usize = 0
    for var i: usize = 0; i < cd->derives_list.size(); ++i {
        var *e = cd->derives_list.get(i)
        if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
            *out_open = true
            continue
        }

        todo.push_back(unwrap!(canon_unqual(e->base->canonical)))
        // A base that is the class's type parameter: the virtuals its
        // body overrides are the ones its bound's class declares.
        var pb = tu->param_edge_bases(&null, e)

        for var j: usize = 0; j < pb.size(); ++j {
            *out_open = true
            todo.push_back(unwrap!(canon_unqual(pb[j])))
        }
    }

    var k: usize = 0
    while k < todo.size() {
        var *bt = todo[k]
        k += 1
        var *bd0? = tu->record_decl(bt)
        if bd0 == &null {
            *out_open = true
            continue
        }

        var known = true
        var *d?   = base_body(tu, bt, &known)
        if decl_is_imported(d) || !known {
            *out_open = true
        }

        if !known && (finals || known_only) {
            continue
        }

        // Each instance is a base of its own: `Sink<i32>` and `Sink<string>`
        // declare two methods.
        var generic = decl_is_generic(bd0)
        var key     = if (generic) => (bt as usize) else => unwrap!(d) as usize
        if !seen.insert(key as u64).second {
            continue
        }

        var *bc? = dyn_cast_if_present<Declarations::ClassDecl>(d)
        if bc == &null {
            continue
        }

        if generic {
            instances += 1
            if instances > 64 {
                *out_open = true
                continue
            }

            sub.bindings = []
            sub.packs    = []
            sub.bind_from_record(bt)
        }

        // A few methods are read in place; of many, the ones so named.
        var *names       = &tu->sc->virtual_names
        var count        = bc->methods.size()
        var named        = count > 8
        var entry        = usize::MAX
        var i:     usize = 0
        if named {
            names = virtual_names_of(tu, unwrap!(bc))
            entry = names->first(unwrap!(bc), nm)
            i = if (entry != usize::MAX) => (names->method(entry)) else => count
        }

        while i < count {
            var *b = bc->methods[i]
            if named {
                entry = names->after(entry)
                i = if (entry != usize::MAX) => (names->method(entry)) else => count
            } else {
                i += 1
            }

            if is_null_addr(b) {
                continue
            }

            var slot = b->abi == Declarations::AbiKind::Virtual
                || b->abi == Declarations::AbiKind::Override
            if finals && !b->is_final() || !finals && !slot {
                continue
            }

            if !same_method_shape(tu, m, b, nm, &sub, generic, loose) {
                continue
            }

            if !slot && panic_overridden(tu, unwrap!(bc), b) == &null {
                continue
            }

            *out_base = bt
            return b
        }

        for var i: usize = 0; i < bc->derives_list.size(); ++i {
            var *e = bc->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                *out_open = true
                continue
            }

            var *nb? = canon_unqual(e->base->canonical)
            if generic && panic_dep(nb) {
                var *x? = sub.substitute(nb)
                if x != &null {
                    nb = canon_unqual(x)
                }
            }

            todo.push_back(unwrap!(nb))
        }
    }

    return &null
}

/// panic_overridden, and the base record it was found in, `out_base`, as
/// `cd` derives it (`B<i32>` for `class D derives B<i32>`): a generic
/// base's method is read through it (its parameters, its panic set).
/// A generic base is walked as the body that serves it (base_body), each
/// hop's bases read through the hop's arguments.
pub fn panic_overridden_at(tu:       *TypeUtil,
                           cd:       *Declarations::ClassDecl,
                           m:        *Declarations::FunctionDecl,
                           out_base: *(*Type?)) -> *Declarations::FunctionDecl? {
    var open = false
    return overridden_at(tu, cd, m, out_base, false, &open)
}

/// The method `m` overrides: the nearest base's virtual or override
/// method of its name, arity and parameter types.
pub fn panic_overridden(tu: *TypeUtil,
                        cd: *Declarations::ClassDecl,
                        m:  *Declarations::FunctionDecl) -> *Declarations::FunctionDecl? {
    var bt: *Type? = null
    return panic_overridden_at(tu, cd, m, &bt)
}

/// The method `f` overrides when it is written `override`, and through
/// `out_bt` the base it is read through (a generic base's instance); null
/// for any other function.
pub fn panic_overridden_by(tu:     *TypeUtil,
                           f:      *Declarations::FunctionDecl,
                           out_bt: *(*Type?)) -> *Declarations::FunctionDecl? {
    *out_bt = &null
    if f->abi != Declarations::AbiKind::Override {
        return &null
    }

    var *dc?                           = f->semantic_dc
    var cd:  *Declarations::ClassDecl? = null
    if dc != &null && dc->owner_decl() != &null {
        cd = dyn_cast_if_present<Declarations::ClassDecl>(dc->owner_decl())
    }

    if cd == &null {
        return &null
    }

    return panic_overridden_at(tu, unwrap!(cd), f, out_bt)
}

/// The interface requirement `f` implements, from the conformance rows
/// ConformanceChecking recorded: those declared by `f`'s owner (`class
/// X impl I`, `extend X impl I` holding it) and, for a record's own
/// method, by its extensions (`extend X impl I` met by X's member).
/// Null for a method that implements none. The first row wins; one
/// method meeting two requirements with different sets is not reconciled.
pub fn panic_requirement_of(ml:      *MemberLookup,
                            f:       *Declarations::FunctionDecl,
                            out_row: *(*ConformanceRow?)) -> *Declarations::FunctionDecl? {
    if is_null_addr(ml->sc->instances) {
        return &null
    }

    var *dc? = f->semantic_dc
    if dc == &null || dc->owner_decl() == &null {
        return &null
    }

    var *owner?         = NameLookup::representative(dc->owner_decl())
    var by:     [*Decl]
    if isa_and_present<Declarations::ExtensionDecl>(owner) {
        by.push(unwrap!(owner))
    } else if isa_and_present<Declarations::ClassDecl>(owner)
        || isa_and_present<Declarations::StructDecl>(owner) {
        by.push(unwrap!(owner))
        var unsafe *exts = ml->extensions_of_decl(owner)
        if exts != &null {
            for var i: usize = 0;
            i < exts->size();
            ++i {
                by.push(unsafe ((*exts)[i] as *Decl))
            }
        }
    } else {
        return &null
    }

    var *me?                    = NameLookup::representative(f)
    var rows: [*ConformanceRow]
    for var i: usize = 0; i < by.size(); ++i {
        ml->sc->instances->declared_rows(by[i], &rows)
    }

    for var r: usize = 0; r < rows.size(); ++r {
        var *row = rows[r]
        if is_null_addr(row) {
            continue
        }

        for var i: usize = 0; i < row->witnesses.size() && i < row->reqs.size(); ++i {
            var *w? = row->witnesses[i]
            if w == &null || NameLookup::representative(w) != me {
                continue
            }

            var *q? = dyn_cast<Declarations::FunctionDecl>(row->reqs[i])
            if q != &null && row->reqs[i] != me {
                *out_row = row
                return q
            }
        }
    }

    return &null
}

/// The function whose panic result a call of `f` returns, or null when the
/// call returns its plain value. The base method `f` overrides, when a call of
/// that one can panic: C++ wants one return type through the vtable; `out_bt`
/// is the base it is read through. Else the requirement `f` meets, when a
/// call of that one can: the witness names its type; `out_row` is the
/// conformance. Else `f`, when its own set is not empty.
pub fn panic_result_source(tu:      *TypeUtil,
                           ml:      *MemberLookup,
                           f:       *Declarations::FunctionDecl?,
                           out_bt:  *(*Type?),
                           out_row: *(*ConformanceRow?)) -> *Declarations::FunctionDecl? {
    *out_bt  = &null
    *out_row = &null

    // A generator's call returns its handle, whatever its set: the error
    // reaches the loop at a step. A `: type` body has no set to close.
    if f == &null
        || f->is_poisoned()
        || f->is_noreturn
        || panic_in_duck(unwrap!(f))
        || panic_generator(tu, f) {
        return &null
    }

    var at:    *Type?           = null
    var via:   *ConformanceRow? = null
    var *base?                  = panic_overridden_by(tu, unwrap!(f), out_bt)
    if base != &null && panic_result_source(tu, ml, base, &at, &via) != &null {
        return base
    }

    *out_bt = &null
    var *req? = panic_requirement_of(ml, unwrap!(f), out_row)
    if req != &null && panic_result_source(tu, ml, req, &at, &via) != &null {
        return req
    }

    *out_row = &null
    if f->panic_result != &null {
        return f
    }

    var set: [*Type]
    return if (panic_set_of_fn(tu, f, &set) == PanicKnown::Set) => (f) else => &null
}

/// The requirement of an interface that generator method `f` meets under an
/// `impl` clause its owner writes (a class's, struct's or union's own, or
/// an `extend` block's, those of a record's own method included), and
/// through `out_at` the interface instance it is read through
/// (`Src<IOError>`); null for any other function. Conformance is checked
/// after typing, so the clauses are read as written: the first requirement
/// that is a generator and has `f`'s shape (same_method_shape) wins. A
/// conformer not found here keeps its own handle, which its witness
/// converts.
pub fn panic_conformed_by(tu:     *TypeUtil,
                          f:      *Declarations::FunctionDecl,
                          out_at: *(*Type?)) -> *Declarations::FunctionDecl? {
    *out_at = &null
    var *dc? = f->semantic_dc
    if !f->is_method() || dc == &null || dc->owner_decl() == &null {
        return &null
    }

    var *owner?         = NameLookup::representative(dc->owner_decl())
    var edges:  [*Type]
    if isa_and_present<Declarations::ExtensionDecl>(owner) {
        panic_edges_into(&cast<Declarations::ExtensionDecl>(unwrap!(owner))->implements, &edges)
    } else if isa_and_present<Declarations::ClassDecl>(owner)
        || isa_and_present<Declarations::StructDecl>(owner)
        || isa_and_present<Declarations::UnionDecl>(owner) {
        var own = decl_implements(owner)
        panic_edges_into(&own, &edges)
        var        ml    = MemberLookup(tu->sc)
        var unsafe *exts = ml.extensions_of_decl(owner)
        if exts != &null {
            for var i: usize = 0; i < exts->size(); ++i {
                panic_edges_into(&(*exts)[i]->implements, &edges)
            }
        }
    }

    var nm = overridden_name(tu, f)
    for var e: usize = 0; e < edges.size(); ++e {
        var *d? = tu->record_decl(edges[e])
        if d == &null {
            continue
        }

        var *id? = dyn_cast_if_present<Declarations::InterfaceDecl>(
            NameLookup::representative(tu->pattern_of(d)),
        )

        if id == &null || id->compose_state != (Declarations::ComposeState::Done as u8) {
            continue
        }

        var generic = decl_generic_params(id).size() > 0
        var sub     = Substitution(tu->sc)
        if generic {
            sub.bind_from_record(edges[e])
        }

        for var i: usize = 0; i < id->requirements.size(); ++i {
            var *rq = id->requirements.get(i)
            var *q? = dyn_cast_if_present<Declarations::FunctionDecl>(rq->decl)
            if q == &null
                || !panic_generator(tu, q)
                || !same_method_shape(tu, f, q, nm, &sub, generic, false) {
                continue
            }

            // A requirement derived from a parent interface is read at the
            // instance of the parent the clause's interface names.
            var *at? = if (generic && !is_null_addr(rq->source)) => (sub.substitute(
                           rq->source,
                       ))
                       else => &null
            *out_at = if (at != &null) => (at) else => edges[e]
            return q
        }
    }

    return &null
}

/// `edges`' interface types, canonical, appended to `out`.
priv fn panic_edges_into(edges: *FrozenList<Declarations::InheritEdge>, out: *[*Type]) {
    for var i: usize = 0; i < edges->size(); ++i {
        var *e = edges->get(i)
        if !is_null_addr(e) && !is_null_addr(e->base) && e->base->canonical != &null {
            out->push(unwrap!(canon_unqual(e->base->canonical)))
        }
    }
}

/// The method whose handle generator `f` returns: the virtual or base
/// method it overrides, else the interface requirement it meets
/// (panic_conformed_by), and through `out_at` where that is read.
pub fn panic_gen_base(tu:     *TypeUtil,
                      f:      *Declarations::FunctionDecl,
                      out_at: *(*Type?)) -> *Declarations::FunctionDecl? {
    var *b? = panic_overridden_by(tu, f, out_at)
    return if (b != &null) => (b) else => panic_conformed_by(tu, f, out_at)
}

/// `sup`'s final set read through `at` (a base record `B<i32>`, an
/// interface instance `Src<IOError>`): what a subset rule holds an
/// override or a conformer to. `at` null, or a concrete set: the
/// set as it is. Unknown when a parameter it names is not bound by `at`.
pub fn panic_set_through(tu:  *TypeUtil,
                         sup: *Declarations::FunctionDecl,
                         at:  *Type?,
                         out: *[*Type]) -> PanicKnown {
    var raw: [*Type]
    var k            = panic_set_of_fn(tu, sup, &raw)
    if k != PanicKnown::Set {
        return k
    }

    var sub = Substitution(tu->sc)
    if at != &null {
        sub.bind_from_record(at)
    }

    for var i: usize = 0; i < raw.size(); ++i {
        var *t = raw[i]
        if panic_dep(t) && at != &null {
            var *x? = sub.substitute(t)
            if x == &null {
                return PanicKnown::Unknown
            }

            t = x
        }

        pset_add(tu, out, t)
    }

    return PanicKnown::Set
}

/// What witness `i` of `row` panics with that the requirement it meets does
/// not allow, into `out`: Set where there is some, Unknown where one of the
/// two sets is not solved
pub fn panic_beyond(tu:         *TypeUtil,
                    row:        *ConformanceRow,
                    i:          usize,
                    @inout out: [*Type]) -> PanicKnown {
    if i >= row->witnesses.size() || i >= row->reqs.size() {
        return PanicKnown::No
    }

    var *w? = dyn_cast_if_present<Declarations::FunctionDecl>(row->witnesses[i])
    var *q? = dyn_cast<Declarations::FunctionDecl>(row->reqs[i])
    if w == &null || q == &null || w == q {
        return PanicKnown::No
    }

    var a: [*Type]
    var k          = panic_set_of_fn(tu, w, &a)
    if k != PanicKnown::Set {
        return k
    }

    var *through? = if (i < row->sources.size()
                        && !is_null_addr(row->sources[i])) => (row->sources[i])
                    else => row->iface
    var b: [*Type]
    if panic_set_through(tu, q, through, &b) == PanicKnown::Unknown {
        return PanicKnown::Unknown
    }

    for var j: usize = 0; j < a.size(); ++j {
        if !pset_has(&b, a[j]) {
            out.push(a[j])
        }
    }

    return if (out.size() > 0) => (PanicKnown::Set) else => PanicKnown::No
}

/// Write `s` as the final set of `f`'s whole redeclaration chain.
pub fn panic_store_fn(ctx: *ASTContext,
                      f:   *Declarations::FunctionDecl?,
                      s:   *[*Type],
                      st:  Declarations::PanicSetState) {
    if f == &null {
        return
    }

    // A `where` member's chain links its siblings, each its own body.
    if f->where_lead != &null {
        f->panic_eff.from_vec(s, ctx)
        f->panic_state = st
        return
    }

    var *cur? = f
    for var guard: u32 = 0; guard < 4096; ++guard {
        unwrap!(cur)->panic_eff.from_vec(s, ctx)
        unwrap!(cur)->panic_state = st
        cur              = unsafe (unwrap!(cur)->next_in_chain() as *Declarations::FunctionDecl?)
        if cur == f || cur == &null {
            break
        }
    }
}

/// The set a `fn` value of type `t_in` panics with: the effect is part of
/// the `fn` type's canonical (CanonicalTypeStore::func), so the value's
/// type says it. A bare `panic` with no set is a closure or function value
/// whose set was never declared, which PanicEffectChecking reports where
/// it is written: unknown here.
pub fn panic_set_of_fn_type(tu: *TypeUtil, t_in: *Type?, @inout out: [*Type]) -> PanicKnown {
    if t_in == &null {
        return PanicKnown::No
    }

    var *t? = canon_unqual(tu->strip_nullable(canon_unqual(t_in)))
    if t == &null || !isa<FunctionPointerType>(t) {
        return PanicKnown::No
    }

    var *f = cast<FunctionPointerType>(t)
    if !f->canon_panics {
        return PanicKnown::No
    }

    if f->panic_set.size() == 0 {
        return PanicKnown::Unknown
    }

    for var i: usize = 0; i < f->panic_set.size(); ++i {
        out.push(f->panic_set[i])
    }

    return PanicKnown::Set
}

/// # the walk over one body

/// One site that may panic: a `panic` statement, or a call (any form X
/// resolved to a function) whose callee's set is not empty.
pub class PanicSite {
    pub var range:  SourceRange
    pub var callee: *Decl?      = null ///< the FunctionDecl called; null for a `panic`.
    pub var raise:  *PanicStmt? = null ///< the `panic` statement; null for a call.
    pub var all:    [*Type]            ///< everything it may panic with.
    pub var left:   [*Type]            ///< what no enclosing `try` discharges.
    /// The operator node the call is written as (`a + b`, `-a`, `a[i]`,
    /// `a as T`), or null; PanicLowering lowers it, and PanicEffectChecking
    /// reports the forms it cannot.
    pub var op_node: *Expr? = null
    /// The call a `for` loop drives: of `op in` over a record, or of the
    /// generator function its iterable calls.
    pub var via_for: bool = false
    /// The `==` a constant or literal `match` pattern calls, which no
    /// source writes as an operator.
    pub var via_pattern: bool = false
    fn PanicSite(self) { }
}

/// One `try`, as the walk saw it: what reached it from its body, and the
/// arms. `node` is the TryCatchStmt or TryCatchExpr.
pub class PanicTry {
    pub var stmt:  *TryCatchStmt? = null
    pub var expr:  *TryCatchExpr? = null
    pub var reach: [*Type] ///< the body's set (§3.1).
    pub var types: [*Type] ///< each typed arm's filter, canonical; null for an unresolved or bare one.
    pub var bare:  bool           = false ///< it has a bare `catch`.
    fn PanicTry(self) { }
}

/// The walk over ONE body (a function's, a closure's, an initializer's):
/// nested functions and closures are their own bodies and are not entered.
pub class PanicWalk derives RecursiveASTVisitor<PanicWalk> {
    pub var sc: *SemaContext
    pub var tu: TypeUtil

    /// Every site, in walk order. Only kept when `keep_sites`.
    pub var sites:      [PanicSite]
    pub var keep_sites: bool        = false
    /// What leaves the body: the union of every site's `left`.
    pub var escape: [*Type]
    /// Every `try` met, in walk order (a nested one after its parent).
    pub var tries: [PanicTry]
    /// Calls whose callee's set names a type parameter they do not bind
    /// (PanicKnown::Unbound), and the callee: they add nothing.
    pub var unbound_at: [SourceRange]
    pub var unbound_fn: [*Declarations::FunctionDecl]

    /// The `try`s around the walk, innermost last: indices into `tries`.
    priv var _open: [usize]
    /// The catch arm being walked, innermost last: its binding's decl, and
    /// the `try` it belongs to. A `panic e` of a bare arm's binding re-panics
    /// whatever that arm caught.
    priv var _arm_decl: [*Decl?]
    priv var _arm_try:  [usize]
    priv var _arm_bare: [u8]
    priv var _depth:    u32      = 0
    /// What the call being recorded is written as (PanicSite::op_node,
    /// via_for, via_pattern); set around one _call.
    priv var _op_node:     *Expr? = null
    priv var _via_for:     bool   = false
    priv var _via_pattern: bool   = false
    /// The call of a generator function that the `for` loop being walked
    /// drives (panic_loop_generator).
    priv var _for_call: *CallExpr? = null

    fn PanicWalk(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    /// ## entry points

    fn walk_fn(self, f: *Declarations::FunctionDecl?) {
        if f == &null {
            return
        }

        if f->body_block != &null {
            self._root_stmt(f->body_block)
        }

        if f->body_expr != &null {
            self._root_expr(f->body_expr)
        }
    }

    fn walk_closure(self, c: *ClosureExpr?) {
        if c == &null {
            return
        }

        if c->body_block != &null {
            self._root_stmt(c->body_block)
        }

        if c->body_expr != &null {
            self._root_expr(c->body_expr)
        }
    }

    fn walk_expr(self, e: *Expr?) {
        if e != &null {
            self._root_expr(e)
        }
    }

    fn walk_stmt(self, s: *Stmt?) {
        if s != &null {
            self._root_stmt(s)
        }
    }

    priv fn _root_stmt(self, s: *Stmt?) {
        self._depth += 1
        self.dyn()->dispatch_stmt(s)
        self._depth -= 1
    }

    priv fn _root_expr(self, e: *Expr?) {
        self._depth += 1
        self.dyn()->dispatch_expr(e)
        self._depth -= 1
    }

    /// ## nested bodies are their own

    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        return n
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        return n
    }

    fn traverse_class_decl(self, n: *Declarations::ClassDecl) -> *Declarations::ClassDecl {
        return n
    }

    fn traverse_struct_decl(self, n: *Declarations::StructDecl) -> *Declarations::StructDecl {
        return n
    }

    fn traverse_enum_decl(self, n: *Declarations::EnumDecl) -> *Declarations::EnumDecl {
        return n
    }

    fn traverse_union_decl(self, n: *Declarations::UnionDecl) -> *Declarations::UnionDecl {
        return n
    }

    fn traverse_interface_decl(self,
                               n: *Declarations::InterfaceDecl) -> *Declarations::InterfaceDecl {
        return n
    }

    fn traverse_extension_decl(self,
                               n: *Declarations::ExtensionDecl) -> *Declarations::ExtensionDecl {
        return n
    }

    /// ## sites

    fn visit_panic_stmt(self, n: *PanicStmt) -> bool {
        if is_null_addr(n->payload) {
            return true
        }

        var s: [*Type]
        // `panic e` of a bare arm's binding re-panics what that arm caught:
        // everything its `try` left after the typed arms before it.
        var rp = self._bare_repanic(n->payload)
        if rp >= 0 {
            var *t = &self.tries[rp as usize]
            for var i: usize = 0; i < t->reach.size(); ++i {
                var *x = t->reach[i]
                if !pset_has(&t->types, x) {
                    s.push(x)
                }
            }
        } else {
            var *pt? = n->payload->type_
            if pt == &null || n->payload->is_poisoned() {
                return true
            }

            var *c? = canon_unqual(pt)
            if c == &null || self.tu.is_never(c) {
                return true
            }

            // A dependent type is an element like any other: a generic
            // body's set names its parameters, and C++ orders it at
            // each instance.
            s.push(c)
        }

        self._site(n->range, &null, n, &s)
        return true
    }

    /// A pattern on a record column calls the `==` typing chose for it
    /// (SemaContext::pattern_eqs), which is in no tree.
    fn visit_pattern(self, n: *AstPattern) -> bool {
        var it = self.sc->pattern_eqs.find(n as usize as u64)
        if it != self.sc->pattern_eqs.end() {
            var *eq = cast<BinaryOperatorExpr>(it->second)
            self._via_pattern = true
            self._op(eq, eq->resolved_op, self._type_of(eq->lhs))
            self._via_pattern = false
        }

        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        var *f? = panic_callee_fn(n)
        if f != &null {
            // The call a `for` loop drives: the loop is the site.
            self._via_for = n == self._for_call
            // A call of a generator with a declared set (an override's being
            // its base's) only makes the handle that carries it: its steps may
            // panic (a loop, `next()`). An inferred set has no such handle, so
            // that call stays a site, which PanicEffectChecking reports unless
            // a loop drives it.
            var held: [*Type]
            if self._via_for
                || !(panic_generator(&self.tu, f) && panic_gen_set(&self.tu, f, &held)) {
                self._call(n->range, f, n, panic_call_receiver(&self.tu, n, f))
            }

            self._via_for = false

            return true
        }

        // Through a `fn` value.
        var *ce? = self.tu.strip_parens(n->callee)
        if ce == &null || ce->type_ == &null {
            return true
        }

        var s: [*Type]
        if panic_set_of_fn_type(&self.tu, ce->type_, &s) == PanicKnown::Set {
            self._site(n->range, &null, &null, &s)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        self._op(n, n->resolved_op, self._type_of(n->operand))

        return true
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        self._op(n, n->resolved_op, self._type_of(n->lhs))

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        self._op(n, n->resolved_op, self._type_of(n->lhs))

        return true
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        self._op(n, n->resolved_op, self._type_of(n->base))

        return true
    }

    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        self._op(n, n->resolved_op, self._type_of(n->operand))

        return true
    }

    /// `for x in r` over a record's `op in`: the operator is called. Over
    /// a call of a generator function, that call is the loop's
    /// (visit_call_expr).
    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        var call: *CallExpr? = null
        if panic_loop_generator(&self.tu, n, &call) != &null && call != &null {
            self._for_call = call
        }

        if n->iter_op != &null && isa_and_present<Declarations::FunctionDecl>(n->iter_op) {
            var r = if (n->iterable != &null) => (unwrap!(n->iterable)->range) else => n->range
            self._via_for = true
            self._call(
                r,
                cast<Declarations::FunctionDecl>(unwrap!(n->iter_op)),
                &null,
                self._type_of(n->iterable),
            )

            self._via_for = false
        }

        // A handle a loop drives (panic_loop_handle): each step is the call.
        var *h? = panic_loop_handle(&self.tu, n)
        if h != &null {
            var s: [*Type]
            panic_handle_set(&self.tu, h, &s)
            var r = if (n->iterable != &null) => (unwrap!(n->iterable)->range) else => n->range
            self._via_for = true
            self._site(r, &null, &null, &s)
            self._via_for = false
        }

        return true
    }

    priv fn _type_of(self, e: *Expr?) -> *Type? {
        if e == &null {
            return &null
        }

        return panic_recv_value(&self.tu, e->type_)
    }

    priv fn _op(self, n: *Expr, d: *Decl?, recv: *Type?) {
        if d == &null || !isa<Declarations::FunctionDecl>(d) {
            return
        }

        self._op_node = n
        self._call(n->range, cast<Declarations::FunctionDecl>(d), &null, recv)
        self._op_node = &null
    }

    /// One call of `f`: its set as this call reads it. A set naming
    /// a parameter the call does not bind adds nothing and is kept for
    /// PanicEffectChecking to report.
    priv fn _call(self,
                  at:   SourceRange,
                  f:    *Declarations::FunctionDecl,
                  c:    *CallExpr?,
                  recv: *Type?) {
        var s: [*Type]
        var k          = panic_call_set(&self.tu, f, c, recv, &s)
        if k == PanicKnown::Unbound {
            self.unbound_at.push(at)
            self.unbound_fn.push(f)
            return
        }

        if k != PanicKnown::Set {
            return
        }

        self._site(at, f, &null, &s)
    }

    /// Route one site's set through the open `try`s, innermost first: each
    /// sees what is left, keeps it as reached, and discharges its arms.
    priv fn _site(self, at: SourceRange, callee: *Decl?, raise: *PanicStmt?, s: *[*Type]) {
        if s->size() == 0 {
            return
        }

        var left: [*Type]
        for var i: usize = 0; i < s->size(); ++i {
            pset_add(&self.tu, &left, (*s)[i])
        }

        var all = left.copy()
        var k   = self._open.size()
        while k > 0 && left.size() > 0 {
            k -= 1
            var *t            = &self.tries[self._open[k]]
            var next: [*Type]
            for var i: usize = 0; i < left.size(); ++i {
                pset_add(&self.tu, &t->reach, left[i])
                if t->bare {
                    continue
                }

                if pset_has(&t->types, left[i]) {
                    continue
                }

                next.push(left[i])
            }

            left = next
        }

        for var i: usize = 0; i < left.size(); ++i {
            pset_add(&self.tu, &self.escape, left[i])
        }

        if self.keep_sites {
            var ps = PanicSite()
            ps.range       = at
            ps.callee      = callee
            ps.raise       = raise
            ps.all         = all
            ps.left        = left
            ps.via_for     = self._via_for
            ps.via_pattern = self._via_pattern
            if callee != &null {
                ps.op_node = self._op_node
            }

            self.sites.push(ps)
        }
    }

    /// The `try` index of the bare arm whose binding `e` names, or -1.
    priv fn _bare_repanic(self, e_in: *Expr) -> i64 {
        var *e? = self.tu.strip_parens(e_in)
        if e == &null || !isa<NamedIdentExpr>(e) {
            return -1
        }

        var *d? = cast<NamedIdentExpr>(e)->resolved_decl
        if d == &null {
            return -1
        }

        var k = self._arm_decl.size()
        while k > 0 {
            k -= 1
            if self._arm_decl[k] == d {
                if self._arm_bare[k] == 0 {
                    return -1
                }

                return self._arm_try[k] as i64
            }
        }

        return -1
    }

    /// ## try / catch

    /// The body under the `try`; each arm with the `try` closed, so a panic
    /// in an arm goes to the enclosing one, never to a sibling arm.
    fn traverse_try_catch_stmt(self, n: *TryCatchStmt) -> *TryCatchStmt {
        if is_null_addr(n) {
            return n
        }

        var t = PanicTry()
        t.stmt = n
        for var i: usize = 0; i < n->arms.size(); ++i {
            var *arm = n->arms.get(i)
            if arm->filter == &null {
                t.bare = true
                continue
            }

            var *c? = unwrap!(arm->filter)->canonical
            if c != &null {
                pset_add(&self.tu, &t.types, c)
            }
        }

        var idx = self.tries.size()
        self.tries.push(t)
        self._open.push(idx)
        if !is_null_addr(n->try_body) {
            self.dyn()->dispatch_stmt(n->try_body)
        }

        self._open.pop()
        for var i: usize = 0; i < n->arms.size(); ++i {
            var *arm = n->arms.get(i)
            self._arm_decl.push(arm->decl)
            self._arm_try.push(idx)
            self._arm_bare.push((arm->filter == &null) as u8)
            if arm->body != &null {
                self.dyn()->dispatch_stmt(arm->body)
            }

            self._arm_decl.pop()
            self._arm_try.pop()
            self._arm_bare.pop()
        }

        return n
    }

    fn traverse_try_catch_expr(self, n: *TryCatchExpr) -> *TryCatchExpr {
        if is_null_addr(n) {
            return n
        }

        var t = PanicTry()
        t.expr = n
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            var *arm = n->catch_arms.get(i)
            if arm->filter == &null {
                t.bare = true
                continue
            }

            var *c? = unwrap!(arm->filter)->canonical
            if c != &null {
                pset_add(&self.tu, &t.types, c)
            }
        }

        var idx = self.tries.size()
        self.tries.push(t)
        self._open.push(idx)
        if !is_null_addr(n->try_expr) {
            self.dyn()->dispatch_expr(n->try_expr)
        }

        self._open.pop()
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            var *arm = n->catch_arms.get(i)
            self._arm_decl.push(arm->decl)
            self._arm_try.push(idx)
            self._arm_bare.push((arm->filter == &null) as u8)
            if arm->body != &null {
                self.dyn()->dispatch_expr(arm->body)
            }

            self._arm_decl.pop()
            self._arm_try.pop()
            self._arm_bare.pop()
        }

        return n
    }
}

/// # the solve

/// How deeply a type in an inferred set may nest before the set is called
/// Diverged (EffectTable::solve). Far past anything a program names: only a
/// recursion that builds a deeper type each round gets there.
pub
const PANIC_SET_DEPTH_MAX: u32 = 48

/// One body the solve infers: a bare-`panic` function or closure, and the
/// context of the TU it is in.
pub class EffectEntry {
    pub var fd: *Declarations::FunctionDecl? = null
    pub var ce: *ClosureExpr?                = null
    pub var sc: *SemaContext                 = unset_ptr<SemaContext>()
    fn EffectEntry(self) { }
}

/// A bare-`panic` function whose set can be inferred: it has a body, and
/// it is not `async` or under a `<T: type>` parameter (each gated at its
/// declaration by PanicEffectChecking). A generic one is
/// inferred like any other, at its definition. A `where` member is its own body;
/// its group's set is the union (panic_set_of_fn).
pub fn panic_inferable_fn(f: *Declarations::FunctionDecl?) -> bool {
    if f == &null || f->is_poisoned() {
        return false
    }

    if !f->is_panic() || f->has_panic_set() {
        return false
    }

    if f->body_block == &null && f->body_expr == &null {
        return false
    }

    if f->is_async() {
        return false
    }

    if panic_in_duck(f) {
        return false
    }

    return true
}

pub fn panic_inferable_closure(c: *ClosureExpr?) -> bool {
    if c == &null || c->is_poisoned() {
        return false
    }

    var panics = ((c->modifiers as u16) & (Declarations::FnModifier::IsPanic as u16)) != 0
    if !panics || c->panic_set.size() > 0 {
        return false
    }

    if c->generic_params.size() > 0 {
        return false
    }

    var asy = ((c->modifiers as u16) & (Declarations::FnModifier::IsAsync as u16)) != 0
    return !asy
}

/// Finds every inferable body in one TU.
pub class EffectCollect derives RecursiveASTVisitor<EffectCollect> {
    pub var  sc:    *SemaContext
    pub var  out:   unsafe *[EffectEntry]
    priv var _seen: llvm::DenseSet<u64>

    fn EffectCollect(self, sc: *SemaContext, out: unsafe *[EffectEntry]) {
        self.sc  = sc
        self.out = out
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    fn visit_function_decl(self, n: *Declarations::FunctionDecl) -> bool {
        if !panic_inferable_fn(n) {
            return true
        }

        var key = (n as usize as u64)
        if self._seen.contains(key) {
            return true
        }

        self._seen.insert(key)
        var e = EffectEntry()
        e.fd = n
        e.sc = self.sc
        self.out->push(e)
        return true
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        if !panic_inferable_closure(n) {
            return true
        }

        var key = (n as usize as u64)
        if self._seen.contains(key) {
            return true
        }

        self._seen.insert(key)
        var e = EffectEntry()
        e.ce = n
        e.sc = self.sc
        self.out->push(e)
        return true
    }
}

/// The build-wide table: every inferable body of the graph, solved at once.
pub class EffectTable {
    pub var entries: [EffectEntry]
    pub var solved:  bool          = false
    pub var rounds:  u32           = 0

    fn EffectTable(self) { }

    /// Empty, for the next group of the graph (the driver solves one import
    /// cycle at a time; every set it solved before stays on its decls).
    pub fn reset(self) {
        self.entries.clear()
        self.solved = false
        self.rounds = 0
    }

    /// Register `sc`'s TU. Its bodies start from the empty set, Final, so a
    /// query during the solve reads the set as it grows.
    pub fn add_tu(self, sc: *SemaContext?) {
        if sc == &null || sc->tu == &null {
            return
        }

        var from = self.entries.size()
        var col  = EffectCollect(sc, unsafe &self.entries)
        col.run()
        var empty: [*Type]
        for var i: usize = from; i < self.entries.size(); ++i {
            var e = self.entries[i]
            if e.fd != &null {
                panic_store_fn(
                    sc->ctx,
                    e.fd,
                    &empty,
                    Declarations::PanicSetState::Final,
                )
            }

            if e.ce != &null {
                e.ce->panic_eff.from_vec(const &empty, sc->ctx)
                e.ce->panic_state = Declarations::PanicSetState::Final
            }
        }
    }

    /// Iterate every entry's walk until no set grows (§2.5).
    pub fn solve(self) {
        var changed = true
        while changed {
            changed = false
            self.rounds += 1
            for var i: usize = 0; i < self.entries.size(); ++i {
                var e            = self.entries[i]
                var w            = PanicWalk(e.sc)
                var cur: [*Type]
                if e.fd != &null {
                    w.walk_fn(e.fd)
                    for var k: usize = 0; k < e.fd->panic_eff.size(); ++k {
                        cur.push(e.fd->panic_eff[k])
                    }
                } else {
                    w.walk_closure(e.ce)
                    for var k: usize = 0; k < unwrap!(e.ce)->panic_eff.size(); ++k {
                        cur.push(unwrap!(e.ce)->panic_eff[k])
                    }
                }

                if e.fd != &null && e.fd->panic_state == Declarations::PanicSetState::Diverged {
                    continue
                }

                var grew = false
                var deep = false
                for var k: usize = 0; k < w.escape.size(); ++k {
                    if pset_add(&w.tu, &cur, w.escape[k]) {
                        grew = true
                        if panic_type_depth(
                            w.escape[k],
                            PANIC_SET_DEPTH_MAX + (1 as u32),
                        ) > PANIC_SET_DEPTH_MAX {
                            deep = true
                        }
                    }
                }

                if !grew {
                    continue
                }

                // A recursion at ever-larger type arguments (`f<Box<T>>`
                // inside `f<T>`) adds a deeper type every round and
                // would never stop (§2.5's argument assumes the types are
                // the ones the bodies name). Past the limit the function's
                // set is Diverged: reported at it, read as unknown.
                if deep && e.fd != &null {
                    panic_store_fn(
                        e.sc->ctx,
                        e.fd,
                        &cur,
                        Declarations::PanicSetState::Diverged,
                    )

                    changed = true
                    continue
                }

                changed = true
                if e.fd != &null {
                    panic_store_fn(
                        e.sc->ctx,
                        e.fd,
                        &cur,
                        Declarations::PanicSetState::Final,
                    )
                } else {
                    unwrap!(e.ce)->panic_eff.from_vec(const &cur, e.sc->ctx)
                }
            }
        }

        self.solved = true
    }
}

/// The table `sc`'s driver solved, or null.
pub fn effects_of(sc: *SemaContext?) -> *EffectTable? {
    if sc == &null {
        return &null
    }

    return unsafe ((sc->effects as unsafe *EffectTable) as *EffectTable?)
}
