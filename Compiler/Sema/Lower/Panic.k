/// --- The Kairo Project --------------------------- Sema/Lower/Panic.k --- ///
///
/// A panic is a returned value: signatures, `return`, `panic`,
/// propagation at a call, and `try` / `catch` as tag compares.
///
///   \detail
///     A function whose final set (EffectPropagation) is not empty returns
///     `Panic<T, E...>` (Compiler/Spec/Panic.md#paniclowering), formed here with PanicSets::form
///     and recorded on the decl as `panic_result`; `return_type` stays T,
///     because an importer's typing reads it after this TU lowered. Every
///     Kairo function stays noexcept: nothing here throws.
///
///       return x          ->  return Panic<T, E...>::Ok { value: x }
///       panic X           ->  return Err<X> with this site's id (§1.4)
///       f(a)  (may panic) ->  ({ var __kairo_p = f(a);
///                                if !ok(__kairo_p) { <deliver __kairo_p> }
///                                (__kairo_p.value as T&&) })
///       return g()        ->  return fwd_all<R>(g())   (tail: g's value
///                             type is ours and no `try` is open)
///       a + b (op + may panic) -> OperatorLowering::lower_one's call(s),
///                             each held as f(a) is: `a != b` from `op ==`
///                             is `!(held a.op==(b))` (_op_call)
///
///     The statement expression sits where the call sat, so evaluation
///     order is the tree's and a call under `&&`, `||` or an `if` arm runs
///     only on its branch (§4.5): nothing is hoisted across one.
///
///   \par Delivering an error
///     Where an error goes is the innermost TARGET: the function's return
///     (`return fwd<R>(p)`, or `p` moved when it already is an R), or the
///     innermost `try`'s raw slot (`slot <- fwd<S>(p); goto __kairo_catchK`).
///     A `panic X` builds its Err straight into the target. `fwd` copies the
///     tag and site word and moves the payload (InterfaceEmitter writes it:
///     the bytes when the layouts agree, else one case per type), so a
///     re-panic `panic e` forwards the result the error came in, keeping
///     its ORIGINAL site (§3.4).
///
///   \par try / catch (§4.4)
///     Direct form, when the body is one statement that is, or assigns,
///     returns or binds, the one call that can panic in it: the call's own
///     result is held and tested, and the arms read it in place.
///
///       { var p = f(); if ok(p) { <stmt with p.value> } else { <dispatch p> } }
///
///     Slot form, everywhere else: a raw-storage slot `Panic<void, reach>`
///     that nothing builds unless a site fails; each failing site fills it
///     and jumps to the dispatch, which first moves the error out into an
///     ordinary local and destroys the slot, so every arm exit (a fall
///     through, `return`, `break`, a re-panic) is a plain scope exit that
///     destroys the error.
///
///       { raw __kairo_s;  { body }  goto done;
///         catch: { var __kairo_e = take(__kairo_s); <dispatch e> }  done:; }
///
///     The dispatch is an `if` chain: `catch e: E` is `tag == type_id<E>`
///     with `e` a reference to the payload; a bare `catch e` is the final
///     `else`, `e` the error as `Panic<void, L...>` over what is left; with
///     no bare arm, what is left is delivered to the next target. A dead arm
///     (PanicEffectChecking) gets no compare. The expression form is the
///     same inside a statement expression, its value in a raw slot of its
///     type that the operand or the arm that ran fills; an arm that leaves
///     (`=> return v`) is its statement.
///
///   \par Generic bodies
///     A generic body's result may name its type parameters: one C++
///     template serves every instance, and Speller spells such a result
///     through `__kairo_pset`, which C++ orders per instance. Nothing here
///     spells what only the instance knows: an arm's test and binding of
///     a dependent set are PanicOpExpr Holds / ErrorRef, an Err's place is
///     `__kairo_pidx` (EnumLayoutQuery, EmitIR). A call reads its callee's
///     result at its own arguments (panic_call_type), formed. The dependent
///     results a body names are recorded (FunctionDecl::panic_deps) for
///     PanicInstances, below, to form at each live instance in M2.
///
///   \par What it reads
///     PanicEffectChecking's facts: each `try`'s reach, each dead arm, each
///     re-panic's arm (PanicStmt::repanic), the bare binder's type. Every
///     tag, site and payload goes through EnumLayoutQuery; every name it
///     spells in C++ goes through LowerTargets (PanicOpExpr, EmitIR).
///
///   Phase: LOWER, after ScriptLowering (a script's main is an ordinary
///   function by then) and CopyMoveLowering; before FinallyLowering (a
///   `finally` then sees each jump and return this pass makes as an
///   ordinary exit), LabelLowering (an arm's `break L` is lowered with
///   everything else's) and every pass that orders or rewrites calls
///   (CallLowering, SequenceLowering), which meet the held call as an
///   ordinary one.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ----------------------------------------------------------------- ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    InstanceEntry,
    InstanceLatch,
}
import AST::DeclFacts::{
    is_global_storage,
    plain_enum_of,
}
import AST::ExprFacts::{
    const_lvalue,
    construction_of,
    params_of_args,
    setter_store_target,
    stmt_expr_value,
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
    QUAL_CONST,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FnModifier,
    FunctionDecl,
    InterfaceDecl,
    PanicSetState,
    ParamDecl,
    StorageClass,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::Patterns::BindingPattern
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CatchArm,
    CompoundStmt,
    ConditionalStmt,
    DeclStmt,
    ExpressionStmt,
    IterKind,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
    PanicStmt,
    RangedForStmt,
    ReturnStmt,
    RuntimeAssertStmt,
    TryCatchStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    NullableType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Check::ClassLifecycle::instance_decides
import Sema::Check::ControlFlowAnalysis::leaves_or_suspends
import Sema::Check::EffectPropagation::{
    PanicKnown,
    PanicWalk,
    canonical_set,
    panic_call_receiver,
    panic_call_set,
    panic_call_type,
    panic_callee_fn,
    panic_dep,
    panic_gen_set,
    panic_generator,
    panic_handle_set,
    panic_home,
    panic_in_duck,
    panic_loop_generator,
    panic_loop_handle,
    panic_recv_value,
    panic_result_source,
    panic_set_of_fn,
    panic_yield_canonical,
    panic_yield_of,
    panic_yield_step,
    pset_has,
}
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Operator::OperatorLowering
import Sema::Lower::Sequence::{
    SeqMoves,
    SeqPlan,
}
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::PanicSets::PanicSets
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// Where an error from a site goes: the function's return (`slot` null),
/// or a `try`'s raw slot, filled before a jump to its dispatch.
pub struct PanicTarget {
    var slot:  *VariableDecl? = null
    var type_: *Type?         = null ///< the slot's type, or the function's result.
    var label: Token                 ///< the `try`'s dispatch.
    /// Set by a site inside an `eval for` copy that delivers here: the
    /// `try`'s flag, `var __kairo_efjK = false`, declared ahead of its body
    /// (_to_slot); null while none has.
    var efj: *VariableDecl? = null
}

/// A `try` target (an index into _targets) that a site inside the copy loop
/// _copy_bars[copy] delivers to from outside it.
pub struct PanicCopyExit {
    var copy:   usize = 0
    var target: usize = 0
}

/// A catch arm's binding, and the panic result its error is held in: what
/// a re-panic `panic e` forwards.
pub struct PanicHolder {
    var decl:   *Decl?         = null
    var holder: *VariableDecl? = null
}

/// A call that may panic: the call, its result type, and whether its set
/// is non-empty (an override of a panicking base, or a conformer of a
/// panicking requirement, returns the base's or requirement's result even
/// when its own body cannot panic: nothing to test then).
pub struct PanicCall {
    var call:  *Expressions::CallExpr? = null
    var rc:    *Type?                  = null
    var fails: bool                    = false
}

/// One catch arm, of either form.
pub struct PanicArm {
    var filter:   *Type?         = null
    var decl:     *Decl?         = null
    var is_const: bool           = false
    var is_dead:  bool           = false
    var sbody:    *CompoundStmt? = null  ///< the statement form's body.
    var ebody:    *Expr?         = null  ///< the expression form's value (or jump).
    var range:    SourceRange
    var is_cxx:   bool           = false ///< a C++ exception arm (§3.5).
}

/// The state of one body (a function's or a closure's) while PanicLowering
/// is inside it.
pub struct PanicBody {
    var targets: [PanicTarget] ///< innermost last; empty in a body that cannot panic, outside a `try`.
    /// Per enclosing `eval for` / pack `for` (a copy loop: EmitIR expands its
    /// body into one C++ lambda per copy), innermost last: targets.size()
    /// at its entry. A target below that is outside the copy.
    var copy_bars:  [usize]
    var copy_exits: [PanicCopyExit]
    var holders:    [PanicHolder]
    var fn_r:       *Type?          = null ///< the body's result, or null when it does not panic.
    var fn_t:       *Type?          = null ///< its value type T.
    /// The body is a generator's: `fn_r` is the error it gives the loop
    /// that drives it (`Panic<void, E...>`), which leaves as a last
    /// suspension, never as a returned value (_leave).
    var gen: bool = false
    /// The variables declared so far in the body, when it panics: the ones
    /// a `return` or `panic` of the bare name moves (_moved_local).
    var locals: [*VariableDecl]
}

/// `b` moved out, `b` left as a fresh body.
fn take_panic_body(@inout b: PanicBody) -> PanicBody {
    var r = move(b)
    b = PanicBody{}
    return r
}

pub class PanicLowering derives ASTWriter<PanicLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    priv var q:     EnumLayoutQuery
    /// The binding rule for an operand bound to keep its order against a
    /// move (_ahead).
    priv var seq: SeqPlan

    /// What belongs to the body being lowered (PanicBody): a function's or a
    /// closure's. Saved and restored as one value around each body.
    priv var _b: PanicBody
    /// The bindings of C++ exception arms: `panic e` of one panics a copy of
    /// the caught object (its arm's type, what the set holds), from here.
    priv var _cxx_binders: [*Decl]
    /// Inside the body of a `try` with a C++ arm: a value that can throw is
    /// computed first too (_leaves).
    priv var _cxx_depth: i32 = 0
    /// The extension index, built on the first conforming-method question
    /// (panic_requirement_of): most TUs never ask it.
    priv var _ml: MemberLookup
    /// The function being lowered, and the dependent panic results its body
    /// names so far (_dep): its FunctionDecl::panic_deps.
    priv var _cur:  *FunctionDecl? = null
    priv var _deps: [*Type]
    /// Lowers a panicking operator to its call ahead of OperatorLowering
    /// (_op_call); made on the first one. One for the run: the names it
    /// mints stay unique.
    priv var _ol:       OperatorLowering
    priv var _ol_ready: bool             = false
    /// The trailing statement of the innermost statement expression whose
    /// value is read: a panicking call there is held as that value (_held),
    /// never tested and dropped (transform_expression_stmt), or the block
    /// yields void where its type promises one.
    priv var _se_value: *ExpressionStmt? = null

    // Never transferred: the pass is built where it runs.
    @copy fn PanicLowering(self, const other: Self) = delete
    @move fn PanicLowering(self, other: Self) = delete

    fn PanicLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
        self.q     = EnumLayoutQuery(sc)
        self.seq   = SeqPlan(sc)
        self._ml   = MemberLookup(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Panic)
        if self.sc->tu == &null {
            return
        }

        if PanicSets(self.sc).panic_enum() == &null { // no builtin root: nothing can panic.
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<PanicLowering>::run(self, run_tu)
    }

    /// # signatures (§4.1)

    /// The value type of `f`: its return type, `void` when it has none.
    priv fn _value_type(self, rt: *Type?) -> *Type? {
        if rt == &null || rt->canonical == &null {
            return self.sc->builtin(BuiltinKind::Void)
        }

        return canon_unqual(rt->canonical)
    }

    /// What C++ sees `f` return: `Panic<T, E...>` over its final set, or
    /// null when it does not panic. An override returns its base method's
    /// (C++ requires the same return type through the vtable; its own set is
    /// a subset, §2.10), a conforming method its requirement's (the
    /// witness). Recorded on the decl when it is this TU's.
    priv fn _result_of(self, f: *FunctionDecl?) -> *Type? {
        if f == &null {
            return &null
        }

        if f->panic_result != &null {
            return f->panic_result
        }

        var bt:  *Type?           = null
        var row: *ConformanceRow? = null
        var *from? = panic_result_source(&self.tu, &self._ml, f, &bt, &row)

        if from == &null {
            return &null
        }

        // An override returns its base method's result: a generic base's at
        // the arguments this class derives it at. `B<i32>`'s `Panic<T, T>` is
        // `Panic<i32, i32>`, the type C++ has in B<int>'s vtable.
        if from != f && row == &null {
            var *br? = self._through(f->range, self._result_of(from), bt)
            return if (br != &null) => (self._store(f, br)) else => &null
        }

        // A conforming method returns its requirement's result, for the
        // override's reason: the witness forwards `self->m(...)` as the
        // requirement's type, and its `requires` test names that exact
        // member pointer type, so a smaller set (even none) cannot change it.
        // A generic interface's at the row's arguments.
        if row != &null {
            var *qr? = self._result_of(from)

            // The requirement's `Self` is this conformer: `Panic<Add, E>` met
            // by N is `Panic<N, E>`, what the witness names for
            // `__kairo_Self`. It is the Self of the interface that declares
            // the requirement, which a composed interface's row is not. Read
            // before the interface's arguments: a generic interface's Self is
            // `I<E>`, which they would turn into an instance that is not Self.
            if qr != &null {
                var d = Deduction(self.sc, &null)
                var *sq? = d.replace_self(
                    qr,
                    self._iface_of(from),
                    unwrap!(row)->conformer,
                    true,
                )

                if panic_dep(sq) {
                    d.keep_unbound = true // a generic conformer's own parameters
                    d.bind_from_record(d.declaring_instance(unwrap!(from), unwrap!(row)->iface))
                    sq = d.substitute(sq)
                }

                if sq != &null && sq != qr {
                    qr = self._formed(f->range, sq)
                }
            }

            return if (qr != &null) => (self._store(f, qr)) else => &null
        }

        var set: [*Type]
        if panic_set_of_fn(&self.tu, f, &set) != PanicKnown::Set {
            return &null
        }

        var at = if (f->name.range.is_valid()) => (f->name.range) else => f->range
        var *r? = PanicSets(self.sc).form(
            at,
            self._value_type(f->return_type),
            &set,
            self.tu.fid_of(f) == self.sc->ctx->fid,
        )

        if r == &null {
            return &null
        }

        return self._store(f, r)
    }

    /// The handle a generator `f` that may panic returns, `PanicYield<T, E...>`
    /// over its final set, or null (no generator, or one that does not panic).
    priv fn _gen_handle_of(self, f: *FunctionDecl?) -> *Type? {
        if f == &null || !panic_generator(&self.tu, f) {
            return &null
        }

        if f->panic_gen != &null {
            return f->panic_gen
        }

        if f->is_poisoned() || f->is_eval() || f->is_async() || panic_in_duck(f) {
            return &null
        }

        // An override's handle is its base's, a conformer's its requirement's
        // (panic_gen_set), whatever its own set: one C++ result for the vtable
        // and the witness. An inferred set is the final one.
        var set: [*Type]
        if !panic_gen_set(&self.tu, f, &set) {
            set.clear()
            if panic_set_of_fn(&self.tu, f, &set) != PanicKnown::Set {
                return &null
            }
        }

        return panic_yield_of(&self.tu, self.tu.fn_yielded(f), &set)
    }

    /// The error a generator `f` that may panic gives the one that steps it:
    /// `Panic<void, E...>` over its final set, or null. The handle is
    /// recorded on the decl when it is this TU's (FunctionDecl::panic_gen).
    priv fn _gen_result_of(self, f: *FunctionDecl?) -> *Type? {
        var *h? = self._gen_handle_of(f)
        if f == &null || h == &null {
            return &null
        }

        var at = if (f->name.range.is_valid()) => (f->name.range) else => f->range
        var *r? = self._gen_error_of(at, unwrap!(h))
        if r != &null && f->panic_gen == &null {
            self._store(f, unwrap!(h), true)
        }

        return r
    }

    /// `Panic<void, E...>` over the set of the generator handle `h`, a
    /// `PanicYield<T, E...>`.
    priv fn _gen_error_of(self, at: SourceRange, h: *Type) -> *Type? {
        var set: [*Type]
        panic_handle_set(&self.tu, h, &set)
        return PanicSets(self.sc).form(
            at,
            self.sc->builtin(BuiltinKind::Void),
            &set,
        )
    }

    /// The interface that declares requirement `f`, whose `Self` its
    /// signature names; null when `f` is no requirement.
    priv fn _iface_of(self, f: *FunctionDecl?) -> *Decl? {
        if f == &null {
            return &null
        }

        var *dc? = unwrap!(f)->semantic_dc
        if dc == &null || dc->owner_decl() == &null {
            return &null
        }

        var *o? = NameLookup::representative(dc->owner_decl())
        return if (isa_and_present<InterfaceDecl>(o)) => (o) else => &null
    }

    /// `r` read through record `at` (a base `B<i32>`, an interface
    /// instance `Src<IOError>`), formed: null `r` stays null; a concrete
    /// `r`, or a null `at`, is `r`.
    priv fn _through(self, at: SourceRange, r: *Type?, rec: *Type?) -> *Type? {
        if r == &null || rec == &null || !panic_dep(r) {
            return r
        }

        var sub = Substitution(self.sc)
        sub.bind_from_record(rec)
        var *x? = sub.substitute(r)
        if x == &null {
            return r
        }

        return self._formed(at, x)
    }

    /// The panic result `t` formed again (PanicSets::form): canonical, its
    /// collisions checked, its formation noted. What a substituted result
    /// goes through, so it is the type every other former of the same set
    /// gets. Anything else as it is.
    priv fn _formed(self, at: SourceRange, t: *Type?) -> *Type? {
        if t == &null || self.q.panic_adt(t) == &null {
            return t
        }

        var args = self.tu.record_args(self.tu.as_value(t))
        if args.size() == 0 {
            return t
        }

        var els: [*Type]
        for var i: usize = 1; i < args.size(); ++i {
            els.push(unwrap!(canon_unqual(args[i])))
        }

        var *r? = PanicSets(self.sc).form(at, canon_unqual(args[0]), &els)

        return if (r != &null) => (r) else => t
    }

    /// A panic result the current body names that is still dependent (a
    /// generic body): each instance forms it at its arguments
    /// (FunctionDecl::panic_deps, PanicInstances), so C++ has the ids of
    /// its elements there.
    priv fn _dep(self, t: *Type?) {
        if t == &null || !panic_dep(t) || self._cur == &null {
            return
        }

        var *c? = canon_unqual(t)
        for var i: usize = 0; i < self._deps.size(); ++i {
            if self._deps[i] == c {
                return
            }
        }

        self._deps.push(unwrap!(c))
    }

    /// `r` as `f`'s result, on every link of its chain in this TU (a
    /// `where` group's links are distinct bodies: only `f`). Another TU's
    /// decl wrote its own when that TU lowered. `gen`: `r` is the handle a
    /// generator returns (FunctionDecl::panic_gen).
    priv fn _store(self, f: *FunctionDecl, r: *Type, gen: bool = false) -> *Type {
        var fid            = self.sc->ctx->fid
        var links: [*Decl]
        if f->where_lead != &null {
            links.push(f)
        } else {
            NameLookup::collect_chain(f, &links)
        }

        for var i: usize = 0; i < links.size(); ++i {
            var *g = cast<FunctionDecl>(links[i])
            if self.tu.fid_of(g) != fid {
                continue
            }

            if gen {
                g->panic_gen = r
            } else {
                g->panic_result = r
            }
        }

        return r
    }

    /// A closure's result: its final set (declared, §2.2) over its value type.
    priv fn _closure_result(self, c: *Expressions::ClosureExpr) -> *Type? {
        if c->panic_result != &null {
            return c->panic_result
        }

        var panics = ((c->modifiers as u16) & (FnModifier::IsPanic as u16)) != 0
        if !panics || c->is_noreturn {
            return &null
        }

        var set: [*Type]
        if c->panic_set.size() > 0 {
            if !canonical_set(&self.tu, &c->panic_set, &set) {
                return &null
            }
        } else if c->panic_state == PanicSetState::Final {
            for var i: usize = 0; i < c->panic_eff.size(); ++i {
                set.push(c->panic_eff[i])
            }
        }

        if set.size() == 0 {
            return &null
        }

        var *r? = PanicSets(self.sc).form(
            c->range,
            self._value_type(c->return_type),
            &set,
        )

        c->panic_result = r
        self._dep(r)
        return r
    }

    /// A panicking `fn` type's C++ result, formed and recorded on the
    /// canonical node the first time any TU meets it (Speller spells the
    /// value type from it); its parameters' and result's `fn` types too.
    priv fn _fn_type_result(self, fp_in: *FunctionPointerType?) -> *Type? {
        if fp_in == &null {
            return &null
        }

        var *fp? = fp_in
        if fp->canonical != &null
            && isa_and_present<FunctionPointerType>(canon_unqual(fp->canonical)) {
            fp = cast<FunctionPointerType>(unwrap!(canon_unqual(fp->canonical)))
        }

        // A dependent result (a generic body) is recorded for that body's
        // instances at every use, the cached one included.
        if fp->panic_result != &null {
            self._dep(fp->panic_result)
            return fp->panic_result
        }

        for var i: usize = 0; i < fp->params.size(); ++i {
            self._note_type(fp->params[i])
        }

        self._note_type(fp->return_type)
        if !fp->canon_panics || fp->panic_set.size() == 0 {
            return &null
        }

        var set: [*Type]
        for var i: usize = 0; i < fp->panic_set.size(); ++i {
            set.push(fp->panic_set[i])
        }

        var *r? = PanicSets(self.sc).form(
            fp->range,
            self._value_type(fp->return_type),
            &set,
        )

        fp->panic_result = r
        self._dep(r)
        return r
    }

    /// Every `fn` type a lowered value has gets its result before codegen
    /// spells it.
    priv fn _note_type(self, t: *Type?) {
        if t == &null || t->canonical == &null {
            return
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null {
            return
        }

        if isa<NullableType>(c) {
            self._note_type(cast<NullableType>(c)->inner)
            return
        }

        if isa<PointerType>(c) {
            self._note_type(cast<PointerType>(c)->pointee)
            return
        }

        if isa<FunctionPointerType>(c) {
            self._fn_type_result(cast<FunctionPointerType>(c))
        }
    }

    fn transform_expr(self, e: *Expr?) -> *Expr? {
        var *out? = ASTWriter<PanicLowering>::transform_expr(self, e)
        if out != &null && out->type_ != &null {
            self._note_type(out->type_)
        }

        return out
    }

    fn transform_type(self, t: *Type?) -> *Type? {
        var *out? = ASTWriter<PanicLowering>::transform_type(self, t)
        self._note_type(out)
        return out
    }

    /// # bodies

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var *r? = self._result_of(n)
        var *g? = self._gen_result_of(n)
        if n->body_block == &null && n->body_expr == &null {
            return ASTWriter<PanicLowering>::transform_function_decl(self, n)
        }

        if g != &null {
            r = g
        }

        var sb   = take_panic_body(&self._b)
        var *sc? = self._cur
        var sd   = self._deps.copy()
        self._cur = n
        self._deps.clear()
        self._dep(r)
        self._enter(r, self._value_type(n->return_type))
        self._b.gen = g != &null
        var out = ASTWriter<PanicLowering>::transform_function_decl(self, n)
        if r != &null && g == &null {
            self._end_void(n->body_block)
        }

        if self._deps.size() > 0 {
            unwrap!(panic_home(n))->panic_deps.from_buf(
                unsafe (unwrap!(self._deps.c_ptr_mutable()) as unsafe *(*Type)),
                self._deps.size(),
                self.ctx,
            )
        }

        self._b    = sb
        self._cur  = sc
        self._deps = sd
        return out
    }

    fn transform_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expr {
        var *r? = self._closure_result(n)
        var sb  = take_panic_body(&self._b)
        self._enter(r, self._value_type(n->return_type))
        var *out = ASTWriter<PanicLowering>::transform_closure_expr(self, n)

        if r != &null {
            self._end_void(n->body_block)
        }

        self._b = sb
        return out
    }

    priv fn _enter(self, r: *Type?, t: *Type?) {
        self._b      = PanicBody{} // a body's own copies too: a closure's lambda is no copy of the loop around it.
        self._b.fn_r = r
        self._b.fn_t = t
        if r != &null {
            var tg = PanicTarget()
            tg.type_ = r
            self._b.targets.push(tg)
        }
    }

    /// A `void` panicking body that can fall off its end returns Ok there
    /// (§4.2). A body whose last statement is a `return` cannot.
    priv fn _end_void(self, body: *CompoundStmt?) {
        if body == &null || !self.tu.is_void(self._b.fn_t) {
            return
        }

        var n = body->body.size()
        if n > 0 && isa<ReturnStmt>(body->body[n - 1]) {
            return
        }

        var lb = self.list_builder<*Stmt>()
        for var i: usize = 0; i < n; ++i {
            lb.push(body->body[i])
        }

        lb.push(
            ReturnStmt::create(
                self.ctx,
                body->range,
                self.q.panic_ok(body->range, self._b.fn_r, &null),
            ),
        )

        lb.freeze_into(&body->body)
    }

    fn transform_variable_decl(self, n: *VariableDecl) -> [*Decl] {
        if self._b.fn_r != &null {
            self._b.locals.push(n)
        }

        return ASTWriter<PanicLowering>::transform_variable_decl(self, n)
    }

    /// A binder that takes its payload at the instances that cannot copy it
    /// is the body's own at every instance: a copy, or the payload its match
    /// gives up. MoveCheck casts no `return` of it.
    fn transform_binding_pattern(self, n: *BindingPattern) -> *AstPattern {
        var *vd? = dyn_cast_if_present<VariableDecl>(n->decl)
        if self._b.fn_r != &null && vd != &null && vd->borrow_inst && vd->moves_payload {
            self._b.locals.push(unwrap!(vd))
        }

        return ASTWriter<PanicLowering>::transform_binding_pattern(self, n)
    }

    /// # return and panic (§4.2)

    fn transform_return_stmt(self, n: *ReturnStmt) -> [*Stmt] {
        // A generator's `return` is bare and ends the sequence with no
        // error, in one that may panic too.
        if self._b.fn_r == &null || self._b.gen {
            return ASTWriter<PanicLowering>::transform_return_stmt(self, n)
        }

        var at = n->range
        // Tail position: `return g()` straight out of the function, g's
        // value type ours. No test: the result is forwarded whole.
        // A `@cold_path` g gets it through a copy even when the results are
        // one type: handed our result's storage to build in, g would take
        // its address, and in a caller that inlines us that storage then
        // escapes, so every store the hot path makes into it stays (the
        // whole Ok payload, read or not). The copy is on g's path only.
        if n->value != &null && self._b.targets.size() == 1 {
            var pc = self._as_call(n->value)
            if pc.call != &null
                && canon_unqual(self._value_of(pc.rc)) == canon_unqual(
                    self._b.fn_t,
                )
                && !self.tu.is_void(self._b.fn_t) {
                ASTWriter<PanicLowering>::transform_call_expr(self, pc.call)
                self._retype(pc)
                var *c? = pc.call
                n->value = if (pc.rc == self._b.fn_r && !self._cold_callee(c)) => (c)
                           else => self._fwd(
                               at,
                               Expressions::PanicOp::FwdAll,
                               self._b.fn_r,
                               c,
                           )

                return self._one_stmt(n)
            }
        }

        var leaves = n->value != &null && self._leaves(n->value)
        if n->value != &null {
            n->value = unwrap!(self.transform_expr(n->value))
        }

        var out: [*Stmt]
        // A value that can leave the function (a held call's `return`, an
        // arm's jump) is computed first: codegen builds the Ok payload in a
        // lambda, where a `return` would leave the lambda instead.
        if leaves && !self.tu.is_void(self._b.fn_t) {
            n->value = self._bound(at, unwrap!(n->value), &out)
        }

        if self.tu.is_void(self._b.fn_t) {
            // `return f()` of a void f: run it, then return Ok.
            if n->value != &null {
                out.push(ExpressionStmt::create(self.ctx, at, n->value))
            }

            n->value = self.q.panic_ok(at, self._b.fn_r, &null)
            out.push(n)
            return out
        }

        n->value = self.q.panic_ok(
            at,
            self._b.fn_r,
            self._conv(self._moved_local(unwrap!(n->value)), self._b.fn_t),
        )

        out.push(n)
        return out
    }

    fn transform_panic_stmt(self, n: *PanicStmt) -> [*Stmt] {
        var out: [*Stmt]
        var at           = n->range
        // A re-panic forwards the result the error is held in, word 0 as
        // it is: the original site (§3.4).
        if n->repanic != &null && !self._is_cxx_binder(n->repanic) {
            var *h? = self._holder_of(n->repanic)
            if h == &null {
                kairo::std::ice_fail(
                    "PanicLowering: a re-panic of a binding no lowered arm holds; PanicEffectChecking stamps only an arm's",
                )
            }

            self._deliver(at, h, &out)
            return out
        }

        if self._b.targets.size() == 0 {
            kairo::std::ice_fail(
                "PanicLowering: a 'panic' with nowhere to go; PanicEffectChecking gate failure",
            )
        }

        var leaves    = self._leaves(n->payload)
        var *payload? = self.transform_expr(n->payload)
        // the payload's own type, read before the bind: a bound class value
        // is used as a T&&, and the panic result holds only T
        var *x? = canon_unqual(unwrap!(payload)->type_)
        if leaves { // as a returned value is.
            payload = self._bound(at, unwrap!(payload), &out)
        }

        var site = PanicSets(self.sc).site_id(at.start)
        var tg   = self._b.targets[self._b.targets.size() - 1]
        // Into the function's return the payload is the local's last use
        // (C++'s implicit move); into a `try`'s slot control goes on, and
        // the local with it: copied.
        var *pv? = if (tg.slot == &null) => (self._moved_local(unwrap!(payload))) else => payload
        var *v   = self.q.panic_err(at, tg.type_, x, site, pv)
        if tg.slot == &null {
            self._leave(at, v, &out)
            return out
        }

        self._to_slot(at, self._b.targets.size() - 1, v, &out)
        return out
    }

    /// Asked before the message is lowered, which turns a panicking call into
    /// a jump or a `return`
    fn transform_runtime_assert_stmt(self, n: *RuntimeAssertStmt) -> [*Stmt] {
        n->message_leaves = self._leaves(n->message)
        return ASTWriter<PanicLowering>::transform_runtime_assert_stmt(self, n)
    }

    /// An ADT construction whose payload can leave the function: its fields
    /// are computed first, in the order written, into locals the payload
    /// then moves from. Codegen builds a payload in a lambda, where a
    /// held call's `return`, or a field's own `return`, `break`, `continue`
    /// or `yield`, would leave the lambda instead. Every field is bound,
    /// pure ones too: variant_over gives the payload declaration order, so
    /// a field left in place would no longer run in the order written. A
    /// move is bound by value (_ahead), so a field that leaves after it
    /// finds the moved value in a local that ends with the scope.
    fn transform_variant_init_expr(self, n: *Expressions::VariantInitExpr) -> *Expr {
        var leaves = false
        for var i: usize = 0; i < n->fields.size(); ++i {
            if self._leaves(n->fields[i]) {
                leaves = true
            }
        }

        var *out = ASTWriter<PanicLowering>::transform_variant_init_expr(
            self,
            n,
        )

        if !leaves || n->type_ == &null {
            return out
        }

        var stmts: [*Stmt]
        var bound          = llvm::SmallVector<*Expr, 8>()
        // One placeholder per field: the written order rebinds every slot below.
        for var i: usize = 0; i < n->fields.size(); ++i {
            bound.push_back(n->fields[i])
        }

        var order = self.synth.written_order(n)
        for var k: usize = 0; k < order.size(); ++k {
            var i = order[k]
            bound[i] = self._ahead(n->fields[i], k, &null, &stmts)
        }

        var lb = self.list_builder<*Stmt>()
        for var i: usize = 0; i < stmts.size(); ++i {
            lb.push(stmts[i])
        }

        return self.synth.variant_over(
            n,
            Slice<const *Expr>(bound.data(), bound.size()),
            &lb,
        )
    }

    /// `@create T(args)` builds T in the block its storage call returns, and
    /// C++ evaluates that call before the arguments, so an argument (or an
    /// initializer's field value) that can leave the function would leave
    /// the block behind. The operands up to the last such one are computed
    /// first, in the order written, into locals the construction then
    /// takes, and the block is allocated after them. A pure operand and an
    /// `@inout` place stay where they are, but for a pure operand that has
    /// an order to keep against a move among the operands (_ahead).
    fn transform_cxx_new_expr(self, n: *Expressions::CxxNewExpr) -> *Expr {
        var last: usize = 0
        if n->storage != &null {
            last = self._created_leaving(construction_of(n->init))
        }

        var *out = ASTWriter<PanicLowering>::transform_cxx_new_expr(self, n)
        if last == 0 || out != n || n->type_ == &null {
            return out
        }

        var stmts:  [*Stmt]
        var moves           = SeqMoves()
        var *built?         = construction_of(n->init)
        var *c?             = dyn_cast_if_present<Expressions::CallExpr>(built)
        var *ini? = dyn_cast_if_present<Expressions::NamedInitializerExpr>(
            built,
        )

        if c != &null {
            for var i: usize = 0; i < c->args.size(); ++i {
                if !is_null_addr(c->args[i]) {
                    moves.add(i, c->args[i])
                }
            }

            var *k? = dyn_cast_if_present<FunctionDecl>(c->ctor_decl)
            var ps: [*ParamDecl]
            if k != &null {
                ps = params_of_args(unwrap!(c), unwrap!(k))
            }

            var args = self.list_builder<*Expr>()
            for var i: usize = 0; i < c->args.size(); ++i {
                var *a = c->args[i]
                if i < last && !is_null_addr(a) {
                    var lends = self.seq.only_lent(a)
                        || i < ps.size() && self.seq.refers(ps[i], true, true)
                    a = self._ahead(a, i, &moves, &stmts, lends)
                }

                args.push(a)
            }

            args.freeze_into(&c->args)
        } else if ini != &null {
            for var i: usize = 0; i < ini->fields.size(); ++i {
                var *v? = ini->fields.get(i)->value
                if v != &null {
                    moves.add(i, v)
                }
            }

            for var i: usize = 0; i < ini->fields.size() && i < last; ++i {
                var *f = ini->fields.get(i)
                if f->value != &null {
                    f->value = self._ahead(unwrap!(f->value), i, &moves, &stmts)
                }
            }
        } else {
            return out
        }

        var lb = self.list_builder<*Stmt>()
        for var i: usize = 0; i < stmts.size(); ++i {
            lb.push(stmts[i])
        }

        lb.push(ExpressionStmt::create(self.ctx, n->range, n))
        return self.synth.stmt_expr(n, &lb, n->type_)
    }

    /// Operand `a` of a `@create` construction, written at position `i`
    /// ahead of an operand that can leave: computed into a local on `out`
    /// when it has an effect. A pure one stays where it is, and so runs
    /// after every operand bound here, unless that changes what it does
    /// (`moves`, the construction's operands scanned by SeqMoves): one
    /// that reads a binding another operand moves, and a move whose
    /// binding a later operand names (it may assign it again). Those are
    /// bound in their place too, a move by value (SeqPlan::hoist_value).
    /// With no `moves` every pure operand is bound that way: a move bound
    /// as a `T&&` would be copied from by the payload, and would end the
    /// moved local's destructor before a later operand can leave.
    /// With `lends` what takes the operand only refers to it (SeqPlan::passed).
    priv fn _ahead(self,
                   a:     *Expr,
                   i:     usize,
                   moves: *SeqMoves?,
                   out:   *[*Stmt],
                   lends: bool = false) -> *Expr {
        var *mk? = dyn_cast<Expressions::UnaryOperatorExpr>(a)
        if mk != &null && mk->is_mode_marker {
            return a
        }

        if !LowerSynth::pure(a) {
            return self._bound(a->range, a, out, lends)
        }

        if moves != &null {
            if !moves->reader(i) && !moves->named_later(i) {
                return a
            }
        }

        var lb   = self.list_builder<*Stmt>()
        var *use = self.seq.hoist_value(a, &lb, true, false, "pre")
        self.seq.passed(use, lends)
        var bound = FrozenList<*Stmt>()
        lb.freeze_into(&bound)
        for var k: usize = 0; k < bound.size(); ++k {
            out->push(bound[k])
        }

        return use
    }

    /// One past the last operand of a construction `@create` builds that
    /// can leave, in the order written: a call's arguments, an
    /// initializer's fields. 0 when none can.
    priv fn _created_leaving(self, init: *Expr?) -> usize {
        var last: usize = 0
        var *c?         = dyn_cast_if_present<Expressions::CallExpr>(init)
        if c != &null {
            for var i: usize = 0; i < c->args.size(); ++i {
                if self._leaves(c->args[i]) {
                    last = i + 1
                }
            }

            return last
        }

        var *ini? = dyn_cast_if_present<Expressions::NamedInitializerExpr>(init)
        if ini != &null {
            for var i: usize = 0; i < ini->fields.size(); ++i {
                var *f = ini->fields.get(i)
                if self._leaves(f->value) {
                    last = i + 1
                }
            }
        }

        return last
    }

    /// `e` can leave the function or jump: it holds a call that may panic,
    /// a `try`, or a jump of its own (a `return`, `break` or `continue` in a
    /// statement expression), or it suspends (a `yield`, an `await`). Or, in
    /// the body of a `try` with a C++ arm, it
    /// can throw (anything not pure): codegen builds a payload in a noexcept
    /// lambda and a noexcept constructor, which would stop the exception
    /// short of the C++ `try` and terminate.
    priv fn _leaves(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        if self._cxx_depth > 0 && !LowerSynth::pure(e) {
            return true
        }

        var w = PanicWalk(self.sc)
        w.keep_sites = true
        w.walk_expr(e)
        return w.sites.size() > 0 || w.tries.size() > 0 || leaves_or_suspends(self.sc, e)
    }

    /// `var __kairo_vK = e;` onto `out`, and its value moved out (a class
    /// object) or read (anything else). `lends` as for _ahead.
    priv fn _bound(self, at: SourceRange, e: *Expr, out: *[*Stmt], lends: bool = false) -> *Expr {
        var *vd = self.synth.local(at, "v", e->type_, e)
        vd->handed_on = !lends
        out->push(DeclStmt::create(self.ctx, at, vd))

        var *use = self.synth.use_of(vd, at, Expr::ValueCategory::LValue)
        var *c?  = canon_unqual(e->type_)
        if self.synth.is_class_value(c) {
            return self.synth.rref(at, use, c)
        }

        return use
    }

    /// # propagation at a call (§4.3, §4.5)

    fn transform_call_expr(self, n: *Expressions::CallExpr) -> *Expr {
        var *out = ASTWriter<PanicLowering>::transform_call_expr(self, n)
        if out != n {
            return out
        }

        var *nf? = panic_callee_fn(n)
        if nf != &null && panic_yield_step(&self.tu, nf) && !n->is_poisoned() {
            return self._next_held(n, unwrap!(nf))
        }

        var pc = self._as_call(n)
        if pc.call == &null {
            return out
        }

        return self._held(pc)
    }

    /// # a panicking operator (§4.3)

    // `a + b` is a call of `op +`, but OperatorLowering, which makes the tree
    // say so, runs after this pass. A panicking operator is lowered to its
    // call here instead, its operands already lowered, and each call it
    // makes is held. A derived form tests the call it is made of, not the
    // node: `a != b` from a panicking `op ==` is `!(held a.op==(b))`, `a < b`
    // from `op <=>` `(held a.op<=>(b)) as i8 < 0`, and `a += b` from `op +`
    // `a = held a.op+(b)`. OperatorLowering then meets plain calls.

    fn transform_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> *Expr {
        var *out = ASTWriter<PanicLowering>::transform_binary_operator_expr(
            self,
            n,
        )

        // A tag `==` binds no operator; `===`'s `==` is CoalesceLowering's
        // (PanicEffectChecking reports a panicking one).
        if out != (n) || n->tag_eq || n->op_token.kind == TokenKind::OpEqualEqualEqual {
            return out
        }

        return self._op_call(out, n->resolved_op)
    }

    fn transform_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> *Expr {
        var *out = ASTWriter<PanicLowering>::transform_unary_operator_expr(
            self,
            n,
        )

        if out != n {
            return out
        }

        return self._op_call(out, n->resolved_op)
    }

    fn transform_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> *Expr {
        var *out = ASTWriter<PanicLowering>::transform_assign_operator_expr(
            self,
            n,
        )

        if out != n {
            return out
        }

        // `x[k] = v` through a setter is that setter's call, and the
        // assignment is where OperatorLowering makes it.
        var *st? = setter_store_target(n)
        if st != &null {
            return self._op_call(out, st->resolved_op)
        }

        return self._op_call(out, n->resolved_op)
    }

    fn transform_subscript_expr(self, n: *Expressions::SubscriptExpr) -> *Expr {
        var *out = ASTWriter<PanicLowering>::transform_subscript_expr(self, n)

        if out != n {
            return out
        }

        return self._op_call(out, n->resolved_op)
    }

    /// `e`, an operator node bound to `d`, as its call(s) held when `d`
    /// returns a panic result; else `e`. A place operator (`op []` giving a
    /// `*T`, which C++ declares returning `T&`) stays the node, and an `op
    /// as` is not met here (a C++ conversion function returns its target):
    /// PanicEffectChecking reports a panicking one.
    priv fn _op_call(self, e: *Expr, d: *Decl?) -> *Expr {
        if d == &null || !isa<FunctionDecl>(d) {
            return e
        }

        var *f = cast<FunctionDecl>(d)
        if OperatorFacts::is_place(f) || self._result_of(f) == &null {
            return e
        }

        // The call would be a load and a store, which another thread's write
        // falls between: PanicEffectChecking refuses it (panic_result_source).
        var *au? = dyn_cast<Expressions::AssignOperatorExpr>(e)
        var *uu? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if au != &null && LowerSynth::atomic_place(au->lhs)
            || uu != &null
                && (uu->op_token.kind == TokenKind::OpPlusPlus
                    || uu->op_token.kind == TokenKind::OpMinusMinus)
                && LowerSynth::atomic_place(uu->operand) {
            kairo::std::ice_fail(
                "PanicLowering: an update of an atomic whose operator call can panic reached the lowering",
            )
        }

        if !self._ol_ready {
            self._ol       = OperatorLowering(self.sc)
            self._ol_ready = true
        }

        var *r   = self._ol.lower_one(e)
        var made = self._ol.made.copy()
        for var i: usize = 0; i < made.size(); ++i {
            var *c = made[i]
            var pc = self._as_call(c)
            if pc.call == &null {
                continue
            }

            var *h    = self._held(pc)
            var found = self._swap_in(&r, c, h)
            if !found {
                kairo::std::ice_fail(
                    "PanicLowering: an operator call OperatorLowering made is not where its shapes put one",
                )
            }
        }

        return r
    }

    /// `from`, in the tree at `slot`, replaced by `to`. Searched only
    /// through what OperatorLowering builds around the calls it makes:
    /// parentheses, a builtin unary, binary or cast over the call, an
    /// assignment, a statement expression's statements. False when it is
    /// not there.
    /// _swap_in on an optional slot (a declaration's initializer).
    priv fn _swap_in_opt(self, slot: *(*Expr?), from: *Expr, to: *Expr) -> bool {
        var cur: *Expr? = *slot
        if cur? {
            var e: *Expr = cur
            if self._swap_in(&e, from, to) {
                *slot = e
                return true
            }
        }

        return false
    }

    priv fn _swap_in(self, slot: * *Expr, from: *Expr, to: *Expr) -> bool {
        var *e = *slot
        if is_null_addr(e) {
            return false
        }

        if e == from {
            *slot = to
            return true
        }

        if isa<Expressions::ParenExpr>(e) {
            return self._swap_in(
                &cast<Expressions::ParenExpr>(e)->inner,
                from,
                to,
            )
        }

        if isa<Expressions::UnaryOperatorExpr>(e) {
            return self._swap_in(
                &cast<Expressions::UnaryOperatorExpr>(e)->operand,
                from,
                to,
            )
        }

        if isa<Expressions::TypeCastExpr>(e) {
            return self._swap_in(
                &cast<Expressions::TypeCastExpr>(e)->operand,
                from,
                to,
            )
        }

        if isa<Expressions::BinaryOperatorExpr>(e) {
            var *b = cast<Expressions::BinaryOperatorExpr>(e)
            if self._swap_in(&b->lhs, from, to) {
                return true
            }

            return self._swap_in(&b->rhs, from, to)
        }

        if isa<Expressions::AssignOperatorExpr>(e) {
            return self._swap_in(
                &cast<Expressions::AssignOperatorExpr>(e)->rhs,
                from,
                to,
            )
        }

        if isa<Expressions::StmtExpr>(e) {
            var *body = cast<Expressions::StmtExpr>(e)->body
            if is_null_addr(body) {
                return false
            }

            for var i: usize = 0; i < body->body.size(); ++i {
                var *st = body->body[i]
                if isa<ExpressionStmt>(st) {
                    if self._swap_in(&cast<ExpressionStmt>(st)->expr, from, to) {
                        return true
                    }
                } else if isa<DeclStmt>(st) {
                    var *vd? = dyn_cast<VariableDecl>(cast<DeclStmt>(st)->decl)

                    if vd != &null && self._swap_in_opt(&vd->init, from, to) {
                        return true
                    }
                }
            }
        }

        return false
    }

    fn transform_stmt_expr(self, n: *Expressions::StmtExpr) -> *Expr {
        var *saved? = self._se_value
        // an untyped block's call has no type to be held as
        self._se_value = stmt_expr_value(n, false)

        var *out = ASTWriter<PanicLowering>::transform_stmt_expr(self, n)
        self._se_value = saved
        return out
    }

    /// A statement that IS a panicking call: the held result is tested and
    /// dropped, with no statement expression around it. A statement
    /// expression's value (_se_value) is not dropped: its call is held as
    /// any operand's is.
    fn transform_expression_stmt(self, n: *ExpressionStmt) -> [*Stmt] {
        var pc = self._as_call(n->expr)
        if pc.call == &null || n == self._se_value {
            return ASTWriter<PanicLowering>::transform_expression_stmt(self, n)
        }

        ASTWriter<PanicLowering>::transform_call_expr(self, pc.call)
        self._retype(pc)
        var lb = self.list_builder<*Stmt>()
        var *h = self.synth.bind(n->range, "p", pc.rc, pc.call, &lb)

        if pc.fails {
            lb.push(self._test_deliver(n->range, h))
        }

        var out: [*Stmt]
        var *blk         = CompoundStmt::create(self.ctx, n->range)
        lb.freeze_into(&blk->body)
        out.push(blk)
        return out
    }

    /// `({ var p = call; if !ok(p) { deliver } (p.value as T&&) })`.
    priv fn _held(self, pc: PanicCall) -> *Expr {
        var at     = unwrap!(pc.call)->range
        var *orig? = pc.call
        self._retype(pc)
        var lb = self.list_builder<*Stmt>()
        var *h = self.synth.bind(at, "p", pc.rc, orig, &lb)
        if pc.fails {
            lb.push(self._test_deliver(at, h))
        }

        var *vt? = self._value_of(pc.rc)
        if self.tu.is_void(vt) {
            return self.synth.stmt_expr(unwrap!(orig), &lb, vt)
        }

        lb.push(
            ExpressionStmt::create(self.ctx, at, self._read_value(at, h, vt)),
        )

        return self.synth.stmt_expr(unwrap!(orig), &lb, vt)
    }

    /// `if !ok(h) { <deliver h> }`.
    priv fn _test_deliver(self, at: SourceRange, h: *VariableDecl) -> *Stmt {
        var stmts: [*Stmt]
        self._deliver(at, h, &stmts)
        return ConditionalStmt::create(
            self.ctx,
            at,
            self.synth.logical_not(at, unwrap!(self._ok(at, h))),
            self.synth.block(at, stmts),
            &null,
        )
    }

    /// The call `e` is (parentheses aside), when it may panic: its callee
    /// returns a panic result.
    priv fn _as_call(self, e_in: *Expr?) -> PanicCall {
        var r   = PanicCall()
        var *e? = self.tu.strip_parens(e_in)
        if e == &null || !isa<Expressions::CallExpr>(e) || e->is_poisoned() {
            return r
        }

        var *c  = cast<Expressions::CallExpr>(e)
        var *f? = panic_callee_fn(c)
        if f == &null {
            // Through a `fn` value: its type carries the set (§2.10).
            var *ce? = self.tu.strip_parens(c->callee)
            if ce == &null || ce->type_ == &null {
                return r
            }

            var *fp? = dyn_cast_if_present<FunctionPointerType>(
                canon_unqual(ce->type_),
            )

            if fp == &null {
                return r
            }

            var *frc? = self._fn_type_result(fp)
            if frc == &null {
                return r
            }

            r.call  = c
            r.rc    = frc
            r.fails = true
            return r
        }

        var *rc? = self._result_of(f)
        if rc == &null {
            return r
        }

        // A generic callee's result at this call's arguments: `g<A>`
        // returns `Panic<i32, A>`, a requirement through `T impl Src<E>`
        // its result at E. PanicEffectChecking reported a call it cannot
        // bind, and the lowerings do not run after an error.
        var *recv? = panic_call_receiver(&self.tu, c, f)
        if panic_dep(rc) {
            var *x? = panic_call_type(&self.tu, f, c, recv, rc)
            if x == &null {
                kairo::std::ice_fail(
                    "PanicLowering: a call whose callee's panic result names a parameter it does not bind; PanicEffectChecking reports it",
                )
            }

            rc = self._formed(c->range, x)
        }

        rc = self._self_at_call(c, f, rc, recv)
        self._dep(rc)
        var set: [*Type]
        r.call  = c
        r.rc    = rc
        r.fails = panic_call_set(&self.tu, f, c, recv, &set) == PanicKnown::Set
        return r
    }

    /// A call of a requirement whose value names `Self`: its result with
    /// `Self` read as the type the call is made through. A method's is its
    /// receiver `recv` (`a.add(b)` and `a + b` through `T impl Add`, and the
    /// `a = a + b` that `a += b` makes, whose call is typed as the
    /// requirement's own result); a static's (`T::try_from_string(s)` through
    /// `T impl FromString`) is the call's own type, over the requirement's
    /// set. `rc` for any other call.
    priv fn _self_at_call(self,
                          c:    *Expressions::CallExpr,
                          f:    *FunctionDecl,
                          rc:   *Type?,
                          recv: *Type?) -> *Type? {
        var *iface? = self._iface_of(f)
        if iface == &null || self.q.panic_adt(rc) == &null {
            return rc
        }

        if f->is_method() {
            if recv == &null {
                return rc
            }

            var sub = Substitution(self.sc)
            var *r? = sub.replace_self(rc, iface, recv)
            return if (r != rc) => (self._formed(c->range, r)) else => rc
        }

        if c->type_ == &null {
            return rc
        }

        var args = self.tu.record_args(self.tu.as_value(rc))
        if args.size() == 0 {
            return rc
        }

        var *own? = canon_unqual(c->type_)
        if own == canon_unqual(args[0]) {
            return rc
        }

        var els: [*Type]
        for var i: usize = 1; i < args.size(); ++i {
            els.push(unwrap!(canon_unqual(args[i])))
        }

        var *r? = PanicSets(self.sc).form(c->range, own, &els)
        return if (r != &null) => (r) else => rc
    }

    /// `c` calls a `@cold_path` function.
    priv fn _cold_callee(self, c: *Expressions::CallExpr?) -> bool {
        if c == &null {
            return false
        }

        var *f? = panic_callee_fn(unwrap!(c))
        if f == &null {
            return false
        }

        var unsafe *cd = f->canonical_decl()
        return f->cold_path || cd != &null && cd->cold_path
    }

    /// The call now yields its panic result.
    priv fn _retype(self, pc: PanicCall) {
        unwrap!(pc.call)->type_          = pc.rc
        unwrap!(pc.call)->value_category = Expr::ValueCategory::RValue
    }

    /// # delivering an error

    /// The error held in `h`, to the innermost target: returned (moved, or
    /// forwarded into the result), or put into the `try`'s slot before a
    /// jump to its dispatch.
    priv fn _deliver(self, at: SourceRange, h: *VariableDecl, out: *[*Stmt]) {
        if self._b.targets.size() == 0 {
            kairo::std::ice_fail(
                "PanicLowering: an error with nowhere to go; PanicEffectChecking gate failure",
            )
        }

        var tg          = self._b.targets[self._b.targets.size() - 1]
        var *use        = self.synth.use_of(h, at, Expr::ValueCategory::LValue)
        var v:   *Expr? = null
        if canon_unqual(h->type_) == canon_unqual(tg.type_) {
            v = self.synth.rref(at, use, canon_unqual(tg.type_))
        } else {
            v = self._fwd(at, Expressions::PanicOp::Fwd, tg.type_, use)
        }

        if tg.slot == &null {
            self._leave(at, unwrap!(v), &*out)
            return
        }

        self._to_slot(at, self._b.targets.size() - 1, v, &*out)
    }

    /// The error `v`, the body's own result, out of the body: returned. A
    /// generator gives it to the loop that drives it as a last suspension
    /// (PanicOp::GenRaise) and ends; its frame, and with it its locals, is
    /// destroyed when the loop leaves.
    priv fn _leave(self, at: SourceRange, v: *Expr, @inout out: [*Stmt]) {
        if !self._b.gen {
            out.push(ReturnStmt::create(self.ctx, at, v))
            return
        }

        var *raise = Expressions::PanicOpExpr::create(
            self.ctx,
            at,
            Expressions::PanicOp::GenRaise,
            v,
            &null,
        )

        raise->type_          = self._b.fn_r
        raise->value_category = Expr::ValueCategory::RValue
        out.push(ExpressionStmt::create(self.ctx, at, raise))
        out.push(ReturnStmt::create(self.ctx, at, &null))
    }

    /// `v` into the slot of the `try` target `t`, then a jump to its
    /// dispatch. From inside a copy loop opened since that `try` (EmitIR's
    /// lambda per copy, which no goto leaves) the jump stops the copy
    /// instead (JumpIntrinsicStmt::ef_leave), after setting the `try`'s
    /// flag; each copy loop it leaves is followed by a jump on that flag
    /// (transform_ranged_for_stmt), the outermost one's the real goto. A
    /// delivery to the function's return needs none of this: a `return`
    /// in a copy already goes out through EmitIR's flag and value slot.
    priv fn _to_slot(self, at: SourceRange, t: usize, v: *Expr, @inout out: [*Stmt]) {
        var tg = self._b.targets[t]
        out.push(
            ExpressionStmt::create(self.ctx, at, self._slot_put(at, tg.slot, v)),
        )

        var *j = JumpIntrinsicStmt::create(self.ctx, at, tg.label)
        self.sc->jumps_ahead = true
        var crossed = false
        for var c: usize = 0; c < self._b.copy_bars.size(); ++c {
            if self._b.copy_bars[c] <= t {
                continue
            }

            crossed = true
            var have = false
            for var k: usize = 0; k < self._b.copy_exits.size(); ++k {
                if self._b.copy_exits[k].copy == c && self._b.copy_exits[k].target == t {
                    have = true
                    break
                }
            }

            if !have {
                var ex = PanicCopyExit()
                ex.copy   = c
                ex.target = t
                self._b.copy_exits.push(ex)
            }
        }

        if crossed {
            if self._b.targets[t].efj == &null {
                self._b.targets[t].efj = self.synth.local(
                    at,
                    "efj",
                    self.sc->builtin(BuiltinKind::Bool),
                    self.synth.bool_literal(at, false),
                )
            }

            var *flag = self.synth.use_of(
                unwrap!(self._b.targets[t].efj),
                at,
                Expr::ValueCategory::LValue,
            )

            var *put = Expressions::AssignOperatorExpr::create(
                self.ctx,
                at,
                flag,
                self.synth.bool_literal(at, true),
                self.synth.punct(at, TokenKind::OpEqual),
            )

            put->type_          = flag->type_
            put->value_category = Expr::ValueCategory::LValue
            out.push(ExpressionStmt::create(self.ctx, at, put))

            j->ef_leave = true
        }

        out.push(j)
    }

    /// An `eval for`, or a `for` over a pack: EmitIR expands the body into a
    /// C++ lambda per copy, so a delivery inside it to a `try` outside it
    /// cannot jump there (_to_slot). After the expansion, for each such
    /// `try`: `if flag { jump }`: the goto to its dispatch when the `try`
    /// is right outside this loop, else (another copy around this one, also
    /// inside the `try`) the stop of that copy, which repeats this.
    fn transform_ranged_for_stmt(self, n: *RangedForStmt) -> [*Stmt] {
        if !n->is_eval && n->iter_kind != IterKind::Pack {
            var plain = ASTWriter<PanicLowering>::transform_ranged_for_stmt(
                self,
                n,
            )

            self._gen_loop(n)
            return plain
        }

        // The iterable is computed outside the copies (a pack's elements are
        // the lambda's arguments, an eval for's values are constants).
        if n->iterable != &null {
            n->iterable = self.transform_expr(n->iterable)
        }

        var c = self._b.copy_bars.size()
        self._b.copy_bars.push(self._b.targets.size())
        n->body = cast<CompoundStmt>(unwrap!(self.transform_stmt_scalar(n->body)))
        self._b.copy_bars.pop()
        var out: [*Stmt]
        out.push(n)
        var keep: [PanicCopyExit]
        for var k: usize = 0; k < self._b.copy_exits.size(); ++k {
            var ex = self._b.copy_exits[k]
            if ex.copy != c {
                keep.push(ex)
                continue
            }

            var tg = self._b.targets[ex.target]
            var at = n->range
            var *j = JumpIntrinsicStmt::create(self.ctx, at, tg.label)
            for var b: usize = 0; b < self._b.copy_bars.size(); ++b {
                if self._b.copy_bars[b] > ex.target {
                    j->ef_leave = true
                }
            }

            var jv: [*Stmt]
            jv.push(j)
            var *cond = self.synth.use_of(
                unwrap!(tg.efj),
                at,
                Expr::ValueCategory::LValue,
            )

            out.push(
                ConditionalStmt::create(
                    self.ctx,
                    at,
                    cond,
                    self.synth.block(at, jv),
                    &null,
                ),
            )
        }

        self._b.copy_exits = keep
        return out
    }

    /// A `for` over a generator that may panic: each step of the generator is
    /// the call that may panic. The generator is one the loop makes
    /// (panic_loop_generator), or a handle it drives (panic_loop_handle: a
    /// variable, a field, a call of a function that returns one). The test of
    /// a step and the delivery of its error (_gen_test) are built here, where
    /// the targets are known, over the generator local IterLowering will
    /// declare (RangedForStmt::panic_it), and put at the head of the body, so
    /// every pass between this one and IterLowering rewrites them with the
    /// body. IterLowering moves the statement (RangedForStmt::panic_head)
    /// ahead of the binders: a step that failed yielded no value to bind. The
    /// body is lowered before the statement is built, or its `return` would
    /// be lowered twice.
    priv fn _gen_loop(self, n: *RangedForStmt) {
        var call: *Expressions::CallExpr? = null
        var *g? = panic_loop_generator(&self.tu, n, &call)
        var *p? = self._gen_result_of(g)
        var *h? = if (g != &null) => (self._gen_handle_of(g)) else => panic_loop_handle(&self.tu, n)

        // A generator whose set names its parameters gives the handle of this
        // loop's call, or of the receiver of its `op in`, as a generic
        // callee's result is read at a call (_as_call). What is left names
        // the enclosing body's own parameters, which its instances bind.
        var read = false
        if g != &null && h != &null && panic_dep(h) && n->iterable != &null {
            var *recv? = if (call != &null) => (panic_call_receiver(&self.tu, unwrap!(call), unwrap!(g)))
                         else => panic_recv_value(&self.tu, unwrap!(n->iterable)->type_)
            var *x? = panic_call_type(&self.tu, unwrap!(g), call, recv, h)
            if x == &null {
                kairo::std::ice_fail(
                    "PanicLowering: a loop over a generator whose panic set names a parameter it does not bind; PanicEffectChecking reports it",
                )
            }

            h    = panic_yield_canonical(&self.tu, x)
            read = true
        }

        if (g == &null || read) && h != &null {
            p = self._gen_error_of(n->range, unwrap!(h))
        }

        if p == &null || h == &null {
            return
        }

        if n->iter_elem == &null {
            kairo::std::ice_fail(
                "PanicLowering: a loop over a generator with no element type; X reports it",
            )
        }

        var at = if (n->iterable != &null) => (unwrap!(n->iterable)->range) else => n->range
        // A handle the caller holds is advanced in place, through its address
        // (IterLowering::_user): the local is that pointer.
        var by_addr = g == &null
            && n->iter_op == &null
            && n->iterable != &null
            && unwrap!(n->iterable)->is_lvalue()

        var ty: *Type? = h
        if by_addr {
            ty = self.sc->types->pointer(unwrap!(h), false)
        }

        var *it   = self.synth.local(at, "it", ty, &null)
        var *head = self._gen_test(at, it, unwrap!(p))
        var nb    = self.list_builder<*Stmt>()
        nb.push(head)
        for var i: usize = 0; i < n->body->body.size(); ++i {
            nb.push(n->body->body[i])
        }

        nb.freeze_into(&n->body->body)
        n->panic_it   = it
        n->panic_head = head
    }

    /// The test of a step of the generator `it` (a local that holds a
    /// `PanicYield`, or a pointer to one) and the delivery of its error `p`:
    ///
    ///     if failed(it) { var e = take(it); <deliver e> }
    priv fn _gen_test(self, at: SourceRange, it: *VariableDecl, p: *Type) -> *Stmt {
        var *take = self._fwd(
            at,
            Expressions::PanicOp::GenTake,
            p,
            self.synth.use_of(it, at, Expr::ValueCategory::LValue),
        )

        var lb          = self.list_builder<*Stmt>()
        var *h          = self.synth.bind(at, "p", p, take, &lb)
        var ds: [*Stmt]
        self._deliver(at, h, &ds)
        for var i: usize = 0; i < ds.size(); ++i {
            lb.push(ds[i])
        }

        var *blk = CompoundStmt::create(self.ctx, at)
        lb.freeze_into(&blk->body)
        var *failed = self._fwd(
            at,
            Expressions::PanicOp::GenFailed,
            self.sc->builtin(BuiltinKind::Bool),
            self.synth.use_of(it, at, Expr::ValueCategory::LValue),
        )

        return ConditionalStmt::create(self.ctx, at, failed, blk, &null)
    }

    /// `g.next()` on a `PanicYield` may panic with the handle's set: a step.
    ///
    ///     ({ var g = &<receiver>; var v = g.next(); if failed(g) { ... } v })
    ///
    /// The receiver is evaluated once, through its address; a temporary handle
    /// is held in a local for the statement.
    priv fn _next_held(self, c: *Expressions::CallExpr, f: *FunctionDecl) -> *Expr {
        var at     = c->range
        var *ch    = cast<ChainExpr>(unwrap!(self.tu.strip_parens(c->callee)))
        var *mark  = ch->steps.get(ch->steps.size() - 1)
        var *recv? = self.synth.chain_receiver(ch)
        var *rt?   = panic_call_receiver(&self.tu, c, f)
        var *p?    = self._gen_error_of(at, unwrap!(rt))
        if recv == &null || recv->type_ == &null || rt == &null || p == &null {
            kairo::std::ice_fail(
                "PanicLowering: a step of a generator handle with no receiver or set; PanicEffectChecking reports a set it cannot read",
            )
        }

        var lb = self.list_builder<*Stmt>()
        if mark->access_kind == ChainExpr::AccessKind::Arrow {
            var *pt? = dyn_cast_if_present<PointerType>(
                canon_unqual(recv->type_),
            )

            if pt == &null {
                kairo::std::ice_fail(
                    "PanicLowering: `->` into a step of a generator handle on a non-pointer",
                )
            }

            recv = self.synth.deref(at, recv, pt->pointee)
        }

        var addr: *Expr? = null
        if canon_unqual(recv->type_) == rt {
            if recv->is_lvalue() {
                addr = self.synth.addr_of(recv)
            } else {
                var *tmp = self.synth.bind(at, "g", rt, recv, &lb)
                addr = self.synth.addr_of(
                    self.synth.use_of(tmp, at, Expr::ValueCategory::LValue),
                )
            }
        } else {
            addr = recv
        }

        var *it  = self.synth.bind(at, "g", unwrap!(addr)->type_, addr, &lb)
        var step = *mark
        step.access_kind = ChainExpr::AccessKind::Dot
        var steps = ListBuilder<ChainExpr::Step>(self.ctx)
        steps.push(step)
        steps.freeze_into(&ch->steps)
        ch->base = self.synth.deref(
            at,
            self.synth.use_of(it, at, Expr::ValueCategory::LValue),
            rt,
        )

        var *vt? = c->type_
        var *v   = self.synth.bind(at, "v", vt, c, &lb)
        lb.push(self._gen_test(at, it, unwrap!(p)))
        var *use = self.synth.use_of(v, at, Expr::ValueCategory::LValue)
        var *cv? = canon_unqual(vt)
        if self.synth.is_class_value(cv) {
            use = self.synth.rref(at, use, cv)
        }

        lb.push(ExpressionStmt::create(self.ctx, at, use))
        return self.synth.stmt_expr(c, &lb, vt)
    }

    priv fn _holder_of(self, d: *Decl?) -> *VariableDecl? {
        var k = self._b.holders.size()
        while k > 0 {
            k -= 1
            if self._b.holders[k].decl == d {
                return self._b.holders[k].holder
            }
        }

        return &null
    }

    /// # try / catch (§4.4)

    fn transform_try_catch_stmt(self, n: *TryCatchStmt) -> [*Stmt] {
        var at                = n->range
        var arms:  [PanicArm]
        var cxx_v: [PanicArm]
        for var i: usize = 0; i < n->arms.size(); ++i {
            var *a = n->arms.get(i)
            var pa = PanicArm()
            pa.filter  = a->filter
            pa.decl    = a->decl
            pa.is_dead = a->is_dead
            pa.sbody   = a->body
            pa.range   = a->range
            if a->decl != &null && isa_and_present<VariableDecl>(a->decl) {
                pa.is_const = cast<VariableDecl>(unwrap!(a->decl))->storage == StorageClass::Const
            }

            pa.is_cxx = a->is_cxx
            if pa.is_cxx {
                cxx_v.push(pa)
            } else {
                arms.push(pa)
            }
        }

        var out: [*Stmt]
        // Nothing reaches it: the body alone; no panic arm runs (a C++ one
        // may: the body is its C++ `try`).
        if n->reach.size() == 0 {
            if cxx_v.size() > 0 {
                self._cxx_depth += 1
            }

            var *only? = self.transform_stmt_scalar(n->try_body)

            if cxx_v.size() > 0 {
                self._cxx_depth -= 1
            }

            if cxx_v.size() > 0 {
                only = self._cxx_try(at, only, &cxx_v, &null)
            }

            out.push(unwrap!(only))
            return out
        }

        // Direct: one statement, the one call that can panic, first. Not
        // with a C++ arm: the dispatch would sit inside the C++ `try`, and
        // a panic arm is outside its `try`.
        var shape = if (cxx_v.size() > 0) => (-1) else => self._direct_shape(n)
        if shape >= 0 {
            var *s = n->try_body->body[0]
            var pc = self._as_call(self._direct_call(s, shape))
            var call: *Expressions::CallExpr = unwrap!(pc.call)
            ASTWriter<PanicLowering>::transform_call_expr(self, call)
            self._retype(pc)
            var lb = self.list_builder<*Stmt>()
            var *h = self.synth.bind(
                at,
                "p",
                pc.rc,
                unwrap!(pc.call),
                &lb,
            )

            var okv: [*Stmt]
            if shape > 0 {
                var *vt? = self._value_of(pc.rc)
                self._replace_call(s, shape, self._read_value(at, h, vt))
                var done = self.transform_stmt(s)
                for var i: usize = 0; i < done.size(); ++i {
                    okv.push(done[i])
                }
            }

            var errv: [*Stmt]
            errv.push(self._dispatch(at, h, &arms, &null, &n->reach))

            lb.push(
                ConditionalStmt::create(
                    self.ctx,
                    at,
                    self._ok(at, h),
                    self.synth.block(at, okv),
                    self.synth.block(at, errv),
                ),
            )

            var *blk = CompoundStmt::create(self.ctx, at)
            lb.freeze_into(&blk->body)
            out.push(blk)
            return out
        }

        // The slot form.
        var *st   = self._slot_type(at, n->reach)
        var lb    = self.list_builder<*Stmt>()
        var *slot = self._raw(at, "s", st, &lb)
        var tg    = PanicTarget()
        tg.slot  = slot
        tg.type_ = st
        tg.label = self.synth.fresh(at, "catch")
        var done = self.synth.fresh(at, "done")
        self._b.targets.push(tg)
        if cxx_v.size() > 0 {
            self._cxx_depth += 1
        }

        var *body? = self.transform_stmt_scalar(n->try_body)

        if cxx_v.size() > 0 {
            self._cxx_depth -= 1
        }

        var *efj? = self._b.targets[self._b.targets.size() - 1].efj
        self._b.targets.pop()
        // A copy loop's flag (_to_slot), ahead of the body and the label.
        if efj != &null {
            lb.push(DeclStmt::create(self.ctx, at, efj))
        }

        // The C++ `try` holds the body only; a failing site's jump to the
        // dispatch leaves it (a goto out of a C++ try block is legal).
        if cxx_v.size() > 0 {
            body = self._cxx_try(at, body, &cxx_v, &null)
        }

        lb.push(unwrap!(body))
        lb.push(JumpIntrinsicStmt::create(self.ctx, at, done))

        lb.push(LabelIntrinsicStmt::create(self.ctx, at, tg.label))

        lb.push(self._catch_block(at, slot, st, &arms, &null))
        lb.push(LabelIntrinsicStmt::create(self.ctx, at, done))

        var *blk = CompoundStmt::create(self.ctx, at)
        lb.freeze_into(&blk->body)
        out.push(blk)
        return out
    }

    fn transform_try_catch_expr(self, n: *Expressions::TryCatchExpr) -> *Expr? {
        var at                = n->range
        var arms:  [PanicArm]
        var cxx_v: [PanicArm]
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            var *a = n->catch_arms.get(i)
            var pa = PanicArm()
            pa.filter   = a->filter
            pa.decl     = a->decl
            pa.is_const = a->is_const
            pa.is_dead  = a->is_dead
            pa.ebody    = a->body
            pa.range    = a->range
            pa.is_cxx   = a->is_cxx
            if pa.is_cxx {
                cxx_v.push(pa)
            } else {
                arms.push(pa)
            }
        }

        if n->reach.size() == 0 && cxx_v.size() == 0 {
            return self.transform_expr(n->try_expr)
        }

        var *t?                  = self._value_type(n->type_)
        var *orig                = n
        var lb                   = self.list_builder<*Stmt>()
        var res:  *VariableDecl? = null
        if !self.tu.is_void(t) {
            res = self._raw(at, "r", t, &lb)
        }

        var pc = self._as_call(n->try_expr)
        if n->reach.size() == 0 {
            // Only C++ arms: `try { r <- operand } catch (T& e) { r <- arm }`.
            self._cxx_depth += 1
            var *v? = self.transform_expr(n->try_expr)
            self._cxx_depth -= 1
            var bv: [*Stmt]
            if res != &null {
                bv.push(
                    ExpressionStmt::create(
                        self.ctx,
                        at,
                        self._slot_put(at, res, v),
                    ),
                )
            } else {
                bv.push(ExpressionStmt::create(self.ctx, at, v))
            }

            lb.push(self._cxx_try(at, self.synth.block(at, bv), &cxx_v, res))
        } else if cxx_v.size() == 0 && pc.call != &null && self._sites_in_expr(n->try_expr) == 1 {
            // Direct: the operand IS the one call that can panic.
            ASTWriter<PanicLowering>::transform_call_expr(self, pc.call)
            self._retype(pc)
            var *h = self.synth.bind(at, "p", pc.rc, pc.call, &lb)

            var okv: [*Stmt]
            if res != &null {
                okv.push(
                    ExpressionStmt::create(
                        self.ctx,
                        at,
                        self._slot_put(
                            at,
                            res,
                            self._read_value(at, h, self._value_of(pc.rc)),
                        ),
                    ),
                )
            }

            var errv: [*Stmt]
            errv.push(self._dispatch(at, h, &arms, res, &n->reach))
            lb.push(
                ConditionalStmt::create(
                    self.ctx,
                    at,
                    self._ok(at, h),
                    self.synth.block(at, okv),
                    self.synth.block(at, errv),
                ),
            )
        } else {
            var *st   = self._slot_type(at, n->reach)
            var *slot = self._raw(at, "s", st, &lb)
            var tg    = PanicTarget()
            tg.slot  = slot
            tg.type_ = st
            tg.label = self.synth.fresh(at, "catch")
            var done = self.synth.fresh(at, "done")
            self._b.targets.push(tg)
            if cxx_v.size() > 0 {
                self._cxx_depth += 1
            }

            var *v? = self.transform_expr(n->try_expr)
            if cxx_v.size() > 0 {
                self._cxx_depth -= 1
            }

            var *efj? = self._b.targets[self._b.targets.size() - 1].efj
            self._b.targets.pop()
            if efj != &null {
                lb.push(DeclStmt::create(self.ctx, at, efj))
            }

            var bv: [*Stmt]
            if res != &null {
                bv.push(
                    ExpressionStmt::create(
                        self.ctx,
                        at,
                        self._slot_put(at, res, v),
                    ),
                )
            } else {
                bv.push(ExpressionStmt::create(self.ctx, at, v))
            }

            bv.push(JumpIntrinsicStmt::create(self.ctx, at, done))

            var *bs = self.synth.block(at, bv)
            lb.push(
                if (cxx_v.size() > 0) => (self._cxx_try(at, bs, &cxx_v, res)) else => bs,
            )

            // A C++ arm ends below its `try`, not at the jump inside it: on
            // to the value, past the dispatch.
            if cxx_v.size() > 0 {
                lb.push(JumpIntrinsicStmt::create(self.ctx, at, done))
            }

            lb.push(LabelIntrinsicStmt::create(self.ctx, at, tg.label))

            lb.push(self._catch_block(at, slot, st, &arms, res))
            lb.push(LabelIntrinsicStmt::create(self.ctx, at, done))
        }

        if res != &null {
            var *take = Expressions::PanicOpExpr::create(
                self.ctx,
                at,
                Expressions::PanicOp::SlotTake,
                &null,
                self.synth.use_of(res, at, Expr::ValueCategory::LValue),
            )

            take->type_          = t
            take->value_category = Expr::ValueCategory::RValue
            lb.push(ExpressionStmt::create(self.ctx, at, take))
        }

        var *se = cast<Expressions::StmtExpr>(
            self.synth.stmt_expr(orig, &lb, t),
        )

        se->tried = orig
        return se
    }

    /// The C++ `try` of a `try` with C++ exception arms (§3.5, §4.5a H):
    /// `body`, already lowered, inside a TryCatchStmt marked `cxx` whose
    /// arms are those arms, each binding a reference to the exception and
    /// lowered with the `try`'s target closed (an arm is outside its `try`).
    /// Every Kairo function stays noexcept: an exception this does not catch
    /// reaches the frame's boundary and terminates there, as one thrown
    /// anywhere else in a noexcept frame does. Only a call lexically inside
    /// the `try` is covered; one inside a Kairo callee stops at that
    /// callee's own boundary unless it is `@unwind` (c-cpp-exceptions.mdx).
    priv fn _cxx_try(self,
                     at:           SourceRange,
                     body:         *Stmt?,
                     @inout cxx_v: [PanicArm],
                     res:          *VariableDecl?) -> *Stmt {
        var *blk? = dyn_cast_if_present<CompoundStmt>(body)
        if blk == &null {
            var one: [*Stmt]
            one.push(unwrap!(body))
            blk = self.synth.block(at, one)
        }

        var *t = TryCatchStmt::create(self.ctx, at, blk)
        t->cxx = true
        var cas: [CatchArm]
        for var i: usize = 0; i < cxx_v.size(); ++i {
            var unsafe *a             = unsafe &(cxx_v)[i]
            var        stmts: [*Stmt]
            if a->decl != &null && isa_and_present<VariableDecl>(a->decl) {
                var *vd  = cast<VariableDecl>(unwrap!(a->decl))
                var *et? = canon_unqual(unwrap!(a->filter)->canonical)
                if a->is_const {
                    et = self.sc->types->qualified(et, QUAL_CONST)
                }

                vd->type_   = self.sc->types->cxx_lref(et)
                vd->storage = StorageClass::Var            // the `const` is in the type.
                vd->init    = &null
                self._cxx_binders.push(unwrap!(a->decl))
            }

            self._arm_body(unsafe (a as *PanicArm), &null, res, &stmts)
            var ca = CatchArm{}
            ca.filter  = a->filter
            ca.binding = &null
            ca.body    = self.synth.block(a->range, stmts)
            ca.range   = a->range
            ca.decl    = a->decl
            ca.is_dead = false
            ca.is_cxx  = true
            cas.push(ca)
        }

        var items: unsafe *CatchArm = &null
        if cas.size() > 0 {
            items = unsafe (unwrap!(cas.c_ptr_mutable()) as unsafe *CatchArm)
        }

        t->arms.from_buf(items, cas.size(), self.ctx)
        return t
    }

    priv fn _is_cxx_binder(self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self._cxx_binders.size(); ++i {
            if self._cxx_binders[i] == d {
                return true
            }
        }

        return false
    }

    /// `{ var __kairo_e = take(slot); <dispatch e> }`: the error moved out
    /// of the slot, which is destroyed, before any arm runs.
    priv fn _catch_block(self,
                         at:   SourceRange,
                         slot: *VariableDecl,
                         st:   *Type,
                         arms: *[PanicArm],
                         res:  *VariableDecl?) -> *Stmt {
        var *take = Expressions::PanicOpExpr::create(
            self.ctx,
            at,
            Expressions::PanicOp::SlotTake,
            &null,
            self.synth.use_of(slot, at, Expr::ValueCategory::LValue),
        )

        take->type_          = st
        take->value_category = Expr::ValueCategory::RValue
        var lb = self.list_builder<*Stmt>()
        var *e = self.synth.bind(at, "e", st, take, &lb)
        lb.push(self._dispatch(at, e, &*arms, res))
        var *blk = CompoundStmt::create(self.ctx, at)
        lb.freeze_into(&blk->body)
        return blk
    }

    /// The arms over the error held in `h` (not Ok): an `if` chain, each
    /// typed arm its type's compare, a bare arm the final `else`, and with
    /// none, what is left delivered to the next target. Typed arms whose
    /// type `h` cannot hold (dead) get no compare.
    ///
    /// `reach`, when given, is what can actually be held: a direct form's
    /// callee may be an override or a conformer, whose result is its base's
    /// or requirement's and so names types its own (smaller) set never
    /// panics with. Those get no arm and are not "left" to deliver: the
    /// enclosing function's set need not hold them.
    priv fn _dispatch(self,
                      at:          SourceRange,
                      h:           *VariableDecl,
                      @inout arms: [PanicArm],
                      res:         *VariableDecl?,
                      reach:       *FrozenList<*Type>? = &null) -> *Stmt {
        var hset         = self.tu.record_args(self.tu.as_value(h->type_))
        var can: [*Type]
        if reach != &null {
            for var i: usize = 0;
            i < reach->size();
            ++i {
                can.push(unwrap!(canon_unqual((*reach)[i])))
            }
        }

        var held: [*Type]
        for var i: usize = 1; i < hset.size(); ++i {
            var *c? = canon_unqual(hset[i])
            if reach == &null || pset_has(&can, c) {
                held.push(unwrap!(c))
            }
        }

        var typed:  [usize]
        var caught: [*Type]
        var bare:   i64     = -1
        for var i: usize = 0; i < arms.size(); ++i {
            var *a = &(arms)[i]
            if a->filter == &null {
                bare = (i as i64)
                continue
            }

            if a->is_dead || unwrap!(a->filter)->canonical == &null {
                continue
            }

            var *c? = canon_unqual(unwrap!(a->filter)->canonical)
            if !pset_has(&held, c) {
                continue
            }

            typed.push(i)
            caught.push(unwrap!(c))
        }

        // The tail: the bare arm, or what is left delivered, when anything
        // is left; nothing at all otherwise (a bare arm then never runs).
        var tail: *Stmt? = null
        var left         = false
        for var i: usize = 0; i < held.size(); ++i {
            if !pset_has(&caught, held[i]) {
                left = true
            }
        }

        if left && bare >= 0 {
            tail = self._bare_arm(at, h, &(arms)[bare as usize], res)
        } else if left {
            var stmts: [*Stmt]
            self._deliver(at, h, &stmts)
            tail = self.synth.block(at, stmts)
        }

        var k = typed.size()
        while k > 0 {
            k -= 1
            var *a   = &(arms)[typed[k]]
            var *arm = self._typed_arm(at, h, a, caught[k], res)

            if tail == &null {
                tail = arm
                continue
            } // the last one left needs no compare.

            tail = ConditionalStmt::create(
                self.ctx,
                a->range,
                self.q.panic_holds(
                    a->range,
                    self.synth.use_of(h, at, Expr::ValueCategory::LValue),
                    caught[k],
                ),
                arm,
                tail,
            )
        }

        if tail == &null {
            var none: [*Stmt]
            tail = self.synth.block(at, none)
        }

        return tail
    }

    /// `{ E& e = <h's E payload>; body }`.
    priv fn _typed_arm(self,
                       at:  SourceRange,
                       h:   *VariableDecl,
                       a:   *PanicArm,
                       e:   *Type,
                       res: *VariableDecl?) -> *CompoundStmt {
        var stmts: [*Stmt]
        if a->decl != &null && isa_and_present<VariableDecl>(a->decl) {
            var *vd = cast<VariableDecl>(unwrap!(a->decl))
            var *et = e
            if a->is_const {
                et = unwrap!(self.sc->types->qualified(e, QUAL_CONST))
            }

            vd->type_   = self.sc->types->cxx_lref(et)
            vd->storage = StorageClass::Var            // the `const` is in the type.
            vd->init = self.q.panic_error_ref(
                a->range,
                self.synth.use_of(h, at, Expr::ValueCategory::LValue),
                e,
            )

            stmts.push(DeclStmt::create(self.ctx, a->range, vd))
        }

        self._arm_body(a, h, res, &stmts)
        return self.synth.block(a->range, stmts)
    }

    /// `{ var e: Panic<void, L...> = fwd(h); body }`: the bare binding is
    /// what is left, as its own result; a re-panic of it forwards it.
    priv fn _bare_arm(self,
                      at:  SourceRange,
                      h:   *VariableDecl,
                      a:   *PanicArm,
                      res: *VariableDecl?) -> *CompoundStmt {
        var stmts:  [*Stmt]
        var *holder         = h
        if a->decl != &null && isa_and_present<VariableDecl>(a->decl) {
            var *vd  = cast<VariableDecl>(unwrap!(a->decl))
            var *bt? = vd->type_
            self._dep(bt)
            if bt != &null
                && self.q.panic_adt(bt) != &null
                && self.tu.record_args(self.tu.as_value(bt)).size() > 1 {
                var *use = self.synth.use_of(h, at, Expr::ValueCategory::LValue)

                vd->init = if (canon_unqual(bt) == canon_unqual(h->type_)) => (self.synth.rref(
                               at,
                               use,
                               canon_unqual(bt),
                           ))
                           else => self._fwd(
                               at,
                               Expressions::PanicOp::Fwd,
                               canon_unqual(bt),
                               use,
                           )

                vd->storage = StorageClass::Var
                stmts.push(DeclStmt::create(self.ctx, a->range, vd))

                holder = vd
            }
        }

        self._arm_body(a, holder, res, &stmts)
        return self.synth.block(a->range, stmts)
    }

    /// The arm's body after its binding, lowered with the `try`'s target
    /// closed: a statement body as it is, a value put into the result slot,
    /// an arm that leaves as its statement.
    priv fn _arm_body(self,
                      a:          *PanicArm,
                      holder:     *VariableDecl?,
                      res:        *VariableDecl?,
                      @inout out: [*Stmt]) {
        var ph = PanicHolder()
        ph.decl   = a->decl
        ph.holder = holder
        self._b.holders.push(ph)
        if a->sbody != &null {
            out.push(
                unwrap!(self.transform_stmt_scalar(a->sbody)),
            )
        } else if a->ebody != &null {
            var *se? = dyn_cast_if_present<Expressions::StmtExpr>(a->ebody)
            if se != &null && se->is_jump {
                out.push(unwrap!(self.transform_stmt_scalar(se->body)))
            } else {
                var *v? = self.transform_expr(a->ebody)
                // An arm of type `!` (`crash!()`, a call of a `-> !` fn) fits
                // any arm type (§3.2) but has no value to put: as a statement
                // it never returns, so the slot is never read on its path. Put
                // into the slot it is a cast from `void` C++ refuses.
                var never = unwrap!(v)->type_ != &null && self.tu.is_never(canon_unqual(unwrap!(v)->type_))
                if res != &null && !never {
                    v = self._slot_put(a->range, res, v)
                }

                out.push(ExpressionStmt::create(self.ctx, a->range, v))
            }
        }

        self._b.holders.pop()
    }

    /// # the direct form's shape

    /// The direct form applies when the body is one statement whose call
    /// is the only site that can panic in the `try` and is evaluated first:
    /// 0 the statement is the call, 1 `x = call` (x a pure place), 2
    /// `return call`, 3 `var x = call`. -1 otherwise.
    priv fn _direct_shape(self, n: *TryCatchStmt) -> i32 {
        if is_null_addr(n->try_body) || n->try_body->body.size() != 1 {
            return -1
        }

        var *s         = n->try_body->body[0]
        var shape: i32 = -1
        if isa<ExpressionStmt>(s) {
            var *e? = self.tu.strip_parens(cast<ExpressionStmt>(s)->expr)
            if e != &null && isa<Expressions::CallExpr>(e) {
                shape = 0
            } else if e != &null && isa<Expressions::AssignOperatorExpr>(e) {
                var *asg = cast<Expressions::AssignOperatorExpr>(e)
                if asg->resolved_op == &null
                    && asg->op_token.kind == TokenKind::OpEqual
                    && LowerSynth::pure(asg->lhs) {
                    shape = 1
                }
            }
        } else if isa<ReturnStmt>(s) {
            if cast<ReturnStmt>(s)->value != &null {
                shape = 2
            }
        } else if isa<DeclStmt>(s) {
            var *vd? = dyn_cast<VariableDecl>(cast<DeclStmt>(s)->decl)
            if vd != &null
                && vd->init != &null
                && !vd->raw_slot
                && vd->storage != StorageClass::Static {
                shape = 3
            }
        }

        if shape < 0 {
            return -1
        }

        var pc = self._as_call(self._direct_call(s, shape))
        if pc.call == &null || !pc.fails {
            return -1
        }

        var w = PanicWalk(self.sc)
        w.keep_sites = true
        w.walk_stmt(n->try_body)
        if self._reaching(&w) != 1 {
            return -1
        }

        return shape
    }

    priv fn _direct_call(self, s: *Stmt, shape: i32) -> *Expr? {
        if shape == 0 {
            return cast<ExpressionStmt>(s)->expr
        }

        if shape == 1 {
            return cast<Expressions::AssignOperatorExpr>(
                unwrap!(self.tu.strip_parens(cast<ExpressionStmt>(s)->expr)),
            )->rhs
        }

        if shape == 2 {
            return cast<ReturnStmt>(s)->value
        }

        return cast<VariableDecl>(cast<DeclStmt>(s)->decl)->init
    }

    priv fn _replace_call(self, s: *Stmt, shape: i32, v: *Expr) {
        if shape == 1 {
            cast<Expressions::AssignOperatorExpr>(
                unwrap!(self.tu.strip_parens(cast<ExpressionStmt>(s)->expr)),
            )->rhs = v
        } else if shape == 2 {
            cast<ReturnStmt>(s)->value = v
        } else if shape == 3 {
            cast<VariableDecl>(cast<DeclStmt>(s)->decl)->init = v
        }
    }

    /// How many sites of a walk's body reach the `try` around it.
    priv fn _reaching(self, w: *PanicWalk) -> usize {
        var n: usize = 0
        for var i: usize = 0; i < w->sites.size(); ++i {
            if w->sites[i].left.size() > 0 {
                n += 1
            }
        }

        return n
    }

    priv fn _sites_in_expr(self, e: *Expr) -> usize {
        var w = PanicWalk(self.sc)
        w.keep_sites = true
        w.walk_expr(e)
        return self._reaching(&w)
    }

    /// # helpers

    /// `Panic<void, reach...>`, a `try`'s slot.
    priv fn _slot_type(self, at: SourceRange, const reach: FrozenList<*Type>) -> *Type {
        var set: [*Type]
        for var i: usize = 0; i < reach.size(); ++i {
            set.push((reach)[i])
        }

        var *st? = PanicSets(self.sc).form(
            at,
            self.sc->builtin(BuiltinKind::Void),
            &set,
        )

        if st == &null {
            kairo::std::ice_fail(
                "PanicLowering: a try's set did not form; PanicSets reported the collision and the lowerings should not run",
            )
        }

        self._dep(st)
        return st
    }

    /// A raw-storage local of `t`, declared on `lb`.
    priv fn _raw(self,
                 at:         SourceRange,
                 const hint: string,
                 t:          *Type?,
                 @inout lb:  ListBuilder<*Stmt>) -> *VariableDecl {
        var *vd = self.synth.local(at, hint, t, &null)
        vd->raw_slot = true
        lb.push(DeclStmt::create(self.ctx, at, vd))

        return vd
    }

    priv fn _slot_put(self, at: SourceRange, slot: *VariableDecl?, v: *Expr?) -> *Expr {
        var *p = Expressions::PanicOpExpr::create(
            self.ctx,
            at,
            Expressions::PanicOp::SlotPut,
            v,
            self.synth.use_of(unwrap!(slot), at, Expr::ValueCategory::LValue),
        )

        p->type_          = self.sc->builtin(BuiltinKind::Void)
        p->value_category = Expr::ValueCategory::RValue
        return p
    }

    priv fn _fwd(self,
                 at:    SourceRange,
                 which: Expressions::PanicOp,
                 to:    *Type?,
                 v:     *Expr) -> *Expr {
        var *p = Expressions::PanicOpExpr::create(self.ctx, at, which, v, &null)

        p->type_          = to
        p->value_category = Expr::ValueCategory::RValue
        return p
    }

    /// The value type T of a panic result type.
    priv fn _value_of(self, rc: *Type?) -> *Type? {
        var args = self.tu.record_args(self.tu.as_value(rc))
        if args.size() == 0 {
            kairo::std::ice_fail(
                "PanicLowering: a panic result with no value type",
            )
        }

        return canon_unqual(args[0])
    }

    /// `(h.value as T&&)`: the value moved out of the held result.
    priv fn _read_value(self, at: SourceRange, h: *VariableDecl, vt: *Type?) -> *Expr {
        var *r = self.q.panic_value_ref(
            at,
            self.synth.use_of(h, at, Expr::ValueCategory::LValue),
            vt,
        )

        return self.synth.rref(at, r, canon_unqual(vt))
    }

    priv fn _ok(self, at: SourceRange, h: *VariableDecl) -> *Expr? {
        return self.q.panic_is_ok(
            at,
            self.synth.use_of(h, at, Expr::ValueCategory::LValue),
        )
    }

    /// `v` as `t` when only a builtin conversion lies between them (the
    /// payload is built from braces, which refuse a narrowing).
    priv fn _conv(self, v: *Expr?, t: *Type?) -> *Expr? {
        if v == &null || v->type_ == &null {
            return v
        }

        var *have? = canon_unqual(v->type_)
        if have != &null && isa<CXXRValueRefType>(have) {
            have = canon_unqual(cast<CXXRValueRefType>(have)->referee)
        }

        if have != &null && isa<CXXLValueRefType>(have) {
            have = canon_unqual(cast<CXXLValueRefType>(have)->referee)
        }

        var *want? = canon_unqual(t)
        if have == &null || want == &null || have == want {
            return v
        }

        if have->kind == TypeKind::RecordType || want->kind == TypeKind::RecordType {
            return v
        }

        if self.tu.is_never(have) {
            return v
        }

        return self.synth.cast_to(
            v->range,
            v,
            want,
            Expressions::CastMode::Default,
        )
    }

    /// `v` is declared in the body being lowered. A local has no
    /// semantic_dc, so the body records its own; a closure's body does not
    /// hold the locals of the function around it, which it only captures.
    priv fn _is_own_local(self, v: *VariableDecl) -> bool {
        for var i: usize = 0; i < self._b.locals.size(); ++i {
            if self._b.locals[i] == v {
                return true
            }
        }

        return false
    }

    /// The value of the name `e` may be moved out of it, which C++ would do
    /// on its own in a plain `return x`: a by-value parameter, or a local
    /// of the body being lowered, and not a const one, which no `T&&` binds
    priv fn _may_move_out(self, e: *NamedIdentExpr) -> bool {
        var *d? = e->resolved_decl
        if d == &null || const_lvalue(e) {
            return false
        }

        var *p? = dyn_cast<ParamDecl>(d)
        if p != &null {
            return !p->is_self && p->mode == ParamMode::Value
        }

        var *vd? = dyn_cast<VariableDecl>(d)
        return vd != &null
            && self._is_own_local(unwrap!(vd))
            && !is_global_storage(vd)
            && !vd->raw_slot
            && !vd->snap_inst
            && (!vd->borrow_inst || vd->moves_payload)
            && !vd->is_eval()
    }

    /// A name that may be moved out of (_may_move_out), moved: it is the
    /// value's last use (a `return` or a `panic` leaves). So is one whose
    /// category the instance decides: the cast copies where that instance
    /// only copies. Anything else as it is
    priv fn _moved_local(self, v: *Expr) -> *Expr {
        var *e? = dyn_cast_if_present<NamedIdentExpr>(self.tu.strip_parens(v))
        if e == &null || e->type_ == &null || !self._may_move_out(unwrap!(e)) {
            return v
        }

        var *c? = canon_unqual(e->type_)
        if !self.synth.is_class_value(c) && !instance_decides(self.sc, c) {
            return v
        }

        // An inferred `var b = e` writes no type: the use carries it
        var *d = unwrap!(e->resolved_decl)
        var t: *Type? = if (isa<ParamDecl>(d)) => (cast<ParamDecl>(d)->type_)
                        else => cast<VariableDecl>(d)->type_
        if t == &null && isa<VariableDecl>(d) {
            t = e->type_
        }

        if t == &null || t->canonical == &null {
            return v
        }

        var *tc? = canon_unqual(t->canonical)
        if isa_and_present<CXXLValueRefType>(tc)
            || isa_and_present<CXXRValueRefType>(tc)
            || tc != c {
            return v
        }

        return self.synth.rref(v->range, v, c)
    }
}

/// M2's panic facts (Compiler/Spec/Panic.md#generic-bodies, Compiler/Spec/Generics.md#decisions): what each live instance of
/// a generic function, or of a generic record for its methods, needs
/// of the panic system, by SUBSTITUTION into what the definition recorded,
/// never by re-checking the body:
///   - the function's result at the instance's arguments, canonical
///     (InstanceEntry::panic_result): the explicit instantiation spells it,
///     a static_assert pins C++'s ordering (`__kairo_pset`) to it;
///   - every dependent panic result its body names (FunctionDecl::
///     panic_deps), formed (InstanceEntry::panic_types): EmitPlan admits
///     them so each element's `__kairo_tid` is written where C++ may form
///     the result; a collision is reported where it forms;
///   - not a panic fact, but the same substitution over the same bodies:
///     each deferred f-string hole's type (FunctionDecl::fmt_deps) and the
///     name its address print shows (InstanceEntry::fmt_types), so an
///     instance prints the name its concrete hole would;
/// Run per TU after the lowerings (Sema's M2 stage), over every live entry
/// not done yet: a generic's own TU lowered first (imports go first), so
/// its facts are recorded by then. An entry made live later is done by the
/// TU that made it live.
pub class PanicInstances {
    pub var  sc:          *SemaContext
    priv var tu:          TypeUtil
    priv var _formed_any: bool         = false

    fn PanicInstances(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    /// True when it formed a panic result type the layout sweep has not
    /// seen (EnumLayoutQuery::sweep must run again for its ids).
    fn run(self) -> bool {
        // Before the Panic lang item is known (an early builtin TU) nothing
        // is claimed: a later TU computes every fact of the entry.
        if is_null_addr(self.sc->instances) || PanicSets(self.sc).panic_enum() == &null {
            return false
        }

        // Only the entries no TU has claimed yet: a dependent one, which
        // computes nothing here, is never handed out.
        var all: [*InstanceEntry]
        self.sc->instances->pending(InstanceLatch::PanicDone, &all)
        for var i: usize = 0; i < all.size(); ++i {
            var *e = all[i]
            if is_null_addr(e) || e->depth == 0 || e->primary == &null {
                continue
            }

            if !self.sc->instances->claim(e, InstanceLatch::PanicDone) {
                continue
            }

            var pts:   [*Type]
            var fts:   [*Type]
            var fns:   [string]
            var *prim?          = e->primary
            if isa_and_present<FunctionDecl>(prim) {
                var *f = cast<FunctionDecl>(unwrap!(prim))
                var pf = self._has_facts(f)
                if !pf && unwrap!(panic_home(f))->fmt_deps.size() == 0 {
                    continue
                }

                var d = Deduction(self.sc, &null)
                d.bind_instance_args(prim, e->args, true)
                if pf {
                    self._facts(e, f, &d, true, &pts)
                    self.sc->instances->set_panic_types(e, &pts)
                }

                self._fmt_names(f, &d, &fts, &fns)
                self.sc->instances->set_fmt_names(e, &fts, &fns)
                continue
            }

            // Any body may print a tuple, and C++ builds its text
            if self.tu.is_tuple_decl(prim) {
                for var i: usize = 0; i < e->args.size(); ++i {
                    self._element_name(e->args[i], &fts, &fns, true)
                }

                self.sc->instances->set_fmt_names(e, &fts, &fns)
                continue
            }

            var ms = self._methods_of(prim)
            if ms.size() == 0 {
                continue
            }

            var *rt? = if (e->decl != &null) => (self.sc->types->record(
                           e->decl,
                           unsafe &e->args,
                       ))
                       else => &null
            for var k: usize = 0; k < ms.size(); ++k {
                var *m = ms[k]
                if is_null_addr(m) {
                    continue
                }

                // The text of a container is C++'s to build, so its holes are
                // no Sema instance's: the elements are named here.
                if OperatorFacts::is_elements_text(m) {
                    for var i: usize = 0; i < e->args.size(); ++i {
                        self._element_name(e->args[i], &fts, &fns)
                    }
                }

                var pf = self._has_facts(m)
                if !pf && unwrap!(panic_home(m))->fmt_deps.size() == 0 {
                    continue
                }

                var d = Deduction(self.sc, &null)
                if rt != &null {
                    d.bind_from_record(rt)
                }

                if pf {
                    self._facts(e, m, &d, false, &pts)
                }

                self._fmt_names(m, &d, &fts, &fns)
            }

            self.sc->instances->set_panic_types(e, &pts)
            self.sc->instances->set_fmt_names(e, &fts, &fns)
        }

        return self._formed_any
    }

    priv fn _has_facts(self, f: *FunctionDecl) -> bool {
        var *h? = panic_home(f)
        if unwrap!(h)->panic_result != &null && panic_dep(unwrap!(h)->panic_result) {
            return true
        }

        return unwrap!(h)->panic_deps.size() > 0
    }

    priv fn _methods_of(self, d: *Decl?) -> FrozenList<*FunctionDecl> {
        if isa_and_present<ClassDecl>(d) {
            return cast<ClassDecl>(unwrap!(d))->methods
        }

        if isa_and_present<StructDecl>(d) {
            return cast<StructDecl>(unwrap!(d))->methods
        }

        if isa_and_present<UnionDecl>(d) {
            return cast<UnionDecl>(unwrap!(d))->methods
        }

        return create_empty_frozen_list<*FunctionDecl>()
    }

    priv fn _facts(self,
                   e:   *InstanceEntry,
                   f:   *FunctionDecl,
                   d:   *Deduction,
                   own: bool,
                   pts: *[*Type]) {
        var *h? = panic_home(f)
        var at = if (e->use_at.start.is_valid()) => (e->use_at) else => f->range
        if own && unwrap!(h)->panic_result != &null {
            var *r? = self._at(at, unwrap!(h)->panic_result, d, pts)
            if r != &null {
                e->panic_result = r
            }
        }

        for var i: usize = 0; i < unwrap!(h)->panic_deps.size(); ++i {
            self._at(at, unwrap!(h)->panic_deps[i], d, pts)
        }
    }

    /// `f`'s deferred holes' types at the instance deduced by `d`, each once
    /// in `fts`, and in `fns` the name an address print of it shows. A type
    /// that does not substitute keeps the body's name.
    priv fn _fmt_names(self, f: *FunctionDecl, d: *Deduction, fts: *[*Type], fns: *[string]) {
        var *h? = panic_home(f)
        for var i: usize = 0; i < unwrap!(h)->fmt_deps.size(); ++i {
            self._fmt_name(
                self.tu.object_of(d->substitute(unwrap!(h)->fmt_deps[i])),
                fts,
                fns,
            )
        }
    }

    /// _fmt_names of a container's or a tuple's type argument `t`: the
    /// element, or the value of a `T?`. A fixed array prints through a pointer
    /// to it in a container, and as its own elements in a tuple (`in_tuple`)
    priv fn _element_name(self, t: *Type?, fts: *[*Type], fns: *[string], in_tuple: bool = false) {
        var *x?     = self.tu.object_of(t)
        var *inner? = self.tu.nullable_inner(x)
        if inner != &null {
            x = self.tu.object_of(inner)
        }

        var *fa? = dyn_cast_if_present<FixedArrayType>(x)
        if fa != &null && in_tuple {
            self._element_name(fa->element, fts, fns, true)
            return
        }

        if fa != &null {
            x = self.sc->types->pointer(x)
        }

        self._fmt_name(x, fts, fns)
    }

    /// Instance type `x` and its name, once.
    priv fn _fmt_name(self, x: *Type?, fts: *[*Type], fns: *[string]) {
        // only a pointer, a record, a function and void print an address, a
        // plain enum, a string and a tuple not; nothing else is spelled where
        // the names are declared, ahead of the class an enum may be nested in
        if x == &null
            || (self.tu.pointee(x) == &null
                && self.tu.record_decl(x) == &null
                && !self.tu.is_void(x)
                && !isa_and_present<FunctionPointerType>(canon_unqual(unwrap!(x))))
            || plain_enum_of(x) != &null
            || self.tu.is_string(x)
            || self.tu.is_tuple(x)
            || unwrap!(x)->is_dependent()
            || unwrap!(x)->is_instantiation_dependent() {
            return
        }

        for var j: usize = 0; j < fts->size(); ++j {
            if (*fts)[j] == x {
                return
            }
        }

        fts->push(unwrap!(x))
        fns->push(self.tu.addr_name(x))
    }

    /// Dependent panic result `t` at the instance deduced by `d`, formed and kept
    /// in `pts`, its panic_types once `run` is done with it (null when it
    /// does not substitute). A concrete `t` is any instance's: formed where
    /// it is named, as it is.
    priv fn _at(self, at: SourceRange, t: *Type?, d: *Deduction, pts: *[*Type]) -> *Type? {
        if t == &null {
            return &null
        }

        if !panic_dep(t) {
            return t
        }

        var *x? = d->substitute(t)
        if x == &null || panic_dep(x) {
            return &null
        }

        var args = self.tu.record_args(self.tu.as_value(x))
        if args.size() == 0 {
            return &null
        }

        var els: [*Type]
        for var i: usize = 1; i < args.size(); ++i {
            els.push(unwrap!(canon_unqual(args[i])))
        }

        var *r? = PanicSets(self.sc).form(at, canon_unqual(args[0]), &els)

        if r == &null {
            return &null
        }

        var *c? = canon_unqual(r)
        for var i: usize = 0; i < pts->size(); ++i {
            if (*pts)[i] == c {
                return c
            }
        }

        pts->push(unwrap!(c))
        self._formed_any = true
        return c
    }
}
