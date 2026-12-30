/// --- The Kairo Project ------------------ Sema/Resolve/ChainBinding.k --- ///
///
/// Bind every chain step: `a.b`, `p->x`, `Foo::Bar`, `m::f`.
///
///   \detail
///     N binds the HEAD of a chain (an ordinary unqualified name) and hands
///     every later step through untouched, because a step's meaning depends
///     on what the previous one denotes (a type's members, a module's
///     table, a value's TYPE's members), and the value case needs
///     canonicals that only exist after T. This pass runs after T, walks
///     each chain left to right, and binds what is decidable from DECLARED
///     types.
///
///     What is decidable: any step whose left side is a type, a module, or a
///     value with a declared type (param, field, typed var, the synthesized
///     `self` receiver). That is `this->x` in C++ terms, and it is why
///     `self.x` in a method binds to the field here rather than in inference.
///
///     What is NOT: a step after a call (`f().x`), after an inferred `var`
///     (`var a = g(); a.x`), or after an overload set. Those are marked
///     NeedsInference and left with null slots: NOT poisoned, NOT
///     diagnosed. TypeInference owns them (one writer rule: it promotes
///     candidate cells and fills the rest).
///
///     A step rooted in a GENERIC PARAMETER is decided by that parameter's
///     declaration, not deferred wholesale.
///     A bounded `<T impl I>` / `<T derives B>` resolves against the bound's
///     members right here, once, at the template. An unbounded `<T>` has no
///     members at all and says so: at the template, which is the whole
///     difference from C++. Only a dependent COMPOSITE (`[T]`, an unfilled
///     `Foo<T>::Inner`) is still Dependent for M2 (hard invariant #5).
///
///   \par One error, one home
///     "no member named X", "X is a type, use ::", "'::' after a value",
///     "'.' on a pointer (use ->)", ambiguous non-function members across
///     bases, "T has no members": HERE. Unknown head: N. Bad types: T.
///     Access: AccessCheck. Whether an INSTANTIATION satisfies the bound:
///     ConformanceChecking.
///
///   Phase: RESOLVE (T stage, after TypeResolution)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_cxx_spelling,
    decl_generic_params,
    decl_has_no_instance,
    decl_name,
    decl_pattern,
    decl_spec_kind,
    ffi_hide_tags,
}
import AST::ExprFacts::strip_parens
import AST::Kind::DeclKind::DeclKind
import AST::LangItems::{
    PreambleHelper,
    WellKnownType,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BuiltinKind,
    BuiltinType,
    QUAL_CONST,
    QualifiedType,
    RecordType,
    builtin_for_token,
    canon_has_atomic,
    canon_has_const,
    canon_has_volatile,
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
    BinaryOperatorExpr,
    ClosureExpr,
    ConstraintExpr,
    OffsetOfExpr,
    ParenExpr,
    TypeOfExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::ConditionalStmt
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    VectorType,
}
import AST::VisibilityFacts::{
    same_module,
    tu_module_dir,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::closure_declares
import Sema::Check::Conformance::ConformanceChecking
import Sema::Resolve::ConversionHop::ConversionHop
import Sema::Resolve::GenericArgs::GenericArgs
import Sema::Resolve::MemberLookup::{
    MemberLookup,
    extension_file_visible,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::Resolve::NameSuggest::{
    NameSuggester,
    SuggestWant,
    import_spelling,
    insert_import_fixit,
}
import Sema::Resolve::ResolutionTrace::MemberOutcome
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::ArrayConvert::to_array_name
import Sema::Type::AtomicMethod::{
    atomic_method,
    atomic_object,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    note_no_bound,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_annotation,
    token_kind_to_readable_string,
}

/// What the LEFT side of a step denotes.
pub enum AnchorKind derives u8 {
    Module = 0,     ///< a module/TU scope: `::` steps do plain table lookup.
    Type,           ///< a type: `::` steps do member lookup (statics, nested, variants).
    Value,          ///< a value with a canonical type: `.`/`->` steps do member lookup.
    NeedsInference, ///< a value whose type is not declared.
    Dependent,      ///< rooted in a generic parameter.
    Errored,        ///< already diagnosed; stay silent.
}

pub class Anchor {
    pub var kind: AnchorKind = AnchorKind::Errored
    /// Module: every scope the base denotes. More than one when a name is
    /// bound to a module reopened across files: they are ONE namespace,
    /// so a `::` step searches all of them (Compiler/Spec/Imports.md#overlays-and-visibility).
    pub var scopes: [*DeclContext]
    pub var decl:   *Decl?         = null ///< Type: the record decl. Value: the decl (for notes).
    pub var ty:     *Type?         = null ///< Type: its record. Value: the canonical.
    /// Dependent: the instance a record named with dependent args denotes
    /// (`Rec<T>`), which `offsetof Rec<T>.f` takes its field from. `ty`
    /// stays null for the other readers of a dependent anchor.
    pub var inst: *Type? = null
    fn Anchor(self) { }
    @move fn Anchor(self, other: Self) = default
}

pub class ChainBinding derives RecursiveASTVisitor<ChainBinding> {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()
    var     ml: MemberLookup

    pub var n_bound:     usize = 0
    pub var n_cands:     usize = 0
    pub var n_inference: usize = 0
    pub var n_dependent: usize = 0
    pub var n_errored:   usize = 0

    priv var _self_imm: u32 = u32::MAX
    /// _bind_step is running for ExprTyper (bind_step), not for run().
    priv var _from_typer: bool = false
    /// The closures around the walk, innermost last.
    priv var _closures: [*ClosureExpr]
    /// The `offsetof`s around the walk, innermost last; ExprTyper pushes the
    /// one it types (enter_offsetof).
    priv var _offsetofs: [*OffsetOfExpr]

    /// Default ctor so ChainBinding can be a MEMBER of a pass that builds it
    /// in its own body (ExprTyper holds one). Leaves sc null: every entry
    /// point dereferences it, so a default-constructed binder must be
    /// assigned a real one before use.
    fn ChainBinding(self) { }

    fn ChainBinding(self, sc: *SemaContext) {
        self.sc = sc
        self.ml = MemberLookup(sc)
    }

    /// One-time setup the STEP BINDER needs, split out of run() because
    /// ExprTyper drives bind_step() directly without ever walking the program
    /// here. Idempotent: run() calls it too, and calling it twice costs an
    /// intern hit and a re-index, not correctness.
    fn prepare(self) {
        self._self_imm = self.sc->imm_table()->intern_ident_copy(
            token_kind_to_readable_string(TokenKind::KwSelf),
        )

        self.ml.index_extensions()
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::NamesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.prepare()
        self.run(tu)
    }

    /// # offsetof

    fn traverse_offset_of_expr(self, n: *OffsetOfExpr) -> *OffsetOfExpr {
        self.enter_offsetof(n)
        RecursiveASTVisitor<ChainBinding>::traverse_offset_of_expr(self, n)
        self.leave_offsetof()
        return n
    }

    fn enter_offsetof(self, n: *OffsetOfExpr) {
        self._offsetofs.push(n)
    }

    fn leave_offsetof(self) {
        self._offsetofs.pop()
    }

    /// The `offsetof` whose field path `c` is written in, or null.
    priv fn _offsetof_of(self, c: *ChainExpr) -> *OffsetOfExpr? {
        for var i: usize = self._offsetofs.size(); i > 0; --i {
            if self._offsetofs[i - 1]->on_path(c) {
                return self._offsetofs[i - 1]
            }
        }

        return &null
    }

    /// `offsetof S.f`: a `.` after a type at the head of an offsetof is the
    /// type form, and `f` is S's field as a value of S would bind it. Only
    /// a field path follows; an index (`S.a[2]`) is not supported yet.
    priv fn _offsetof_type_head(self, n: *ChainExpr, i: usize, a: Anchor) -> Anchor {
        var *st = n->steps.get(i)
        // A record named with dependent args is the type form on its instance,
        // its offset decided per instance by the backend.
        var inst: *Type? = if (a.kind == AnchorKind::Dependent && a.ty == &null) => (a.inst)
                           else => a.ty
        if (a.kind != AnchorKind::Type && a.kind != AnchorKind::Dependent)
            || st->access_kind == ChainExpr::AccessKind::ColonColon
            || inst == &null {
            return a
        }

        var *oe? = self._offsetof_of(n)
        if oe == &null || oe->head_chain() != n || oe->type_arg != &null {
            return a
        }

        // A type parameter at the head: no bound can promise a field, and
        // the body is checked once, not per instance, so there is no offset.
        if a.kind == AnchorKind::Dependent && a.ty != &null {
            if !isa_and_present<Declarations::GenericParamDecl>(a.decl) {
                return a
            }

            var *head? = n->base
            var at     = if (head != &null) => (head->range) else => n->range
            var nm     = decl_name(a.decl, self.sc->ctx)
            var b = self.sc->diag->report(
                DiagID::SC460E,
                at.start,
                f"'offsetof' needs a concrete type; '{nm}' is a type parameter",
            )

            b.first(at)
            b.note(
                unwrap!(a.decl)->range.start,
                f"'{nm}' is declared here",
            )->child_first(unwrap!(a.decl)->range)
            b.emit()
            self.sc->contained_errors += 1
            self.n_errored += 1
            oe->operand->poison()
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        if oe->operand != n {
            var b = self.sc->diag->report(
                DiagID::SC116E,
                oe->operand->range.start,
                "an index in the type form of 'offsetof' is not supported yet; take it through an object, 'offsetof p->a[2].b'",
            )

            b.first(oe->operand->range)
            b.emit()
            self.sc->contained_errors += 1
            self.n_errored += 1
            oe->operand->poison()
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        oe->type_arg   = inst
        oe->path_start = (i as u32)
        return self._value_anchor_from(a.decl, inst)
    }

    /// A step of an offsetof's field path that leaves the object: through a
    /// pointer (the type form only; the object form's `p->f` starts a new
    /// object), a nullable or an enum payload, none of which sits at one
    /// place in it. Reported, and false; true for any other step. The
    /// object form's first step reads the object as written, which is `&`'s
    /// to judge (a nullable `n->f` narrowed by `if n?` is fine).
    priv fn _offsetof_step_ok(self,
                              chain:   *ChainExpr,
                              st:      *ChainExpr::Step,
                              const a: Anchor) -> bool {
        var *oe? = self._offsetof_of(chain)
        if oe == &null {
            return true
        }

        if oe->type_arg == &null
            && oe->head_chain() == chain
            && chain->steps.size() > 0
            && chain->steps.get(0) == st {
            return true
        }

        var ak = st->access_kind
        var *t? = if (a.kind == AnchorKind::Value) => (canon_unqual(a.ty)) else => &null
        var hit: *Type? = null
        if ak == ChainExpr::AccessKind::QuestionDot || ak == ChainExpr::AccessKind::QuestionArrow {
            hit = t
        } else if t != &null && isa<NullableType>(t) {
            hit = t
        } else if t != &null && oe->type_arg != &null && isa<PointerType>(t) {
            hit = t
        } else if t != &null {
            var tu0 = TypeUtil(self.sc)
            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
                tu0.pattern_of(tu0.record_decl(t)),
            )

            if en != &null && en->is_adt {
                hit = t
            }
        }

        if hit == &null
            && !(ak == ChainExpr::AccessKind::QuestionDot
                || ak == ChainExpr::AccessKind::QuestionArrow) {
            return true
        }

        var tu   = TypeUtil(self.sc)
        var kind = if (hit != &null) => (tu.str(hit)) else => "a nullable"
        var b = self.sc->diag->report(
            DiagID::SC461E,
            st->range.start,
            f"'offsetof' cannot pass through '{kind}': it is not at a fixed place in the object",
        )

        b.first(st->range)
        if a.decl != &null {
            b.note(
                unwrap!(a.decl)->range.start,
                f"'{decl_name(a.decl, self.sc->ctx)}' is declared here",
            )->child_first(unwrap!(a.decl)->range)
        }

        b.emit()
        // contained: the chain is poisoned, and the rest of the file is still typed
        self.sc->contained_errors += 1
        self.n_errored += 1
        if st->name != &null {
            unwrap!(st->name)->poison()
        }

        chain->poison()
        return false
    }

    /// _offsetof_step_ok for a step ExprTyper binds on a value of type `cur`.
    fn offsetof_step_ok(self, chain: *ChainExpr, st: *ChainExpr::Step, cur: *Type) -> bool {
        return self._offsetof_step_ok(
            chain,
            st,
            self._value_anchor_from(&null, cur),
        )
    }

    /// # The chain

    fn traverse_chain_expr(self, n: *ChainExpr) -> *ChainExpr {
        if is_null_addr(n) {
            return n
        }

        // Base + generic args first (nested chains inside args bind too).
        var *out = RecursiveASTVisitor<ChainBinding>::traverse_chain_expr(
            self,
            n,
        )

        var a = self._anchor_of_base(n)
        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if is_null_addr(st) {
                break
            }

            if st->resolved_decl != &null { // idempotent re-run.
                a = self._anchor_after(
                    st->resolved_decl,
                    st,
                    self._through_of(a, st),
                )

                continue
            }

            var *mods? = self._module_cell_of(st)
            if mods != &null {
                var cands: [*Decl]
                for var k: usize = 0; k < unwrap!(mods)->size(); ++k {
                    cands.push(unwrap!(unwrap!(mods)->get(k)))
                }

                a = self._commit(
                    st,
                    st->name_range().start.id,
                    &cands,
                    &null,
                    &null,
                )

                continue
            }

            a = self._offsetof_type_head(n, i, a)
            a = self._bind_step(n, st, a)
        }

        if a.kind == AnchorKind::Dependent {
            n->expr_flags.set(Expr::ExprFlags::IsDependent)
            n->expr_flags.set(Expr::ExprFlags::IsInstantiationDependent)
        }

        return out
    }

    /// The cell N leaves on a `::` step's name for a module several files
    /// pin (NameResolution::_bind_qualified_head), whose entries are all
    /// modules; null for any other step.
    priv fn _module_cell_of(self, st: *ChainExpr::Step) -> *OverloadCell? {
        if st->name == &null || !unwrap!(st->name)->is_deferred() {
            return &null
        }

        var *cell? = unwrap!(st->name)->candidate_cell
        for var i: usize = 0; i < unwrap!(cell)->size(); ++i {
            if !isa_and_present<Declarations::ModuleDecl>(unwrap!(cell)->get(i)) {
                return &null
            }
        }

        return cell
    }

    /// What the base expression denotes, from N's binding + T's canonical.
    priv fn _anchor_of_base(self, n: *ChainExpr) -> Anchor {
        var a = Anchor()

        if n->base == &null {
            // `::std::x`: global root.
            a.kind = AnchorKind::Module
            a.scopes.push(unwrap!(self.sc->tu))
            return a
        }

        if unwrap!(n->base)->is_poisoned() {
            a.kind = AnchorKind::Errored
            return a
        }

        if isa_and_present<NamedIdentExpr>(n->base) {
            var *id = cast<NamedIdentExpr>(unwrap!(n->base))
            if id->is_deferred() {
                // A cell of nothing but ModuleDecls is one reopened namespace,
                // not an overload set N failed to collapse: the canonicals are
                // distinct decls but the SCOPE is the union of their tables.
                // Anything else in the cell is a real overload set.
                var *cell? = self._scope_head_cell(n, id)
                id->candidate_cell = cell
                var all_mod = unwrap!(cell)->size() > 0
                for var i: usize = 0; i < unwrap!(cell)->size(); ++i {
                    if !isa_and_present<Declarations::ModuleDecl>(unwrap!(cell)->get(i)) {
                        all_mod = false
                        break
                    }
                }

                if !all_mod {
                    a.kind = AnchorKind::NeedsInference
                    return a
                }

                a.kind = AnchorKind::Module
                // the module a miss names (R025E); null reads "the global scope"
                a.decl = NameLookup::representative(unwrap!(cell)->get(0))
                // Each candidate's whole ring, once: two reopenings of one
                // ring would otherwise contribute it twice.
                var have = llvm::DenseSet<u64>()
                for var i: usize = 0; i < unwrap!(cell)->size(); ++i {
                    NameLookup::module_scopes_once(
                        unwrap!(cell)->get(i),
                        &have,
                        &a.scopes,
                    )
                }

                return a
            }

            // A primitive head (`f128::MAX`). N leaves it unbound on purpose;
            // this is the first pass that sees the member after it. A
            // primitive declares no members, so this is the type-position
            // R024E in expression position, naming what was asked for.
            if is_annotation(id->name.kind) {
                // `i32::make()`, `void::probe()`: a static an `extend` of the
                // primitive declares (extends.mdx: an extension adds static
                // functions to any type it can extend). Only a `::` step this
                // TU can see an extension member for; anything else is the
                // R024E below.
                var *pt? = self._primitive_static_head(id, n)
                if pt != &null {
                    a.kind = AnchorKind::Type
                    a.ty   = pt
                    return a
                }

                var sp   = self.sc->ctx->get_spelling(id->name)
                var what = "a member"
                var miss = ""
                var at   = n->range
                if n->steps.size() > 0 {
                    var *st0 = n->steps.get(0)
                    if !is_null_addr(st0) && st0->name != &null {
                        miss = self.sc->ctx->get_spelling(unwrap!(st0->name)->name)
                        what = f"'{miss}'"
                        at   = unwrap!(st0->name)->range
                    }
                }

                var b = self.sc->diag->report(
                    DiagID::R024E,
                    n->range.start,
                    f"'{sp}' is a primitive type; it has no member {what}",
                )

                b.first(n->range)
                var bk = builtin_for_token(id->name.kind)
                if miss.size() > 0 && bk != BuiltinKind::COUNT {
                    var ns = NameSuggester(miss, SuggestWant::Member)
                    ns.offer_members(self.sc, &self.ml, self.sc->builtin(bk))
                    ns.emit(self.sc, &b, at)
                }

                b.emit()
                id->poison()
                n->poison()
                a.kind = AnchorKind::Errored
                return a
            }

            if !id->is_bound() { // N diagnosed.
                a.kind = AnchorKind::Errored
                return a
            }

            if id->has_arg_list() {
                return self._anchor_of_generic_head(id)
            }

            // Inside a closure that captures the binding by pointer the name
            // is a `*T`, not the declared `T`: ExprTyper types it so
            // (_capture_view) and binds the step on that pointer, as it does
            // for a binding with no declared type.
            if self._ptr_captured(id->resolved_decl) {
                a.kind = AnchorKind::NeedsInference
                a.decl = id->resolved_decl
                return a
            }

            return self._anchor_after(id->resolved_decl, &null)
        }

        // `::m::f`: the parser nests a rooted path, base is ChainExpr(::m)
        // and the outer chain holds the later steps. The inner chain bound
        // first (the RAV walks the base before this), so a module its last
        // step names anchors the rest exactly as `m::f` does. Left to
        // inference, a module head binds no step and the call gets to
        // codegen with no callee (I003E).
        var *inner? = dyn_cast_if_present<ChainExpr>(n->base)
        // The root step names one module ring (an alias or an imported module
        // is not a member of the global scope), so the representative's ring
        // is the whole anchor.
        if inner != &null && unwrap!(inner)->is_global_root() {
            var *last = unwrap!(inner)->steps.get(unwrap!(inner)->steps.size() - 1)
            if !is_null_addr(last)
                && last->resolved_decl != &null
                && isa<Declarations::ModuleDecl>(unwrap!(last->resolved_decl)) {
                return self._anchor_after(last->resolved_decl, last)
            }
        }

        // Any other base (a call, a subscript, a paren, a literal) has a
        // type only inference can name.
        a.kind = AnchorKind::NeedsInference
        return a
    }

    /// The cell a deferred head names before its first step. A module and a
    /// function under one name are no ambiguity (Compiler/Spec/Imports.md#overlay-entries):
    /// `import sqrt` beside the C `sqrt` of an unaliased `ffi "c" import`.
    /// A `::` step needs a scope and a function has none, so before `::` the
    /// name is its modules, as in a type path; a call or `.` keeps the
    /// whole cell. Narrowed only when every other candidate is a function:
    /// a module beside a type is two scopes, left to the reporting below.
    priv fn _scope_head_cell(self, n: *ChainExpr, id: *NamedIdentExpr) -> *OverloadCell? {
        var *cell? = id->candidate_cell
        if cell == &null || n->steps.size() == 0 {
            return cell
        }

        var *st0 = n->steps.get(0)
        if is_null_addr(st0) || st0->access_kind != ChainExpr::AccessKind::ColonColon {
            return cell
        }

        var nmod: usize = 0
        for var i: usize = 0; i < unwrap!(cell)->size(); ++i {
            var *d? = unwrap!(cell)->get(i)
            if isa_and_present<Declarations::ModuleDecl>(d) {
                nmod += 1
            } else if !isa_and_present<Declarations::FunctionDecl>(d) {
                return cell
            }
        }

        if nmod == 0 || nmod == unwrap!(cell)->size() {
            return cell
        }

        var *mods? = unsafe (self.sc->ctx->alloc_init_sema_cleanup<OverloadCell>() as *OverloadCell?)
        for var i: usize = 0; i < unwrap!(cell)->size(); ++i {
            var *d? = unwrap!(cell)->get(i)
            if isa_and_present<Declarations::ModuleDecl>(d) {
                unwrap!(mods)->append(unwrap!(d))
            }
        }

        return mods
    }

    /// `Box<i32>::make()` / `Stack<i32>()`: a type head with explicit args in
    /// EXPRESSION position. T resolved the arg TYPES (the RAV dispatches them);
    /// the application is GenericArgs', the rule a type position uses:
    /// defaults, named args and a pack tail included. Probed silently: X
    /// types this expression afterwards and owns any arity error, so a list
    /// that does not apply leaves the step to inference.
    priv fn _anchor_of_generic_head(self, id: *NamedIdentExpr) -> Anchor {
        return self._anchor_of_generic(
            id->resolved_decl,
            &id->generic_args,
            id->range,
        )
    }

    /// The instance a record named with explicit args denotes, as a head
    /// (`Box<i32>::make()`) or as a `::` step (`ns::Box<i32>::make()`,
    /// `cxx::std::is_same<A, B>::value`). The step form anchors the
    /// INSTANCE, not the pattern: a member only the instance has (through
    /// a base that depends on the args,
    /// `is_same<A, B> : integral_constant<bool, __is_same(A, B)>`) is not
    /// visible on the pattern and would be R025E "no member named 'value'".
    priv fn _anchor_of_generic(self,
                               d:     *Decl?,
                               gargs: *FrozenList<ChainType::GenericArg>,
                               range: SourceRange) -> Anchor {
        var a = Anchor()
        a.decl = NameLookup::representative(d)
        if decl_has_no_instance(d) {
            a.kind = AnchorKind::Errored
            return a
        }

        var ga = GenericArgs(self.sc)
        ga.report = false
        var dep     = false
        var errored = false
        var *t?     = ga.written_record(d, "", gargs, range, &dep, &errored)
        if errored {
            a.kind = AnchorKind::Errored
        } else if t == &null
            && isa_and_present<Declarations::TypeAliasDecl>(d)
            && decl_generic_params(d).size() > 0 {
            // `BB<i64>::make()` of `type <U> BB = Box<U>`: the alias's
            // anchor, as for a `::` step naming it (`m::BB<i64>::make()`).
            return self._anchor_after(d, &null)
        } else if t == &null {
            a.kind = AnchorKind::NeedsInference // not a record with params, or the list does not apply.
        } else if dep {
            a.kind = AnchorKind::Dependent
            a.inst = t
        } else {
            a.kind = AnchorKind::Type
            a.ty   = t
        }

        return a
    }

    /// The anchor a bound decl provides for the NEXT step.
    priv fn _anchor_after(self,
                          d:       *Decl?,
                          st:      *ChainExpr::Step?,
                          through: *Type? = null) -> Anchor {
        var a = Anchor()
        if d == &null {
            a.kind = AnchorKind::Errored
            return a
        }

        if d->is_poisoned() || decl_has_no_instance(d) {
            a.kind = AnchorKind::Errored
            return a
        }

        // `::Name<args>`: the instance, exactly as for a head.
        if st != &null
            && st->has_arg_list()
            && (isa<Declarations::ClassDecl>(d)
                || isa<Declarations::StructDecl>(d)
                || isa<Declarations::UnionDecl>(d)) {
            return self._anchor_of_generic(d, &st->generic_args, st->range)
        }

        match d->kind {
            case DeclKind::ModuleDecl {
                a.kind = AnchorKind::Module
                // N collapses a reopened module's cell to its canonical, so a
                // single decl arrives here, but it DENOTES every block in its
                // ring. One scope would make `Util::b` miss when `b` lives in
                // the second `module Util { }`.
                NameLookup::module_scopes(d, &a.scopes)
                a.decl = d
                return a
            } case DeclKind::ClassDecl {
                return self._type_anchor_seen(d, through)
            } case DeclKind::StructDecl {
                return self._type_anchor_seen(d, through)
            } case DeclKind::UnionDecl {
                return self._type_anchor_seen(d, through)
            } case DeclKind::InterfaceDecl {
                return self._type_anchor(d)
            } case DeclKind::EnumDecl {
                return self._type_anchor_seen(d, through)
            } case DeclKind::TypeAliasDecl {
                var *td = cast<Declarations::TypeAliasDecl>(d)
                // An associated type reached through a dependent head
                // (`T::Item` then `::make`): abstract, whatever its default.
                // Which type it is depends on the head, which the typer
                // forms (MemberTyping), and the next step binds there.
                if td->is_associated {
                    a.kind = AnchorKind::NeedsInference
                    a.decl = d
                    return a
                }

                if td->aliased == &null {
                    a.kind = AnchorKind::Errored
                    return a
                }

                var *c? = canon_unqual(unwrap!(td->aliased)->canonical)
                if c == &null {
                    a.kind = if (unwrap!(td->aliased)->is_dependent()) => (AnchorKind::Dependent)
                             else => AnchorKind::Errored
                    return a
                }

                if isa<RecordType>(c) {
                    return self._type_anchor(cast<RecordType>(c)->decl)
                }

                // Alias of a builtin/pointer/etc.: a type, but one with no
                // scope of its own. Extensions on it are still reachable.
                a.kind = AnchorKind::Type
                a.decl = d
                a.ty   = c
                return a
            } case DeclKind::ImportDecl {
                // Never a lookup answer: a plain import binds the source's
                // ModuleDecl and an ffi alias binds each header TU's own
                // module_self (ImportResolution::_resolve_ffi). A head bound
                // to the ImportDecl itself is an upstream bug with no
                // diagnostic to add here.
                a.kind = AnchorKind::Errored
                return a
            } case DeclKind::GenericParamDecl {
                // `T::Name` in expression position. Dependent, but NOT opaque:
                // the canonical is what the bound lookup keys on, so a
                // Dependent anchor carries it exactly as a Value anchor does.
                var *gp = cast<Declarations::GenericParamDecl>(d)
                // A value parameter (`<eval C: Config>`, `<T, eval C: Pair<T>>`,
                // Compiler/Spec/Eval.md#eval-classes) is a value of its type: `C.size` is Config's
                // field, as for any Config value.
                if gp->is_const_param
                    && gp->value_type != &null
                    && unwrap!(gp->value_type)->canonical != &null {
                    return self._value_anchor(d, gp->value_type)
                }

                a.kind = AnchorKind::Dependent
                a.decl = d
                if gp->owner != &null {
                    a.ty = self.sc->types->generic_param(
                        NameLookup::representative(gp->owner),
                        gp->index,
                        gp->is_pack,
                    )
                }

                return a
            } case DeclKind::ParamDecl {
                var *p = cast<Declarations::ParamDecl>(d)
                // A pack reads as its Slice<E>, not the element its type_
                // names. Over a dependent element there is no slice yet:
                // Dependent, exactly as a generic param, never Errored.
                if p->is_pack {
                    if p->type_ == &null || unwrap!(p->type_)->is_poisoned() {
                        return self._value_anchor(d, p->type_)
                    }

                    var tu   = TypeUtil(self.sc)
                    var *st? = tu.param_value_type(p)
                    if st == &null {
                        a.kind = AnchorKind::Dependent
                        a.decl = d
                        return a
                    }

                    return self._value_anchor_from(d, st)
                }

                return self._value_anchor(d, p->type_)
            } case DeclKind::VariableDecl {
                var *v = cast<Declarations::VariableDecl>(d)
                return self._value_anchor(d, v->type_)
            } case DeclKind::FieldDecl {
                var *f     = cast<Declarations::FieldDecl>(d)
                var *seen? = self._seen_through(f->type_, through)
                if seen != &null {
                    return self._value_anchor_from(d, seen)
                }

                return self._value_anchor(d, f->type_)
            } case DeclKind::EnumVariantDecl {
                // A variant is a value of its enum. The enum is the variant's
                // semantic_dc owner.
                if d->semantic_dc == &null {
                    a.kind = AnchorKind::Errored
                    return a
                }

                var *edc? = d->semantic_dc
                var *ed?  = unwrap!(edc)->owner_decl()
                if ed == &null {
                    a.kind = AnchorKind::Errored
                    return a
                }

                var args: [*Type]
                a.kind = AnchorKind::Value
                a.decl = d
                a.ty = self.sc->types->record(
                    NameLookup::representative(ed),
                    unsafe &args,
                )

                if self._generic_count(ed) > 0 {
                    a.kind = AnchorKind::Dependent
                }

                // `L<i32>::Color::Green` is an `L<i32>::Color`.
                var *tr? = if (through != &null) => (canon_unqual(through)) else => &null
                if tr != &null
                    && isa<RecordType>(tr)
                    && cast<RecordType>(tr)->outer != &null
                    && NameLookup::representative(
                        cast<RecordType>(tr)->decl,
                    ) == NameLookup::representative(ed) {
                    a.ty = tr
                }

                return a
            } case DeclKind::FunctionDecl {
                // A function value or a method: what follows is a call result.
                a.kind = AnchorKind::NeedsInference
                a.decl = d
                return a
            } case DeclKind::ExtensionDecl {
                var *e = cast<Declarations::ExtensionDecl>(d)
                if e->target == &null || unwrap!(e->target)->is_poisoned() {
                    a.kind = AnchorKind::Errored
                    return a
                }

                var *c? = canon_unqual(unwrap!(e->target)->canonical)
                if c == &null {
                    a.kind = if (unwrap!(e->target)->is_dependent()) => (AnchorKind::Dependent)
                             else => AnchorKind::Errored
                    return a
                }

                if isa<RecordType>(c) {
                    var ta = self._type_anchor(cast<RecordType>(c)->decl)
                    ta.ty = c // `extend <T> Wrap<Box<T>>`: Self is Wrap<Box<T>>, not Wrap<its own T>.
                    return ta
                }

                a.kind = AnchorKind::Type
                a.decl = d
                a.ty   = c
                return a
            } default {
                a.kind = AnchorKind::NeedsInference
                a.decl = d
                return a
            }
        }
    }

    /// _type_anchor for a member type reached through `through` (`::P` on
    /// the type anchor `L<i32>`): seen through it, `L<i32>::P` (GH#91),
    /// rather than the pattern's P.
    priv fn _type_anchor_seen(self, d: *Decl, through: *Type?) -> Anchor {
        var a = self._type_anchor(d)
        if through == &null || a.ty == &null || !a.ty->in_generic_owner() {
            return a
        }

        var *r? = canon_unqual(through)
        if r == &null || !isa<RecordType>(r) {
            return a
        }

        var ded = Deduction(self.sc, &null)
        ded.bind_from_record(r)
        var *s? = ded.substitute(a.ty)
        if s != &null {
            a.ty = s
        }

        return a
    }

    /// What a step's member is read through: the receiver's type for `.` /
    /// `->`, the type itself for `::` on a type.
    priv fn _through_of(self, const a: Anchor, st: *ChainExpr::Step?) -> *Type? {
        if st != &null
            && st->access_kind == ChainExpr::AccessKind::ColonColon
            && a.kind == AnchorKind::Type {
            return a.ty
        }

        return self._receiver_of(a, st)
    }

    priv fn _type_anchor(self, d: *Decl?) -> Anchor {
        var a       = Anchor()
        var *canon? = NameLookup::representative(d)
        a.kind = AnchorKind::Type
        a.decl = canon
        // The record with its own params as args (Self-shaped). For member
        // lookup only the decl matters; the args make Self/dependence right.
        var args: [*Type]
        var gps           = decl_generic_params(canon)
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if is_null_addr(gp) {
                continue
            }

            args.push(
                unwrap!(self.sc->types->generic_param(canon, gp->index, gp->is_pack)),
            )
        }

        a.ty = self.sc->types->record(canon, unsafe &args)
        return a
    }

    /// A field's declared type as seen through the record it was reached
    /// through: `inner: T` on a `Wrap<Box<U>>` is `Box<U>`. Null when that
    /// changes nothing (a non-dependent field, or a receiver whose args are
    /// the record's own params, as in its own body), so the caller keeps the
    /// declared-type path. Deduction is built without a Conversion:
    /// member_through only binds and substitutes, it never ranks.
    priv fn _seen_through(self, t: *Type?, through: *Type?) -> *Type? {
        if t == &null || t->is_poisoned() || t->canonical == &null || through == &null {
            return &null
        }

        if !unwrap!(t->canonical)->is_dependent() && !unwrap!(t->canonical)->in_generic_owner() {
            return &null
        }

        var *r? = canon_unqual(through)
        if !isa_and_present<RecordType>(r) {
            return &null
        }

        if cast<RecordType>(unwrap!(r))->args.size() == 0 && cast<RecordType>(unwrap!(r))->outer == &null {
            return &null
        }

        var ded = Deduction(self.sc, &null)
        var *s? = ded.member_through(r, t->canonical)
        return if (s != t->canonical) => (s) else => &null
    }

    /// A value's anchor is its declared type's canonical. No declared type,
    /// or a declared type that could not canonicalize, means inference.
    priv fn _value_anchor(self, d: *Decl, t: *Type?) -> Anchor {
        var a = Anchor()
        a.decl = d
        if t == &null {
            a.kind = AnchorKind::NeedsInference
            return a
        }

        if t->is_poisoned() {
            a.kind = AnchorKind::Errored
            return a
        }

        if t->canonical == &null {
            a.kind = if (t->is_dependent()
                         || t->is_instantiation_dependent()) => (AnchorKind::Dependent)
                     else => AnchorKind::NeedsInference
            return a
        }

        return self._value_anchor_from(d, t->canonical)
    }

    /// The same anchor built from a canonical that has no syntax node behind
    /// it: ExprTyper's case, where the left side of a step is the type of an
    /// EXPRESSION (`f().x`) and there is no declared type to read.
    priv fn _value_anchor_from(self, d: *Decl?, canonical: *Type?) -> Anchor {
        var a = Anchor()
        a.decl = d
        if canonical == &null {
            a.kind = AnchorKind::NeedsInference
            return a
        }

        a.kind = AnchorKind::Value
        a.ty   = canonical
        return a
    }

    /// # The binder, for a second caller
    ///
    /// ExprTyper reaches the steps ChainBinding had to leave alone: the ones
    /// whose left side only becomes knowable once expressions have types. It
    /// uses the SAME binder rather than a copy of it, which is the whole reason
    /// these three are public.

    /// Bind one `::`/`.` step against `a`, exactly as run() would.
    /// PRE: prepare() has been called on this instance.
    fn bind_step(self, chain: *ChainExpr, st: *ChainExpr::Step, a: Anchor) -> Anchor {
        self._from_typer = true
        var r = self._bind_step(chain, st, a)
        self._from_typer = false
        return r
    }

    /// The type whose method `st` names after a value of type `t`, an atomic or
    /// a pointer to one: its TypeUtil::atomic_view, with the methods of that
    /// name in `out`. Null when `st` names anything else.
    fn atomic_step(self, st: *ChainExpr::Step, t: *Type?, out: *[*Decl]) -> *Type? {
        var *on? = atomic_object(st, t)
        if on == &null || st->name == &null || unwrap!(st->name)->is_poisoned() {
            return &null
        }

        var imm    = self.sc->ctx->get_ident_imm(unwrap!(st->name)->name)
        var tu     = TypeUtil(self.sc)
        var *view? = tu.atomic_view(on)
        if imm == u32::MAX
            || view == &null
            || !self.ml.lookup(view, DeclName::ident(imm), out)
            || atomic_method(&tu, (*out)[0]) == PreambleHelper::None {
            return &null
        }

        return view
    }

    /// Anchor for a value of canonical type `canonical`. `d` is optional and
    /// only feeds diagnostics ("declared here").
    fn anchor_for_value(self, d: *Decl?, canonical: *Type) -> Anchor {
        return self._value_anchor_from(d, canonical)
    }

    /// Anchor for a TYPE the typer computed: a record resolves to its decl so
    /// member lookup can walk the table; anything else can still answer
    /// `T::assoc`-shaped questions from the type alone.
    fn anchor_for_type(self, t: *Type?) -> Anchor {
        if t == &null {
            var e = Anchor()
            e.kind = AnchorKind::Errored
            return e
        }

        var *u? = canon_unqual(t)
        if isa_and_present<RecordType>(u) {
            return self._type_anchor(cast<RecordType>(unwrap!(u))->decl)
        }

        var a = Anchor()
        a.kind = AnchorKind::Type
        a.ty   = t
        return a
    }

    /// # One step

    priv fn _bind_step(self, chain: *ChainExpr, st: *ChainExpr::Step, a: Anchor) -> Anchor {
        var at  = st->name_range()
        var loc = at.start.id

        // Unusable left side: record why and stop the chain.
        if a.kind == AnchorKind::Errored {
            if st->name != &null {
                unwrap!(st->name)->poison()
            }

            self._record(loc, MemberOutcome::Errored, &null, 0, &null)
            return a
        }

        if a.kind == AnchorKind::NeedsInference {
            self._record(loc, MemberOutcome::NeedsInference, &null, 0, a.decl)
            self.n_inference += 1
            return a
        }

        if !self._offsetof_step_ok(chain, st, a) {
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        if a.kind == AnchorKind::Dependent {
            return self._bind_dependent_step(st, a)
        }

        // Operator and tuple-index steps need a typed operand: inference.
        if st->is_operator() || st->is_tuple_index() {
            self._record(loc, MemberOutcome::NeedsInference, &null, 0, a.decl)
            self.n_inference += 1
            var r = Anchor()
            r.kind = AnchorKind::NeedsInference
            r.decl = a.decl
            return r
        }

        if st->name == &null {
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        var imm = self._name_imm(unwrap!(st->name)->name)
        if imm == u32::MAX {
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        var name    = DeclName::ident(imm)
        var spelled = self.sc->ctx->get_spelling(unwrap!(st->name)->name)

        var is_scope_sep = st->access_kind == ChainExpr::AccessKind::ColonColon

        /// ## `::`
        if is_scope_sep {
            if a.kind == AnchorKind::Value {
                self._err(
                    DiagID::R027E,
                    at,
                    f"'::' cannot follow a value; use '.' to access a member of '{decl_name(a.decl, self.sc->ctx)}'",
                )

                unwrap!(st->name)->poison()
                self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
                var r = Anchor()
                r.kind = AnchorKind::Errored
                return r
            }

            if a.kind == AnchorKind::Module {
                // Search every scope the anchor denotes and union the hits.
                var cands: [*Decl]
                var *frozen? = self.ml.in_scopes(
                    a.scopes,
                    name,
                    spelled,
                    &cands,
                )

                if cands.is_empty() {
                    // Nothing in the module's own table. Its pub/prot imports
                    // are part of its surface too, and they live in its
                    // OVERLAY rather than that table (Compiler/Spec/Imports.md#re-exports).
                    for var si: usize = 0; si < a.scopes.size(); ++si {
                        var *rx? = self.ml.reexport_lookup(
                            a.scopes[si],
                            spelled,
                        )

                        if rx == &null {
                            continue
                        }

                        for var i: usize = 0; i < rx->size(); ++i {
                            var *d? = rx->get(i)
                            if d == &null {
                                continue
                            }

                            var dup = false
                            for var k: usize = 0; k < cands.size(); ++k {
                                if cands[k] == d {
                                    dup = true
                                    break
                                }
                            }

                            if !dup {
                                cands.push(d)
                            }
                        }
                    }
                }

                if cands.is_empty() {
                    var mn = if (a.decl == &null) => ("the global scope")
                             else => f"module '{decl_name(a.decl, self.sc->ctx)}'"
                    self.sc->contained_errors += 1
                    self.n_errored += 1
                    var b = self.sc->diag->report(
                        DiagID::R025E,
                        at.start,
                        f"no member named '{spelled}' in {mn}",
                    )

                    b.first(at)
                    var ns = NameSuggester(spelled, SuggestWant::Member)
                    for var si: usize = 0; si < a.scopes.size(); ++si {
                        ns.offer_table(a.scopes[si], 0, self.sc->tu)
                    }

                    ns.emit(self.sc, &b, at)
                    // `std::sqrt(x)`: a number's math is its method.
                    if a.decl != &null && decl_name(a.decl, self.sc->ctx) == "std" {
                        var methods: [*Decl]
                        self.ml.lookup(
                            self.sc->builtin(BuiltinKind::F64),
                            name,
                            &methods,
                        )

                        if !methods.is_empty() {
                            b.note(
                                at.start,
                                f"'{spelled}' is a method of a number: call it on the value, as 'x.{spelled}(...)'",
                            )
                        }
                    }

                    b.emit()

                    unwrap!(st->name)->poison()
                    self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
                    var r = Anchor()
                    r.kind = AnchorKind::Errored
                    return r
                }

                // frozen is null when several scopes contributed (in_scopes)
                return self._commit(st, loc, &cands, a.decl, frozen)
            }

            // A dependent head the typer computed (`T::Item` then `::make`):
            // what its declaration promised, as `.` on a value of it reads.
            if a.ty != &null && isa_and_present<AssocType>(canon_unqual(a.ty)) {
                var dep0 = Anchor()
                dep0.kind = AnchorKind::Dependent
                dep0.decl = a.decl
                dep0.ty   = canon_unqual(a.ty)
                return self._bind_dependent_step(st, dep0)
            }

            // Type: statics, nested types, enum variants, ctors: member lookup.
            var cands: [*Decl]
            self.ml.lookup(a.ty, name, &cands)
            if cands.is_empty() {
                self._ctors_by_name(a, spelled, &cands)
            }

            if cands.is_empty() {
                var dn = decl_name(a.decl, self.sc->ctx)
                self._err_member_miss(
                    at,
                    f"no member named '{spelled}' in '{dn}'",
                    a.ty,
                    name,
                    spelled,
                    dn,
                )

                unwrap!(st->name)->poison()
                self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
                var r = Anchor()
                r.kind = AnchorKind::Errored
                return r
            }

            return self._commit(st, loc, &cands, a.decl, &null, a.ty)
        }

        /// ## `.` `->` `?.` `?->`
        if a.kind == AnchorKind::Module {
            self._err(
                DiagID::R027E,
                at,
                f"'.' cannot follow a module; use '::' to name a member of '{decl_name(a.decl, self.sc->ctx)}'",
            )

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        if a.kind == AnchorKind::Type {
            self._err(
                DiagID::R027E,
                at,
                f"'.' cannot follow a type; use '::' to name a member of '{decl_name(a.decl, self.sc->ctx)}'",
            )

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        // An atomic's own method, before any member of its T of that name, and
        // before a nullable T is tested: it reads no value here.
        var amethods: [*Decl]
        var *av?              = self.atomic_step(st, a.ty, &amethods)
        if av != &null {
            return self._commit(
                st,
                loc,
                &amethods,
                TypeUtil(self.sc).record_decl(av),
                &null,
                av,
            )
        }

        // `.` / `->` on a declared NULLABLE value: whether it reads the value
        // depends on whether the nullness analysis proves it non-null at
        // this use (Compiler/Spec/Nullables.md#narrowed-reads), which only MemberTyping knows; it binds
        // the step on the narrowed type, or reports the nullness error.
        // Left for it, as an inferred anchor is. Not when MemberTyping is
        // the caller: its anchor is already what the analysis left, and an
        // unproven nullable there is the error below ("no member in 'T?'").
        if !self._from_typer
            && (st->access_kind == ChainExpr::AccessKind::Dot
                || st->access_kind == ChainExpr::AccessKind::Arrow) {
            var *vc? = canon_unqual(self.ml.peel_ref(a.ty))
            if vc != &null && isa<NullableType>(vc) {
                // A member an `extend T?` declares is the NULLABLE's own:
                // `self` is the `T?`, so the
                // call reads no value and is legal null or not. It binds
                // here, on the nullable, before any narrowing could make it
                // a lookup in T; MemberTyping leaves such a step alone
                // (binds_nullable_member).
                var ncands: [*Decl]
                if !vc->is_dependent() && self.ml.lookup(vc, name, &ncands) {
                    return self._commit(st, loc, &ncands, &null, &null, vc)
                }

                self._record(
                    loc,
                    MemberOutcome::NeedsInference,
                    &null,
                    0,
                    a.decl,
                )

                self.n_inference += 1
                var r = Anchor()
                r.kind = AnchorKind::NeedsInference
                r.decl = a.decl
                return r
            }
        }

        // Value. Peel the separator's expected wrapper off the canonical.
        // Null means the separator does not fit the value; re-derive which
        // way only here, on the error path, so _receiver_of stays silent for
        // the idempotent re-run that shares it.
        var *ty? = self._receiver_of(a, st)
        if ty == &null {
            var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
                || st->access_kind == ChainExpr::AccessKind::QuestionArrow
            var *pre? = self._peel_maybe(self.ml.peel_ref(a.ty), st)
            // `p.copy()` copies the pointer itself: a pointer has no member
            // a `.` could otherwise name, and `p->copy()` is the pointee's.
            var pcopy: [*Decl]
            if !arrow
                && pre != &null
                && isa<PointerType>(pre)
                && self._copyable_member(st, pre, spelled, name, &pcopy) {
                return self._commit(st, loc, &pcopy, &null, &null, pre)
            }

            if arrow && !isa_and_present<PointerType>(pre) {
                self._err(
                    DiagID::R027E,
                    at,
                    "'->' requires a pointer on its left; use '.' for a value",
                )
            } else if !arrow
                && isa_and_present<PointerType>(pre)
                && self._copy_of_dependent(pre, spelled) {
                self._err(DiagID::R025E, at, self._copy_of_dependent_text(pre))
            } else if !arrow && isa_and_present<PointerType>(pre) {
                self._err(
                    DiagID::R027E,
                    at,
                    "'.' cannot be applied to a pointer; use '->'",
                )
            } else {
                var r = Anchor()
                r.kind = AnchorKind::Errored
                return r
            }

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        // A dependent RECORD still has a known decl, and MemberLookup keys on
        // the decl: `self.x` in `class <T> Foo` binds to the field today, and
        // only the NEXT anchor (the field's type) carries the dependence. A
        // dependent non-record (`T`, `*T`, `[T]`) has no scope of its own:
        // what it has is whatever its DECLARATION promised, which is the
        // dependent path's question. Hand it the PEELED type: `p->draw()` on
        // a `p: *T` asks about T, not about the pointer. A fixed array
        // (`[T; 4]`, `[i32; N]`) is no such type: its members are its slice
        // view's, bound below as a concrete array's are.
        if ty->is_dependent() && !isa<RecordType>(ty) && !self._viewable_array(ty) {
            var dep = Anchor()
            dep.kind = AnchorKind::Dependent
            dep.decl = a.decl
            dep.ty   = ty
            return self._bind_dependent_step(st, dep)
        }

        var cands: [*Decl]
        self.ml.lookup(ty, name, &cands)
        if cands.is_empty() {
            self._copyable_member(st, ty, spelled, name, &cands)
        } else if spelled == "copy" && self._all_ext_value_false(&cands, ty) {
            var lang: [*Decl]
            if self._copyable_member(st, ty, spelled, name, &lang) {
                cands = lang
            }
        }

        if cands.is_empty() && self._copy_of_dependent(ty, spelled) {
            self._err(DiagID::R025E, at, self._copy_of_dependent_text(ty))
            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        // A fixed array's member is its slice view's, through `.` and a
        // pointer's `->`, and through `?.` and a nullable pointer's `?->`:
        // ImplicitConvLowering writes the view for the plain separators,
        // CoalesceLowering in the then-arm of a `?` one.
        if cands.is_empty() && self._viewable_array(ty) && self._hop_separator(a, st, true) {
            var va = Anchor()
            if self._bind_array_view(st, loc, at, a, ty, name, spelled, &va) {
                return va
            }
        }

        if cands.is_empty() {
            // The type has no such member; one of its `@implicit op as`
            // results may (ConversionHop).
            var hop = ConversionHop::find(
                self.sc,
                &self.ml,
                ty,
                self._object_const(a, st),
                name,
            )

            if hop.any && self._hop_separator(a, st, false) {
                return self._bind_hop(st, loc, at, a, ty, spelled, &hop)
            }

            // the note's advice (test for null, then '.') fits only a `?`
            // step that guards a nullable; on any other receiver the miss
            // stays the plain R025E below
            var *recv? = self.ml.peel_ref(a.ty)
            var guards = self._maybe_step(st) && recv != &null && self._peel_maybe(recv, st) != recv
            if hop.conv != &null && !hop.ambiguous() && guards {
                self._err_hop_through_maybe(at, st, ty, spelled, &hop)
                unwrap!(st->name)->poison()
                self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
                var r = Anchor()
                r.kind = AnchorKind::Errored
                return r
            }

            // `to_arr()` is an array's initializer, not a member: the typer
            // builds it, or reports it anywhere else
            if !self._from_typer && spelled == to_array_name() && self._sequence(ty) {
                self._record(
                    loc,
                    MemberOutcome::NeedsInference,
                    &null,
                    0,
                    a.decl,
                )

                self.n_inference += 1
                var r = Anchor()
                r.kind = AnchorKind::NeedsInference
                r.decl = a.decl
                return r
            }

            var *own? = atomic_object(st, a.ty)
            var tn = self._type_name_str(if (own != &null) => (own) else => ty)
            if self._fixed_size_miss(ty, name) {
                self._err_fixed_size(at, ty, spelled, tn)
            } else {
                self._err_member_miss(
                    at,
                    f"no member named '{spelled}' in '{tn}'",
                    ty,
                    name,
                    spelled,
                    tn,
                )
            }

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        var owner: *Decl? = null
        if isa<RecordType>(ty) {
            owner = cast<RecordType>(ty)->decl
        }

        return self._commit(st, loc, &cands, owner, &null, ty)
    }

    /// `ty` is a slice, a vector or an array.
    priv fn _sequence(self, ty: *Type) -> bool {
        var tu = TypeUtil(self.sc)
        return tu.is_slice(ty) || tu.is_vector_like(ty) || tu.element_of(ty) != &null
    }

    /// The object a `.` / `->` step on `a` reads is const: `a`'s own cv,
    /// read through a C++ reference, or its pointee's after an arrow.
    priv fn _object_const(self, const a: Anchor, st: *ChainExpr::Step) -> bool {
        var *t? = a.ty
        if st->access_kind == ChainExpr::AccessKind::Arrow
            || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
            var *p? = self._peel_maybe(self.ml.peel_ref(a.ty), st)
            if p == &null || !isa<PointerType>(p) {
                return false
            }

            t = cast<PointerType>(p)->pointee
        }

        return (self.ml.object_quals(t) & QUAL_CONST) != 0
    }

    /// A conversion of the receiver is written for `x.m` and for `p->m`
    /// on a pointer; with `maybe` (a fixed array's slice view) for `x?.m`
    /// and `p?->m` on a nullable pointer as well. A conversion through a
    /// `?.` / `?->` step, and `->` through a record's `op ->`, keep the
    /// miss.
    priv fn _hop_separator(self, const a: Anchor, st: *ChainExpr::Step, maybe: bool) -> bool {
        var dot = st->access_kind == ChainExpr::AccessKind::Dot
            || maybe && st->access_kind == ChainExpr::AccessKind::QuestionDot
        if dot {
            return true
        }

        var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
            || maybe && st->access_kind == ChainExpr::AccessKind::QuestionArrow
        if !arrow {
            return false
        }

        var *p? = self._peel_maybe(self.ml.peel_ref(a.ty), st)
        return p != &null && isa<PointerType>(p)
    }

    /// `st` is a `?.` or `?->` step.
    priv fn _maybe_step(self, st: *ChainExpr::Step) -> bool {
        return st->access_kind == ChainExpr::AccessKind::QuestionDot
            || st->access_kind == ChainExpr::AccessKind::QuestionArrow
    }

    /// R025E for `spelled`, a member of what `ty` converts to (`hop`),
    /// named through a `?.` / `?->` step, which applies no conversion: the
    /// note points at the conversion and says how to reach the member.
    priv fn _err_hop_through_maybe(self,
                                   at:            SourceRange,
                                   st:            *ChainExpr::Step,
                                   ty:            *Type,
                                   const spelled: string,
                                   hop:           *ConversionHop) {
        self.sc->contained_errors += 1
        self.n_errored += 1
        var tu = TypeUtil(self.sc)
        var tn = self._type_name_str(ty)
        var sep = if (st->access_kind == ChainExpr::AccessKind::QuestionArrow) => ("?->")
                  else => "?."
        var pl = if (st->access_kind == ChainExpr::AccessKind::QuestionArrow) => ("->") else => "."
        var b = self.sc->diag->report(
            DiagID::R025E,
            at.start,
            f"no member named '{spelled}' in '{tn}'",
        )

        b.first(at)
        b.note(
            unwrap!(hop->conv)->range.start,
            f"'{tu.str(hop->target)}' has '{spelled}', and '{tn}' converts to it here, but '{sep}' applies no conversion; test for null first and use '{pl}'",
        )

        b.emit()
    }

    /// Binds `st`, a name `ty` lacks, to the member `hop` found on a
    /// conversion's result, and records the conversion on the step. Which
    /// conversion depends on the receiver's constness, which only the
    /// typer's anchor carries for every receiver: the declared-type walk
    /// leaves the step for it, as it leaves a nullable's.
    priv fn _bind_hop(self,
                      st:            *ChainExpr::Step,
                      loc:           u32,
                      at:            SourceRange,
                      const a:       Anchor,
                      ty:            *Type,
                      const spelled: string,
                      hop:           *ConversionHop) -> Anchor {
        if !self._from_typer {
            self._record(loc, MemberOutcome::NeedsInference, &null, 0, a.decl)
            self.n_inference += 1
            var r = Anchor()
            r.kind = AnchorKind::NeedsInference
            r.decl = a.decl
            return r
        }

        var tu = TypeUtil(self.sc)
        var tn = self._type_name_str(ty)
        if hop->ambiguous() || hop->conv == &null {
            self.sc->contained_errors += 1
            self.n_errored += 1
            if hop->ambiguous() {
                var b = self.sc->diag->report(
                    DiagID::R028E,
                    at.start,
                    f"'{spelled}' is ambiguous on '{tu.str(ty)}': it is no member of '{tn}', and its implicit conversions to '{tu.str(hop->target)}' and to '{tu.str(hop->other_target)}' both have one",
                )

                b.first(at)
                b.note(
                    unwrap!(hop->conv)->range.start,
                    f"through this conversion it is a member of '{tu.str(hop->target)}'",
                )

                b.note(
                    unwrap!(hop->other)->range.start,
                    f"through this conversion it is a member of '{tu.str(hop->other_target)}'",
                )

                b.note(f"convert the receiver with 'as' to say which is meant")

                b.emit()
            } else {
                var b = self.sc->diag->report(
                    DiagID::R025E,
                    at.start,
                    f"no member named '{spelled}' in '{tn}'",
                )

                b.first(at)
                b.note(
                    unwrap!(hop->blocked)->range.start,
                    f"'{tu.str(hop->blocked_target)}' has '{spelled}', and this conversion to it takes 'self': it does not apply to a const '{tu.str(ty)}'",
                )

                b.emit()
            }

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        st->hop_conv = hop->conv
        st->hop_type = hop->target
        var owner: *Decl? = null
        if isa_and_present<RecordType>(hop->target) {
            owner = cast<RecordType>(unwrap!(hop->target))->decl
        }

        return self._commit(st, loc, &hop->members, owner, &null, hop->target)
    }

    /// `ty` is a fixed array whose members are its slice view's
    /// (_bind_array_view, TypeUtil::viewable_array).
    priv fn _viewable_array(self, ty: *Type) -> bool {
        return TypeUtil(self.sc).viewable_array(ty) != &null
    }

    /// `st` names a member the fixed array `ty` does not declare: it is a
    /// member of the array's slice view (Compiler/Spec/MemberLookup.md#fixed-arrays).
    /// `a.m(args)` means `a[0..].m(args)`: the view is built over the
    /// array's own storage, and a const array, or one reached through a
    /// const path, is viewed as `[const T;]`, which declares no mutating
    /// member. The step records the view in hop_type with no hop_conv, and
    /// ImplicitConvLowering writes the view around the receiver. Which view
    /// depends on the object's const, which only the typer's anchor
    /// carries, so the declared-type walk leaves a member either view
    /// declares to the typer, as _bind_hop leaves a conversion's. True with
    /// the next anchor in `out` when either view declares the name; false
    /// leaves the miss to the caller.
    priv fn _bind_array_view(self,
                             st:            *ChainExpr::Step,
                             loc:           u32,
                             at:            SourceRange,
                             const a:       Anchor,
                             ty:            *Type,
                             name:          DeclName,
                             const spelled: string,
                             out:           *Anchor) -> bool {
        var tu     = TypeUtil(self.sc)
        var *arr?  = canon_unqual(ty)
        var *open? = tu.array_view(arr)
        var *view? = open
        if self._object_const(a, st) {
            view = tu.array_view(self.sc->types->qualified(arr, QUAL_CONST))
        }

        var cands: [*Decl]
        if view != &null {
            self.ml.lookup(view, name, &cands)
        }

        // Declared by the mutable view only: the member mutates, and this
        // array is const.
        var mutates = false
        if cands.is_empty() && open != &null && open != view {
            var probe: [*Decl]
            mutates = self.ml.lookup(open, name, &probe)
        }

        // Neither view declares it: the caller's miss (a conversion's
        // member, the fixed-size error, or none).
        if cands.is_empty() && !mutates {
            return false
        }

        if !self._from_typer {
            self._record(loc, MemberOutcome::NeedsInference, &null, 0, a.decl)
            self.n_inference += 1
            out->kind = AnchorKind::NeedsInference
            out->decl = a.decl
            return true
        }

        if !cands.is_empty() {
            st->hop_type = view
            var owner: *Decl? = null
            if isa_and_present<RecordType>(view) {
                owner = cast<RecordType>(unwrap!(view))->decl
            }

            *out = self._commit(st, loc, &cands, owner, &null, view)
            return true
        }

        var tn = self._type_name_str(ty)
        var vs = tu.str(view)
        self._err_member_miss(
            at,
            f"no member named '{spelled}' in a const '{tn}': it is viewed as '{vs}', which has none",
            view,
            name,
            spelled,
            vs,
        )

        unwrap!(st->name)->poison()
        self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
        out->kind = AnchorKind::Errored
        return true
    }

    /// R025E for `spelled`, a member `[T]` declares and the fixed array
    /// `ty` (`tn`) does not: one that changes or reads the length's
    /// storage, which an array has no room for.
    priv fn _err_fixed_size(self,
                            at:            SourceRange,
                            ty:            *Type,
                            const spelled: string,
                            const tn:      string) {
        self.sc->contained_errors += 1
        self.n_errored += 1
        var tu = TypeUtil(self.sc)
        var vt = tu.str(
            tu.vector_of(canon_unqual(tu.element_of(canon_unqual(ty)))),
        )

        var b = self.sc->diag->report(
            DiagID::R025E,
            at.start,
            f"no member named '{spelled}' in '{tn}': an array has a fixed size",
        )

        b.first(at)
        b.note(
            f"'{spelled}' is a member of the vector '{vt}', whose length can change; declare a vector to grow or shrink it",
        )

        b.emit()
    }

    /// `name` is a member of `[T]`, the vector of the fixed array `ty`'s
    /// element, and not of the array's slice view `[T;]`: one that changes
    /// the length, which an array cannot.
    priv fn _fixed_size_miss(self, ty: *Type, name: DeclName) -> bool {
        if !self._viewable_array(ty) {
            return false
        }

        var tu             = TypeUtil(self.sc)
        var *arr?          = canon_unqual(ty)
        var *vec?          = tu.vector_of(canon_unqual(tu.element_of(arr)))
        var *view?         = tu.array_view(arr)
        var probe: [*Decl]
        if vec == &null || view == &null || self.ml.lookup(view, name, &probe) {
            return false
        }

        return self.ml.lookup(vec, name, &probe)
    }

    /// The record a `.`/`->`/`?.`/`?->` step actually reads from: `a`'s
    /// canonical with a C++ reference, the `?` of a maybe-separator and the
    /// pointer of an arrow peeled off. Null unless `a` is a Value anchor,
    /// and null when the separator does not fit (an arrow on a non-pointer,
    /// a dot on a pointer); _bind_step diagnoses those. Shared with the
    /// idempotent re-run in traverse_chain_expr so the receiver a field is
    /// read through cannot differ between the first bind and the re-run.
    priv fn _receiver_of(self, const a: Anchor, st: *ChainExpr::Step?) -> *Type? {
        if a.kind != AnchorKind::Value || st == &null {
            return &null
        }

        if st->access_kind == ChainExpr::AccessKind::ColonColon {
            return &null
        }

        // A C++ reference first, before any separator rule: it is transparent
        // to `.` and `->` alike, and `vector&` must answer as `vector`.
        var *ty? = self._peel_maybe(self.ml.peel_ref(a.ty), st)
        if ty == &null {
            return &null
        }

        var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
            || st->access_kind == ChainExpr::AccessKind::QuestionArrow
        if arrow {
            // A record's `op ->` (a C++ iterator's, a smart pointer's): the
            // member is read from what it points to. Null when it has none.
            if !isa<PointerType>(ty) {
                return self.ml.peel_ref(
                    Substitution(self.sc).arrow_target(
                        self.sc->types->qualified(
                            self.ml.peel_ref(a.ty),
                            self.ml.object_quals(a.ty),
                        ),
                        &self.ml,
                    ),
                )
            }

            return self.ml.peel_ref(cast<PointerType>(ty)->pointee)
        }

        if isa<PointerType>(ty) {
            return &null
        }

        return ty
    }

    /// Every one of `cands` is a member of a block whose value predicate is
    /// false for `ty`, so `ty` has none of them.
    priv fn _all_ext_value_false(self, cands: *[*Decl], ty: *Type?) -> bool {
        var cc = ConformanceChecking(self.sc)
        for var i: usize = 0; i < cands->size(); ++i {
            if !cc.ext_value_false(
                dyn_cast<Declarations::FunctionDecl>((*cands)[i]),
                ty,
            ) {
                return false
            }
        }

        return true
    }

    /// `x.copy()` where `ty`, the type of `x`, has no member `copy`: the
    /// Copyable lang item's requirement goes in `out`, which a COPY type
    /// meets through its copy constructor. Bound for every concrete type;
    /// whether `ty` is COPY is ConformanceChecking's to say at the call
    /// (_check_copy_call), once the lifecycle facts are known, and its error
    /// names what the type lacks. Not for a dependent type, whose category
    /// is its instance's: a bounded parameter reads `copy` off its bound.
    /// Not through `?.`, which ExtensionLowering takes no requirement call
    /// through. Nothing without the lang item.
    priv fn _copyable_member(self,
                             st:            *ChainExpr::Step,
                             ty:            *Type?,
                             const spelled: string,
                             name:          DeclName,
                             out:           *[*Decl]) -> bool {
        if spelled != "copy"
            || ty == &null
            || ty->is_dependent()
            || ty->is_instantiation_dependent() {
            return false
        }

        if st->access_kind != ChainExpr::AccessKind::Dot
            && st->access_kind != ChainExpr::AccessKind::Arrow {
            return false
        }

        var *cd? = self.sc->well_known->get(WellKnownType::Copyable)
        if cd == &null || !isa<Declarations::InterfaceDecl>(cd) {
            return false
        }

        var *tc? = canon_unqual(ty)
        if tc != &null
            && isa<RecordType>(tc)
            && isa_and_present<Declarations::InterfaceDecl>(
                cast<RecordType>(tc)->decl,
            ) {
            return false
        }

        var empty: [*Type]
        return self.ml.lookup(
            self.sc->types->record(
                NameLookup::representative(cd),
                unsafe &empty,
            ),
            name,
            out,
        )
    }

    /// `.copy()` on a `ty` that depends on a type parameter and has no
    /// member `copy`, with the Copyable lang item declared: the one miss
    /// _copyable_member leaves, which has its own message.
    priv fn _copy_of_dependent(self, ty: *Type?, const spelled: string) -> bool {
        return spelled == "copy"
            && ty != &null
            && (ty->is_dependent() || ty->is_instantiation_dependent())
            && self.sc->well_known->get(WellKnownType::Copyable) != &null
    }

    priv fn _copy_of_dependent_text(self, ty: *Type?) -> string {
        var tn = TypeUtil(self.sc).str(ty)
        return f"no member named 'copy' in '{tn}': '.copy()' through a copy constructor is not available on a type that depends on a type parameter; write 'copy(x)', whose bound each instance checks"
    }

    /// `st` is bound to the Copyable lang item's `copy`: on a bounded
    /// parameter through its bound, on any other type by _copyable_member.
    /// CallTyping asks: `p.copy()` on a pointer has the pointer as `Self`.
    fn binds_lang_copy(self, st: *ChainExpr::Step?) -> bool {
        if st == &null || st->resolved_decl == &null || unwrap!(st->resolved_decl)->semantic_dc == &null {
            return false
        }

        var *cd? = self.sc->well_known->get(WellKnownType::Copyable)
        if cd == &null {
            return false
        }

        var *owner? = (unwrap!(unwrap!(st->resolved_decl)->semantic_dc))->owner_decl()
        return owner != &null && NameLookup::representative(owner) == NameLookup::representative(cd)
    }

    /// `st` is bound to a member an `extend T?` declares: a member of the
    /// nullable itself, so a `.` on it reads no value. MemberTyping
    /// asks before it narrows a nullable receiver or reports it unchecked.
    fn binds_nullable_member(self, st: *ChainExpr::Step?) -> bool {
        if st == &null {
            return false
        }

        var *d? = st->resolved_decl
        if d == &null && st->candidate_cell != &null && unwrap!(st->candidate_cell)->size() > 0 {
            d = unwrap!(st->candidate_cell)->get(0)
        }

        if d == &null
            || d->semantic_dc == &null
            || unwrap!(d->semantic_dc)->dc_kind != DeclContextKind::Extension {
            return false
        }

        var *x? = dyn_cast_if_present<Declarations::ExtensionDecl>(
            unwrap!(d->semantic_dc)->owner_decl(),
        )

        return x != &null
            && x->target != &null
            && unwrap!(x->target)->canonical != &null
            && isa_and_present<NullableType>(canon_unqual(unwrap!(x->target)->canonical))
    }

    /// MemberTyping's question before it reads nullable receiver `cur` at
    /// `st`: is the step a member of `extend T?`? A step this binder left
    /// unbound (a field path, `h.n.f()`) is bound here first, on the
    /// nullable, when such an extension declares the name.
    fn nullable_member_step(self, chain: *ChainExpr, st: *ChainExpr::Step?, cur: *Type?) -> bool {
        if st == &null || cur == &null {
            return false
        }

        if st->resolved_decl != &null || st->candidate_cell != &null {
            return self.binds_nullable_member(st)
        }

        if st->name == &null
            || unwrap!(st->name)->is_poisoned()
            || st->is_operator()
            || st->is_tuple_index() {
            return false
        }

        var *vc? = canon_unqual(self.ml.peel_ref(cur))
        var imm  = self._name_imm(unwrap!(st->name)->name)
        if vc == &null || !isa<NullableType>(vc) || vc->is_dependent() || imm == u32::MAX {
            return false
        }

        var probe: [*Decl]
        if !self.ml.lookup(vc, DeclName::ident(imm), &probe) {
            return false
        }

        self.bind_step(chain, st, self.anchor_for_value(&null, vc))
        return self.binds_nullable_member(st)
    }

    /// `?.`/`?->` peel the nullable they guard. `T?` may have been lowered to
    /// `Null<T>` (lang item), so that spelling peels too. `?.` on a
    /// non-nullable proceeds as-is here; MemberTyping reports it (SC001E,
    /// Compiler/Spec/Nullables.md#safe-access).
    priv fn _peel_maybe(self, t: *Type?, st: *ChainExpr::Step) -> *Type? {
        if !self._maybe_step(st) || t == &null {
            return t
        }

        if isa<NullableType>(t) {
            return cast<NullableType>(t)->inner
        }

        if isa<RecordType>(t) {
            var *rt         = cast<RecordType>(t)
            var *null_decl? = self.sc->well_known->get(WellKnownType::Null)

            if null_decl != &null && rt->decl == null_decl && rt->args.size() == 1 {
                return rt->args[0]
            }
        }

        return t
    }

    /// Write the step's slots from a candidate set and produce the next anchor.
    ///
    ///   one decl            -> resolved_decl
    ///   all functions       -> candidate_cell (the frozen cell if they all came
    ///                          from one; a sema-owned merged cell otherwise)
    ///   mixed / >1 non-fn   -> ambiguous: two distinct entities under one
    ///                          name reached through different bases.
    priv fn _commit(self,
                    st:      *ChainExpr::Step,
                    loc:     u32,
                    cands:   *[*Decl],
                    owner:   *Decl?,
                    frozen:  *OverloadCell?,
                    through: *Type? = null) -> Anchor {
        // C++ tag hiding between header decls (`struct timezone` beside
        // `extern long timezone`): an aliased ffi import unions every
        // closure header's scope, so the two can meet in one step. The set
        // shrinks, so the frozen cell no longer is it.
        var *exact? = frozen
        if ffi_hide_tags(cands) {
            exact = &null
        }

        var n = cands->size()
        if n == 1 {
            var *d? = NameLookup::representative((*cands)[0])
            st->resolved_decl = d
            self._record(loc, MemberOutcome::Bound, d, 1, self._home_of(d))
            self.n_bound += 1
            return self._anchor_after(d, st, through)
        }

        var all_fn         = true
        var nonfn:  *Decl? = null
        var nonfn2: *Decl? = null
        for var i: usize = 0; i < n; ++i {
            var *d = (*cands)[i]
            if !isa<Declarations::FunctionDecl>(d) {
                all_fn = false
                if nonfn == &null {
                    nonfn = d
                } else if nonfn2 == &null {
                    nonfn2 = d
                }
            }
        }

        if !all_fn {
            // A redecl chain (fwd + def) collapses to one entity; only distinct
            // entities are ambiguous.
            var sole:    *Decl? = null
            var distinct        = false
            for var i: usize = 0; i < n; ++i {
                var *r? = NameLookup::representative((*cands)[i])
                if sole == &null {
                    sole = r
                    continue
                }

                if sole != r {
                    distinct = true
                    break
                }
            }

            if !distinct {
                st->resolved_decl = sole
                self._record(
                    loc,
                    MemberOutcome::Bound,
                    sole,
                    1,
                    self._home_of(sole),
                )

                self.n_bound += 1
                return self._anchor_after(sole, st, through)
            }

            // Distinct ModuleDecls are one namespace reopened across TUs
            // (libc++ opens `std` in dozens of headers, each its own decl),
            // not an ambiguity: the anchor is the union of their scopes, as
            // _anchor_of_base does for a head and TypeResolve for `::` in a
            // type. Without it `cxx::std::vector<i32>()` was R028E while the
            // same path as a type resolved.
            var all_mod = true
            for var i: usize = 0; i < n; ++i {
                if !isa<Declarations::ModuleDecl>((*cands)[i]) {
                    all_mod = false
                    break
                }
            }

            if all_mod {
                var *md? = NameLookup::representative((*cands)[0])
                st->resolved_decl = md
                self._record(
                    loc,
                    MemberOutcome::Bound,
                    md,
                    1,
                    self._home_of(md),
                )

                self.n_bound += 1
                var ma = Anchor()
                ma.kind = AnchorKind::Module
                ma.decl = md
                var have = llvm::DenseSet<u64>()
                for var i: usize = 0; i < n; ++i {
                    NameLookup::module_scopes_once(
                        (*cands)[i],
                        &have,
                        &ma.scopes,
                    )
                }

                return ma
            }

            var nm = self.sc->ctx->get_spelling(unwrap!(st->name)->name)
            var b = self.sc->diag->report(
                DiagID::R028E,
                unwrap!(st->name)->range.start,
                f"'{nm}' is ambiguous: it names more than one member reachable from here",
            )

            // Each note names the scope that declares its candidate: two
            // bases holding a member of one name are the common case.
            b.first(unwrap!(st->name)->range)
            var tu = TypeUtil(self.sc)
            for var i: usize = 0; i < n; ++i {
                var *d   = (*cands)[i]
                var msg  = "candidate declared here"
                var *dc? = d->semantic_dc
                if dc != &null && dc->is_type_scope() && dc->dc_owner != &null {
                    msg = f"candidate declared here, in '{tu.decl_name(dc->dc_owner)}'"
                }

                b.note(DiagCode(DiagID::R028N), d->range.start, msg)->child_first(
                    d->range,
                )
            }

            b.emit()
            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, n, owner)
            self.n_errored += 1
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        // Overload set. Reuse the frozen cell when it is exactly the set;
        // otherwise union into a sema-owned cell (dies with sema_alloc).
        var cell: *OverloadCell? = null
        if exact != &null && exact->size() == n {
            cell = exact
        } else {
            cell = unsafe (self.sc->ctx->alloc_init_sema_cleanup<OverloadCell>() as *OverloadCell?)
            for var i: usize = 0; i < n; ++i {
                unwrap!(cell)->append((*cands)[i])
            }
        }

        st->candidate_cell = cell
        self._record(loc, MemberOutcome::Candidates, &null, n, owner)
        self.n_cands += 1
        var r = Anchor()
        r.kind = AnchorKind::NeedsInference
        r.decl = owner
        return r
    }

    /// # The dependent regimes
    ///
    /// A step whose left side is a generic parameter has THREE possible
    /// answers, and which one applies is a property of the parameter's
    /// DECLARATION, not of the step:
    ///
    ///   `<T: type>`            duck: defer everything to instantiation, the
    ///                          C++ rule. No diagnostic here, ever.
    ///   `<T impl I>` /         bounded: the parameter's members are exactly
    ///   `<T derives B>`        the bound's members. Resolved NOW, at the
    ///                          template, once, not once per instantiation.
    ///   `<T>`                  opaque: no bound, so no members. `x.anything`
    ///                          is an error AT THE TEMPLATE, which is the whole
    ///                          difference from C++.
    ///
    /// Everything below is the middle case doing real work; the other two are
    /// one branch each.

    /// What a generic parameter's declaration lets a body see.
    class ParamBounds {
        pub var duck:       bool                             = false ///< `: type`: defer everything.
        pub var interfaces: [*Decl?] ///< `impl I` bounds.
        pub var bases:      [*Decl] ///< `derives B` bounds.
        pub var param:      *Declarations::GenericParamDecl? = null
        fn ParamBounds(self) { }
    }

    /// The declaring GenericParamDecl behind a canonical, or null when the
    /// canonical is not a bare parameter (`*T`, `[T]`: no declaration to ask).
    priv fn _param_of(self, t: *Type?) -> *Declarations::GenericParamDecl? {
        if t == &null || !isa<GenericParamType>(t) {
            return &null
        }

        var *g = cast<GenericParamType>(t)
        if g->owner == &null {
            return &null
        }

        var gps = decl_generic_params(g->owner)
        if (g->param_index as usize) >= gps.size() {
            return &null
        }

        return gps[g->param_index as usize]
    }

    /// The bounds `gp`'s declaration promised. The requires clause is the
    /// SINGLE source of truth for conformance: RequiresDesugar hoisted every
    /// inline `impl`/`derives` into it and cleared the inline lists, and
    /// ConstraintExtraction filed the partition in sc->bounds. Only the kind
    /// bound stays on the parameter, because it describes the slot rather
    /// than conjoining a constraint.
    priv fn _bounds_of(self,
                       gp:    *Declarations::GenericParamDecl?,
                       owner: *Decl?) -> Self::ParamBounds {
        var b = Self::ParamBounds()
        if gp == &null {
            return b
        }

        b.param = gp
        b.duck  = gp->kind_bound == Declarations::GenericParamKindBound::Duck

        var it = self.sc->bounds.find((if (owner != null) => (unwrap!(owner) as usize) else => (0 as usize)) as u64)
        if it != self.sc->bounds.end() {
            var *_set = &it->second
            for var i: usize = 0; i < _set->impl_constraints.size(); ++i {
                var *c = _set->impl_constraints[i]
                if !self._constraint_names(c, gp) {
                    continue
                }

                var *d? = self._record_decl_of(c->rhs)
                if d != &null {
                    b.interfaces.push(d)
                }
            }

            for var i: usize = 0; i < _set->derives_constraints.size(); ++i {
                var *c = _set->derives_constraints[i]
                if !self._constraint_names(c, gp) {
                    continue
                }

                var *d? = self._record_decl_of(c->rhs)
                if d != &null {
                    b.bases.push(d)
                }
            }
        }

        // The clauses in force for the body (TypeUtil::body_clauses): a
        // member's `requires gp impl I` on its record's gp, among others.
        for var i: usize = 0; i < self.sc->clause_bounds.size(); ++i {
            var *c = self.sc->clause_bounds[i]
            if !self._clause_on(c, gp) {
                continue
            }

            var *d? = self._record_decl_of(c->rhs)
            if d != &null {
                b.interfaces.push(d)
            }
        }

        return b
    }

    /// A member's `requires P impl I` (P a parameter of its record) holds
    /// wherever the member exists: C++ drops the member from an instance
    /// that does not meet it (Speller::member_requires), so its body sees
    /// I's members on P, as a taken `eval if P impl I` branch does. The
    /// typer's binder reads the same clauses, set around the body it types.
    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        var tu    = TypeUtil(self.sc)
        var saved = tu.enter_body(n)
        var *out = RecursiveASTVisitor<ChainBinding>::traverse_function_decl(
            self,
            n,
        )

        tu.leave_body(saved)
        return out
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        self._closures.push(n)
        var *out = RecursiveASTVisitor<ChainBinding>::traverse_closure_expr(
            self,
            n,
        )

        self._closures.pop()
        return out
    }

    /// A closure between this use and `d`'s own declaration captures `d` by
    /// pointer (`|*x|`, `|const *x|`, `|*|`); an inner closure that copies
    /// an outer one's pointer capture holds the pointer too. `self` under
    /// `|*|` keeps its receiver type (ExprTyper::_capture_view).
    priv fn _ptr_captured(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var i = self._closures.size()
        while i > 0 {
            i = i - 1
            var *c = self._closures[i]
            if closure_declares(c, d) {
                return false
            }

            for var k: usize = 0; k < c->captures.size(); ++k {
                var *cap = c->captures.get(k)
                if !cap->by_ptr {
                    continue
                }

                if cap->name != &null {
                    if unwrap!(cap->name)->resolved_decl == d {
                        return true
                    }

                    continue
                }

                if !(isa<Declarations::ParamDecl>(d) && cast<Declarations::ParamDecl>(d)->is_self) {
                    return true
                }
            }
        }

        return false
    }

    fn traverse_conditional_stmt(self, n: *ConditionalStmt) -> *ConditionalStmt {
        if is_null_addr(n) || !n->is_eval {
            return RecursiveASTVisitor<ChainBinding>::traverse_conditional_stmt(
                self,
                n,
            )
        }

        if self.dyn()->walkup_conditional_stmt(n) == false {
            return n
        }

        if !is_null_addr(n->cond) {
            n->cond = unwrap!(self.dyn()->dispatch_expr(n->cond))
        }

        // `eval if typeof T == U` over a generic parameter: which
        // branch runs is known per instance only, and the unselected ones
        // are not checked (eval.md "Type-based branching"), so no branch
        // reports here; C++ checks the one each instance takes.
        var dep  = self._typeof_param(n->cond)
        var tu   = TypeUtil(self.sc)
        var mark = tu.enter_branch(n->cond)
        if dep {
            self.sc->diag->push_suppress()
        }

        n->then_ = self.dyn()->traverse_block(n->then_)
        if dep {
            self.sc->diag->pop_suppress()
        }

        tu.leave_branch(mark)

        var sup_else = dep && n->else_ != &null && !isa_and_present<ConditionalStmt>(n->else_)
        if sup_else {
            self.sc->diag->push_suppress()
        }

        if n->else_ != &null {
            n->else_ = self.dyn()->dispatch_stmt(n->else_)
        }

        if sup_else {
            self.sc->diag->pop_suppress()
        }

        return n
    }

    /// `e0` holds `typeof P` with P a generic parameter.
    priv fn _typeof_param(self, e0: *Expr) -> bool {
        var *e? = strip_parens(e0)

        if e == &null {
            return false
        }

        var *t? = dyn_cast<TypeOfExpr>(e)
        if t != &null {
            var *o? = strip_parens(t->operand)

            var *id? = dyn_cast_if_present<NamedIdentExpr>(o)
            return id != &null
                && id->resolved_decl != &null
                && isa_and_present<Declarations::GenericParamDecl>(
                    id->resolved_decl,
                )
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            return self._typeof_param(b->lhs) || self._typeof_param(b->rhs)
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            return self._typeof_param(u->operand)
        }

        return false
    }

    /// Whether conjunct `c` constrains `gp`. The lhs is an ordinary
    /// identifier N bound like any other, so this is a pointer compare and not
    /// a name compare: `fn <T> f() requires T impl I` inside `class <T> C`
    /// constrains the FUNCTION's T, and the two T are different entities.
    priv fn _constraint_names(self,
                              c:  *ConstraintExpr?,
                              gp: *Declarations::GenericParamDecl) -> bool {
        if c == &null || is_null_addr(c->lhs) {
            return false
        }

        var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
        if id == &null {
            return false
        }

        return id->resolved_decl == gp
    }

    /// Whether clause conjunct `c` constrains `gp`: the same declaration,
    /// or the same slot of the same owner seen through a redeclaration.
    priv fn _clause_on(self, c: *ConstraintExpr?, gp: *Declarations::GenericParamDecl?) -> bool {
        if c == &null || c->is_derives() || is_null_addr(c->lhs) || gp == &null {
            return false
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(c->lhs))
        if id == &null {
            return false
        }

        var *g? = dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )

        if g == &null {
            return false
        }

        if g == gp {
            return true
        }

        return g->index == gp->index
            && g->owner != &null
            && gp->owner != &null
            && NameLookup::representative(g->owner) == NameLookup::representative(
                gp->owner,
            )
    }

    /// The record decl of canonical `c0`, or null.
    priv fn _record_decl_of_canon(self, c0: *Type) -> *Decl? {
        var *c? = canon_unqual(c0)
        if c == &null || !isa<RecordType>(c) {
            return &null
        }

        return NameLookup::representative(cast<RecordType>(c)->decl)
    }

    /// The record decl a bound's written type names, or null if it names none
    /// (a builtin, a pointer: nothing with members to offer).
    priv fn _record_decl_of(self, t: *Type?) -> *Decl? {
        if t == &null || t->canonical == &null {
            return &null
        }

        var *c? = canon_unqual(t->canonical)
        if !isa_and_present<RecordType>(c) {
            return &null
        }

        return NameLookup::representative(cast<RecordType>(unwrap!(c))->decl)
    }

    /// One step whose left side is dependent.
    priv fn _bind_dependent_step(self, st: *ChainExpr::Step, a: Anchor) -> Anchor {
        var at  = st->name_range()
        var loc = at.start.id

        var *gp? = self._param_of(a.ty)
        var b    = Self::ParamBounds()
        var *assoc? = if (a.ty != &null) => (dyn_cast_if_present<AssocType>(
                          canon_unqual(a.ty),
                      ))
                      else => &null
        if gp == &null && assoc != &null {
            // `x.show()` on `x: T::Item`, and `T::Item::make()`: the
            // associated type's own bounds (`type Item impl Display`) are
            // its members, as a parameter's are, read through what it was
            // reached by (Substitution::bound_ifaces): the same lookup,
            // `.` or `::`, at any depth.
            var bis = Substitution(self.sc).bound_ifaces(unwrap!(a.ty))
            for var i: usize = 0; i < bis.size(); ++i {
                var *bd? = self._record_decl_of_canon(bis[i])
                if bd != &null {
                    b.interfaces.push(bd)
                }
            }

            if b.interfaces.size() == 0 {
                var ts    = TypeUtil(self.sc).str(a.ty)
                var what0 = "this member"
                if st->name != &null {
                    what0 = f"'{self.sc->ctx->get_spelling(unwrap!(st->name)->name)}'"
                }

                var d0 = self.sc->diag->report(
                    DiagID::R051E,
                    at.start,
                    f"'{ts}' has no members, so {what0} cannot be resolved",
                )

                d0.first(at)
                if assoc->assoc != &null && unwrap!(assoc->assoc)->range.is_valid() {
                    d0.note(
                        DiagCode(DiagID::R051N),
                        unwrap!(assoc->assoc)->range.start,
                        "the associated type is declared with no bound; add 'impl <Interface>' to give it members",
                    )->child_first(unwrap!(assoc->assoc)->range)
                }

                d0.emit()
                if st->name != &null {
                    unwrap!(st->name)->poison()
                }

                self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
                self.n_errored += 1
                var r0 = Anchor()
                r0.kind = AnchorKind::Errored
                return r0
            }

            return self._bind_through_bounds(
                st,
                a,
                &b,
                TypeUtil(self.sc).str(a.ty),
                at,
                loc,
            )
        }

        if gp == &null {
            // A dependent COMPOSITE (`[T]`, an unfilled `Foo<T>::Inner`, or a
            // parameter whose declarer T never stamped): no single declaration
            // to read a promise off. Undecidable before M2.
            self._record(loc, MemberOutcome::Dependent, &null, 0, a.decl)
            self.n_dependent += 1
            return a
        }

        var *owner? = cast<GenericParamType>(unwrap!(a.ty))->owner
        b = self._bounds_of(gp, owner)

        // `: type` is the C++ regime. Not a hole we failed to fill: a hole the
        // author asked for.
        if b.duck {
            self._note_duck_use(gp, at)
            self._record(loc, MemberOutcome::Dependent, &null, 0, a.decl)
            self.n_dependent += 1
            return a
        }

        var pname = decl_name(gp, self.sc->ctx)
        if b.interfaces.size() == 0 && b.bases.size() == 0 {
            var what = "this member"
            if st->name != &null {
                what = f"'{self.sc->ctx->get_spelling(unwrap!(st->name)->name)}'"
            }

            var d = self.sc->diag->report(
                DiagID::R051E,
                at.start,
                f"'{pname}' has no members, so {what} cannot be resolved",
            )

            d.first(at)
            note_no_bound(
                self.sc,
                &d,
                gp,
                "; add 'impl <Interface>' to give it members",
            )

            d.emit()
            if st->name != &null {
                unwrap!(st->name)->poison()
            }

            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            self.n_errored += 1
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        return self._bind_through_bounds(st, a, &b, pname, at, loc)
    }

    /// `gp` is a base of the class that declares it (`class <A derives
    /// Base> Hooked derives A`).
    priv fn _is_own_base(self, gp: *Declarations::GenericParamDecl?) -> bool {
        if gp == &null || gp->owner == &null {
            return false
        }

        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(gp->owner)
        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *g? = dyn_cast_if_present<GenericParamType>(
                canon_unqual(e->base->canonical),
            )

            if g != &null && g->param_index == gp->index && !g->is_pack {
                return true
            }
        }

        return false
    }

    /// The member `st` names among bounds `b` (a parameter's, or an
    /// associated type's own), `pname` spelling what they bound.
    priv fn _bind_through_bounds(self,
                                 st:          *ChainExpr::Step,
                                 const a:     Anchor,
                                 b:           *Self::ParamBounds,
                                 const pname: string,
                                 at:          SourceRange,
                                 loc:         u32) -> Anchor {
        // An operator or a tuple index through a bound needs the operand's
        // TYPE, which is the typer's to supply, not this pass's.
        if st->is_operator() || st->is_tuple_index() || st->name == &null {
            self._record(loc, MemberOutcome::NeedsInference, &null, 0, a.decl)
            self.n_inference += 1
            var r = Anchor()
            r.kind = AnchorKind::NeedsInference
            r.decl = a.decl
            return r
        }

        var imm = self._name_imm(unwrap!(st->name)->name)
        if imm == u32::MAX {
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        var name            = DeclName::ident(imm)
        var spelled         = self.sc->ctx->get_spelling(unwrap!(st->name)->name)
        var cands:  [*Decl]
        var empty:  [*Type]
        for var i: usize = 0; i < b->interfaces.size(); ++i {
            self.ml.lookup(
                self.sc->types->record(b->interfaces[i], unsafe &empty),
                name,
                &cands,
            )
        }

        for var i: usize = 0; i < b->bases.size(); ++i {
            self.ml.lookup(
                self.sc->types->record(b->bases[i], unsafe &empty),
                name,
                &cands,
            )
        }

        // `T::Name` names the bounds' statics and nested types only: static
        // fns, static fields/vars, and type members, from interface and base
        // bounds alike. An instance member reached by `::` is the wrong
        // separator, not a missing name, and says so.
        //
        // A parameter its own class derives is a base there, and a base's
        // instance member is named through it as through any base:
        // `A::begin(self)` in `class <A derives Base> Hooked derives A`.
        if st->access_kind == ChainExpr::AccessKind::ColonColon && !self._is_own_base(b->param) {
            var inst: *Decl?  = null
            var keep: [*Decl]
            for var i: usize = 0; i < cands.size(); ++i {
                if self._is_scope_member(cands[i]) {
                    keep.push(cands[i])
                } else if inst == &null {
                    inst = cands[i]
                }
            }

            if keep.is_empty() && inst != &null {
                self._err(
                    DiagID::R027E,
                    at,
                    f"'{spelled}' is an instance member of the bounds of '{pname}'; use '.' on a value of '{pname}'",
                )

                unwrap!(st->name)->poison()
                self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
                var r = Anchor()
                r.kind = AnchorKind::Errored
                return r
            }

            cands = keep
        }

        // `A::A(self, ...)` in a class deriving its parameter A: the bound
        // promises no constructor, so the base is built by its default one.
        if st->access_kind == ChainExpr::AccessKind::ColonColon
            && spelled == pname
            && self._is_own_base(b->param) {
            self._err(
                DiagID::SC351E,
                at,
                f"a base initializer for the type-parameter base '{pname}' is not supported yet: its bound promises no constructor, so the base is built by its default constructor",
            )

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        if cands.is_empty() {
            self._err_contained(
                DiagID::R025E,
                at,
                f"no member named '{spelled}' in the bounds of '{pname}'",
            )

            unwrap!(st->name)->poison()
            self._record(loc, MemberOutcome::Errored, &null, 0, a.decl)
            var r = Anchor()
            r.kind = AnchorKind::Errored
            return r
        }

        // _commit binds it like any other member, and the anchor it hands back
        // is already right: an interface method yields NeedsInference (a call
        // result), a base field yields that field's declared type.
        return self._commit(st, loc, &cands, self._bound_owner(b), &null)
    }

    /// Whether `d` is reachable through `::`: a static fn, a static field or
    /// variable, or a nested type. Mirrors NameResolution's static/instance
    /// split (a FunctionDecl that is not a method is static).
    priv fn _is_scope_member(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var *f? = dyn_cast<Declarations::FieldDecl>(d)
        if f != &null {
            return f->is_static()
        }

        var *v? = dyn_cast<Declarations::VariableDecl>(d)
        if v != &null {
            return v->is_static()
        }

        var *fn_? = dyn_cast<Declarations::FunctionDecl>(d)
        if fn_ != &null {
            return !fn_->is_method()
        }

        return isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::EnumDecl>(d)
            || isa<Declarations::InterfaceDecl>(d)
            || isa<Declarations::TypeAliasDecl>(d)
    }

    /// The decl a bound-resolved member is REPORTED against: the sole bound
    /// when there is one, nothing when several could have answered (naming
    /// one of them would be a guess).
    priv fn _bound_owner(self, b: *Self::ParamBounds) -> *Decl? {
        if b->interfaces.size() == 1 && b->bases.size() == 0 {
            return b->interfaces[0]
        }

        if b->bases.size() == 1 && b->interfaces.size() == 0 {
            return b->bases[0]
        }

        return &null
    }

    /// # helpers

    /// The decl that OWNS `d`'s scope: the type a member was declared in,
    /// which is what a reader wants to see, not the type it was reached
    /// through.
    priv fn _home_of(self, d: *Decl?) -> *Decl? {
        if d == &null || d->semantic_dc == &null {
            return &null
        }

        var *owner? = (unwrap!(d->semantic_dc))->owner_decl()
        if isa_and_present<Declarations::ExtensionDecl>(owner) {
            // An ExtensionDecl has no name of its own, so reporting it says
            // "[member of ]". The home a reader means is the type extended.
            var *e = cast<Declarations::ExtensionDecl>(unwrap!(owner))
            if e->target != &null && unwrap!(e->target)->canonical != &null {
                var *c? = canon_unqual(unwrap!(e->target)->canonical)
                if isa_and_present<RecordType>(c) {
                    return cast<RecordType>(unwrap!(c))->decl
                }
            }
        }

        return owner
    }

    /// The first member step through `: type` parameter `gp`. Its presence
    /// is what tells FlagGates that deleting the bound would turn this body
    /// into an R051E (an opaque `T` has no members), so the fix-it is off.
    priv fn _note_duck_use(self, gp: *Declarations::GenericParamDecl, at: SourceRange) {
        for var i: usize = 0; i < self.sc->duck_member_params.size(); ++i {
            if self.sc->duck_member_params[i] == gp {
                return
            }
        }

        self.sc->duck_member_params.push(gp)
        self.sc->duck_member_at.push(at)
    }

    priv fn _record(self, loc: u32, o: MemberOutcome, d: *Decl?, ncand: usize, owner: *Decl?) {
        self.sc->trace.member_result(loc, o, d, ncand, owner)
    }

    priv fn _err(self, id: DiagID, at: SourceRange, const msg: string) {
        self.sc->diag->report(id, at.start, msg.copy()).first(at)->emit()
        self.n_errored += 1
    }

    /// _err for a miss whose step name the caller then poisons: every use of
    /// it is silent downstream, so the damage is fenced off and the stage gate
    /// (Sema::_hard_stop) must not stop the TU. Stopping hid every later,
    /// independent miss (`make().dump()` after a `t.dump()`) because
    /// call-result steps only bind in the expression typer.
    priv fn _err_contained(self, id: DiagID, at: SourceRange, const msg: string) {
        self.sc->contained_errors += 1
        self._err(id, at, msg)
    }

    /// R025E for a member lookup miss on `ty`. When an `extend` of the type
    /// in a file this TU does not import declares the name, the miss is the
    /// extension-visibility rule (MemberLookup::extension_visible), so say
    /// which file and offer the import.
    priv fn _err_member_miss(self,
                             at:            SourceRange,
                             const msg:     string,
                             ty:            *Type?,
                             name:          DeclName,
                             const spelled: string,
                             const tn:      string) {
        self.sc->contained_errors += 1
        self.n_errored += 1
        var b = self.sc->diag->report(DiagID::R025E, at.start, msg.copy())
        b.first(at)
        // A type with no body has no members: the miss is that, not a typo.
        var tyu   = TypeUtil(self.sc)
        var *rec? = tyu.record_decl(ty)
        self.sc->note_no_body(&b, rec, tyu.str(canon_unqual(ty)))
        self._note_primary_member(&b, ty, name, spelled)
        var e: *Declarations::ExtensionDecl? = null
        if ty != &null {
            e = self.ml.hidden_extension(ty, name)
        }

        var *sm = self.sc->ctx->sm
        // A conditional extension this file does import: what is missing is
        // not an import of the extension but a declaration of what it asks
        // for, which only this file's own imports can add.
        if e != &null
            && !is_null_addr(sm)
            && e->gate != &null
            && extension_file_visible(
                self.sc,
                e,
                sm->get_fid(e->range.start) as u32,
            ) {
            var need = ""
            for var i: usize = 0; i < unwrap!(e->gate)->paths.size(); ++i {
                if i > 0 {
                    need += "', '"
                }

                need += unwrap!(e->gate)->paths[i]
            }

            b.note(
                e->range.start,
                f"an extension of '{tn}' declares '{spelled}' only in a file that declares '{need}'; this file does not",
            )

            b.emit()
            return
        }

        if e == &null {
            var ns = NameSuggester(spelled, SuggestWant::Member)
            ns.offer_members(self.sc, &self.ml, ty)
            ns.emit(self.sc, &b, at)
        }

        if e != &null && !is_null_addr(sm) {
            var epath = Path(sm->get_filename(e->range.start))
            var file  = epath.filename()
            b.note(
                e->range.start,
                f"an extension of '{tn}' in '{file}' declares '{spelled}'; import it to use it",
            )

            // A file of another module is offered only through what that
            // module exports (imports.mdx, Re-export Pattern: its module.k's
            // `pub import`s): the module itself when they reach the file,
            // nothing when they do not, since the file is then an
            // implementation detail of the module.
            var efid  = sm->get_fid(e->range.start) as u32
            var *etu? = self.sc->tu_of_fid(efid)
            var *tu?  = self.sc->tu
            var emod  = tu_module_dir(etu)
            if emod.size() > 0 && tu != &null && !same_module(etu, tu) {
                var mname = Path(emod).filename()
                var mfile = emod.copy() + "/module.k"
                if self.sc->imports_reach(
                    sm->find_fid(Path(mfile)) as u32,
                    efid,
                    true,
                ) {
                    var mp = import_spelling(
                        self.sc,
                        Path(sm->get_filename(at.start)),
                        Path(emod + ".k"),
                    )

                    if mp.size() > 0 {
                        insert_import_fixit(self.sc, &b, tu, f"import {mp}")
                    } else {
                        b.note(
                            f"module '{mname}' exports '{file}'; import the module to use it",
                        )
                    }
                } else {
                    b.note(
                        f"'{file}' is not exported by module '{mname}': its module.k does not `pub import` it",
                    )
                }
            } else {
                var mp = import_spelling(
                    self.sc,
                    Path(sm->get_filename(at.start)),
                    epath,
                )

                if mp.size() > 0 && tu != &null {
                    insert_import_fixit(self.sc, &b, tu, f"import {mp}")
                }
            }
        }

        b.emit()
    }

    /// The miss of `name` on `ty` is a specialization's: its members are
    /// the specialization's own, and the primary (or, for an explicit
    /// specialization, a generic extension of it) declares `name`. Says so,
    /// at the member and at the specialization: a `View<const T>` that
    /// declares only the read members is how a type takes its mutators away
    /// from a const element, and "no member" alone reads as a typo.
    priv fn _note_primary_member(self,
                                 b:             *DiagBuilder,
                                 ty:            *Type?,
                                 name:          DeclName,
                                 const spelled: string) {
        var *u? = canon_unqual(ty)
        if u == &null || !isa<RecordType>(u) {
            return
        }

        var *body? = self.sc->record_body(u)
        var *prim? = decl_pattern(cast<RecordType>(u)->decl)
        if body == &null || prim == &null || body == prim {
            return
        }

        var sk = decl_spec_kind(body)
        if sk != Declarations::SpecKind::Partial && sk != Declarations::SpecKind::Explicit {
            return
        }

        var *cell? = self.ml.in_scope(
            NameLookup::context_of(prim),
            name,
            spelled,
        )

        if cell == &null || cell->size() == 0 || cell->get(0) == &null {
            // not the primary's own member: maybe a generic extension's
            self.ml.note_unapplied_extension(b, ty, name, spelled)
            return
        }

        var ts = TypeUtil(self.sc).str(u)
        b->note(
            unwrap!(cell->get(0))->range.start,
            f"'{spelled}' is a member of the primary declaration, which '{ts}' is not an instance of",
        )

        b->note(
            body->range.start,
            f"'{ts}' is an instance of this specialization, which does not declare '{spelled}'",
        )
    }

    priv fn _name_imm(self, tok: Token) -> u32 {
        var im = self.sc->ctx->get_ident_imm(tok)
        if im != u32::MAX {
            return im
        }

        // Unwrapped: a `self` passed as a macro argument reaches here as a
        // TkMacroExpand token, and matching only the raw kind left it
        // unbound (the I003E invariant error for `check!(self.x, ...)`).
        if self.sc->ctx->unwrap_token(tok).kind == TokenKind::KwSelf {
            return self._self_imm
        }

        return u32::MAX
    }

    priv fn _generic_count(self, d: *Decl) -> usize {
        return decl_generic_params(d).size()
    }

    /// Spelled with the decl's OWN context: a name reached through an import
    /// is interned in the source file's imm table, not this TU's.
    /// `Animal::Animal`: a record's constructors, named by the record's own
    /// name after `::` (classes-inheritance.md: `Animal::Animal(self, name)`
    /// initializes a base). They live under DeclName::ctor(), never under
    /// the identifier, so member lookup cannot find them; only the record's
    /// OWN table is read: a constructor is not inherited. Whether the call
    /// is one Kairo allows (a base, from a derived constructor's first
    /// statements) is BaseInitCheck's question, not name binding's.
    priv fn _ctors_by_name(self, const a: Anchor, const spelled: string, @inout out: [*Decl]) {
        if a.decl == &null || !isa<Declarations::ClassDecl>(a.decl) || a.ty == &null {
            return
        }

        if spelled != decl_name(a.decl, self.sc->ctx) {
            return
        }

        var *body? = self.sc->record_body(a.ty)
        if body == &null {
            body = decl_pattern(a.decl)
        }

        var *dc? = NameLookup::context_of(body)
        if dc == &null {
            return
        }

        var cell = self.sc->lookup.in_context(dc, DeclName::ctor())
        if !cell.found() {
            return
        }

        for var i: usize = 0; i < unwrap!(cell.cell)->size(); ++i {
            var *d? = unwrap!(cell.cell)->get(i)
            if d != &null && isa<Declarations::FunctionDecl>(d) {
                out.push(d)
            }
        }
    }

    /// The builtin type `id` names when `n`'s first step is a `::` to a
    /// member an extension of it declares, visible here; null otherwise.
    priv fn _primitive_static_head(self, id: *NamedIdentExpr, n: *ChainExpr) -> *Type? {
        if n->steps.size() == 0 {
            return &null
        }

        var *st0 = n->steps.get(0)
        if is_null_addr(st0)
            || st0->name == &null
            || st0->access_kind != ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var bk = builtin_for_token(id->name.kind)
        if bk == BuiltinKind::COUNT {
            return &null
        }

        var *bt? = self.sc->builtin(bk)
        var imm  = self._name_imm(unwrap!(st0->name)->name)
        if bt == &null || imm == u32::MAX {
            return &null
        }

        var cands: [*Decl]
        self.ml.lookup(bt, DeclName::ident(imm), &cands)
        return if (cands.is_empty()) => (&null) else => bt
    }

    /// Diagnostic spelling of a canonical. Kept minimal on purpose: the
    /// TypePrinter is the real renderer and this must not grow into a second
    /// one.
    priv fn _type_name_str(self, t: *Type?) -> string {
        if t == &null {
            return "<type>"
        }

        if isa<BuiltinType>(t) {
            return cast<BuiltinType>(t)->spelling()
        }

        if isa<RecordType>(t) {
            var al = TypeUtil(self.sc).imported_alias(t)
            if !al.is_empty() {
                return al
            }

            // A clang-backed record is named the way the C++ header spells it
            // (`basic<int>`, `ns::Foo`); its bare Kairo name drops the template
            // arguments and the namespace, which is what the user needs to
            // tell two receivers apart.
            var cxx = decl_cxx_spelling(cast<RecordType>(t)->decl)
            if cxx.size() > 0 {
                return if cxx.starts_with("::") => cxx[2..].copy() else => cxx
            }

            return decl_name(cast<RecordType>(t)->decl, self.sc->ctx)
        }

        if isa<PointerType>(t) {
            return f"*{self._type_name_str(cast<PointerType>(t)->pointee)}"
        }

        if isa<NullableType>(t) {
            var *inner = cast<NullableType>(t)->inner
            if isa<NullableType>(inner) { // `T??` is the operator.
                return f"({self._type_name_str(inner)})?"
            }

            return f"{self._type_name_str(inner)}?"
        }

        if isa<CXXLValueRefType>(t) {
            var *lr = cast<CXXLValueRefType>(t)
            return f"{self._type_name_str(lr->referee)}&"
        }

        if isa<QualifiedType>(t) {
            var *q = cast<QualifiedType>(t)
            var s  = if (canon_has_const(t)) => ("const ") else => ""
            if canon_has_volatile(t) {
                s += "volatile "
            }

            if canon_has_atomic(t) {
                s += "atomic "
            }

            return s + self._type_name_str(q->inner)
        }

        if isa<CXXRValueRefType>(t) {
            return f"{self._type_name_str(cast<CXXRValueRefType>(t)->referee)}&&"
        }

        if isa<VectorType>(t) {
            return f"[{self._type_name_str(cast<VectorType>(t)->element)}]"
        }

        if TypeUtil(self.sc).is_tuple(t) {
            return "a tuple"
        }

        if isa<MapType>(t) {
            return "a map"
        }

        if isa<SetType>(t) {
            return "a set"
        }

        if isa<FunctionPointerType>(t) {
            return "a function pointer"
        }

        // No spelling of its own here: the Sema printer names every type, and
        // "this type" hides exactly what the user needs to see.
        return TypeUtil(self.sc).str(t)
    }
}
