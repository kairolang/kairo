/// --- The Kairo Project --------------------- Sema/Check/FeatureGate.k --- ///
///
/// Reports constructs that type-check but have no lowering yet,
/// as one error each: "<construct> is not yet supported" (SC116E).
///
///   \detail
///     A lowering pass has no diagnostics of its own: by the time it runs,
///     every rejection has been made, and what it cannot render it ICEs on.
///     That is right for an invariant and wrong for a feature that is
///     unfinished, because lowering also runs under
///     --type-check-only and a well-typed program then aborts the compiler.
///     This pass is where "unfinished" is said to the user. An error here
///     stops the schedule before the lowerings, so the ICE in the lowering
///     stays an invariant: reaching it means this gate has a hole.
///
///     Gated:
///       - `for x in e` where X classified `e` as Vector, Set, Map or
///         String (RangedForStmt::iter_kind). IterLowering renders the
///         other kinds.
///       - `label!` / `jump!` in user code: EmitIR renders them (they are the
///         lowerings' labels and gotos), but nothing yet proves a user jump
///         crosses no initialization, which C++ rejects and Kairo must
///         report first.
///       - a non-generic ADT enum one of whose lifecycle facts is Unknown (a
///         payload that is an instance of a generic record reads its
///         pattern's facts until they are computed per instance):
///         EnumLayoutLowering picks its special members from those facts.
///         Reported at the enum, with a note at the payload field that left
///         the fact open.
///       - an initializer on an eval array-typed field.
///         FieldInitLowering turns every other one into a C++ default member
///         initializer (or, for a static or eval field, the initializer of
///         its out-of-line definition), an array's one thunk per leaf
///         element; an eval field's constexpr definition is written after a
///         single consteval thunk, so an eval array keeps its initializer
///         and codegen would ICE on it.
///       - a generic record's field default that reads another field.
///         InitCheck reports it (SC116E too): it is the pass that walks what
///         a default reads.
///       - `var {a, b} = s`, destructuring a struct by field name.
///         TupleLowering renders the positional form only; a struct's
///         reaching EmitIR is its ICE.
///       - an attribute applied to an expression (`@align(16) x`,
///         AttributedExpr): it parses, but no attribute has an expression
///         meaning yet. X leaves the node and its operand untyped. The
///         exception is the allocation attributes (`@create`, `@free`,
///         ...), which AllocSugarDesugar rewrote to alloc.k calls before
///         N; one left here matches no overload (`@create x`, `@create
///         T(args).m`, `@alloc(size: 8)`), and is reported as that misuse
///         (SC364E for the operand, SC365E for the arguments), not as a
///         feature to come. `@set_scoped_allocator` there is a misplaced
///         attribute (SC143E): it applies to a function or a block.
///       - an `eval for` directly in a module or class body
///         (EvalBlockDecl::stmt): it parses, but nothing unrolls it there.
///         (An `eval if` there is folded away by EvalIfFolding.)
///       - a requirement called through the interface itself (`p->m()`
///         with `p: *Iface`, virtual interface dispatch): ExtensionLowering
///         renders requirement calls through a dependent Self only.
///       - a generic closure, `fn <T>(x: T) -> T { ... }`, in any form but
///         the initializer of a local `var` or `const` called through its
///         name, with unbounded type parameters, in a function that is not
///         generic (_generic_closure): X types it there alone, and each call
///         names its instance of the C++ generic lambda EmitIR writes.
///       - a `fn`, class, struct, union or enum declared in a body that
///         names a generic parameter of a declaration around it (the
///         function's `T`, or its class's). Codegen emits a local
///         declaration at namespace scope (Speller::is_hoisted_local),
///         where that parameter is not in scope; it would have to become a
///         template over it, and every use in the body pass it. One that
///         names no outer parameter (generic in its own right or not)
///         is emitted, in a generic function as anywhere else.
///       - an `extend` in a body: nothing emits one there.
///       - a `spawn e` or `thread e` expression: no async lowering exists, and
///         EmitIR ICEs on both. (A `thread` variable is thread-local storage,
///         a declaration, and is compiled.)
///
///       - a context binding (`x as var r { }`), a
///         `test` block, an `ffi` block in a function body: nothing lowers
///         or emits them. (A pack expansion over a pattern, `Box<T>...`, is
///         refused where T resolves it, through PackChecking::expansion_ok.)
///
///       - `for x in e` where only the instance can type `e` (a duck call
///         in a `: type` body): nothing picks its iteration protocol.
///
///     Otherwise reads the same guard IterLowering does: a poisoned or
///     untyped iterable is already diagnosed, and is not reported.
///
///     A gate is removed together with the lowering it guards.
///
///   Phase: CHECKS (last; needs X's iter_kind)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ----------------------------------------------------------------- ///

import AST::DeclFacts::{
    decl_generic_params,
    decl_is_instance,
    decl_name_tok,
    eval_assert_of,
    is_global_storage,
}
import AST::ExprFacts::{
    called_generic_closure,
    construction_of,
    expr_instance_typed,
    generic_closure_of,
    runtime_array_of,
    runtime_size_base,
}
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::RecordType
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    EvalBlockDecl,
    ExtensionDecl,
    FFIBlockDecl,
    FieldDecl,
    FunctionDecl,
    GenericParamDecl,
    GenericParamKindBound,
    InterfaceDecl,
    ParamDecl,
    StorageClass,
    StructDecl,
    TestDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    AnonInitializerExpr,
    AttributedExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    ListLiteralExpr,
    NamedInitializerExpr,
    SizeOfExpr,
    SpawnExpr,
    SubscriptExpr,
    ThreadExpr,
    TypeCastExpr,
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
    ConditionalStmt,
    ContextBindingStmt,
    DeclStmt,
    DestructureKind,
    DestructuringDeclStmt,
    EvalBlockStmt,
    IterKind,
    JumpIntrinsicStmt,
    LabelIntrinsicStmt,
    RangedForStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    GenericParamType,
    NullableType,
    PointerType,
    TypeExpr,
}
import AST::RuntimeShape::{
    ShapeClass,
    runtime_field_count,
    shape_class,
    shape_class_name,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::CallConv::call_conv_of_attr
import Sema::Check::ClassLifecycle::{
    lifecycle_of,
    lifecycle_open,
}
import Sema::Check::ScopedAllocator::ScopedAllocatorCheck
import Sema::Expand::AllocAttrTable::{
    ALLOC_KW_IN,
    AllocAttr,
    AllocAttrTable,
    AllocAttrUse,
    AllocMismatch,
    AllocNode,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::Spelling::edit_distance
import Token::Token::Token

/// The first generic parameter `local` names that belongs to a declaration
/// AROUND it, not to `local` or to anything declared in it. Types (a
/// written `T`, `*T`, `Box<T>`: every node the walk reaches, by its
/// canonical) and value parameters (a bare `N`) both count.
pub class OuterGenericScan derives RecursiveASTVisitor<OuterGenericScan> {
    pub var local: *Decl?             = null
    pub var hit:   *GenericParamDecl? = null

    fn OuterGenericScan(self) { }

    /// `owner` is `local` itself or declared somewhere inside it.
    priv fn _inside(self, owner: *Decl?) -> bool {
        var *d? = owner
        while d != &null {
            if d == self.local {
                return true
            }

            var *dc? = d->semantic_dc
            if dc == &null {
                return false
            }

            d = dc->dc_owner
        }

        return false
    }

    priv fn _check(self, gp: *GenericParamDecl?) {
        if gp == &null || self.hit != &null {
            return
        }

        if self._inside(gp->owner) {
            return
        }

        self.hit = gp
    }

    fn visit_type(self, t: *Type) -> bool {
        if is_null_addr(t) || self.hit != &null {
            return true
        }

        var *c? = if (t->canonical != &null) => (t->canonical) else => t
        var *g? = dyn_cast_if_present<GenericParamType>(c)
        if g == &null || g->owner == &null {
            return true
        }

        var ps = decl_generic_params(g->owner)
        var i  = (g->param_index as usize)
        if i < ps.size() {
            self._check(ps[i])
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if !is_null_addr(n) && n->resolved_decl != &null {
            self._check(dyn_cast_if_present<GenericParamDecl>(n->resolved_decl))
        }

        return true
    }
}

pub class FeatureGateCheck derives RecursiveASTVisitor<FeatureGateCheck> {
    pub var sc: *SemaContext
    /// Inside an interface's own declaration: its requirements' signatures
    /// name the interface as `Self`, the conformer.
    priv var _in_iface: u32 = 0
    /// The `[x; n]` a runtime-array local, or an array local of a length
    /// only the instance knows, is built from: lowered.
    priv var _rta_fill: *ListLiteralExpr? = null
    /// Inside a function that may run at compile time.
    priv var _in_eval: bool = false
    /// Inside a generic value argument or an array length, which
    /// TypeResolution computes: nothing types or emits a literal there.
    priv var _in_value: u32 = 0
    /// The closures around the walk, innermost last, and how many of them
    /// are generic.
    priv var _closures:   [*ClosureExpr]
    priv var _generic_in: u32            = 0
    /// Each generic closure a local holds (generic_closure_of), that local,
    /// and the closure around the local's declaration (null: none),
    /// parallel. A use of the local is a call through its name, in that
    /// closure: one inside another closure would capture the generic lambda.
    priv var _gc_held:  [*ClosureExpr]
    priv var _gc_vars:  [*Decl]
    priv var _gc_homes: [*ClosureExpr?]
    /// The callee names of calls through such a local, until visited.
    priv var _gc_callees: [*NamedIdentExpr]

    fn FeatureGateCheck(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// `[x; n]` builds a fixed array or a slice with a constant count, a
    /// vector with any, a runtime array local with a run-time one, and an
    /// array local whose own length is the count (_fills_local); not a lane
    /// vector (whose literal the lane emitter spells element by element),
    /// and a run-time count into anything else needs the length check
    /// that throws.
    fn visit_list_literal_expr(self, n: *ListLiteralExpr) -> bool {
        if n->repeat_count == &null
            || n->is_poisoned()
            || n == self._rta_fill
            || self._in_value > 0 {
            return true
        }

        var *c?  = canon_unqual(n->type_)
        var lane = c != &null && c->kind == TypeKind::LaneVectorType
        if c != &null && !lane && (n->repeat_known || TypeUtil(self.sc).is_vector_like(c)) {
            return true
        }

        self.sc->diag->report(
            DiagID::SC116E,
            n->range.start,
            if (lane) => ("the repeat literal '[x; n]' as a lane vector is not yet supported")
            else => "the repeat literal '[x; n]' is not yet supported",
        ).first(n->range)->emit()
        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        if n->iterable == &null {
            return true
        }

        if self._instance_typed_iterable(n) {
            var *it = unwrap!(n->iterable)
            var b = self.sc->diag->report(
                DiagID::SC116E,
                it->range.start,
                "a loop over a value only the instance can type is not yet supported",
            )

            b.first(it->range)
            b.note(
                it->range.start,
                "declare a local of the iterable's type ('var xs: *[T] = ...') and loop over it",
            )

            b.emit()
            return true
        }

        if unwrap!(n->iterable)->is_poisoned() || unwrap!(n->iterable)->type_ == &null {
            return true
        }

        // IterLowering counts an array by its extent, which for `[T; N]` over
        // a generic value parameter is the parameter (Compiler/Spec/Eval.md#generic-value-parameters).
        // An eval call or expression over no parameter is counted through
        // the slice view (TypeUtil::extent_in_view).
        var *at? = canon_unqual(unwrap!(n->iterable)->type_)
        if at != &null
            && isa<FixedArrayType>(at)
            && cast<FixedArrayType>(at)->extent_param != &null
            && !TypeUtil(self.sc).extent_in_view(at) {
            var what = if (isa_and_present<GenericParamType>(
                           cast<FixedArrayType>(at)->extent_param,
                       )) => ("iterating an array whose length is a generic value parameter")
                       else => "iterating an array whose length depends on a generic parameter"
            self._gate(unwrap!(n->iterable)->range, what)
            return true
        }

        var what = ""
        match n->iter_kind {
            case IterKind::Vector {
                what = "iterating a vector"
            } case IterKind::Set {
                what = "iterating a set"
            } case IterKind::Map {
                what = "iterating a map"
            } case IterKind::String {
                what = "iterating a string"
            } default {
                return true
            }
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            unwrap!(n->iterable)->range.start,
            f"{what} is not yet supported",
        )

        b.first(unwrap!(n->iterable)->range)
        b.emit()
        return true
    }

    fn visit_destructuring_decl_stmt(self, n: *DestructuringDeclStmt) -> bool {
        if n->kind_ == DestructureKind::Struct {
            self._gate(n->range, "destructuring a struct by field name")
        }

        return true
    }

    /// `p->m(x)` with `p: *Iface`: a requirement called through the
    /// interface itself, which is runtime dispatch through a virtual
    /// interface's witness table (interfaces.mdx, "Virtual Interfaces").
    /// ExtensionLowering renders a requirement call only through a
    /// dependent Self (a bounded parameter or an associated type) and ICEs
    /// on this one; nothing builds the table yet. Reported at the
    /// member step; a `::` call keeps its own path.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var tu = TypeUtil(self.sc)
        if called_generic_closure(n) != &null {
            self._gc_callees.push(cast<NamedIdentExpr>(unwrap!(tu.strip_parens(n->callee))))
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(tu.strip_parens(n->callee))
        if ch == &null || ch->steps.size() == 0 {
            return true
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        // rows of a run-time length have no slice view (Conversion's
        // array_views_as), and every array method but `size()` goes through one
        var *ra? = if (ch->base != &null && ch->steps.size() == 1) => (runtime_array_of(unwrap!(ch->base)->type_))
                   else => &null
        if ra != &null
            && runtime_array_of(unwrap!(ra)->element) != &null
            && runtime_size_base(n) == &null {
            self._gate(
                st->range,
                "a method other than 'size()' on an array of runtime arrays",
            )

            return true
        }

        if st->access_kind == ChainExpr::AccessKind::ColonColon {
            return true
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(st->resolved_decl)
        if f == &null || f->semantic_dc == &null {
            return true
        }

        var *home? = (unwrap!(f->semantic_dc))->owner_decl()
        if home == &null || !isa_and_present<InterfaceDecl>(NameLookup::representative(home)) {
            return true
        }

        var rt: *Type? = null
        if ch->steps.size() == 1 {
            if ch->base != &null {
                rt = unwrap!(ch->base)->type_
            }
        } else {
            rt = ch->steps.get(ch->steps.size() - 2)->resolved_type
        }

        if rt == &null {
            return true
        }

        rt = canon_unqual(rt)
        if st->access_kind == ChainExpr::AccessKind::Arrow {
            rt = tu.pointee(rt)
            if rt == &null {
                return true
            }

            rt = canon_unqual(rt)
        }

        if !isa_and_present<RecordType>(rt) {
            return true
        }

        var *rd? = cast<RecordType>(unwrap!(rt))->decl
        if rd != &null && isa_and_present<InterfaceDecl>(NameLookup::representative(rd)) {
            self._gate(
                st->range,
                "a call through an interface pointer (virtual interface dispatch)",
            )
        }

        return true
    }

    /// A range of rows (`a[1..3]` on `[[T; n]; m]`) would be a slice of
    /// rows, which has no view.
    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        var *ra? = runtime_array_of(n->base->type_)
        if ra != &null
            && runtime_array_of(unwrap!(ra)->element) != &null
            && n->type_ != &null
            && runtime_array_of(n->type_) == &null {
            self._gate(n->range, "a range of an array of runtime arrays")
        }

        return true
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        if is_null_addr(n) {
            return n
        }

        var generic = n->generic_params.size() > 0
        if generic {
            self._generic_closure(n)
            self._generic_in += 1
        }

        self._closures.push(n)
        var *out = RecursiveASTVisitor<FeatureGateCheck>::traverse_closure_expr(
            self,
            n,
        )

        self._closures.pop()
        if generic {
            self._generic_in -= 1
        }

        return out
    }

    /// What a generic closure is compiled as (closures.mdx, Generic
    /// Closures): the initializer of a local `var` or `const`, called
    /// through its name, its parameters unbounded types, in a function that
    /// is itself not generic. EmitIR writes it as a C++ generic lambda that
    /// each call names its instance of.
    priv fn _generic_closure(self, n: *ClosureExpr) {
        var at = SourceRange::from_bounds(n->range.start, 2 as u32)
        var vi = usize::MAX
        for var i: usize = 0; i < self._gc_held.size(); ++i {
            if self._gc_held[i] == n {
                vi = i
            }
        }

        if vi == usize::MAX {
            self._gate(
                at,
                "a generic closure that is not the initializer of a local 'var' or 'const'",
            )

            return
        }

        if self._generic_in > 0 {
            self._gate(at, "a generic closure inside another generic closure")
            return
        }

        // the owner sits in the scope the closure is written in
        var *dc? = if (n->generic_owner != &null) => (unwrap!(n->generic_owner)->semantic_dc)
                   else => &null
        while dc != &null {
            var *o? = dc->dc_owner
            if o != &null && decl_generic_params(o).size() > 0 {
                self._gate(at, "a generic closure inside a generic declaration")
                return
            }

            dc = dc->dc_parent
        }

        for var i: usize = 0; i < n->generic_params.size(); ++i {
            var *gp = n->generic_params[i]
            if is_null_addr(gp) {
                continue
            }

            if gp->impl_bounds.size() > 0
                || gp->derives_bounds.size() > 0
                || gp->kind_bound != GenericParamKindBound::Any {
                self._gate(
                    gp->range,
                    "a bound on a generic closure's parameter",
                )
            } else if gp->is_const_param {
                self._gate(gp->range, "a value parameter of a generic closure")
            } else if gp->is_pack {
                self._gate(gp->range, "a pack parameter of a generic closure")
            } else if gp->default_type != &null {
                self._gate(
                    gp->range,
                    "a default for a generic closure's parameter",
                )
            }
        }

        if n->is_variadic {
            self._gate(at, "a generic closure that takes a pack of arguments")
        }
    }

    /// `n` names a local holding a generic closure: only as the callee of a
    /// call through it, in the closure (or the function body) the local is
    /// declared in.
    priv fn _generic_closure_use(self, n: *NamedIdentExpr) {
        var called = false
        for var i: usize = 0; i < self._gc_callees.size(); ++i {
            if self._gc_callees[i] == n {
                self._gc_callees.swap_remove(i)
                called = true
                break
            }
        }

        var nm = self.sc->ctx->get_spelling(n->name)
        if !called {
            self._gate(
                n->range,
                f"using the generic closure '{nm}' other than by calling it ('{nm}(...)')",
            )

            return
        }

        var here: *ClosureExpr? = null
        if self._closures.size() > 0 {
            here = self._closures[self._closures.size() - 1]
        }

        for var i: usize = 0; i < self._gc_vars.size(); ++i {
            if self._gc_vars[i] == n->resolved_decl && self._gc_homes[i] != here {
                self._gate(
                    n->range,
                    f"calling the generic closure '{nm}' inside another closure",
                )

                return
            }
        }
    }

    fn visit_attributed_expr(self, n: *AttributedExpr) -> bool {
        var nm = self.sc->ctx->get_spelling(n->name)
        // AllocSugarDesugar rewrote every allocation attribute a row of
        // AllocAttrTable takes, so one still here is written wrong.
        if LangAttrs::is_alloc_attr(nm) {
            self._alloc_misuse(n, nm)
            return true
        }

        // A function, block or record attribute: before an expression it
        // applies to nothing, which is a misplaced attribute, not a feature
        // to come.
        if nm == LangAttrs::set_scoped_allocator() {
            var at = SourceRange::from_bounds(n->range.start, 1 as u32) | n->name.range
            var b = self.sc->diag->report(
                DiagID::SC143E,
                at.start,
                LangAttrs::quoted(
                    nm,
                ) + " " + ScopedAllocatorCheck::where_it_applies() + "; it does not apply to an expression",
            )

            b.first(at)
            b.emit()
            return true
        }

        // A calling convention on a closure is an error of its own, with
        // its reason (CallConvCheck), not a feature still to come.
        if isa_and_present<ClosureExpr>(n->operand) && call_conv_of_attr(nm) != 0 {
            return true
        }

        // A function-only attribute (LangAttrs::targets) before anything but
        // a closure applies to nothing: misplaced, as on a variable or a
        // type. On a closure, which is a function, it stays a feature to come.
        if LangAttrs::targets(nm) == "fn" && !isa_and_present<ClosureExpr>(n->operand) {
            var at = SourceRange::from_bounds(n->range.start, 1 as u32) | n->name.range
            var an = LangAttrs::quoted(nm)
            var b = self.sc->diag->report(
                DiagID::SC143E,
                at.start,
                an.copy() + " applies only to a function",
            )

            b.first(at)
            b.remove(at, "remove " + an)
            b.emit()
            return true
        }

        self._gate(
            SourceRange::from_bounds(n->range.start, 1 as u32) | n->name.range,
            f"the expression attribute '@{nm}'",
        )

        return true
    }

    /// An `eval for` directly in a module or class body parses
    /// (EvalBlockDecl::stmt), but nothing unrolls it into declarations:
    /// nothing would emit it. Reported at `eval for`; the statement's
    /// contents are still resolved and typed. An `eval if` there never gets
    /// here: EvalIfFolding replaced its carrier by the taken declarations.
    /// An `eval assert` is supported there: codegen checks it.
    fn visit_eval_block_decl(self, n: *EvalBlockDecl) -> bool {
        if n->stmt == &null || eval_assert_of(n) != &null {
            return true
        }

        var what = "an 'eval for'"
        if isa_and_present<ConditionalStmt>(n->stmt) {
            what = "an 'eval if'"
        }

        self._gate(
            SourceRange::from_bounds(n->range.start, 4 as u32),
            f"{what} in a module or class body",
        )

        return true
    }

    /// `eval { ... }` in a function body: no meaning is built for it (a
    /// module or class body's eval block holds declarations, which are
    /// emitted as any others).
    fn visit_eval_block_stmt(self, n: *EvalBlockStmt) -> bool {
        self._gate(
            SourceRange::from_bounds(n->range.start, 4 as u32),
            "an 'eval' block in a function body",
        )

        return true
    }

    /// `x as var r { ... }`: no lowering binds the context's enter/exit.
    fn visit_context_binding_stmt(self, n: *ContextBindingStmt) -> bool {
        self._gate(n->range, "a context binding ('as var')")
        return true
    }

    /// `test "name" { ... }`: no test runner collects or emits it.
    fn visit_test_decl(self, n: *TestDecl) -> bool {
        self._gate(n->range, "a 'test' block")
        return true
    }

    /// Reported at the keyword; the operand is still typed and checked.
    fn visit_spawn_expr(self, n: *SpawnExpr) -> bool {
        self._gate(
            SourceRange::from_bounds(n->range.start, 5 as u32),
            "a 'spawn' expression",
        )

        return true
    }

    fn visit_thread_expr(self, n: *ThreadExpr) -> bool {
        self._gate(
            SourceRange::from_bounds(n->range.start, 6 as u32),
            "a 'thread' expression",
        )

        return true
    }

    fn visit_label_intrinsic_stmt(self, n: *LabelIntrinsicStmt) -> bool {
        self._gate(n->range, "'label!'")
        return true
    }

    fn visit_jump_intrinsic_stmt(self, n: *JumpIntrinsicStmt) -> bool {
        self._gate(n->range, "'jump!'")
        return true
    }

    /// A non-generic ADT has no flags for clang to pick its special members
    /// by: EnumLayoutLowering picks one form of each from its lifecycle
    /// facts, and ICEs when one of them is Unknown. A generic ADT leaves the
    /// choice to clang and is never reported. Asked once per entity, as the
    /// lowering builds once: an instance shares its pattern's record, and a
    /// redeclaration is its representative's.
    fn visit_enum_decl(self, n: *EnumDecl) -> bool {
        if !n->is_adt && !n->is_poisoned() && n->generic_params.size() > 0 {
            self._generic_plain_enum(n)
            return true
        }

        if !n->is_adt || n->is_poisoned() || n->generic_params.size() > 0 {
            return true
        }

        var d: *Decl = n
        if decl_is_instance(d) || NameLookup::representative(d) != d {
            return true
        }

        var *lc = lifecycle_of(self.sc)
        if !lifecycle_open(lc->facts_of(d)) {
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            n->name.range.start,
            "an enum whose payload's lifecycle is not known until instantiation is not yet supported",
        )

        b.first(n->name.range)
        // The first payload field whose own facts are open: the generic
        // instance the enum's copy, move and destruction wait on.
        var tu    = TypeUtil(self.sc)
        var noted = false
        for var i: usize = 0; i < n->variants.size(); ++i {
            if noted {
                break
            }

            var *v = n->variants[i]
            if is_null_addr(v) {
                continue
            }

            for var j: usize = 0; j < v->payload.size(); ++j {
                var *fd = v->payload[j]
                if is_null_addr(fd) || fd->type_ == &null || unwrap!(fd->type_)->canonical == &null {
                    continue
                }

                var pf = lc->facts_of_type(unwrap!(fd->type_)->canonical)
                if !lifecycle_open(&pf) {
                    continue
                }

                var fname = self.sc->ctx->get_spelling(fd->name)
                var vname = self.sc->ctx->get_spelling(v->name)
                var tn    = tu.str(unwrap!(fd->type_)->canonical)
                b.note(
                    DiagCode(DiagID::SC116N),
                    fd->range.start,
                    f"'{fname}' of variant '{vname}' has type '{tn}', whose copy, move and destruction are not known until instantiation",
                )->child_first(fd->range)
                noted = true
                break
            }
        }

        b.emit()
        return true
    }

    /// The initializers FieldInitLowering leaves on the field (its file
    /// header, Not lowered). Reported at the initializer, once: an instance
    /// shares its pattern's fields.
    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        self._no_interface_type(n, n->type_)
        if n->init == &null || n->is_poisoned() || unwrap!(n->init)->is_poisoned() || n->type_ == &null {
            return true
        }

        var *odc?   = n->semantic_dc
        var *owner? = if (odc != &null) => (odc->owner_decl()) else => &null
        if owner != &null && decl_is_instance(owner) {
            return true
        }

        // An instance or static array field's list literal is lowered leaf
        // by leaf (FieldInitLowering, Arrays), nested lists included; one
        // that copies an array is the typer's SC083E. What stays is an eval
        // array field: its constexpr definition follows one consteval thunk.
        var *c? = canon_unqual(unwrap!(n->type_)->canonical)
        if c == &null || c->kind != TypeKind::FixedArrayType {
            return true
        }

        var tu = TypeUtil(self.sc)
        if tu.array_field_list(n) != &null {
            return true
        }

        if tu.array_init_poisoned(n->init) {
            return true
        }

        var what = "an initializer on an array-typed field that is not a list literal"
        if n->is_eval() {
            what = "an initializer on an eval array-typed field"
        }

        self._gate(unwrap!(n->init)->range, what)
        return true
    }

    /// # runtime-shaped records
    ///
    /// Classified and checked, not lowered: construction, field access and
    /// views of a record with a field `[T; len]` stop here, once per
    /// declaration (an instance shares its pattern's fields). The message
    /// names the shape class the declaration was given.

    fn visit_struct_decl(self, n: *StructDecl) -> bool {
        // an enum payload holding one is RuntimeShapeCheck's SC412E
        if !n->is_adt_payload {
            self._no_runtime_shape(n, n->name)
        }

        return true
    }

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        self._no_runtime_shape(n, n->name)
        return true
    }

    /// `buf as view S`: typed `(*S)?`; its bounds check is not lowered.
    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        if n->mode == CastMode::View && !n->is_poisoned() {
            self._gate(n->range, "'as view'")
        }

        return true
    }

    priv fn _no_runtime_shape(self, d: *Decl, name: Token) {
        if decl_is_instance(d) || d->is_poisoned() {
            return
        }

        var k = shape_class(d)
        if k == ShapeClass::None {
            return
        }

        var nm     = self.sc->ctx->get_spelling(name)
        var n      = runtime_field_count(d)
        var fields = if (n == 1) => ("1 runtime field") else => f"{n} runtime fields"
        self._gate(
            name.range,
            f"the runtime-shaped type '{nm}' ({shape_class_name(k)}, {fields})",
        )
    }

    fn traverse_type_expr(self, n: *TypeExpr) -> *TypeExpr {
        self._in_value += 1
        var *out = RecursiveASTVisitor<FeatureGateCheck>::traverse_type_expr(
            self,
            n,
        )

        self._in_value -= 1
        return out
    }

    /// # interfaces are not types

    fn traverse_interface_decl(self, n: *InterfaceDecl) -> *InterfaceDecl {
        self._in_iface += 1
        var *out = RecursiveASTVisitor<FeatureGateCheck>::traverse_interface_decl(
            self,
            n,
        )

        self._in_iface -= 1
        return out
    }

    /// An interface is a set of requirements, not a type of values
    /// (interfaces.mdx): none is spelled in C++ except as a witness's Self,
    /// so one written where a value's type goes is reported here, before
    /// codegen would have to spell it. Through a pointer it is virtual
    /// interface dispatch, which is not compiled yet.
    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        var *gc? = generic_closure_of(n)
        if gc != &null {
            var home: *ClosureExpr? = null
            if self._closures.size() > 0 {
                home = self._closures[self._closures.size() - 1]
            }

            self._gc_held.push(unwrap!(gc))
            self._gc_vars.push(n)
            self._gc_homes.push(home)
        }

        self._no_interface_type(n, n->type_)
        // lowered: any variable default-initialised; a local var/const built
        // from `[x; n]` with its type inferred
        var *ra?     = runtime_array_of(n->type_)
        var *l?      = dyn_cast_if_present<ListLiteralExpr>(n->init)
        var local    = !is_global_storage(n)
        var inferred = n->type_ != &null && !unwrap!(n->type_)->range.is_valid()
        if ra != &null
            && local
            && l != &null
            && l->repeat_count != &null
            && inferred
            && runtime_array_of(unwrap!(ra)->element) == &null {
            self._rta_fill = l
            return true
        }

        if l != &null && l->repeat_extent && local && self._fills_local(n) {
            self._rta_fill = l
        }

        // rows (`[[T; n]; m]`) only in a frame's own storage
        var rows = local && n->storage != StorageClass::Static && !n->is_thread
        // an initializer already rejected is the one error
        var done = n->init == &null || unwrap!(n->init)->is_poisoned()
        self._no_runtime_array(n->type_, ra != &null && done, rows)
        return true
    }

    /// Local `n`, `[T; N]` built from `[x; N]` with N the instance's, can be
    /// filled by RuntimeArrayLowering: plain stores for a number, else
    /// elements built in frame storage of its own, which no compile-time
    /// evaluation has and no attribute on the local reaches. Not an array of
    /// arrays: an array is built by no expression.
    priv fn _fills_local(self, n: *VariableDecl) -> bool {
        if n->storage == StorageClass::Eval || n->type_ == &null {
            return false
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(canon_unqual(unwrap!(n->type_)->canonical))
        if a == &null {
            return false
        }

        var *el = unwrap!(a)->element
        return TypeUtil(self.sc).built_by_store(el)
            || !self._in_eval
                && !n->has_attribute()
                && !isa_and_present<FixedArrayType>(canon_unqual(el))
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var outer = self._in_eval
        self._in_eval = outer || n->is_eval() || n->is_constexpr()
        var *out = RecursiveASTVisitor<FeatureGateCheck>::traverse_function_decl(
            self,
            n,
        )

        self._in_eval = outer
        return out
    }

    fn visit_param_decl(self, n: *ParamDecl) -> bool {
        if !n->is_self {
            self._no_interface_type(n, n->type_)
            self._no_runtime_array(n->type_, true, false)
        }

        return true
    }

    /// A runtime array (`[i32; n]`) types and checks; what is not lowered
    /// yet stops here, since code generation would spell it with no length:
    /// an array of runtime arrays (or a runtime array of them) everywhere
    /// but one level of rows where `rows` allows it, and every position but
    /// a `lowered` one.
    priv fn _no_runtime_array(self, t: *Type?, lowered: bool, rows: bool) {
        // an inferred type has no range: its initializer is reported instead
        if t == &null || t->is_poisoned() || t->canonical == &null || !t->range.is_valid() {
            return
        }

        var *a? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(t->canonical),
        )

        var top        = a != &null && unwrap!(a)->runtime_extent
        var inner: u32 = 0
        var direct     = false
        var first      = true
        while a != &null {
            a = dyn_cast_if_present<FixedArrayType>(canon_unqual(unwrap!(a)->element))
            if a != &null && unwrap!(a)->runtime_extent {
                inner += 1
                direct = direct || first
            }

            first = false
        }

        var two = rows && top && direct && inner == 1
        if !top && inner == 0 || lowered && (inner == 0 || two) {
            return
        }

        self.sc->diag->report(
            DiagID::SC116E,
            t->range.start,
            "an array whose length is a run-time value is not yet supported",
        ).first(t->range)->emit()
    }

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        self._no_interface_type(n, n->return_type)
        return true
    }

    fn visit_size_of_expr(self, n: *SizeOfExpr) -> bool {
        self._no_interface_type(&null, n->type_arg)
        // the type form of rows would evaluate two lengths in one expression
        var *ra? = if (isa_and_present<FixedArrayType>(n->type_arg)) => (runtime_array_of(
                       n->type_arg,
                   ))
                   else => &null
        if ra != &null && runtime_array_of(unwrap!(ra)->element) != &null {
            self._gate(
                n->type_arg->range,
                "'sizeof' of an array type whose rows have a run-time length",
            )
        }

        return true
    }

    fn visit_align_of_expr(self, n: *AlignOfExpr) -> bool {
        self._no_interface_type(&null, n->type_arg)
        return true
    }

    /// `f<Iface>()`, `__builtin_is_trivially_copyable<Iface>()`: a generic
    /// argument is a type its instance is spelled with.
    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        for var i: usize = 0; i < n->generic_args.size(); ++i {
            self._no_interface_type(&null, n->generic_args.get(i)->ty)
        }

        if generic_closure_of(n->resolved_decl) != &null {
            self._generic_closure_use(n)
        }

        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            for var j: usize = 0; j < st->generic_args.size(); ++j {
                self._no_interface_type(&null, st->generic_args.get(j)->ty)
            }
        }

        return true
    }

    /// Reports `t` when it names an interface as a value type. `d` is the
    /// declaration `t` is written on, or null for an expression's type
    /// argument.
    priv fn _no_interface_type(self, d: *Decl?, t: *Type?) {
        if t == &null || t->is_poisoned() || t->canonical == &null || !t->range.is_valid() {
            return
        }

        if self._in_iface > 0 || d != &null && (d->is_poisoned() || d->is_implicit) {
            return
        }

        var via_ptr = false
        var *iface? = self._interface_in(t->canonical, 0, &via_ptr)
        if iface == &null {
            return
        }

        var tu = TypeUtil(self.sc)
        var nm = tu.decl_name(iface)
        // Only a `virtual interface` has a pointer: dispatch through it is
        // not compiled yet. A plain interface has none at all.
        if via_ptr && iface->is_virtual {
            self._gate(
                t->range,
                f"a pointer to the interface '{nm}' (virtual interface dispatch)",
            )

            return
        }

        var msg = f"'{nm}' is an interface, not a type; it can only bound a generic parameter (`T impl {nm}`)"
        if via_ptr {
            msg = f"'{nm}' is an interface, not a type, and a plain interface has no pointer; bound a generic parameter (`T impl {nm}`), or declare it `virtual interface` for dispatch through a pointer"
        }

        var b = self.sc->diag->report(
            DiagID::SC332E,
            t->range.start,
            msg.copy(),
        )

        b.first(t->range)
        b.emit()
    }

    /// The interface `c` names as a value type, looking through pointers
    /// (`via_ptr` set), nullables, arrays and generic arguments.
    priv fn _interface_in(self, c0: *Type?, depth: u32, via_ptr: *bool) -> *InterfaceDecl? {
        var *c? = canon_unqual(c0)
        if c == &null || depth > 16 {
            return &null
        }

        var *p? = dyn_cast<PointerType>(c)
        if p != &null {
            var *r? = self._interface_in(p->pointee, depth + 1, via_ptr)
            if r != &null {
                *via_ptr = true
            }

            return r
        }

        var *n? = dyn_cast<NullableType>(c)
        if n != &null {
            return self._interface_in(n->inner, depth + 1, via_ptr)
        }

        var *a? = dyn_cast<FixedArrayType>(c)
        if a != &null {
            return self._interface_in(a->element, depth + 1, via_ptr)
        }

        var *rt? = dyn_cast<RecordType>(c)
        if rt == &null || rt->decl == &null {
            return &null
        }

        var *rd? = NameLookup::representative(rt->decl)
        if isa_and_present<InterfaceDecl>(rd) {
            return cast<InterfaceDecl>(unwrap!(rd))
        }

        for var i: usize = 0; i < rt->args.size(); ++i {
            var *r? = self._interface_in(rt->args[i], depth + 1, via_ptr)
            if r != &null {
                return r
            }
        }

        return &null
    }

    /// # local declarations

    /// A local declaration that needs a generic parameter of a declaration
    /// around it: the first one it names is reported, at the local's name,
    /// with a note at that parameter.
    fn visit_decl_stmt(self, n: *DeclStmt) -> bool {
        if is_null_addr(n)
            || is_null_addr(n->decl)
            || n->decl->is_poisoned()
            || n->decl->is_implicit {
            return true
        }

        var *d = n->decl
        if isa<ExtensionDecl>(d) {
            self._gate(d->range, "an 'extend' in a function body")
            return true
        }

        if isa<FFIBlockDecl>(d) {
            self._gate(d->range, "an 'ffi' block in a function body")
            return true
        }

        if (!isa<FunctionDecl>(d))
            && (!isa<ClassDecl>(d))
            && (!isa<StructDecl>(d))
            && (!isa<UnionDecl>(d))
            && !isa<EnumDecl>(d) {
            return true
        }

        var scan = OuterGenericScan()
        scan.local = d
        scan.dispatch_decl(d)
        if scan.hit == &null {
            return true
        }

        var *gp? = scan.hit
        var tu   = TypeUtil(self.sc)
        var gn   = self.sc->ctx->get_spelling(gp->name)
        var own = if (gp->owner == &null) => ("the declaration around it")
                  else => f"'{tu.decl_name(gp->owner)}'"
        var at = decl_name_tok(d).range
        if !at.is_valid() {
            at = d->range
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            at.start,
            f"'{tu.decl_name(d)}' is declared in a body and uses '{gn}', a generic parameter of {own}; that is not yet supported",
        )

        b.first(at)
        b.note(
            gp->range.start,
            f"'{gn}' is declared here; a local declaration is emitted outside the generic function, where '{gn}' is not in scope -- declare it at file scope with its own '<{gn}>'",
        )

        b.emit()
        return true
    }

    /// `enum <T> Plain { A, B }`: enums-plain.mdx says a plain enum cannot be
    /// generic: no variant carries a payload for T to type. Not a gate but
    /// the rule, reported here because nothing earlier rejects it: the parser
    /// takes generic parameters on any enum, and without this the C++ was a
    /// `template` head on an `enum class`, which clang refuses (six CL001E
    /// in generated code). Once per declaration: an instance shares its
    /// pattern's, and a redeclaration is its representative's.
    priv fn _generic_plain_enum(self, n: *EnumDecl) {
        var d: *Decl = n
        if decl_is_instance(d) || NameLookup::representative(d) != d {
            return
        }

        var *first = n->generic_params[0]
        var *last  = n->generic_params[n->generic_params.size() - 1]
        if is_null_addr(first) || is_null_addr(last) {
            return
        }

        var params = SourceRange(first->range.start, last->range.end)
        var nm     = self.sc->ctx->get_spelling(n->name)
        var b = self.sc->diag->report(
            DiagID::SC197E,
            params.start,
            f"plain enum '{nm}' cannot be generic: no variant carries a payload for a type parameter to type",
        )

        b.first(params)
        b.note(
            DiagCode(DiagID::SC197N),
            n->name.range.start,
            "give a variant a payload to make it an ADT enum, or remove the generic parameters",
        )->child_first(n->name.range)
        b.emit()
    }

    /// The forms `attr` is written in, for a message.
    priv fn _alloc_forms(self, attr: AllocAttr) -> string {
        match attr {
            case AllocAttr::Create {
                return "'@create T(args)' or '@create T { field: value }'"
            } case AllocAttr::TryCreate {
                return "'@try_create T(args)' or '@try_create T { field: value }'"
            } case AllocAttr::Destroy {
                return "'@destroy p'"
            } case AllocAttr::Alloc {
                return "'@alloc T', '@alloc(count: n) T' or '@alloc(size: n, align: a)'"
            } case AllocAttr::AllocZeroed {
                return "'@alloc_zeroed(size: n, align: a)'"
            } case AllocAttr::Free {
                return "'@free p' or '@free(size: n, align: a) p'"
            } case AllocAttr::Resize {
                return "'@resize(size: old, new_size: n, align: a) p'"
            } case AllocAttr::ResizeInPlace {
                return "'@resize_in_place(size: old, new_size: n, align: a) p'"
            } case AllocAttr::COUNT {
                return ""
            }
        }
    }

    /// The keywords in `set`, each as `'name:'`, joined for a message.
    priv fn _alloc_kw_list(self, set: u8) -> string {
        var out  = ""
        var left = set
        while left != 0 {
            var b = AllocAttrTable::first_kw(left)
            if b == 0 {
                break
            }

            left = left & ~b
            if out.size() > 0 {
                out += if (left == 0) => (" and ") else => ", "
            }

            out += "'" + AllocAttrTable::kw_word(b) + ":'"
        }

        return out
    }

    /// An allocation attribute no row of AllocAttrTable takes: SC365E for
    /// its argument list (a positional argument, an unknown or repeated
    /// keyword, a set of keywords no form has), SC364E for the node it is
    /// applied to. The attribute applies to one unary expression, postfix
    /// chain included, so `@create T(args).m` allocates `T(args).m`; that
    /// one gets the parenthesized spelling as its fix-it.
    priv fn _alloc_misuse(self, n: *AttributedExpr, const nm: string) {
        var at = SourceRange::from_bounds(n->range.start, 1 as u32) | n->name.range
        var q = LangAttrs::quoted(nm)
        var u = AllocAttrTable::classify(self.sc->ctx, n)

        match u.why {
            case AllocMismatch::Positional {
                self._alloc_positional(n, at, q, u)
            } case AllocMismatch::UnknownKw {
                self._alloc_unknown_kw(at, q, u)
            } case AllocMismatch::RepeatedKw {
                var kw = self.sc->ctx->get_spelling(unwrap!(u.repeated)->name)
                var b = self.sc->diag->report(
                    DiagID::SC365E,
                    unwrap!(u.repeated)->range.start,
                    q.copy() + " is given '" + kw + ":' twice",
                )

                b.first(unwrap!(u.repeated)->range)
                if u.repeated_first != &null {
                    b.note(
                        DiagCode(DiagID::SC365N),
                        u.repeated_first->range.start,
                        "first given here",
                    )->child_first(u.repeated_first->range)
                }

                b.emit()
            } case AllocMismatch::InNotType {
                var vr = if (!is_null_addr(unwrap!(u.kw_in)->value)) => (unwrap!(u.kw_in)->value->range)
                         else => unwrap!(u.kw_in)->range
                var b = self.sc->diag->report(
                    DiagID::SC365E,
                    vr.start,
                    "'in:' names the allocator, a type: " + q.copy() + " with 'in: A' allocates from, or frees to, A instead of the allocator in effect",
                )

                b.first(vr)
                b.emit()
            } case AllocMismatch::MissingKw {
                var have = u.kws & ~ALLOC_KW_IN
                var msg = q.copy() + " with " + self._alloc_kw_list(
                    have,
                ) + " also needs " + self._alloc_kw_list(u.missing)

                if have == 0 {
                    msg = q.copy() + " needs " + self._alloc_kw_list(u.missing)
                }

                var b = self.sc->diag->report(DiagID::SC365E, at.start, msg)
                b.first(at)
                b.note(
                    DiagCode(DiagID::SC365N),
                    at.start,
                    "it is written " + self._alloc_forms(u.attr),
                )

                b.emit()
            } case AllocMismatch::ExtraKw {
                var b = self.sc->diag->report(
                    DiagID::SC365E,
                    at.start,
                    q.copy() + " has no form that takes " + self._alloc_kw_list(
                        u.extra,
                    ) + " together",
                )

                b.first(at)
                b.note(
                    DiagCode(DiagID::SC365N),
                    at.start,
                    "it is written " + self._alloc_forms(u.attr),
                )

                b.emit()
            } case AllocMismatch::Node {
                self._alloc_node(n, at, q, nm, u)
            } case AllocMismatch::Ok {
                // A row takes it, so AllocSugarDesugar would have
                // rewritten it: only a tree it never walked gets here.
                self._gate(at, "this allocation attribute here")
            }
        }
    }

    /// An argument written without its keyword. `@create(A) T()` and
    /// `@destroy(A) p` are SC364E with the keyword as a note; the other
    /// attributes are SC365E. The fix-it names the allocator when the
    /// argument is a type.
    priv fn _alloc_positional(self,
                              n:       *AttributedExpr,
                              at:      SourceRange,
                              const q: string,
                              const u: AllocAttrUse) {
        var *arg? = u.positional
        var tu    = TypeUtil(self.sc)
        var *arg_ = unwrap!(arg)

        var *id? = dyn_cast<NamedIdentExpr>(arg_)
        var is_type = n->args.size() == 1
            && id != &null
            && id->is_bound()
            && tu.is_type_decl(id->resolved_decl)
        if u.attr == AllocAttr::Create || u.attr == AllocAttr::Destroy {
            var text = q.copy() + " takes one pointer: '@destroy p' or '@destroy(p)'"
            if u.attr == AllocAttr::Create {
                text = q.copy() + " takes one attribute argument, the allocator by keyword ('@create(in: A) T(args)'): the type and its constructor arguments follow it, '@create T(args)' or '@create T { field: value }'"
            }

            var b = self.sc->diag->report(DiagID::SC364E, at.start, text)
            b.first(at)
            b.note(
                DiagCode(DiagID::SC364N),
                arg_->range.start,
                "the one argument it takes is the allocator, by keyword: " + q.copy() + " with 'in: A'",
            )->child_first(arg->range)
            if is_type {
                b.insert(
                    arg_->range.start,
                    "in: ",
                    "name the allocator with 'in:'",
                )
            }

            b.emit()
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC365E,
            arg_->range.start,
            q.copy() + " takes keyword arguments only: it is written " + self._alloc_forms(
                u.attr,
            ),
        )

        b.first(arg_->range)
        if is_type {
            b.insert(arg_->range.start, "in: ", "name the allocator with 'in:'")
        }

        b.emit()
    }

    /// A keyword no form of the attribute takes, with the closest one it
    /// does take as the fix-it.
    priv fn _alloc_unknown_kw(self, at: SourceRange, const q: string, const u: AllocAttrUse) {
        var kw      = self.sc->ctx->get_spelling(unwrap!(u.unknown)->name)
        var allowed = AllocAttrTable::kws_of(u.attr) | ALLOC_KW_IN
        var b = self.sc->diag->report(
            DiagID::SC365E,
            unwrap!(u.unknown)->name.range.start,
            q.copy() + " has no keyword argument '" + kw + ":'",
        )

        b.first(unwrap!(u.unknown)->name.range)
        b.note(
            DiagCode(DiagID::SC365N),
            at.start,
            "it takes " + self._alloc_kw_list(allowed),
        )

        var best          = ""
        var best_d: usize = 0
        var left          = allowed
        while left != 0 {
            var bit = AllocAttrTable::first_kw(left)
            if bit == 0 {
                break
            }

            left = left & ~bit
            var w = AllocAttrTable::kw_word(bit)

            // An abbreviation (`sz`, `algn`) is its keyword with letters
            // left out, which an edit distance counts as far away.
            var d = if (self._is_subsequence(kw, w)) => (0 as usize) else => edit_distance(kw, w)

            if best.size() == 0 || d < best_d {
                best   = w.copy()
                best_d = d
            }
        }

        if best.size() > 0 && best_d <= 2 && best_d < kw.size() {
            b.fix(unwrap!(u.unknown)->name.range, best, "did you mean '" + best + ":'?")
        }

        b.emit()
    }

    /// True when `a`, at least two letters, is `b` with letters left out.
    priv fn _is_subsequence(self, const a: string, const b: string) -> bool {
        if a.size() < 2 || a.size() >= b.size() {
            return false
        }

        var i: usize = 0
        for var j: usize = 0; j < b.size() && i < a.size(); ++j {
            if a.data()[i] == b.data()[j] {
                i += 1
            }
        }

        return i == a.size()
    }

    /// The keywords pick a form, and the node it is applied to is of
    /// another kind.
    priv fn _alloc_node(self,
                        n:        *AttributedExpr,
                        at:       SourceRange,
                        const q:  string,
                        const nm: string,
                        const u:  AllocAttrUse) {
        var *opd? = n->operand
        var row   = AllocAttrTable::row(u.row as usize)
        if row.node == AllocNode::Type {
            var b = self.sc->diag->report(
                DiagID::SC364E,
                at.start,
                q.copy() + " allocates storage for a type and constructs nothing: its operand is the type, '@alloc T' or '@alloc(count: n) T'",
            )

            b.first(at)
            if opd != &null {
                // A construction or a literal is not a type written another
                // way; only then is the alias the advice.
                var made = AllocAttrTable::constructed_type(self.sc->ctx, opd) != &null
                var lit = isa<IntegerLiteralExpr>(opd)
                    || isa<FloatingLiteralExpr>(opd)
                    || isa<StringLiteralExpr>(opd)
                    || isa<CharacterLiteralExpr>(opd)
                    || isa<BooleanLiteralExpr>(opd)
                b.note(
                    DiagCode(DiagID::SC364N),
                    opd->range.start,
                    (if (made || lit) => ("this is the operand") else => "this is the operand; a type that is not a name is given one with 'type'"),
                )->child_first(opd->range)

                // `@alloc T(args)`: the construction is `@create`'s, which
                // takes no `count:`.
                if made && (u.kws & ~ALLOC_KW_IN) == 0 {
                    b.fix(
                        n->name.range,
                        LangAttrs::create(),
                        "to construct the object as well, write " + LangAttrs::quoted(
                            LangAttrs::create(),
                        ),
                    )
                }
            }

            b.emit()
            return
        }

        if row.node != AllocNode::Construction {
            // A Value node takes any expression and a None node is never
            // given one by the parser.
            var b = self.sc->diag->report(
                DiagID::SC364E,
                at.start,
                q.copy() + " is written " + self._alloc_forms(u.attr),
            )

            b.first(at)
            b.emit()
            return
        }

        // the operand past an `unsafe` prefix on it: `@create unsafe T(args).m`
        // has the same parenthesized fix as `@create T(args).m`
        var *built? = construction_of(opd)
        var ch: *ChainExpr? = if (built != &null && isa<ChainExpr>(built)) => (cast<ChainExpr>(
                                  built,
                              ))
                              else => &null
        if ch != &null
            && ch->base != &null
            && (isa_and_present<CallExpr>(ch->base)
                || isa_and_present<NamedInitializerExpr>(ch->base))
            && ch->steps.size() > 0 {
            var *st = ch->steps.get(0)
            var dot = st->access_kind == ChainExpr::AccessKind::Dot
            if dot || st->access_kind == ChainExpr::AccessKind::Arrow {
                var b = self.sc->diag->report(
                    DiagID::SC364E,
                    at.start,
                    q.copy() + " applies to the whole member access after it; a member of the object it creates is reached through parentheses: '(@" + nm + " T(args))->member'",
                )

                b.first(at)
                b.note(
                    DiagCode(DiagID::SC364N),
                    st->range.start,
                    "this member access is part of the operand",
                )->child_first(st->range)
                b.insert(n->range.start, "(", "parenthesize the allocation")
                b.insert(
                    unwrap!(ch->base)->range.end,
                    ")",
                    "parenthesize the allocation",
                )

                if dot {
                    b.fix(
                        SourceRange::from_bounds(st->range.start, 1 as u32),
                        "->",
                        "the result is a pointer: reach its member with '->'",
                    )
                }

                b.emit()
                return
            }
        }

        var headless = built != &null
            && (isa<AnonInitializerExpr>(built)
                || (isa<NamedInitializerExpr>(built)
                    && cast<NamedInitializerExpr>(built)->type_expr == &null))
        var msg = q.copy() + " allocates and constructs one object: its operand is a construction, 'T(args)' or 'T { field: value }'"
        if headless {
            msg = q.copy() + " needs the type it allocates: write '@" + nm + " T { field: value }'"
        }

        var b = self.sc->diag->report(DiagID::SC364E, at.start, msg)
        b.first(at)
        if opd != &null {
            b.note(
                DiagCode(DiagID::SC364N),
                opd->range.start,
                "this is the operand",
            )->child_first(opd->range)
        }

        b.emit()
    }

    /// `for x in e` where only the instance can type `e` (a duck call in a
    /// `: type` body): `op in`, the container shapes and C++'s begin()/end()
    /// are told apart by e's type, and a Kairo container has no begin()/end()
    /// a per-instance C++ range-for could call, so nothing lowers it. An eval
    /// for, a range with an instance bound (`inst_range`), a type pack and a
    /// C++ range over the generic's parameter have their own spellings. What
    /// an error leaves untyped is poisoned (the uses of a failed variable,
    /// the binders of a failed value, a call whose inferred return failed),
    /// so an earlier error does not trip this.
    priv fn _instance_typed_iterable(self, n: *RangedForStmt) -> bool {
        if n->is_eval || n->inst_range || n->cxx_dependent || n->iter_kind == IterKind::Pack {
            return false
        }

        return expr_instance_typed(n->iterable)
    }

    priv fn _gate(self, at: SourceRange, const what: string) {
        var b = self.sc->diag->report(
            DiagID::SC116E,
            at.start,
            f"{what} is not yet supported",
        )

        b.first(at)
        b.emit()
    }
}
