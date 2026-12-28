/// --- The Kairo Project ----------------------- Sema/Check/EvalUsage.k --- ///
///
/// What an eval context may contain (Compiler/Spec/Eval.md#eval-for, §6).
///
///   \detail
///     C++ computes every eval value (Compiler/Spec/Eval.md#c-computes), so a mistake left to it is
///     a clang error on the emitted text. This pass reports the ones Kairo
///     can name first, at the Kairo source.
///
///     `eval for`:
///       - iterates a range whose bounds are eval-able, an eval-able array
///         (an `eval` constant, a list literal of eval-able elements), or a
///         call of an eval generator (`eval fn g() -> yield T`). Anything
///         else is an error; a non-eval generator gets a fix-it adding
///         `eval` to it.
///       - has one binding, no label, and no C-style form;
///       - may `return` a value only of a type the expansion's return slot
///         can default-construct (a scalar, pointer or enum).
///       Inside an `eval fn` an `eval for` is an ordinary loop (IterLowering;
///       the function already runs at compile time), so none of this
///       applies there.
///     An eval generator is called only as an `eval for`'s iterable: it
///     returns a compile-time buffer, not a Yield<T>.
///     A function-body `eval if` EvalIfFolding could not fold is C++ `if
///     constexpr`: its condition must still be eval-able.
///
///     The restriction table (eval.mdx, Restrictions), in an eval CONTEXT --
///     an `eval fn`'s body, an `eval` binding's or field's initializer:
///       - a call only of an `eval fn` / eval constructor / eval operator
///         (fix-it: `eval` on the callee, when it is the user's); this is
///         also what keeps IO out;
///       - no pointer types or operations (`&x`, `*p`, `->`, a pointer
///         parameter);
///       - a vector, set or map value, or an f-string, is SC116E: eval-able
///         by design (Compiler/Spec/Eval.md#evaluable-values), with no compile-time C++ form yet. A
///         string literal has one (2a): this pass marks every literal C++
///         reads at compile time (StringLiteralExpr::const_eval), here and
///         in the arguments of an eval call made from run-time code;
///       - no `await`, `spawn`, `thread`, `panic`;
///       - no mutable global, static or thread variable, and no non-eval
///         global at all (a `const` global is initialized at run time);
///         in an initializer outside an eval fn, no run-time local either;
///       - no local of a type with a user-written destructor;
///       - an `eval fn` has no `where` clause (eval.mdx: `requires` only).
///
///     Eval-able: literals; `sizeof` / `alignof` / `typeof`; builtin
///     operators and casts over eval-able operands; an `eval` variable or
///     field; a generic value parameter; an enclosing `eval for`'s binding
///     (a constant in each copy); a call of an `eval fn` with eval-able
///     arguments; `a.size()` / `a.is_empty()` on a fixed array, its extent.
///
///   Phase: CHECKS (after X: reads callee bindings and iter_kind)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::DepLog::dep_log_current
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
    decl_is_imported,
    decl_is_instance,
    decl_is_requirement,
    decl_requires_clause,
    is_global_storage,
}
import AST::ExprFacts::{
    CalleeOpt,
    bitcast_callee,
    callee_decl,
    given_value,
    lane_form_callee,
    lane_query_of,
    object_arg,
    runtime_array_of,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::is_atomic_helper
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    RecordType,
    canon_quals,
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
import AST::Node::Expressions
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
    ConditionalStmt,
    IndexedForStmt,
    IterKind,
    LabeledStmt,
    PanicStmt,
    RangedForStmt,
    ReturnStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    NullableType,
    PointerType,
    TypeExpr,
    TypeOfType,
    ValueOp,
}
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::{
    decl_in_library,
    default_visibility_of,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::NoteText::{
    declared_here,
    named_declared_here,
}
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Conformance::ConformanceChecking
import Sema::Check::ConstEval::{
    ArrayExtentCall,
    ConstEval,
}
import Sema::Check::ValueSlot::ValueSlot
import Sema::SemaContext::SemaContext
import Sema::Type::LaneRules::as_lane
import Sema::Type::OverloadResolution::giving_arms_of
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// The first `return` with a value in a statement, not counting closures'.
pub class ReturnFinder derives RecursiveASTVisitor<ReturnFinder> {
    pub var found: *ReturnStmt? = null
    fn ReturnFinder(self) { }
    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if self.found == &null && n->value != &null {
            self.found = n
        }

        return true
    }

    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        return n
    }
}

/// Marks every string literal under an expression as read by C++ at
/// compile time (StringLiteralExpr::const_eval, Compiler/Spec/Eval.md#strings-at-compile-time): the arguments
/// of an eval call made from run-time code, an eval class's field default.
/// A byte string is marked too, and with the list literals it is kept in
/// `slices`: the caller decides whether a slice is built at compile time
/// (TypeUtil::slice_builds_at_compile_time). A closure's body is its own context.
pub class ConstEvalStrings derives RecursiveASTVisitor<ConstEvalStrings> {
    pub var slices: [*Expr]

    fn ConstEvalStrings(self) { }
    fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        if !n->is_format() {
            n->const_eval = true
        }

        if n->is_bytes() {
            self.slices.push(n)
        }

        return true
    }

    fn visit_list_literal_expr(self, n: *Expressions::ListLiteralExpr) -> bool {
        self.slices.push(n)
        return true
    }

    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        return n
    }
}

/// What one eval item (an eval fn's body, an eval binding's or eval
/// field's initializer) needs before C++ can evaluate it (Compiler/Spec/Eval.md#value-nodes):
/// the eval items it reads (each DEFINED first) and the records it lays out
/// or looks into (each COMPLETE first). The Sema side of EmitPlan's early
/// items (EmitPlan::_early), read by EvalUsageChecking::_check_order.
pub class EvalNeeds derives RecursiveASTVisitor<EvalNeeds> {
    pub var items: [*Decl]
    pub var recs:  [*Decl]
    /// Parallel to recs: where the body needs it, for the note.
    pub var at: [SourceRange]
    /// The types a value in a type measures: `B` of `[u8; sizeof B]`.
    pub var  measured: [*Type]
    priv var _tu:      *TypeUtil? = null

    fn EvalNeeds(self, tu: *TypeUtil) {
        self._tu = tu
    }

    /// `d` named at `r`: an eval item, and a member's owner (C++ looks
    /// into a complete class only).
    fn named(self, d: *Decl?, r: SourceRange) {
        if d == &null {
            return
        }

        var *dc? = d->semantic_dc
        if dc != &null && dc->is_type_scope() && dc->dc_kind != DeclContextKind::Extension {
            self.rec(dc->owner_decl(), r)
        }

        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        if f != &null && f->is_eval() {
            self._item(d)
            return
        }

        var *v? = dyn_cast<Declarations::VariableDecl>(d)
        if v != &null
            && v->is_eval()
            && v->init != &null
            && dc != &null
            && (dc->dc_kind == DeclContextKind::TranslationUnit
                || dc->dc_kind == DeclContextKind::Module) {
            self._item(d)
            return
        }

        var *fd? = dyn_cast<Declarations::FieldDecl>(d)
        if fd != &null && fd->is_eval() && fd->init != &null {
            self._item(d)
        }
    }

    priv fn _item(self, d: *Decl) {
        for var i: usize = 0; i < self.items.size(); ++i {
            if self.items[i] == d {
                return
            }
        }

        self.items.push(d)
    }

    /// Record `d` needed complete (its outermost record: a nested one is
    /// defined inside it), once.
    fn rec(self, d0: *Decl?, r: SourceRange) {
        if d0 == &null {
            return
        }

        var *d? = d0
        if decl_is_instance(d) {
            d = unwrap!(self._tu)->pattern_of(d)
        }

        var *dc? = unwrap!(d)->semantic_dc
        while dc != &null
            && dc->is_type_scope()
            && dc->dc_kind != DeclContextKind::Extension
            && dc->owner_decl() != &null {
            d = dc->owner_decl()
            dc = unwrap!(d)->semantic_dc
        }

        if (!isa_and_present<Declarations::ClassDecl>(d))
            && (!isa_and_present<Declarations::StructDecl>(d))
            && (!isa_and_present<Declarations::UnionDecl>(d))
            && !isa_and_present<Declarations::EnumDecl>(d) {
            return
        }

        for var i: usize = 0; i < self.recs.size(); ++i {
            if self.recs[i] == d {
                return
            }
        }

        self.recs.push(unwrap!(d))
        self.at.push(r)
    }

    /// The records `t` holds by value: laid out wherever a value of it is.
    fn rec_type(self, t: *Type?, r: SourceRange) {
        if t == &null {
            return
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null {
            return
        }

        match c->kind {
            case TypeKind::RecordType {
                var *rt = cast<RecordType>(c)
                // An instance at dependent arguments names no one record:
                // which it is, and so whether it closes a cycle, is per
                // instance (_check_record).
                if !c->is_dependent() {
                    self.rec(rt->decl, r)
                }

                for var i: usize = 0; i < rt->args.size(); ++i {
                    self.values(*rt->args.get(i), r)
                }
            } case TypeKind::FixedArrayType {
                self.rec_type(cast<FixedArrayType>(c)->element, r)
                self.values(cast<FixedArrayType>(c)->extent_param, r)
            } case TypeKind::NullableType {
                self.rec_type(cast<NullableType>(c)->inner, r)
            } case TypeKind::TypeExpr {
                self.values(c, r)
            }
            default { }
        }
    }

    /// The eval items computed value `t` names (Compiler/Spec/Eval.md#value-nodes): an eval
    /// fn or an eval class's constructor it calls, an eval constant it
    /// reads. A class it constructs is needed complete.
    fn values(self, t: *Type?, r: SourceRange) {
        var *v? = dyn_cast_if_present<TypeExpr>(t)
        if v == &null || !v->is_value || v->is_exact() {
            return
        }

        if v->vop == ValueOp::List {
            self.rec_type(v->vty, r)
        }

        if v->vop == ValueOp::SizeOf || v->vop == ValueOp::AlignOf {
            self.measured.push(v->vops[0])
            self.rec_type(v->vops[0], r)
        }

        if v->vdecl != &null {
            if v->vop == ValueOp::Call
                && (isa_and_present<Declarations::ClassDecl>(v->vdecl)
                    || isa_and_present<Declarations::StructDecl>(v->vdecl)) {
                self.rec(v->vdecl, r)
                var ms: unsafe *FrozenList<*Declarations::FunctionDecl> = &null
                if isa_and_present<Declarations::ClassDecl>(v->vdecl) {
                    ms = unsafe &cast<Declarations::ClassDecl>(unwrap!(v->vdecl))->methods
                } else {
                    ms = unsafe &cast<Declarations::StructDecl>(unwrap!(v->vdecl))->methods
                }

                for var i: usize = 0; i < ms->size(); ++i {
                    var *m = (*ms)[i]
                    if !is_null_addr(m) && m->is_eval() {
                        self._item(m)
                    }
                }
            } else if v->vop == ValueOp::Call || v->vop == ValueOp::Decl {
                self.named(v->vdecl, r)
            }
        }

        for var i: usize = 0; i < v->vops.size(); ++i {
            self.values(v->vops[i], r)
        }
    }

    fn visit_expr(self, e: *Expr) -> bool {
        if is_null_addr(e) {
            return true
        }

        if e->type_ != &null {
            self.rec_type(e->type_, e->range)
        }

        if isa<NamedIdentExpr>(e) {
            self.named(cast<NamedIdentExpr>(e)->resolved_decl, e->range)
        } else if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *st = ch->steps.get(i)
                if is_null_addr(st) {
                    continue
                }

                var *d? = st->resolved_decl
                if d == &null && st->name != &null {
                    d = unwrap!(st->name)->resolved_decl
                }

                self.named(d, e->range)
            }
        } else if isa<Expressions::CallExpr>(e) {
            self.named(cast<Expressions::CallExpr>(e)->ctor_decl, e->range)
        } else if isa<Expressions::BinaryOperatorExpr>(e) {
            self.named(
                cast<Expressions::BinaryOperatorExpr>(e)->resolved_op,
                e->range,
            )
        } else if isa<Expressions::UnaryOperatorExpr>(e) {
            self.named(
                cast<Expressions::UnaryOperatorExpr>(e)->resolved_op,
                e->range,
            )
        } else if isa<Expressions::SizeOfExpr>(e) {
            self.rec_type(cast<Expressions::SizeOfExpr>(e)->type_arg, e->range)
        } else if isa<Expressions::AlignOfExpr>(e) {
            self.rec_type(cast<Expressions::AlignOfExpr>(e)->type_arg, e->range)
        } else if isa<Expressions::OffsetOfExpr>(e)
            && cast<Expressions::OffsetOfExpr>(e)->type_arg != &null {
            self.rec_type(unwrap!(cast<Expressions::OffsetOfExpr>(e)->type_arg), e->range)
        } else if isa<Expressions::TypeTraitExpr>(e) {
            self.rec_type(
                cast<Expressions::TypeTraitExpr>(e)->type_arg,
                e->range,
            )
        }

        return true
    }

    fn visit_decl(self, d: *Decl) -> bool {
        if is_null_addr(d) {
            return true
        }

        if isa<Declarations::VariableDecl>(d) {
            self.rec_type(cast<Declarations::VariableDecl>(d)->type_, d->range)
        } else if isa<Declarations::ParamDecl>(d) {
            var *p = cast<Declarations::ParamDecl>(d)
            if !p->is_self {
                self.rec_type(p->type_, d->range)
            }
        } else if isa<Declarations::FunctionDecl>(d) {
            self.rec_type(
                cast<Declarations::FunctionDecl>(d)->return_type,
                d->range,
            )
        }

        return true
    }

    fn visit_type(self, t: *Type) -> bool {
        if !is_null_addr(t) && t->canonical != &null {
            self.values(t->canonical, t->range)
        }

        return true
    }
}

/// `f`'s record has an eval constructor (an eval class, Compiler/Spec/Eval.md#eval-classes).
/// The check below holds such a field's default to the eval rules, and
/// FieldInitLowering makes the default's thunk `constexpr` by the same
/// answer.
pub fn field_in_eval_class(sc: *SemaContext, f: *Declarations::FieldDecl) -> bool {
    var *dc? = f->semantic_dc
    return has_eval_ctor(
        sc,
        if (dc != &null) => (dc->owner_decl()) else => &null,
    )
}

/// Class or struct `owner` declares an `eval` constructor.
pub fn has_eval_ctor(sc: *SemaContext, owner: *Decl?) -> bool {
    var tu = TypeUtil(sc)
    if owner == &null {
        return false
    }

    var ms: unsafe *FrozenList<*Declarations::FunctionDecl> = &null
    if isa<Declarations::ClassDecl>(owner) {
        ms = unsafe &cast<Declarations::ClassDecl>(owner)->methods
    } else if isa<Declarations::StructDecl>(owner) {
        ms = unsafe &cast<Declarations::StructDecl>(owner)->methods
    }

    if ms == &null {
        return false
    }

    var on = tu.decl_name(owner)
    for var i: usize = 0; i < ms->size(); ++i {
        var *m = (*ms)[i]
        if !is_null_addr(m) && m->is_eval() && !m->is_operator && tu.decl_name(m) == on {
            return true
        }
    }

    return false
}

/// What a needs row names: an item the key reads (an eval fn or binding),
/// or a record whose layout it needs complete.
pub enum EvalNeedKind derives u8 {
    Item,
    Record,
}

/// One row of EvalUsageChecking's needs table: item `key` needs `val`
/// (as `kind` says), at `at`.
pub struct EvalNeedRow {
    pub var key:  *Decl?       = null
    pub var kind: EvalNeedKind = EvalNeedKind::Item
    pub var val:  *Decl?       = null
    pub var at:   SourceRange  = SourceRange::invalid()
}

pub class EvalUsageChecking derives RecursiveASTVisitor<EvalUsageChecking> {
    pub var  sc: *SemaContext
    priv var tu: TypeUtil

    /// The function whose body is walked (innermost), or null.
    priv var _fns: [*Declarations::FunctionDecl]
    /// Bindings of the `eval for`s around the walk: constants in each copy.
    priv var _ef_binds: [*Decl]
    /// The iterables of those `eval for`s: the one place an eval generator
    /// may be called.
    priv var _ef_iters: [*Expr]
    /// `eval for` bodies around the walk (outside an eval fn).
    priv var _ef_depth: u32 = 0
    /// > 0 inside an eval CONTEXT (file header): an eval fn's body or an
    /// eval initializer. `_ctx_fn` > 0 when one of them is an eval fn's,
    /// where the function's own locals and parameters are compile-time too.
    priv var _ctx:    u32 = 0
    priv var _ctx_fn: u32 = 0
    /// The `if` of the `eval if` expression around the walk, or null.
    priv var _eval_if: *Expressions::IfExpr? = null
    /// run-time reads already reported against an eval call: `sq(sq(a))`
    /// reports `a` once, at the outer call
    priv var _arg_reported: [*Expr]
    /// In is_known. `_through` are the constants whose initializers the walk is in,
    /// `_settled` those whose initializers it found known.
    priv var _asked:   bool    = false
    priv var _through: [*Decl]
    priv var _settled: [*Decl]

    fn EvalUsageChecking(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)

        self._check_order()
    }

    /// # scopes

    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        self._fns.push(n)
        var sd = self._ef_depth
        self._ef_depth = 0
        self._check_requires(n->requires_clause)
        var ev        = n->has_eval_body() && !n->is_implicit
        var maybe     = n->is_eval_maybe() && !n->is_implicit
        var was_on    = self._maybe_on
        var was_errs  = self._maybe_errs
        var was_muted = self._maybe_muted
        if maybe {
            self._maybe_on    = true
            self._maybe_errs  = self.sc->diag->error_count()
            self._maybe_muted = false
        }

        if ev {
            self._check_eval_fn(n)
            self._ctx += 1
            self._ctx_fn += 1
        }

        var *r = RecursiveASTVisitor<EvalUsageChecking>::traverse_function_decl(
            self,
            n,
        )

        if ev {
            self._ctx -= 1
            self._ctx_fn -= 1
        }

        if maybe {
            self._finish_maybe(n)
            self._maybe_on    = was_on
            self._maybe_errs  = was_errs
            self._maybe_muted = was_muted
        }

        self._ef_depth = sd
        self._fns.pop()
        return r
    }

    /// The walk of an `eval(maybe) fn`'s body: the function is checked as an eval
    /// body where it is declared, and only its first offending construct is
    /// reported (a second one is usually the first one's echo). Inside such a
    /// body: the error count when the walk began, and whether the first one
    /// was reported, after which the rest is walked with diagnostics held.
    priv var _maybe_on:    bool = false
    priv var _maybe_errs:  u32  = 0
    priv var _maybe_muted: bool = false

    /// Called at each expression of an `eval(maybe) fn`'s body: once an error was
    /// reported there, everything after it is walked with diagnostics held.
    priv fn _mute_after_first(self) {
        if !self._maybe_on
            || self._maybe_muted
            || self.sc->diag->error_count() == self._maybe_errs {
            return
        }

        self.sc->diag->push_suppress()
        self._maybe_muted = true
    }

    /// Ends the walk of `n`'s body: lifts the hold, and when the body had an
    /// offending construct, names the declaration that makes the rule apply.
    priv fn _finish_maybe(self, n: *Declarations::FunctionDecl) {
        if self._maybe_muted {
            self.sc->diag->pop_suppress()
        }

        if self.sc->diag->error_count() == self._maybe_errs {
            return
        }

        var nm = self.tu.decl_name(n)
        var at = SourceRange::single(n->range.start)
        var b = self.sc->diag->report(
            DiagID::SC189N,
            n->range.start,
            f"'{nm}' is declared 'eval(maybe)': an eval context may call it, so its body follows the eval rules",
        )

        b.first(at)
        b.emit()
    }

    /// A generic value parameter's type: a scalar (ValueSlot::scalar_type: an
    /// integer, `bool`, `char`, `byte`, f16 to f128), an eval class, a C++20
    /// class-type parameter, when it is structural (7e), or a plain enum.
    /// Or a lane vector or mask, a struct or tuple of such, a fixed array of
    /// such, or a type parameter before it. Anything else (a pointer, a
    /// nullable, an enum with payloads) is not built.
    fn visit_generic_param_decl(self, n: *Declarations::GenericParamDecl) -> bool {
        if !n->is_const_param || n->value_type == &null || unwrap!(n->value_type)->canonical == &null {
            return true
        }

        // an array is judged by its elements
        var *c? = canon_unqual(unwrap!(n->value_type)->canonical)
        while isa_and_present<FixedArrayType>(c)
            && ValueSlot::holds_array(cast<FixedArrayType>(unwrap!(c))) {
            c = canon_unqual(cast<FixedArrayType>(unwrap!(c))->element)
        }

        if ValueSlot(self.sc).scalar_type(c) || as_lane(c) != &null {
            return true
        }

        // `<T, eval V: T>`: each argument is checked against its own `T`
        // (ValueSlot::fit).
        var *tp? = dyn_cast_if_present<GenericParamType>(c)
        if tp != &null && !tp->is_pack {
            return true
        }

        // An eval class (Compiler/Spec/Eval.md#eval-classes): a C++20 class-type template
        // parameter, which C++ allows only for a structural type. A generic
        // one's instance (`<eval C: Cfg<i32>>`) is checked on the body it
        // takes its fields from (the instance shell has none), with each
        // field's type read through the instance's arguments.
        var *rd? = self.tu.record_decl(c)
        if rd != &null && (isa<Declarations::ClassDecl>(rd) || isa<Declarations::StructDecl>(rd)) {
            self._check_structural(n, unwrap!(c))
            return true
        }

        // A plain enum (`<eval T: FlagKind>`): a C++ enumeration
        // template parameter, whose argument is a variant (`FlagKind::Bool`).
        // An ADT is a class with payloads, not structural, so not here.
        if rd != &null
            && isa<Declarations::EnumDecl>(rd)
            && !cast<Declarations::EnumDecl>(rd)->is_adt {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            unwrap!(n->value_type)->range.start,
            f"a generic value parameter of type '{self.tu.str(c)}' is not yet supported; only a scalar, an enum, a lane vector or mask, an eval class, and an array or tuple of those is",
        )

        b.first(unwrap!(n->value_type)->range)
        b.emit()
        return true
    }

    /// `rd` as the type of value parameter `n` (Compiler/Spec/Eval.md#eval-classes, USER): every
    /// field `pub`, none a pointer to mutable memory, every field's type
    /// structural in turn, every constructor `eval`, no destructor written.
    /// C++ compares template arguments of class type member by member, and
    /// only a structural class may be one. The first field (or
    /// constructor) that is not is the error, with a note at it.
    priv fn _check_structural(self, n: *Declarations::GenericParamDecl, t: *Type) {
        var why        = ""
        var at: *Decl? = null
        ValueSlot(self.sc).structural(t, &why, &at, 0)
        if why.size() == 0 {
            return
        }

        var tn = self.tu.decl_name(self.tu.record_decl(t))
        var b = self.sc->diag->report(
            DiagID::SC183E,
            unwrap!(n->value_type)->range.start,
            f"'{tn}' cannot be the type of a generic value parameter: {why}",
        )

        b.first(unwrap!(n->value_type)->range)
        if at != &null {
            b.note(DiagCode(DiagID::SC183N), unwrap!(at)->range.start, declared_here())->child_first(
                unwrap!(at)->range,
            )
        }

        b.emit()
    }

    /// An `eval` binding's initializer is an eval context, and its value is
    /// a constant object: its type has no user-written destructor.
    fn traverse_variable_decl(self, n: *Declarations::VariableDecl) -> *Declarations::VariableDecl {
        if n->is_eval() && n->type_ != &null && unwrap!(n->type_)->canonical != &null {
            var *dt? = ValueSlot::user_dtor(
                self.tu.record_decl(canon_unqual(unwrap!(n->type_)->canonical)),
            )

            if dt != &null {
                var nm = self.sc->ctx->get_spelling(n->name)
                var b = self.sc->diag->report(
                    DiagID::SC184E,
                    n->name.range.start,
                    f"'{nm}' is an 'eval' constant of type '{self.tu.str(unwrap!(n->type_)->canonical)}', whose destructor is not trivial; a compile-time object is never destroyed",
                )

                b.first(n->name.range)
                b.note(
                    DiagCode(DiagID::SC184N),
                    dt->range.start,
                    "the destructor is declared here",
                )->child_first(dt->range)
                b.emit()
            }
        }

        // A slice constant needs a compile-time Slice, and Lib/builtin's has
        // no constexpr constructor: the declaration reached clang ("Slice<int>
        // is not literal"), or an ICE for a file-scope one. Refused at
        // the declaration until the library has one; an array (`[T; N]`) is
        // the compile-time form today.
        if n->is_eval()
            && n->type_ != &null
            && unwrap!(n->type_)->canonical != &null
            && self.tu.is_slice(unwrap!(n->type_)->canonical) {
            var nm = self.sc->ctx->get_spelling(n->name)
            var b = self.sc->diag->report(
                DiagID::SC116E,
                n->name.range.start,
                f"an 'eval' constant of slice type '{self.tu.str(unwrap!(n->type_)->canonical)}' is not yet supported: a slice has no compile-time form; declare '{nm}' as a fixed array",
            )

            b.first(n->name.range)
            b.emit()
            n->poison()
            return n
        }

        if n->is_eval() && n->init == &null {
            self._needs_init(n->name, n->range)
        }

        if n->is_eval() && n->init != &null {
            self._ctx += 1
            var *r? = RecursiveASTVisitor<EvalUsageChecking>::traverse_variable_decl(
                self,
                n,
            )

            self._ctx -= 1
            return r
        }

        if self._ctx_fn > 0 {
            self._check_local(n)
        }

        return RecursiveASTVisitor<EvalUsageChecking>::traverse_variable_decl(
            self,
            n,
        )
    }

    fn traverse_field_decl(self, n: *Declarations::FieldDecl) -> *Declarations::FieldDecl {
        if n->is_eval()
            && n->init == &null
            && !n->is_implicit
            && n->init_fold == Declarations::FieldFold::None {
            self._needs_init(n->name, n->range)
        }

        // An eval class's field default runs inside its eval constructor
        // too, at compile time (Compiler/Spec/Eval.md#eval-classes): its strings are compile-time
        // strings, and the run-time constructors share the same thunk.
        if !n->is_eval() && !n->is_static() && n->init != &null && field_in_eval_class(self.sc, n) {
            var m = ConstEvalStrings()
            m.dispatch_expr(n->init)
        }

        if n->is_eval() && n->init != &null {
            self._ctx += 1
            var *r? = RecursiveASTVisitor<EvalUsageChecking>::traverse_field_decl(
                self,
                n,
            )

            self._ctx -= 1
            return r
        }

        return RecursiveASTVisitor<EvalUsageChecking>::traverse_field_decl(
            self,
            n,
        )
    }

    /// `eval e` is an eval context: C++ computes `e` in place.
    fn traverse_eval_expr(self, n: *Expressions::EvalExpr) -> *Expressions::EvalExpr {
        var *outer? = self._eval_if
        if isa<Expressions::IfExpr>(n->operand) {
            self._eval_if = cast<Expressions::IfExpr>(n->operand)
        }

        self._ctx += 1
        var *r = RecursiveASTVisitor<EvalUsageChecking>::traverse_eval_expr(
            self,
            n,
        )

        self._ctx -= 1
        self._eval_if = outer
        return r
    }

    /// `at`, a run-time use that `b` reports, stands in an arm of an `eval if`
    /// expression: the statement form takes it.
    priv fn _note_statement_form(self, b: *DiagBuilder, at: SourceRange) {
        if self._eval_if == &null {
            return
        }

        var *f = unwrap!(self._eval_if)
        for var i: usize = 0; i < f->arm_count(); ++i {
            if f->arm_cond(i)->range.contains(at.start) {
                return
            }
        }

        b->note(
            DiagCode(DiagID::SC189N),
            f->range.start,
            "an arm of an 'eval if' expression is computed at compile time; an 'eval if' statement decides only its condition then",
        )->child_first(f->range)
    }

    /// An `eval` constant is its value: one with none (`eval K: i32`) would
    /// be a zero C++ made up.
    priv fn _needs_init(self, name: Token, at: SourceRange) {
        var nm = self.sc->ctx->get_spelling(name)
        var b = self.sc->diag->report(
            DiagID::SC185E,
            name.range.start,
            f"'{nm}' is an 'eval' constant and needs an initializer: its value is computed at compile time",
        )

        b.first(name.range)
        b.emit()
    }

    /// # requires

    fn visit_class_decl(self, n: *Declarations::ClassDecl) -> bool {
        self._check_requires(n->requires_clause)
        return true
    }

    fn visit_struct_decl(self, n: *Declarations::StructDecl) -> bool {
        self._check_requires(n->requires_clause)
        return true
    }

    fn visit_enum_decl(self, n: *Declarations::EnumDecl) -> bool {
        self._check_requires(n->requires_clause)
        return true
    }

    /// A `requires` VALUE predicate (not a `T impl I` / `T derives B`
    /// conjunct) is an eval context: one that reads a run-time value (a
    /// parameter, a variable) is requires.mdx's hard error. The predicate
    /// itself is evaluated by C++ (EmitIR's static_assert for a function,
    /// the template head or a body static_assert for a record).
    priv fn _check_requires(self, e: *Expr?) {
        if e == &null || e->is_poisoned() {
            return
        }

        var *b? = dyn_cast<Expressions::BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            self._check_requires(b->lhs)
            self._check_requires(b->rhs)
            return
        }

        if isa<Expressions::ConstraintExpr>(e) {
            return
        }

        var *bad? = self._first_runtime(e)
        if bad == &null {
            return
        }

        var d = self.sc->diag->report(
            DiagID::SC186E,
            e->range.start,
            "requires expression is not compile-time evaluable",
        )

        var lbl = "depends on a runtime value"
        if isa<NamedIdentExpr>(bad) {
            lbl = f"depends on runtime value '{self.sc->ctx->get_spelling(cast<NamedIdentExpr>(bad)->name)}'"
        }

        d.first(bad->range, lbl)
        d.note(
            DiagCode(DiagID::SC186N),
            e->range.start,
            "for runtime-conditional dispatch, use 'where'",
        )->child_first(e->range)
        d.emit()
    }

    /// # the restriction table

    /// The signature of an eval fn: no `where`, no pointer parameter.
    priv fn _check_eval_fn(self, n: *Declarations::FunctionDecl) {
        var nm = self.tu.decl_name(n)
        // eval.mdx: a compile-time object is never destroyed, so an eval
        // destructor never runs. C++ would reject a `consteval` destructor on
        // the emitted text, so the error is reported here, at the Kairo source.
        if n->is_operator && n->op_token.size() > 0 && n->op_token[0].kind == TokenKind::KwFinally {
            var b = self.sc->diag->report(
                DiagID::SC290E,
                n->range.start,
                "a destructor cannot be 'eval': a compile-time object is never destroyed",
            )

            b.first(n->op_token[0].range, "declared 'eval' here")
            b.emit()
            return
        }

        if n->where_clause != &null {
            var b = self.sc->diag->report(
                DiagID::SC187E,
                unwrap!(n->where_clause)->range.start,
                f"an 'eval' function cannot have a 'where' clause; bound '{nm}' with 'requires'",
            )

            b.first(unwrap!(n->where_clause)->range)
            b.emit()
        }

        if n->return_type != &null && unwrap!(n->return_type)->canonical != &null && !n->is_generator {
            self._no_eval_form(unwrap!(n->return_type)->range, unwrap!(n->return_type)->canonical)
        }

        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->is_self || p->type_ == &null || unwrap!(p->type_)->canonical == &null {
                continue
            }

            if self._no_eval_form(p->range, unwrap!(p->type_)->canonical) {
                continue
            }

            if !isa_and_present<PointerType>(canon_unqual(unwrap!(p->type_)->canonical)) {
                continue
            }

            var pn = self.sc->ctx->get_spelling(p->name)
            var b = self.sc->diag->report(
                DiagID::SC188E,
                p->range.start,
                f"an 'eval' function cannot take a pointer; '{pn}' is '{self.tu.str(unwrap!(p->type_)->canonical)}': there is no addressable memory at compile time",
            )

            b.first(p->range)
            b.emit()
        }
    }

    /// The byte strings and slice literals under an argument of an eval call
    /// made from run-time code, each reported once (_slice_gap).
    priv fn _slice_args(self, const found: [*Expr]) {
        if self.tu.slice_builds_at_compile_time() {
            return
        }

        for var i: usize = 0; i < found.size(); ++i {
            var e = found[i]
            if (isa<StringLiteralExpr>(e) || self.tu.is_slice_literal(e))
                && !(e in self._arg_reported) {
                self._arg_reported.push(e)
                self._slice_gap(e)
            }
        }
    }

    /// `a`, the `i`-th argument of the call `c` of eval `f`, is a fixed array at a
    /// slice parameter: it is viewed through the library's Slice constructor
    /// (_slice_gap).
    priv fn _array_view_arg(self,
                            c: *Expressions::CallExpr,
                            f: *Declarations::FunctionDecl,
                            i: usize,
                            a: *Expr) {
        if self.tu.slice_builds_at_compile_time()
            || a->type_ == &null
            || self.tu.viewable_array(a->type_) == &null {
            return
        }

        var p = i
        if f->params.size() > 0
            && !is_null_addr(f->params[0])
            && f->params[0]->is_self
            && object_arg(c, f) == &null {
            p += 1
        }

        if p >= f->params.size() || is_null_addr(f->params[p]) || f->params[p]->type_ == &null {
            return
        }

        if self.tu.is_slice(unwrap!(f->params[p]->type_)->canonical) && !(a in self._arg_reported) {
            self._arg_reported.push(a)
            self._slice_gap(a)
        }
    }

    /// SC116E at an f-string, a byte string, a slice literal or an array
    /// viewed as a slice, which C++ cannot build in a constant expression:
    /// clang would report the library's constructor instead.
    priv fn _slice_gap(self, e: *Expr) {
        var *sl? = dyn_cast<StringLiteralExpr>(e)
        var what = "a slice in an eval context is not yet supported: write a fixed array"
        if sl == &null && self.tu.viewable_array(e->type_) != &null {
            what = "an array passed as a slice in an eval context is not yet supported: take it as a fixed array"
        }

        if sl != &null {
            what = if (sl->is_format()) => ("an f-string in an eval context is not yet supported")
                   else => "a byte string in an eval context is not yet supported"
        }

        var fb = self.sc->diag->report(DiagID::SC116E, e->range.start, what)
        fb.first(e->range)
        fb.emit()
    }

    /// `t` is a collection, which has no compile-time form yet (Compiler/Spec/Eval.md
    /// 2b): reported at `at`. A string has one (2a).
    priv fn _no_eval_form(self, at: SourceRange, t: *Type?) -> bool {
        var what = self._wide_float(t)
        if what.size() == 0 {
            if self.tu.is_vector_like(t) {
                what = "a vector"
            } else if self.tu.is_set_like(t) {
                what = "a set"
            } else if self.tu.is_map_like(t) {
                what = "a map"
            }
        }

        if what.size() == 0 {
            return false
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            at.start,
            f"{what} in an eval context is not yet supported",
        )

        b.first(at)
        b.emit()
        return true
    }

    /// "an 'f8e4m3' value" / "an 'f8e5m2' value" when `t` is one, else "".
    /// The f8 classes (num/Float8.k) have no compile-time form: C++ would
    /// say so only about the emitted text ("non-literal type"). f256 and
    /// f512 have one (NameResolution::_wide_float_constexpr).
    priv fn _wide_float(self, t: *Type?) -> string {
        if t == &null {
            return ""
        }

        var *c? = canon_unqual(t)
        if c == &null || !isa<BuiltinType>(c) {
            return ""
        }

        var k = cast<BuiltinType>(c)->builtin
        if k == BuiltinKind::F8E4M3 {
            return "an 'f8e4m3' value"
        }

        if k == BuiltinKind::F8E5M2 {
            return "an 'f8e5m2' value"
        }

        return ""
    }

    /// "f256" / "f512" when `t` is one, else "".
    priv fn _wide_name(self, t: *Type?) -> string {
        if t == &null {
            return ""
        }

        var *c? = canon_unqual(t)
        if c == &null || !isa<BuiltinType>(c) {
            return ""
        }

        var k = cast<BuiltinType>(c)->builtin
        return if (k == BuiltinKind::F256) => ("f256")
               else => if (k == BuiltinKind::F512) => ("f512") else => ""
    }

    /// A cast between f256 / f512 and f80 has no compile-time form: the
    /// conversion reads and writes the x87 bytes (unsafe), so it is not
    /// constexpr. "" for any other expression.
    priv fn _f80_bridge(self, e: *Expr) -> string {
        var *c? = dyn_cast<Expressions::TypeCastExpr>(e)
        if c == &null || is_null_addr(c->operand) {
            return ""
        }

        var from = self._wide_name(c->operand->type_)
        var to   = self._wide_name(e->type_)
        var *other? = if (from.size() > 0) => (e->type_) else => c->operand->type_
        if from.size() + to.size() == 0 || other == &null {
            return ""
        }

        var *f? = canon_unqual(other)
        if f == &null || !isa<BuiltinType>(f) {
            return ""
        }

        if cast<BuiltinType>(f)->builtin != BuiltinKind::F80 {
            return ""
        }

        return if (from.size() > 0) => (f"a conversion from '{from}' to 'f80'")
               else => f"a conversion from 'f80' to '{to}'"
    }

    /// A local of an eval fn: no pointer, no type with a destructor, no
    /// static / thread storage.
    priv fn _check_local(self, n: *Declarations::VariableDecl) {
        var nm = self.sc->ctx->get_spelling(n->name)
        if n->is_static() || n->is_thread {
            self._err(
                n->name.range,
                f"an 'eval' function cannot declare a static or thread variable; '{nm}' outlives the evaluation",
            )

            return
        }

        if n->type_ == &null || unwrap!(n->type_)->canonical == &null {
            return
        }

        var *c? = canon_unqual(unwrap!(n->type_)->canonical)
        if isa_and_present<PointerType>(c) {
            self._err(
                n->name.range,
                f"an 'eval' function cannot hold a pointer; '{nm}' is '{self.tu.str(c)}': there is no addressable memory at compile time",
            )

            return
        }

        var *d?    = self.tu.record_decl(c)
        var *dtor? = ValueSlot::user_dtor(d)
        if dtor != &null {
            var b = self.sc->diag->report(
                DiagID::SC184E,
                n->name.range.start,
                f"'{nm}' is a '{self.tu.str(c)}', whose destructor is not trivial; it cannot live in an 'eval' function",
            )

            b.first(n->name.range)
            b.note(
                DiagCode(DiagID::SC184N),
                dtor->range.start,
                "the destructor is declared here",
            )->child_first(dtor->range)
            b.emit()
        }
    }

    /// A call in an eval context: of an eval fn, an eval constructor, or a
    /// struct's implicit one.
    priv fn _check_ctx_call(self, n: *Expressions::CallExpr) {
        var *f? = self._callee_fn(n)
        if f == &null { // a constructor no one wrote, or untyped: nothing to say.
            return
        }

        // Nothing but the compile-time run itself reaches an atomic in it, so
        // its methods are plain reads and writes there.
        if is_atomic_helper(n->helper_call) {
            return
        }

        if self._compile_time(f) || self._eval_bitcast(n) {
            return
        }

        var nm   = self.tu.decl_name(f)
        var what = if (n->ctor_decl != &null) => ("constructor") else => "function"
        var b = self.sc->diag->report(
            DiagID::SC189E,
            n->range.start,
            f"an eval context can call only 'eval' functions; '{nm}' is a {what} that is not 'eval'",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC189N),
            f->range.start,
            named_declared_here(nm),
        )->child_first(f->range)

        if !self._foreign(f) && !f->is_implicit && f->body_kind == Declarations::FnBodyKind::Block {
            b.insert(f->range.start, "eval ", f"make '{nm}' an 'eval fn'")
        }

        self._note_statement_form(&b, n->range)
        b.emit()
    }

    /// A name in an eval context: a compile-time value (_eval_decl), or,
    /// in an eval fn, one of its locals or parameters.
    priv fn _check_ctx_name(self, e: *Expr, d: *Decl?) {
        if d == &null {
            return
        }

        if self._eval_decl(d) {
            return
        }

        // An eval fn's parameter is a compile-time value; any other is not.
        if isa<Declarations::ParamDecl>(d) && self._ctx_fn > 0 {
            return
        }

        if isa<Declarations::ParamDecl>(d) {
            var pn = self.tu.decl_name(d)
            var pb = self.sc->diag->report(
                DiagID::SC189E,
                e->range.start,
                f"an eval context reads only compile-time values; '{pn}' is a run-time parameter",
            )

            pb.first(e->range)
            pb.note(
                DiagCode(DiagID::SC189N),
                d->range.start,
                named_declared_here(pn),
            )->child_first(d->range)

            self._note_statement_form(&pb, e->range)
            pb.emit()
            return
        }

        var *vd? = dyn_cast<Declarations::VariableDecl>(d)
        var *fd? = dyn_cast<Declarations::FieldDecl>(d)
        if vd == &null && fd == &null {
            return
        }

        var global = fd != &null && fd->is_static()
        if vd != &null {
            global = is_global_storage(vd)
        }

        if !global && self._ctx_fn > 0 { // the eval fn's own local.
            return
        }

        if fd != &null && !global { // a member through `self` of an eval method.
            return
        }

        var nm = self.tu.decl_name(d)
        var why = if (!global) => ("a run-time local")
                  else => "a global, static or thread variable that is not 'eval'"
        var b = self.sc->diag->report(
            DiagID::SC189E,
            e->range.start,
            f"an eval context reads only compile-time values; '{nm}' is {why}",
        )

        b.first(e->range)
        b.note(
            DiagCode(DiagID::SC189N),
            d->range.start,
            named_declared_here(nm),
        )->child_first(d->range)

        if vd != &null
            && vd->storage == Declarations::StorageClass::Const
            && !vd->const_binding
            && vd->storage_kw.is_valid()
            && global {
            b.fix(vd->storage_kw, "eval", f"declare '{nm}' as 'eval'")
        }

        self._note_statement_form(&b, e->range)
        b.emit()
    }

    /// `sizeof e`, `var y: typeof e`: the operand is never evaluated, so
    /// nothing in it is a read an eval context could refuse.
    fn traverse_type_of_type(self, n: *TypeOfType) -> *TypeOfType {
        return n
    }

    /// `typeof e == T`: likewise.
    fn traverse_type_of_expr(self, n: *Expressions::TypeOfExpr) -> *Expressions::TypeOfExpr {
        return n
    }

    /// `sizeof a` of a runtime array reads its length, a run-time value.
    fn visit_size_of_expr(self, n: *Expressions::SizeOfExpr) -> bool {
        if self._ctx > 0 && runtime_array_of(n->type_arg) != &null {
            self._err(
                n->range,
                "the size of a runtime-sized array is known only at run time; an eval context cannot read it",
            )
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._ctx == 0 {
            return true
        }

        self._check_ctx_name(n, n->resolved_decl)
        return true
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        if self._ctx == 0 {
            return true
        }

        var k = n->op_token.kind
        if n->resolved_op == &null && (k == TokenKind::OpAmp || k == TokenKind::OpStar) {
            self._err(
                n->range,
                "an eval context cannot take an address or dereference a pointer; there is no addressable memory at compile time",
            )

            return true
        }

        if n->resolved_op != &null
            && isa_and_present<Declarations::FunctionDecl>(n->resolved_op)
            && !self._compile_time(cast<Declarations::FunctionDecl>(unwrap!(n->resolved_op))) {
            self._op_not_eval(
                n->range,
                cast<Declarations::FunctionDecl>(unwrap!(n->resolved_op)),
            )
        }

        return true
    }

    fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        if self._ctx == 0 {
            return true
        }

        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            n->resolved_op,
        )

        if f == &null || self._compile_time(f) {
            return true
        }

        if !is_null_addr(n->lhs)
            && self.tu.is_tuple_requirement(f)
            && self.tu.compares_in_eval(n->lhs->type_) {
            return true
        }

        if !self._left_to_instances(n, f) {
            self._op_not_eval(n->range, f)
        }

        return true
    }

    /// `a == b` on a `T` of the eval fn being walked, through T's bound
    /// (`f`, the bound's requirement): which operator runs is the instance's
    /// to say, `i32`'s own or a record's `eval fn op ==`, so each instance
    /// is checked where it is used (ConformanceChecking::_check_eval_op). Not
    /// in a member of a generic record: the record's instance says nothing of
    /// which members are called.
    priv fn _left_to_instances(self,
                               n: *Expressions::BinaryOperatorExpr,
                               f: *Declarations::FunctionDecl) -> bool {
        if self._ctx_fn == 0 || self._fns.size() == 0 || is_null_addr(n->lhs) {
            return false
        }

        if !decl_is_requirement(f) || !OperatorFacts::compares(OperatorFacts::op_kind(f)) {
            return false
        }

        var *x? = self.tu.object_of(n->lhs->type_)
        if x == &null || !x->is_dependent() {
            return false
        }

        var *fn_  = self._fns[self._fns.size() - 1]
        var *ext? = decl_extension_of(fn_)
        if ext != &null {
            return decl_generic_params(fn_).size() + decl_generic_params(ext).size() > 0
        }

        return !fn_->is_method() && decl_generic_params(fn_).size() > 0
    }

    priv fn _op_not_eval(self, at: SourceRange, f: *Declarations::FunctionDecl) {
        ConformanceChecking(self.sc).op_not_eval(at, f)
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if self._ctx == 0 {
            return true
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if st->access_kind == ChainExpr::AccessKind::Arrow
                || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                self._err(
                    n->range,
                    "an eval context cannot follow a pointer ('->'); there is no addressable memory at compile time",
                )

                return true
            }
        }

        var d: *Decl? = null
        if n->steps.size() > 0 {
            var *st = n->steps.get(n->steps.size() - 1)
            d = st->resolved_decl
        }

        if d != &null
            && (isa<Declarations::VariableDecl>(d)
                || isa<Declarations::FieldDecl>(d)
                    && cast<Declarations::FieldDecl>(d)->is_static()) {
            self._check_ctx_name(n, d)
        }

        return true
    }

    fn visit_expr(self, e: *Expr) -> bool {
        self._mute_after_first()
        if self._ctx == 0 || e->type_ == &null {
            return true
        }

        // A string literal is a compile-time string (Compiler/Spec/Eval.md#strings-at-compile-time): its bytes
        // are a constant array and the literal constructor is constexpr. An
        // f-string is not: it formats into a heap buffer.
        var *sl? = dyn_cast<StringLiteralExpr>(e)
        if sl != &null
            && (sl->is_format() || sl->is_bytes() && !self.tu.slice_builds_at_compile_time()) {
            self._slice_gap(e)
            return false
        }

        if sl != &null {
            sl->const_eval = true
            return true
        }

        // A list literal typed as a slice is built by the library's Slice
        // constructor, which C++ must be able to run in a constant expression.
        if self.tu.is_slice_literal(e) && !self.tu.slice_builds_at_compile_time() {
            self._slice_gap(e)
            return false
        }

        // The collection literals are eval-able by design (Compiler/Spec/Eval.md#evaluable-values) but
        // have no compile-time C++ form yet (2b): vectors, sets and maps do
        // not even compile at run time. Reported once, at the outermost one.
        var *t?  = e->type_
        var what = self._wide_float(t)
        if what.size() == 0 {
            what = self._f80_bridge(e)
        }

        if what.size() == 0 {
            if self.tu.is_vector_like(t) {
                what = "a vector"
            } else if self.tu.is_set_like(t) {
                what = "a set"
            } else if self.tu.is_map_like(t) {
                what = "a map"
            }
        }

        if what.size() == 0 {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            e->range.start,
            f"{what} in an eval context is not yet supported",
        )

        b.first(e->range)
        b.emit()
        return false
    }

    fn visit_await_expr(self, n: *Expressions::AwaitExpr) -> bool {
        if self._ctx > 0 {
            self._err(
                n->range,
                "an eval context cannot 'await'; there is no scheduler at compile time",
            )
        }

        return true
    }

    fn visit_spawn_expr(self, n: *Expressions::SpawnExpr) -> bool {
        if self._ctx > 0 {
            self._err(
                n->range,
                "an eval context cannot 'spawn'; there is no scheduler at compile time",
            )
        }

        return true
    }

    fn visit_panic_stmt(self, n: *PanicStmt) -> bool {
        if self._ctx > 0 {
            self._err(
                n->range,
                "an eval context cannot 'panic'; there is no error handler at compile time",
            )
        }

        return true
    }

    priv fn _in_eval_fn(self) -> bool {
        return self._fns.size() > 0 && self._fns[self._fns.size() - 1]->has_eval_body()
    }

    /// # eval for

    /// An `eval for` whose elements are constants. Over a type pack only the
    /// type of the element is known at compile time, so the loop has none of
    /// the rules here, and in an `eval fn` it is an ordinary loop.
    priv fn _over_constants(self, n: *RangedForStmt) -> bool {
        return n->is_eval && n->iter_kind != IterKind::Pack && !self._in_eval_fn()
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        if !self._over_constants(n) {
            return RecursiveASTVisitor<EvalUsageChecking>::traverse_ranged_for_stmt(
                self,
                n,
            )
        }

        self._check_eval_for(n)
        if n->iterable != &null {
            self._ef_iters.push(unwrap!(n->iterable))
            n->iterable = self.dyn()->dispatch_expr(n->iterable)
            self._ef_iters.pop()
        }

        var pushed = false
        if n->bindings.size() == 1 && n->bindings[0].decl != &null {
            self._ef_binds.push(unwrap!(n->bindings[0].decl))
            pushed = true
        }

        self._ef_depth += 1
        n->body = self.dyn()->traverse_block(n->body)
        self._ef_depth -= 1
        if pushed {
            self._ef_binds.pop()
        }

        return n
    }

    fn visit_indexed_for_stmt(self, n: *IndexedForStmt) -> bool {
        if !n->is_eval || self._in_eval_fn() {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC190E,
            n->range.start,
            "an 'eval for' iterates a range, an eval array or an eval generator; the C-style form is not one: write 'eval for i in lo..hi'",
        )

        b.first(SourceRange::from_bounds(n->range.start, 8 as u32))
        b.emit()
        return true
    }

    fn visit_labeled_stmt(self, n: *LabeledStmt) -> bool {
        var *rf? = dyn_cast<RangedForStmt>(n->inner)
        if rf == &null || !self._over_constants(unwrap!(rf)) {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            n->range.start,
            "a labeled 'eval for' is not yet supported",
        )

        b.first(n->range)
        b.emit()
        return true
    }

    priv fn _check_eval_for(self, n: *RangedForStmt) {
        if n->bindings.size() != 1 {
            self._err(
                n->range,
                "an 'eval for' binds one name; destructure inside the body",
            )

            return
        }

        self._check_return_slot(n)
        var *it? = n->iterable
        if it == &null || it->is_poisoned() {
            return
        }

        // A range left untyped has a bound only the instance can type (a duck
        // call in a mixin body): its bounds are still checked, and such a
        // bound is no compile-time value.
        var *e? = self.tu.strip_parens(it)
        if it->type_ == &null && !isa_and_present<Expressions::RangeExpr>(e) {
            return
        }

        if isa_and_present<Expressions::RangeExpr>(e) {
            var *r = cast<Expressions::RangeExpr>(unwrap!(e))
            if r->begin == &null || r->end == &null {
                self._err(
                    unwrap!(e)->range,
                    "an 'eval for' over a range needs both bounds",
                )

                return
            }

            // A range of a Step type that is not an integer is stepped at
            // compile time (IterLowering's walk): each operation it calls
            // must run there.
            if n->iter_elem != &null && !self.tu.is_integer(n->iter_elem) {
                var t = self.tu.str(n->iter_elem)
                if !self._eval_step(n->step_next, unwrap!(e)->range, t, "++")
                    || !self._eval_step(n->step_eq, unwrap!(e)->range, t, "==")
                    || !self._eval_step(n->step_lt, unwrap!(e)->range, t, "<") {
                    return
                }
            }

            self._need_eval(r->begin, "the lower bound of an 'eval for' range")
            self._need_eval(r->end, "the upper bound of an 'eval for' range")
            return
        }

        // An eval generator: a call of an `eval fn ... -> yield T`.
        var *call? = dyn_cast_if_present<Expressions::CallExpr>(e)
        if call != &null {
            var *f? = self._callee_fn(call)
            if f != &null && f->is_generator {
                if !f->is_eval() {
                    var nm = self.tu.decl_name(f)
                    var b = self.sc->diag->report(
                        DiagID::SC190E,
                        unwrap!(e)->range.start,
                        f"an 'eval for' iterates an eval generator; '{nm}' is not 'eval'",
                    )

                    b.first(unwrap!(e)->range)
                    b.note(
                        DiagCode(DiagID::SC190N),
                        f->range.start,
                        named_declared_here(nm),
                    )->child_first(f->name.range)
                    if !self._foreign(f) {
                        b.insert(
                            f->range.start,
                            "eval ",
                            f"make '{nm}' an 'eval fn'",
                        )
                    }

                    b.emit()
                    return
                }

                for var i: usize = 0; i < call->args.size(); ++i {
                    self._need_eval(
                        call->args[i],
                        "an argument of an 'eval for' generator",
                    )
                }

                return
            }
        }

        // An array: an eval constant, or a list literal of eval-able elements.
        var *at? = canon_unqual(it->type_)
        if at != &null && isa<FixedArrayType>(at) && !cast<FixedArrayType>(at)->is_incomplete {
            if isa_and_present<Expressions::ListLiteralExpr>(e) {
                var *ll = cast<Expressions::ListLiteralExpr>(unwrap!(e))
                for var i: usize = 0; i < ll->elements.size(); ++i {
                    self._need_eval(
                        ll->elements[i],
                        "an element of an 'eval for' array",
                    )
                }

                return
            }

            if self._eval_able(e) {
                return
            }
        }

        var b = self.sc->diag->report(
            DiagID::SC190E,
            unwrap!(e)->range.start,
            f"an 'eval for' iterates a range with eval bounds, an eval array or an eval generator; this is '{self.tu.str(it->type_)}'",
        )

        b.first(unwrap!(e)->range)
        var *pv? = self._plain_var(e)
        if pv != &null {
            var pn = self.sc->ctx->get_spelling(pv->name)
            b.note(
                DiagCode(DiagID::SC190N),
                pv->name.range.start,
                f"'{pn}' is declared here, not as 'eval'",
            )->child_first(pv->name.range)
        }

        b.emit()
    }

    /// A `return` with a value inside an `eval for` goes through a slot the
    /// expansion default-constructs (EmitIR::_eval_for).
    priv fn _check_return_slot(self, n: *RangedForStmt) {
        if self._fns.size() == 0 {
            return
        }

        var *f = self._fns[self._fns.size() - 1]
        if f->return_type == &null || unwrap!(f->return_type)->canonical == &null {
            return
        }

        var *c? = canon_unqual(unwrap!(f->return_type)->canonical)
        if c == &null || isa<BuiltinType>(c) || isa<PointerType>(c) || isa<GenericParamType>(c) {
            return
        }

        var *rd? = if (isa<RecordType>(c)) => (cast<RecordType>(c)->decl) else => &null
        if rd != &null
            && isa<Declarations::EnumDecl>(rd)
            && !cast<Declarations::EnumDecl>(rd)->is_adt {
            return
        }

        var rs = ReturnFinder()
        rs.dispatch_stmt(n->body)
        if rs.found == &null {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            rs.found->range.start,
            f"returning a '{self.tu.str(c)}' from inside an 'eval for' is not yet supported; return it after the loop",
        )

        b.first(rs.found->range)
        b.emit()
    }

    /// `a.size()` / `a.is_empty()` on a fixed array is its extent, a
    /// constant whatever `a` holds (ConstEval::array_extent_call), and
    /// lowering writes it as one: nothing in it is read at run time, so the
    /// call and its receiver are no part of the eval context's check.
    fn traverse_call_expr(self, n: *Expressions::CallExpr) -> *Expressions::CallExpr {
        if self._ctx > 0 && self._extent_call(n) {
            return n
        }

        return RecursiveASTVisitor<EvalUsageChecking>::traverse_call_expr(
            self,
            n,
        )
    }

    fn traverse_value_forms(self, f: *Expressions::InitField) {
        self.sc->diag->push_suppress()
        self.walk_value_forms(f)
        self.sc->diag->pop_suppress()
    }

    priv fn _extent_call(self, e: *Expr) -> bool {
        var extent: u64 = 0
        return ConstEval(self.sc).array_extent_call(e, &extent) != ArrayExtentCall::None
    }

    /// # eval generators

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        if self._ctx > 0 {
            self._check_ctx_call(n)
        }

        var *f? = self._callee_fn(n)
        // An eval fn calling an eval fn views an array at a slice parameter the same way.
        // An `eval(maybe) fn` also runs at run time, so there its arguments are
        // checked as a run-time call's are.
        if self._ctx > 0 && f != &null && f->is_eval() {
            for var i: usize = 0; i < n->args.size(); ++i {
                if self._maybe_on {
                    self._compile_time_arg(f, n->args[i])
                }

                self._array_view_arg(n, f, i, n->args[i])
            }
        }

        // An eval call from run-time code is an immediate invocation: C++
        // evaluates its arguments at compile time, strings included.
        if self._ctx == 0 && f != &null && f->is_eval() {
            var m = ConstEvalStrings()
            for var i: usize = 0; i < n->args.size(); ++i {
                m.dispatch_expr(n->args[i])
                self._slice_args(m.slices)
                if self._compile_time_arg(f, n->args[i]) {
                    self._array_view_arg(n, f, i, n->args[i])
                }
            }
        }

        if f == &null || !f->is_eval() || !f->is_generator {
            return true
        }

        var *e = n
        for var i: usize = 0; i < self._ef_iters.size(); ++i {
            if self.tu.strip_parens(self._ef_iters[i]) == e {
                return true
            }
        }

        var nm = self.tu.decl_name(f)
        var b = self.sc->diag->report(
            DiagID::SC190E,
            n->range.start,
            f"'{nm}' is an eval generator; it runs at compile time and can only be iterated by an 'eval for'",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC190N),
            f->range.start,
            named_declared_here(nm),
        )->child_first(f->name.range)

        b.emit()
        return true
    }

    /// SC192E for an argument of eval function `f` that reads a run-time value,
    /// once per expression. False when any part of `a` is not eval-able.
    priv fn _compile_time_arg(self, f: *Declarations::FunctionDecl, a: *Expr) -> bool {
        // an eval generator's arguments are its `eval for`'s (or SC190E's)
        if f->is_generator {
            return true
        }

        var *bad? = self._first_runtime(a)
        if bad == &null {
            return true
        }

        if self._run_time_var(unwrap!(bad)) && !(unwrap!(bad) in self._arg_reported) {
            self._arg_reported.push(unwrap!(bad))
            self._report_runtime(
                unwrap!(bad),
                f"an argument of eval function '{self.tu.decl_name(f)}'",
            )
        }

        return false
    }

    /// # eval if (a body's, left as `if constexpr`)

    fn visit_conditional_stmt(self, n: *ConditionalStmt) -> bool {
        if !n->is_eval || self._in_eval_fn() {
            return true
        }

        if is_null_addr(n->cond) || n->cond->is_poisoned() {
            return true
        }

        self._impl_tests(n->cond)
        self._need_eval(n->cond, "the condition of an 'eval if'")
        return true
    }

    /// `A impl I` in a body's `eval if`: C++ decides it per
    /// instantiation through I's concept (EmitIR::_constraint), so it is
    /// compile-time, but only over a generic parameter, the one subject
    /// with a concept argument to spell and a branch ChainBinding narrows.
    /// `derives` has no concept yet. Each other form is reported here;
    /// _first_runtime passes every ConstraintExpr, so none is reported twice.
    priv fn _impl_tests(self, e0: *Expr) {
        var *e? = self.tu.strip_parens(e0)
        if e == &null || e->is_poisoned() {
            return
        }

        var *b? = dyn_cast<Expressions::BinaryOperatorExpr>(e)
        if b != &null && b->resolved_op == &null {
            self._impl_tests(b->lhs)
            self._impl_tests(b->rhs)
            return
        }

        var *u? = dyn_cast<Expressions::UnaryOperatorExpr>(e)
        if u != &null && u->resolved_op == &null {
            self._impl_tests(u->operand)
            return
        }

        var *c? = dyn_cast<Expressions::ConstraintExpr>(e)
        if c == &null {
            return
        }

        var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
        var on_param = id != &null
            && id->resolved_decl != &null
            && isa_and_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

        if c->is_derives() {
            var d = self.sc->diag->report(
                DiagID::SC191E,
                e->range.start,
                "'derives' in a function-body 'eval if' is not supported yet; test an interface with 'impl'",
            )

            d.first(e->range)
            d.emit()
            return
        }

        if !on_param {
            var d = self.sc->diag->report(
                DiagID::SC191E,
                e->range.start,
                "an 'impl' test in a function-body 'eval if' must name a generic parameter of the function or its class",
            )

            d.first(c->lhs->range)
            d.emit()
        }
    }

    /// # eval-able

    /// `e` must be eval-able (file header); reported at its first part that
    /// is not, as `what`.
    priv fn _need_eval(self, e: *Expr?, const what: string) {
        if e == &null || e->is_poisoned() {
            return
        }

        var *bad? = self._first_runtime(e)
        if bad == &null {
            return
        }

        self._report_runtime(unwrap!(bad), what)
    }

    /// SC192E at `bad`, the run-time part of what `what` names.
    priv fn _report_runtime(self, bad: *Expr, const what: string) {
        var b = self.sc->diag->report(
            DiagID::SC192E,
            bad->range.start,
            f"{what} must be evaluable at compile time; this is a run-time value",
        )

        b.first(bad->range)
        var *pv? = self._plain_var(bad)
        if pv != &null {
            var pn = self.sc->ctx->get_spelling(pv->name)
            b.note(
                DiagCode(DiagID::SC192N),
                pv->name.range.start,
                f"'{pn}' is declared here, not as 'eval'",
            )->child_first(pv->name.range)
        }

        b.emit()
    }

    priv fn _eval_able(self, e: *Expr?) -> bool {
        return self._first_runtime(e) == &null
    }

    /// Nothing `e` is worked out from is known only at run time: it is eval-able, or
    /// it would be with `eval` for `const` on each name in it. Of a choice each arm
    /// is that, whatever it chooses by.
    fn is_known(self, e: *Expr?) -> bool {
        self._asked = true
        var ok = self._eval_able(e)
        self._asked = false
        return ok
    }

    /// The constant `d`, of initializer `init`, is_known, asked by is_known. One of
    /// a header or of another file whose initializer is not at hand is known too:
    /// what is not is its number.
    priv fn _known_const(self, d: *Decl, init: *Expr?) -> bool {
        // a constant that names itself is reported where it is declared
        if !self._asked || d in self._through {
            return false
        }

        if init == &null || d in self._settled {
            return init != &null || decl_is_imported(d) || self._foreign(d)
        }

        // the reader's result changes with the text of the initializer
        var unsafe *deps = dep_log_current()
        if deps != &null {
            deps->body(d as usize as u64)
        }

        self._through.push(d)
        var ok = self._eval_able(init)
        self._through.pop()
        if ok {
            self._settled.push(d)
        }

        return ok
    }

    /// `bad` reads a parameter or a mutable variable, directly or as the
    /// base of a member path. Only those are reported against an eval call
    /// from run-time code: clang still folds a `const` local, an element or
    /// field of an eval value, and an eval method on one.
    priv fn _run_time_var(self, bad: *Expr) -> bool {
        var *e? = self.tu.strip_parens(bad)
        if e != &null && isa<ChainExpr>(e) {
            e = self.tu.strip_parens(cast<ChainExpr>(e)->base)
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(e)
        if ni == &null {
            return false
        }

        var *d? = ni->resolved_decl
        if isa_and_present<Declarations::ParamDecl>(d) {
            return true
        }

        var *vd? = dyn_cast_if_present<Declarations::VariableDecl>(d)
        return vd != &null && !vd->is_const() && !self._eval_decl(d)
    }

    /// The first sub-expression of `e0` that is not eval-able, or null.
    priv fn _first_runtime(self, e0: *Expr?) -> *Expr? {
        if e0 == &null {
            return &null
        }

        var *e? = self.tu.strip_parens(e0)
        if e == &null {
            return &null
        }

        if self._asked {
            e = given_value(e, false)
            var *t?            = dyn_cast_if_present<Expressions::StmtExpr>(e)
            var arms: [*Expr?]
            if t != &null {
                return if (t->tried != &null) => (self._first_runtime(t->tried)) else => e
            }

            if giving_arms_of(unwrap!(e), &arms) {
                for var i: usize = 0; i < arms.size(); ++i {
                    // an arm that is a block of statements
                    var *x? = if (arms[i] == &null) => (e) else => self._first_runtime(arms[i])
                    if x != &null {
                        return x
                    }
                }

                return if (arms.size() > 0) => (&null) else => e
            }
        }

        // An f8 value is a run-time call even as a literal.
        if !self._asked && self._wide_float(e->type_).size() > 0 {
            return e
        }

        if isa<IntegerLiteralExpr>(e)
            || isa<FloatingLiteralExpr>(e)
            || isa<BooleanLiteralExpr>(e)
            || isa<CharacterLiteralExpr>(e)
            || isa<StringLiteralExpr>(e)
            || isa<NullLiteralExpr>(e) {
            return &null
        }

        // a runtime array's size is read off the object
        if isa<Expressions::SizeOfExpr>(e)
            && runtime_array_of(cast<Expressions::SizeOfExpr>(e)->type_arg) != &null {
            return e
        }

        if isa<Expressions::SizeOfExpr>(e)
            || isa<Expressions::AlignOfExpr>(e)
            || isa<Expressions::TypeOfExpr>(e)
            || isa<Expressions::TypeTraitExpr>(e) {
            return &null
        }

        // the type form is a layout fact; the object form an address
        if isa<Expressions::OffsetOfExpr>(e) {
            return if (cast<Expressions::OffsetOfExpr>(e)->type_arg != &null) => (&null) else => e
        }

        // A type test: its operands are types. _impl_tests reports the forms
        // codegen cannot spell.
        if isa<Expressions::ConstraintExpr>(e) {
            return &null
        }

        if isa<Expressions::UnaryOperatorExpr>(e) {
            var *u = cast<Expressions::UnaryOperatorExpr>(e)
            if u->resolved_op != &null {
                return e
            }

            var k = u->op_token.kind
            if k == TokenKind::OpAmp || k == TokenKind::OpStar { // pointers: no address at compile time.
                return e
            }

            return self._first_runtime(u->operand)
        }

        if isa<Expressions::BinaryOperatorExpr>(e) {
            var *b = cast<Expressions::BinaryOperatorExpr>(e)
            if b->resolved_op != &null {
                return e
            }

            // `typeof T == U`: two types compared, never a value.
            if b->type_cmp_lhs != &null {
                return &null
            }

            var *l? = self._first_runtime(b->lhs)
            if l != &null {
                return l
            }

            return self._first_runtime(b->rhs)
        }

        if isa<Expressions::TypeCastExpr>(e) {
            var *c = cast<Expressions::TypeCastExpr>(e)
            if !self._compile_time_decl(c->resolved_op)
                || !self._compile_time_decl(c->resolved_ctor) {
                return e
            }

            return self._first_runtime(c->operand)
        }

        if isa<Expressions::ListLiteralExpr>(e) {
            var *ll = cast<Expressions::ListLiteralExpr>(e)
            for var i: usize = 0; i < ll->elements.size(); ++i {
                var *x? = self._first_runtime(ll->elements[i])
                if x != &null {
                    return x
                }
            }

            return &null
        }

        if isa<NamedIdentExpr>(e) {
            return if (self._eval_decl(cast<NamedIdentExpr>(e)->resolved_decl)) => (&null) else => e
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            if ch->steps.size() == 0 {
                return e
            }

            var *st = ch->steps.get(ch->steps.size() - 1)
            var *d? = if (st->name != &null) => (unwrap!(st->name)->resolved_decl) else => &null
            if d == &null {
                d = st->resolved_decl
            }

            // A qualified name the typer left to each instantiation
            // (`cxx::std::is_trivially_destructible<T>::value`, MemberTyping):
            // C++ checks it per instance (`if constexpr` refuses a non-
            // constant there), so here it is no run-time value. `::` steps
            // only: a member read off a value (`x.n`) is never constant.
            if d == &null && e->is_instantiation_dependent() {
                var all_scope = true
                for var i: usize = 0; i < ch->steps.size(); ++i {
                    if ch->steps.get(i)->access_kind != ChainExpr::AccessKind::ColonColon {
                        all_scope = false
                        break
                    }
                }

                if all_scope {
                    return &null
                }
            }

            // a field of a constant is one
            var *f? = dyn_cast_if_present<Declarations::FieldDecl>(d)
            if self._asked
                && f != &null
                && !f->is_static()
                && st->access_kind == ChainExpr::AccessKind::Dot
                && ch->steps.size() == 1 {
                return if (ch->base != &null) => (self._first_runtime(ch->base)) else => e
            }

            return if (self._eval_decl(d)) => (&null) else => e
        }

        if isa<Expressions::CallExpr>(e) && self._extent_call(e) {
            return &null
        }

        // A lane query is a type fact.
        if isa<Expressions::CallExpr>(e) && !lane_query_of(e).word.is_empty() {
            return &null
        }

        // A lane read is an eval operation on its vector.
        var *sub? = dyn_cast<Expressions::SubscriptExpr>(e)
        if sub != &null
            && (as_lane(sub->base->type_) != &null || self._asked && sub->resolved_op == &null) {
            var *xb? = self._first_runtime(sub->base)
            return if (xb != &null) => (xb) else => self._first_runtime(sub->index)
        }

        if isa<Expressions::CallExpr>(e) {
            var *c  = cast<Expressions::CallExpr>(e)
            var *f? = self._callee_fn(c)
            // the `__builtin_simd_` forms and a bitcast evaluate
            var lane_op = lane_form_callee(c).size() > 0 || self._eval_bitcast(c)
            if !lane_op && (f == &null || !self._compile_time(unwrap!(f))) {
                return e
            }

            for var i: usize = 0; i < c->args.size(); ++i {
                var *x? = self._first_runtime(c->args[i])
                if x != &null {
                    return x
                }
            }

            return &null
        }

        return e
    }

    /// A callee an eval context runs: an eval fn; a C++ `constexpr` /
    /// `consteval` one, which clang evaluates at compile time; or the f256 /
    /// f512 layer (IsEvalCallable). Every eval call check asks this one
    /// predicate. string's constexpr constructors are not here: they are
    /// constexpr for the backend only, eval.mdx gives the user no call of them.
    priv fn _compile_time(self, f: *Declarations::FunctionDecl) -> bool {
        return f->is_eval() || f->ffi_constexpr || f->is_eval_callable()
    }

    /// `d` is absent, or a function an eval context runs (_compile_time).
    priv fn _compile_time_decl(self, d: *Decl?) -> bool {
        if d == &null {
            return true
        }

        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        return f != &null && self._compile_time(unwrap!(f))
    }

    /// A name that is a compile-time constant here.
    priv fn _eval_decl(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var *vd? = dyn_cast<Declarations::VariableDecl>(d)
        if vd != &null {
            // An imported C++ `constexpr` variable: C++ computes it, as it
            // does a `constexpr` function's call (_check_ctx_call). A static one
            // is `const` by its type alone.
            if vd->is_eval()
                || vd->ffi_constexpr
                || (vd->is_const() || decl_is_imported(d) && self.tu.has_const(vd->type_))
                    && self._known_const(d, vd->init) {
                return true
            }

            for var i: usize = 0; i < self._ef_binds.size(); ++i {
                if self._ef_binds[i] == d {
                    return true
                }
            }

            return false
        }

        var *fd? = dyn_cast<Declarations::FieldDecl>(d)
        if fd != &null {
            return fd->is_eval()
                || fd->is_static() && fd->is_const() && self._known_const(d, fd->init)
        }

        var *gp? = dyn_cast<Declarations::GenericParamDecl>(d)
        if gp != &null {
            return gp->is_const_param
        }

        if isa<Declarations::EnumVariantDecl>(d) {
            return true
        }

        return false
    }

    /// # helpers

    /// `c` is the library's `__builtin_bitcast`, an eval operation for every
    /// type pair (the backend evaluates its own bit cast).
    priv fn _eval_bitcast(self, c: *Expressions::CallExpr) -> bool {
        var *f? = bitcast_callee(c)
        return f != &null && decl_in_library(f)
    }

    /// The function a call selected, or null.
    priv fn _callee_fn(self, c: *Expressions::CallExpr) -> *Declarations::FunctionDecl? {
        return dyn_cast_if_present<Declarations::FunctionDecl>(
            callee_decl(
                c,
                FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl).plus(
                    CalleeOpt::StepName,
                ),
            ),
        )
    }

    priv fn _foreign(self, d: *Decl) -> bool {
        return self.tu.is_foreign(d)
    }

    /// The non-eval variable `e` names, for a note; null if none.
    priv fn _plain_var(self, e: *Expr?) -> *Declarations::VariableDecl? {
        if e == &null || !isa<NamedIdentExpr>(e) {
            return &null
        }

        return dyn_cast_if_present<Declarations::VariableDecl>(
            cast<NamedIdentExpr>(e)->resolved_decl,
        )
    }

    /// `x`, one operation of an `eval for`'s walk over a range of `t`
    /// (`++`, `==` or `<`, spelled `sym`), runs at compile time: a builtin
    /// one does, a user one when an eval context runs it (_compile_time).
    /// SC194E at `at` when it does not; false then.
    priv fn _eval_step(self,
                       x:         *Expr?,
                       at:        SourceRange,
                       const t:   string,
                       const sym: string) -> bool {
        var d: *Decl? = &null
        if isa_and_present<Expressions::UnaryOperatorExpr>(x) {
            d = cast<Expressions::UnaryOperatorExpr>(unwrap!(x))->resolved_op
        } else if isa_and_present<Expressions::BinaryOperatorExpr>(x) {
            d = cast<Expressions::BinaryOperatorExpr>(unwrap!(x))->resolved_op
        }

        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if f == &null || self._compile_time(f) {
            return true
        }

        var nm = self.tu.decl_name(f)
        var b = self.sc->diag->report(
            DiagID::SC194E,
            at.start,
            f"an 'eval for' steps its range of '{t}' at compile time, so its '{sym}' must be an 'eval fn'; '{nm}' is not",
        )

        b.first(at)
        b.note(
            DiagCode(DiagID::SC190N),
            f->range.start,
            named_declared_here(nm),
        )->child_first(f->name.range)

        if !self._foreign(f) && !f->is_implicit && f->body_kind == Declarations::FnBodyKind::Block {
            b.insert(f->range.start, "eval ", f"make '{nm}' an 'eval fn'")
        }

        b.emit()
        return false
    }

    priv fn _err(self, at: SourceRange, const msg: string) {
        var b = self.sc->diag->report(DiagID::SC194E, at.start, msg.copy())
        b.first(at)
        b.emit()
    }

    /// # emission order (Compiler/Spec/Eval.md#value-nodes)
    ///
    /// A declaration's type may hold a value C++ computes from an eval fn or
    /// an eval binding (`[i32; f(3)]`, `Buf<twice(1)>`). EmitPlan defines
    /// those items, and what they read, ahead of the declaration (its early
    /// items); each needs the records its body lays out complete first. When
    /// such a record is the declaration's own (directly, or through another
    /// record that needs it), no order exists: that is the error here, at
    /// the type, rather than a clang error on emitted text or an ordering
    /// ICE. So is an eval binding whose value reaches itself through the eval
    /// fns and bindings it reads.

    /// Every needs record computed, flattened, in the order computed, so an
    /// item's rows are one run; and, by item, where its run starts.
    priv var _nd:    [EvalNeedRow]
    priv var _nd_at: llvm::DenseMap<u64, u64>

    /// The start of `item`'s run in _nd, which lasts while the key is `item`.
    priv fn _needs_of(self, item: *Decl) -> usize {
        var key = (item as usize as u64)
        var it  = self._nd_at.find(key)
        if it != self._nd_at.end() {
            return it->second as usize
        }

        var start = self._nd.size()
        self._nd_at[key] = start as u64
        var n    = EvalNeeds(&self.tu)
        var *dc? = item->semantic_dc
        if dc != &null && dc->is_type_scope() && dc->dc_kind != DeclContextKind::Extension {
            n.rec(dc->owner_decl(), item->range)
        }

        var *f? = dyn_cast<Declarations::FunctionDecl>(item)
        if f != &null {
            var *def? = f
            if !def->has_body() {
                def = unsafe (f->definition() as *Declarations::FunctionDecl?)
            }

            if def != &null {
                n.dispatch_decl(def)
            }
        }

        var *v? = dyn_cast<Declarations::VariableDecl>(item)
        if v != &null {
            n.rec_type(v->type_, v->range)
            if v->init != &null {
                n.dispatch_expr(v->init)
            }
        }

        var *fd? = dyn_cast<Declarations::FieldDecl>(item)
        if fd != &null {
            n.rec_type(fd->type_, fd->range)
            if fd->init != &null {
                n.dispatch_expr(fd->init)
            }
        }

        for var i: usize = 0; i < n.items.size(); ++i {
            if n.items[i] == item {
                continue
            }

            var row = EvalNeedRow{}
            row.key  = item
            row.kind = EvalNeedKind::Item
            row.val  = n.items[i]
            row.at   = item->range
            self._nd.push(row)
        }

        for var i: usize = 0; i < n.recs.size(); ++i {
            var row = EvalNeedRow{}
            row.key  = item
            row.kind = EvalNeedKind::Record
            row.val  = n.recs[i]
            row.at   = n.at[i]
            self._nd.push(row)
        }

        return start
    }

    /// The strongly connected component of each item of the item graph
    /// (the Item rows of _needs_of) reached so far: two items read each
    /// other, transitively, exactly when they share one.
    priv var _scc:      llvm::DenseMap<u64, u64>
    priv var _scc_next: u64                      = 0

    /// `root`'s component in the item graph, computed with every component
    /// it reaches the first time one of them is asked for (Tarjan, with an
    /// explicit stack: a chain of items is as deep as it is long).
    priv fn _scc_of(self, root: *Decl) -> u64 {
        var it = self._scc.find(root as usize as u64)
        if it != self._scc.end() {
            return it->second
        }

        // An item numbered but not given a component is on `stack`.
        var num:   llvm::DenseMap<u64, u64>
        var low:   [usize]
        var stack: [*Decl]
        var wnode: [*Decl]
        var wrow:  [usize]
        num[root as usize as u64] = 0
        low.push(0)
        stack.push(root)
        wnode.push(root)
        wrow.push(self._needs_of(root))
        while !wnode.is_empty() {
            var t     = wnode.size() - 1
            var *node = wnode[t]
            var mine  = num.find(node as usize as u64)->second as usize
            var i     = wrow[t]
            if i < self._nd.size() && self._nd[i].key == node {
                wrow[t] = i + 1
                if self._nd[i].kind != EvalNeedKind::Item {
                    continue
                }

                var *w = unwrap!(self._nd[i].val)
                var wk = w as usize as u64
                if self._scc.find(wk) != self._scc.end() {
                    continue
                }

                var seen = num.find(wk)
                if seen != num.end() {
                    if (seen->second as usize) < low[mine] {
                        low[mine] = seen->second as usize
                    }

                    continue
                }

                num[wk] = low.size() as u64
                low.push(low.size())
                stack.push(w)
                wnode.push(w)
                wrow.push(self._needs_of(w))
                continue
            }

            wnode.pop()
            wrow.pop()
            if low[mine] == mine {
                var id = self._scc_next
                self._scc_next += 1
                while true {
                    var *x = stack[stack.size() - 1]
                    stack.pop()
                    self._scc[x as usize as u64] = id
                    if x == node {
                        break
                    }
                }
            }

            if !wnode.is_empty() {
                var up = num.find(wnode[wnode.size() - 1] as usize as u64)->second as usize
                if low[mine] < low[up] {
                    low[up] = low[mine]
                }
            }
        }

        return self._scc.find(root as usize as u64)->second
    }

    /// `seeds` and every item they read, transitively, into `out`.
    /// `out` is empty on entry.
    priv fn _closure(self, seeds: *[*Decl], out: *[*Decl]) {
        var have = llvm::DenseSet<u64>()
        for var i: usize = 0; i < seeds->size(); ++i {
            if have.insert((*seeds)[i] as usize as u64).second {
                out->push((*seeds)[i])
            }
        }

        for var k: usize = 0; k < out->size(); ++k {
            var *it = (*out)[k]
            for var i = self._needs_of(it); i < self._nd.size() && self._nd[i].key == it; ++i {
                if self._nd[i].kind != EvalNeedKind::Item {
                    continue
                }

                var *v = unwrap!(self._nd[i].val)
                if have.insert(v as usize as u64).second {
                    out->push(v)
                }
            }
        }
    }

    priv fn _add_once(self, @inout v: [*Decl], d: *Decl?) {
        for var i: usize = 0; i < v.size(); ++i {
            if (v)[i] == d {
                return
            }
        }

        v.push(unwrap!(d))
    }

    /// The items computed values in `t` name (a declaration's type).
    /// `sized`: the records the values in `t` measure, each complete first
    /// too.
    priv fn _type_items(self, t: *Type?, out: *[*Decl], sized: *[*Decl]) {
        var n = EvalNeeds(&self.tu)
        n.rec_type(t, SourceRange::invalid())
        if t != &null && t->canonical != &null {
            n.values(t->canonical, SourceRange::invalid())
        }

        for var i: usize = 0; i < n.items.size(); ++i {
            self._add_once(&*out, n.items[i])
        }

        var m = EvalNeeds(&self.tu)
        for var i: usize = 0; i < n.measured.size(); ++i {
            m.rec_type(n.measured[i], SourceRange::invalid())
        }

        for var i: usize = 0; i < m.recs.size(); ++i {
            self._add_once(&*sized, m.recs[i])
        }
    }

    /// The types written in `r`'s own definition: fields, bases, method
    /// signatures (C++ reads all of them inside the class body).
    priv fn _member_types(self, r: *Decl, @inout out: [*Type], @inout spots: [SourceRange]) {
        var fields:  unsafe *FrozenList<*Declarations::FieldDecl>    = &null
        var methods: unsafe *FrozenList<*Declarations::FunctionDecl> = &null
        if isa<Declarations::ClassDecl>(r) {
            var *c = cast<Declarations::ClassDecl>(r)
            fields  = unsafe &c->fields
            methods = unsafe &c->methods
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *e = c->derives_list.get(i)
                if !is_null_addr(e) && !is_null_addr(e->base) {
                    out.push(e->base)
                    spots.push(e->base->range)
                }
            }
        } else if isa<Declarations::StructDecl>(r) {
            fields  = unsafe &cast<Declarations::StructDecl>(r)->fields
            methods = unsafe &cast<Declarations::StructDecl>(r)->methods
        } else if isa<Declarations::UnionDecl>(r) {
            fields  = unsafe &cast<Declarations::UnionDecl>(r)->fields
            methods = unsafe &cast<Declarations::UnionDecl>(r)->methods
        }

        if fields != &null {
            for var i: usize = 0; i < fields->size(); ++i {
                var *f = (*fields)[i]
                if is_null_addr(f) || f->type_ == &null {
                    continue
                }

                out.push(unwrap!(f->type_))
                spots.push(unwrap!(f->type_)->range)
            }
        }

        if methods != &null {
            for var i: usize = 0; i < methods->size(); ++i {
                var *m = (*methods)[i]
                if is_null_addr(m) {
                    continue
                }

                for var p: usize = 0; p < m->params.size(); ++p {
                    var *pd = m->params[p]
                    if is_null_addr(pd) || pd->is_self || pd->type_ == &null {
                        continue
                    }

                    out.push(unwrap!(pd->type_))
                    spots.push(unwrap!(pd->type_)->range)
                }

                if m->return_type != &null {
                    out.push(unwrap!(m->return_type))
                    spots.push(unwrap!(m->return_type)->range)
                }
            }
        }
    }

    /// The records `r` needs complete before its definition: by-value
    /// fields and bases, and what the items its types name need.
    priv fn _rec_edges(self, r: *Decl, out: *[*Decl]) {
        var ts: [*Type]
        var ws: [SourceRange]
        self._member_types(r, &ts, &ws)
        var seeds: [*Decl]
        var sized: [*Decl]
        for var i: usize = 0; i < ts.size(); ++i {
            self._type_items(ts[i], &seeds, &sized)
        }

        for var i: usize = 0; i < sized.size(); ++i {
            if sized[i] != r {
                self._add_once(&*out, sized[i])
            }
        }

        // Method signatures name their types; only fields and bases lay
        // them out. Close enough: a by-value cycle through a signature is
        // no definition-order problem, so take fields and bases only.
        var lay = EvalNeeds(&self.tu)
        var fields: unsafe *FrozenList<*Declarations::FieldDecl> = &null
        if isa<Declarations::ClassDecl>(r) {
            fields = unsafe &cast<Declarations::ClassDecl>(r)->fields
            var *c = cast<Declarations::ClassDecl>(r)
            for var i: usize = 0; i < c->derives_list.size(); ++i {
                var *e = c->derives_list.get(i)
                if !is_null_addr(e) {
                    lay.rec_type(e->base, r->range)
                }
            }
        } else if isa<Declarations::StructDecl>(r) {
            fields = unsafe &cast<Declarations::StructDecl>(r)->fields
        }

        if fields != &null {
            for var i: usize = 0; i < fields->size(); ++i {
                var *f = (*fields)[i]
                if !is_null_addr(f) && !f->is_static() && !f->is_eval() {
                    lay.rec_type(f->type_, r->range)
                }
            }
        }

        for var i: usize = 0; i < lay.recs.size(); ++i {
            if lay.recs[i] != r {
                self._add_once(&*out, lay.recs[i])
            }
        }

        var cl: [*Decl]
        self._closure(&seeds, &cl)
        for var k: usize = 0; k < cl.size(); ++k {
            for var i = self._needs_of(cl[k]); i < self._nd.size() && self._nd[i].key == cl[k]; ++i {
                if self._nd[i].kind == EvalNeedKind::Record {
                    self._add_once(&*out, self._nd[i].val)
                }
            }
        }
    }

    /// Whether record `from` reaches `goal` through _rec_edges.
    priv fn _rec_reaches(self, from: *Decl, goal: *Decl, seen: *[*Decl]) -> bool {
        if from == goal {
            return true
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == from {
                return false
            }
        }

        seen->push(from)
        if seen->size() > 64 {
            return false
        }

        var es: [*Decl]
        self._rec_edges(from, &es)
        for var i: usize = 0; i < es.size(); ++i {
            if self._rec_reaches(es[i], goal, seen) {
                return true
            }
        }

        return false
    }

    priv fn _check_order(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        var recs: [*Decl]
        var vars: [*Declarations::VariableDecl]
        self._own_decls(tu, &recs, &vars)
        for var i: usize = 0; i < recs.size(); ++i {
            self._check_record(recs[i])
        }

        for var i: usize = 0; i < vars.size(); ++i {
            self._check_var(vars[i])
        }
    }

    priv fn _own_decls(self,
                       dc:   *DeclContext?,
                       recs: *[*Decl],
                       vars: *[*Declarations::VariableDecl]) {
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) || d->is_poisoned() || decl_is_imported(d) {
                continue
            }

            if isa<Declarations::ModuleDecl>(d) {
                self._own_decls(
                    ((cast<Declarations::ModuleDecl>(d))),
                    recs,
                    vars,
                )

                continue
            }

            if isa<Declarations::VisibilityGroupDecl>(d) {
                var *g = cast<Declarations::VisibilityGroupDecl>(d)
                for var k: usize = 0; k < g->members.size(); ++k {
                    var *m = g->members[k]
                    if is_null_addr(m) {
                        continue
                    }

                    if isa<Declarations::ClassDecl>(m)
                        || isa<Declarations::StructDecl>(m)
                        || isa<Declarations::UnionDecl>(m) {
                        recs->push(m)
                    }

                    var *gv? = dyn_cast<Declarations::VariableDecl>(m)
                    if gv != &null && gv->is_eval() && gv->init != &null {
                        vars->push(gv)
                    }
                }

                continue
            }

            if isa<Declarations::ClassDecl>(d)
                || isa<Declarations::StructDecl>(d)
                || isa<Declarations::UnionDecl>(d) {
                recs->push(d)
                var rdc: *DeclContext? = null
                if isa<Declarations::ClassDecl>(d) {
                    rdc = (cast<Declarations::ClassDecl>(d))
                } else if isa<Declarations::StructDecl>(d) {
                    rdc = (cast<Declarations::StructDecl>(d))
                }

                if rdc != &null {
                    var nested: [*Declarations::VariableDecl]
                    self._own_decls(rdc, recs, &nested)
                }

                continue
            }

            var *v? = dyn_cast<Declarations::VariableDecl>(d)
            if v != &null && v->is_eval() && v->init != &null {
                vars->push(v)
            }
        }
    }

    /// `r`'s types, or the value predicates of its `requires`, name a
    /// value C++ computes from items that need `r` complete (or a record
    /// that does): SC001E at the first one. A generic record is checked on
    /// its primary: an instance its items name (`sizeof R<1>`) is mapped to
    /// the pattern (EvalNeeds::rec), and every instance's definition
    /// evaluates the same items, so a cycle through one is a cycle through
    /// all. A dependent instance (`R<M + 1>` in a generic eval fn) is not a
    /// need (EvalNeeds::rec_type): whether it closes a cycle depends on the
    /// arguments, which is C++'s to report per instance.
    priv fn _check_record(self, r: *Decl) {
        var ts: [*Type]
        var ws: [SourceRange]
        self._member_types(r, &ts, &ws)
        for var t: usize = 0; t < ts.size(); ++t {
            var seeds: [*Decl]
            var sized: [*Decl]
            self._type_items(ts[t], &seeds, &sized)
            if self._check_seeds(
                r,
                &seeds,
                ws[t],
                "this type has a value C++ computes",
            )
                || self._check_sized(r, &sized, ws[t]) {
                return
            }
        }

        // A record's value predicates are checked inside its definition
        // (InterfaceEmitter::_record_def's static_asserts), after the items
        // they name (EmitPlan::_decl_type_items): the same order problem.
        var vps: [*Expr]
        EvalUsageChecking::_value_preds(decl_requires_clause(r), &vps)
        for var i: usize = 0; i < vps.size(); ++i {
            var n = EvalNeeds(&self.tu)
            n.dispatch_expr(vps[i])
            var seeds: [*Decl]
            for var k: usize = 0; k < n.items.size(); ++k {
                seeds.push(n.items[k])
            }

            if self._check_seeds(
                r,
                &seeds,
                vps[i]->range,
                "this requires predicate is a value C++ computes",
            ) {
                return
            }
        }
    }

    /// The VALUE conjuncts of requires clause `e` (not `T impl I` / `T
    /// derives B`), as _check_requires splits them.
    priv static fn _value_preds(e: *Expr?, out: *[*Expr]) {
        if e == &null || e->is_poisoned() {
            return
        }

        var *b? = dyn_cast<Expressions::BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            EvalUsageChecking::_value_preds(b->lhs, out)
            EvalUsageChecking::_value_preds(b->rhs, out)
            return
        }

        if isa<Expressions::ConstraintExpr>(e) {
            return
        }

        out->push(e)
    }

    /// Whether items `seeds`, read at `at`, reach one that needs `r`
    /// complete (or a record that reaches `r`); reported when they do.
    priv fn _check_seeds(self,
                         r:          *Decl,
                         seeds:      *[*Decl],
                         at:         SourceRange,
                         const what: string) -> bool {
        if seeds->size() == 0 {
            return false
        }

        var cl: [*Decl]
        self._closure(seeds, &cl)
        // The first item needing r, or a record that reaches r.
        for var k: usize = 0; k < cl.size(); ++k {
            for var i = self._needs_of(cl[k]); i < self._nd.size() && self._nd[i].key == cl[k]; ++i {
                if self._nd[i].kind != EvalNeedKind::Record {
                    continue
                }

                var *need?        = self._nd[i].val
                var via:   *Decl? = null
                if need != r {
                    var seen: [*Decl]
                    seen.push(r)
                    if !self._rec_reaches_from(need, r, &seen) {
                        continue
                    }

                    via = need
                }

                self._report_cycle(r, at, cl[k], via, self._nd[i].at, what)
                return true
            }
        }

        return false
    }

    /// Whether a record the type at `at` measures (`sized`) is `r` or needs
    /// `r` complete; reported when it does. By value alone is
    /// TypeCycleCheck's.
    priv fn _check_sized(self, r: *Decl, sized: *[*Decl], at: SourceRange) -> bool {
        for var i: usize = 0; i < sized->size(); ++i {
            var *d            = (*sized)[i]
            var seen: [*Decl]
            seen.push(r)
            if d != r && !self._rec_reaches_from(d, r, &seen) {
                continue
            }

            var rn  = self.tu.decl_name(r)
            var dn  = self.tu.decl_name(d)
            var why = if (d == r) => "" else => f", and '{dn}' needs '{rn}' complete"
            var b = self.sc->diag->report(
                DiagID::SC195E,
                at.start,
                f"this type reads the size of '{dn}'{why}; inside its own definition '{rn}' is not complete yet, so no order of the declarations can compute it",
            )

            b.first(at)
            b.note(
                DiagCode(DiagID::SC195N),
                d->range.start,
                named_declared_here(dn),
            )->child_first(d->range)

            b.emit()
            return true
        }

        return false
    }

    /// _rec_reaches, with `seen` already holding the start record.
    priv fn _rec_reaches_from(self, from: *Decl?, goal: *Decl, seen: *[*Decl]) -> bool {
        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == from && from != goal {
                return false
            }
        }

        if from == goal {
            return true
        }

        seen->push(unwrap!(from))
        var es: [*Decl]
        self._rec_edges(unwrap!(from), &es)
        for var i: usize = 0; i < es.size(); ++i {
            if es[i] == goal {
                return true
            }

            if self._rec_reaches(es[i], goal, seen) {
                return true
            }
        }

        return false
    }

    priv fn _report_cycle(self,
                          r:          *Decl,
                          at:         SourceRange,
                          item:       *Decl,
                          via:        *Decl?,
                          need_at:    SourceRange,
                          const what: string) {
        var rn  = self.tu.decl_name(r)
        var inn = self.tu.decl_name(item)
        var why = f"which needs '{rn}' complete"
        if via != &null {
            why = f"which needs '{self.tu.decl_name(via)}' complete, and '{self.tu.decl_name(via)}' needs '{rn}'"
        }

        var b = self.sc->diag->report(
            DiagID::SC195E,
            at.start,
            f"{what} from '{inn}', {why}; inside its own definition '{rn}' is not complete yet, so no order of the C++ declarations can compute it",
        )

        b.first(at)
        var nn = if (via == &null) => (rn) else => self.tu.decl_name(via)
        if need_at.is_valid() {
            b.note(
                DiagCode(DiagID::SC195N),
                need_at.start,
                f"'{inn}' needs '{nn}' complete here",
            )->child_first(need_at)
        } else {
            b.note(
                DiagCode(DiagID::SC195N),
                item->range.start,
                named_declared_here(inn),
            )->child_first(item->range)
        }

        b.emit()
    }

    /// An eval binding whose value reaches itself through the eval fns and
    /// bindings it reads: no constant at all (C++ would report an
    /// initializer that is not a constant expression).
    priv fn _check_var(self, v: *Declarations::VariableDecl) {
        var n = EvalNeeds(&self.tu)
        n.dispatch_expr(v->init)
        var seeds: [*Decl]
        for var i: usize = 0; i < n.items.size(); ++i {
            seeds.push(n.items[i])
        }

        // Each item read is an edge out of `v` in the item graph, so one
        // that reaches `v` back shares its component.
        var me:  *Decl = v
        var mine       = self._scc_of(me)
        var hit        = false
        for var i: usize = 0; i < seeds.size(); ++i {
            if seeds[i] == me || self._scc_of(seeds[i]) == mine {
                hit = true
                break
            }
        }

        if !hit {
            return
        }

        var vn  = self.sc->ctx->get_spelling(v->name)
        var via = ""
        if seeds.size() > 0 {
            via = f" through '{self.tu.decl_name(seeds[0])}'"
        }

        var b = self.sc->diag->report(
            DiagID::SC196E,
            v->name.range.start,
            f"the value of 'eval {vn}' depends on itself{via}; an eval binding cannot be computed from its own value",
        )

        b.first(v->name.range)
        if v->init != &null {
            b.note(
                DiagCode(DiagID::SC196N),
                unwrap!(v->init)->range.start,
                "its initializer, which reads it back",
            )->child_first(unwrap!(v->init)->range)
        }

        b.emit()
    }
}
