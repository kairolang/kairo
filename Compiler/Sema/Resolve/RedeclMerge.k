/// --- The Kairo Project ------------------- Sema/Resolve/RedeclMerge.k --- ///
///
/// Phase R: merge FUNCTION redeclarations into a single canonical
/// decl, now that signatures exist.
///
///   \detail
///     N(a) merges the redeclarable NON-function kinds (class, struct,
///     union, interface, enum, module) in _link_group: same name, same
///     kind, same scope IS the same entity, and no types are needed to say
///     so. It stops at functions on purpose, and says why: telling a
///     redeclaration from an overload needs SIGNATURES, and signatures need
///     canonical parameter types, which do not exist until T.
///
///     This pass is the other half:
///
///       R(a) in-scope chains: per frozen table, group each all-function
///            cell by signature. Same signature = one entity: link it, make
///            the links agree, pick the canonical, diagnose the illegal
///            repeat. Different signature = a genuine overload, untouched.
///
///       R(b) out-of-line: match each `fn Class::method` against the
///            in-class overload set BY SIGNATURE and link it into that
///            decl's chain. N(a) attached these to their home scope
///            (semantic_dc) and left the link undone for the same reason.
///
///       R(c) inline bodies: once every chain is linked, an `inline`
///            function with no definition on its chain is an error.
///
///       R(d) header twins: a Kairo free function whose C++ namespace (its
///            module path) holds an imported C++ function of the same
///            signature would be a second C++ declaration of that function,
///            with Kairo's exception spec, not the header's. It is not
///            linked to it (only the qualified `fn ns::f` defines a header's
///            function, language/c-cpp-calling): an error, with the
///            qualified name as the fix-it. An `ffi` function is the
///            header's own function declared again, and takes its
///            `noexcept`.
///
///   \par What a SIGNATURE is
///     Arity, canonical parameter types in order, and generic-parameter
///     arity. Two decls agreeing on all of it are ONE ENTITY; anything else
///     is an overload. Two generic DEFINITIONS are one entity only as one
///     template: one return type and one set of constraints (_one_template).
///
///     The passing MODE of each parameter is in the signature (AST/ParamMode.k):
///     `f(x: T)` and `f(@inout x: T)` are two entities the call site tells
///     apart by the `&` marker. `f(x: T)` and `f(@move x: T)` are two
///     entities to C++ (`T` vs `T&&`) and ONE source text to a Kairo caller,
///     so that pair is an error at the second declaration
///     (_check_move_overload). Against a FOREIGN decl the C++ reference
///     kind is read as the mode it spells: `T&` is `@inout`, `const T&` is
///     by value, `T&&` is `@move`, which is what lets a Kairo out-of-line
///     definition match an imported method. Foreign-vs-foreign pairs keep
///     the type-only comparison: their modes are all Value and the
///     reference kinds are already in their canonicals.
///
///     The TRANSFER MARKER is in the signature when both decls carry one:
///     `@copy fn X(self, const other: Self)` and `@move fn X(self, other:
///     Self)` are X(const X&) and X(X&&), two constructors. Their `other` is
///     written bare and only gets the mode its marker means when
///     ClassLifecycle stamps it, in the checks, after this pass, so until
///     then the marker is the one thing telling the two apart, and without it
///     the NON_TRANSFER shape (both `= delete`) reads as one member declared
///     twice. This is what lets R(b) refuse to pair an out-of-line `@move`
///     definition with an in-class `@copy` declaration.
///
///     In a MEMBER TABLE, R(a) goes further and never merges two marked
///     constructors at all, same kind or not. How many transfer constructors
///     a class may have is ClassLifecycle's rule (SC057E), and it is the
///     accurate error for a second `@copy`: merged here, `@copy` with and
///     without `const` on `other` (X(const X&) and X(X&), two constructors
///     to C++) would read as one member declared twice (R041E), since
///     top-level const is not in a signature. R(b) is untouched by this: an
///     out-of-line definition that repeats the marker must still find the
///     declaration it defines.
///
///     Everything else is EXCLUDED, and each exclusion is load-bearing:
///
///       return type: excluded, which is what makes a mismatch a
///                            CONFLICT rather than an overload.
///       method const-ness: excluded FOR KAIRO-AUTHORED DECLS, included
///                            for foreign ones and for place operators.
///                            Kairo does not permit const overloading (it
///                            costs more than it buys), so `fn f(self)` and
///                            `fn f(const self)` in Kairo source are one
///                            entity that disagrees about const, checked
///                            below, not compared here. C++ puts the
///                            cv-qualifier of the implicit object parameter
///                            IN the signature and the STL depends on it, so
///                            an extracted header's const/non-const pairs
///                            stay two entities; the gate is _foreign, the
///                            same predicate TypeResolution uses. The
///                            `[]` operator
///                            (OperatorFacts::is_subscript), and `->`
///                            with it, are the exception to the
///                            restriction: `-> *T` beside
///                            `-> *const T` is the pair a const receiver
///                            needs, and X ranks the two by receiver. Keyed
///                            on operator KIND, not on is_place: a value
///                            `op [] -> [T;]` beside its `-> [const T;]`
///                            pair is two entities too, and the exception
///                            takes no part in the place/value decision.
///                            The iteration `op in` (OperatorFacts::
///                            is_iteration) is the third: a loop picks
///                            `op in (self)` or `op in (const self)` by
///                            the iterable's const.
///
///     `unsafe` is INCLUDED: it is an overload axis of its own
///     (unsafe.mdx), so `fn f(x: i32)` beside `fn f(x: i32) unsafe` is two
///     entities, and `unsafe f(x)` at the call picks the second (X). The
///     backend names the unsafe one apart (DeclFacts::
///     decl_unsafe_named_apart).
///
///     Fixity is INCLUDED: `op l++` and `op r++` share a name cell
///     (OperatorFacts::key) and X picks between them by is_postfix, so the
///     pair is two entities, not one declared twice.
///       default arguments: excluded; a default is a property of a
///                            declaration, not of the function type.
///       parameter names: excluded; not part of any type.
///       top-level param
///         const: excluded, same as C++ ([dcl.fct]/5), both
///                            the `const` on the binding (ParamDecl::is_const)
///                            and a `const` written on the type at its top
///                            level (`x: const *i32` is a const pointer, and
///                            `f(x: const *i32)` / `f(x: *i32)` are one
///                            function). A qualifier UNDER the top level
///                            stays: `f(*const i32)` and `f(*i32)` are two.
///                            The receiver's is under the top level:
///                            `const self` is `const Foo*`, and stays.
///
///     Identity is a POINTER comparison on canonicals, which is only sound
///     because CanonicalTypeStore uniques BUILD-wide, not per-TU: an
///     imported `fn f(x: i32)` and a local one must share the i32 canonical
///     or a cross-TU redefinition goes unseen. See CanonicalTypes.k.
///
///   \par What one entity must AGREE on
///     Return type, default arguments (specified once per parameter across
///     the whole chain), ABI / FFI linkage, and the semantic modifiers
///     (const, async, eval, panic, noreturn). A disagreement is an
///     error at the later declaration; the chain still links, so a use site
///     resolves to the canonical instead of cascading.
///
///   \par Two scopes, two rules
///     At FILE scope, repeat declarations are legal and two DEFINITIONS are
///     the error. Inside a TYPE BODY they are not: a member-specification
///     may not declare the same member twice at all ([class.mem]), because
///     the out-of-line definition, which never entered the member table,
///     is the only way to split a declaration from its definition. R(a)
///     therefore takes the scope kind as an argument; R(b) always uses the
///     file-scope rule, since an out-of-line def is not part of the
///     member-specification.
///
///   \par Dependent signatures are not ours
///     A parameter whose canonical is null is dependent or awaiting M2. Two
///     `fn f(x: T)` in one template are not a redefinition, and deciding
///     whether they collide after substitution is M2's. A null canonical
///     therefore reads as "not the same signature": conservative in the
///     right direction, since inventing a redefinition is worse than
///     missing one M2 will catch.
///
///   \par One error, one home
///     Function redefinition, member redeclaration, return-type conflict,
///     default-argument redefinition, linkage and modifier disagreement,
///     out-of-line signature mismatch: HERE. Non-function redefinition:
///     N(a). Specialization redefinition: T (_link_spec, keyed on spec
///     args). Overload SELECTION at a call: OverloadResolution, which
///     REQUIRES this pass to have run: an unmerged set hands it a
///     declaration and its definition as two competing candidates for one
///     entity.
///
///   \par Explicitly NOT done here
///     - attribute merging across a chain. Annotations are arbitrary user
///       macros with no merge semantics defined yet; deciding which must
///       agree, which are first-wins, and which accumulate is an
///       attribute-system question, not a redecl one.
///     - `where` groups. Same-signature overloads where either one has a
///       `where` guard are a dispatch group (where.mdx), not one entity:
///       they are never linked, so none is a redefinition of another.
///       This pass only names the group, stamping `where_lead` (its
///       first-declared member) on every member; WhereGuardCheck judges
///       the group and WhereDispatchLowering folds it into one function.
///       An `unsafe` overload is never a member (where.mdx, "Where and
///       unsafe"). Two UNGUARDED same-signature definitions are still
///       linked, so a second fallback is R029E as before.
///     - block-scope redeclaration semantics. C++ discards a default added
///       in a block-scope declaration at the end of that block; Kairo has
///       block-scope `fn` (NameResolution::_stmt_decl_imm) but no rule yet.
///
///   Phase: RESOLVE (R), inside the T stage, after TypeResolution and
///          before ChainBinding: an unmerged cell would hand ChainBinding
///          two candidates for one member.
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
ffi "c++" import "vector"

import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_cxx_spelling,
    decl_ext_same_gate,
    decl_extension_of,
    decl_generic_params,
    decl_in_cxx_template,
    decl_instantiated_from,
    decl_is_ctor,
    decl_is_instance,
    decl_methods,
    decl_name_tok,
    decl_requires_clause,
    decl_safe_namesake_of,
    decl_set_instantiated_from,
    decl_unbounded,
    decl_unsafe_dtor,
    decl_unsafe_named_apart,
    for_each_unwrapped_decl,
}
import AST::ExprFacts::strip_parens
import AST::Kind::DeclKind::DeclKind
import AST::LangItems::{
    LangAttrs,
    WellKnownType,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    RecordType,
    builtin_info,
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
    AlignOfExpr,
    BinaryOperatorExpr,
    CallExpr,
    ConstraintExpr,
    SizeOfExpr,
    TypeOfExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::{
    default_visibility_of,
    visibility_word,
}
import Codegen::CodegenContext::CodegenContext
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types::ParamPass
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::{
    declared_here,
    previously_declared_here,
}
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Resolve::MemberLookup::{
    MemberLookup,
    resolved_extensions_in,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TargetFeatures::{
    fn_set,
    set_minus,
    target_words,
}
import Sema::Type::TypeUtil::{
    TypeUtil,
    conjuncts,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The R pass. One instance per TU per run; no cursors, no stack.
///
///        Unlike N and T this pass keeps NO scope state: it reads canonical
///        slots off already-resolved nodes and writes decl-to-decl links.
///        It never resolves a name, never dispatches a type, never enters
///        an expression. That is why it is not a method on TypeResolution:
///        T's frames / _selfs / ltypes / cur_dc are irrelevant here, and
///        having them in scope invites a future edit to use them.
///
/// One parameter's contribution to signature identity: the type it is
/// judged on and the mode it is passed by, after the foreign mapping.
pub class SigShape {
    pub var mode: ParamMode = ParamMode::Value
    pub var ty:   *Type?    = null
    /// The exact form only (_same_signature): the C++ reference around
    /// `ty`, read off a header's type or Speller::decl_param_pass.
    pub var pass: ParamPass = ParamPass::Value
    fn SigShape(self) { }
}

/// One `requires` conjunct reduced to what it states: two spellings of one
/// constraint have one `key`.
pub class ClauseKey {
    /// The conjunct, spelled by what it names.
    pub var key: string
    /// False when another spelling may mean the same and key differently: a
    /// different key then proves nothing.
    pub var known: bool = true
    /// 0 an `impl` bound, 1 a `derives` bound, 2 a value predicate: the
    /// order a template head lists them in.
    pub var kind: u8 = 2
    /// The constrained type parameter's index, or -1.
    pub var param: i32 = -1
    fn ClauseKey(self) { }
}

pub class RedeclMerge {
    pub var sc: *SemaContext
    /// _descend walks for _pair_specs_in instead of _merge_in.
    priv var _pairing:  bool         = false
    priv var _spec_sub: Substitution
    /// _member_owner's target record.
    priv var _mo_rt: *RecordType? = null

    fn RedeclMerge(self, sc: *SemaContext) {
        self.sc = sc
    }

    /// PRE: NamesResolved, and TypeResolution has run in this same stage
    /// (canonical param types exist). NOT TypesResolved: the driver does
    /// not advance the phase until every pass in the T stage has returned,
    /// so asserting this stage's EXIT phase from inside it would fire.
    /// POST: function redecl chains linked; canonical points at the
    /// definition where there is one.
    fn run(self) {
        self.sc->require_phase(SemaPhase::NamesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        self._merge_in(tu)
        self._merge_extensions(tu)
        self._merge_out_of_line(tu, false)
        self._check_header_twins(tu)
        // After both merges: a primary's representative is final, and the
        // pairing records it.
        self._pairing = true
        self._pair_specs_in(tu)
        self._pairing = false
        // After both merges: an in-class declaration's body may be an
        // out-of-line definition, and only the linked chain knows.
        if !self.sc->eval_branches.has_rows() {
            self._check_inline_defined_in(tu)
        }
    }

    /// After the late fold of `eval if`: the out-of-line definitions its
    /// kept branches hold, which run() leaves alone, since sibling branches
    /// may each define one member and a discarded one need match nothing.
    /// Nothing after an error: the fold then decided no branch.
    fn run_late(self) {
        var *tu? = self.sc->tu
        if tu == &null || !self.sc->eval_branches.has_rows() || self.sc->errored() {
            return
        }

        self._merge_out_of_line(tu, true)
        self._check_inline_defined_in(tu)
    }

    /// # R(a): in-scope chains

    /// Walk every frozen table, then recurse into child scopes. Same
    /// pass-through rule as N(a)::_validate_context: in a TYPE body a
    /// VisibilityGroupDecl's members were keyed into THIS table already, so
    /// descending through the wrapper would judge every cell twice and emit
    /// each diagnostic twice.
    priv fn _merge_in(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        var type_body = dc->is_type_scope()

        if dc->dc_symbols != &null {
            var rows: [SymbolTable::Entry]
            unwrap!(dc->dc_symbols)->collect_entries(&rows)
            for var i: usize = 0; i < rows.size(); ++i {
                self._merge_cell(rows[i], type_body)
            }
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            if type_body && isa<Declarations::VisibilityGroupDecl>(d) {
                continue
            }

            for_each_unwrapped_decl(d, fn (x: *Decl) { self._descend(x) })
        }
    }

    /// One child decl's own scope. The caller unwraps the table-less
    /// wrapper decls the parser parks in dc_decls.
    priv fn _descend(self, d: *Decl?) {
        if d == &null {
            return
        }

        if self._pairing {
            self._pair_specs_in(NameLookup::context_of(d))
            return
        }

        self._merge_in(NameLookup::context_of(d))
    }

    /// One name in one scope. Size 1 needs nothing. A cell that is not
    /// all-function was already judged by N(a): a mixed-kind cell is a
    /// redefinition it diagnosed, and re-judging here would double the
    /// error.
    priv fn _merge_cell(self, e: SymbolTable::Entry, in_type_body: bool) {
        if is_null_addr(e.cell) {
            return
        }

        if e.cell->size() <= 1 {
            return
        }

        var group = self._fn_group(e.cell)
        if group.size() <= 1 {
            return
        }

        var name = e.name.describe(self.sc->ctx)
        // An operator cell's name describes as the bare `op`; say which.
        if group[0]->is_operator {
            name = "op " + OperatorFacts::symbol(group[0])
        }

        // Pairwise over one cell: overload sets are single digits, and most
        // pairs of a long one part at their first record (_lead_record).
        //
        // A poisoned link is skipped on both sides: once a pair has been
        // diagnosed, comparing the loser again produces a second error for
        // one mistake. The cost is that a third genuinely distinct conflict
        // can go unreported until the first is fixed, which is the right
        // trade: one error per compile beats a cascade.
        var leads: [u64]
        for var i: usize = 0; i < group.size(); ++i {
            leads.push(self._lead_record(group[i]))
        }

        for var i: usize = 0; i < group.size(); ++i {
            var *a = group[i]
            if a->is_poisoned() {
                continue
            }

            for var j: usize = i + 1; j < group.size(); ++j {
                // Two records first: two entities, in Kairo and in C++.
                if leads[i] != leads[j]
                    && leads[i] > 1
                    && leads[j] > 1
                    && ((leads[i] ^ leads[j]) & 1) == 0 {
                    continue
                }

                var *b = group[j]
                if b->is_poisoned() {
                    continue
                }

                // Sibling branches of one `eval if` that waits for a type
                // fact (Compiler/Spec/Eval.md#deferred-conditions): the late fold keeps one of the two, so
                // they are neither one entity nor an overload pair to vet.
                if self.sc->eval_branches.exclusive(a, b) {
                    continue
                }

                // Two marked constructors are never one member (header);
                // ClassLifecycle reports a pair that may not coexist. Not an
                // overload to vet either: their `other` modes are unstamped,
                // so _check_cxx_collision would read two identical `@copy`
                // ctors as one C++ signature and poison the second before
                // that rule sees it.
                if a->transfer != Declarations::TransferKind::NotTransfer
                    && b->transfer != Declarations::TransferKind::NotTransfer {
                    continue
                }

                if !self._one_entity(a, b) {
                    // Two generic overloads equal up to their parameters'
                    // names, one of them guarded: one generic `where` group
                    // (Compiler/Spec/Generics.md#where-groups-on-generic-functions), never linked.
                    if (a->has_where() || b->has_where()) && self._alpha_same(a, b) {
                        continue
                    }

                    // Two entities to Kairo, but maybe one to the C++ it
                    // emits, and maybe unchoosable at a Kairo call site.
                    // Asked here, where the pair is already known to be an
                    // overload and nowhere else pairs them.
                    self._check_move_overload(name, a, b)
                    if !b->is_poisoned() {
                        self._check_cxx_collision(name, a, b, null, "", "")
                    }

                    continue
                }

                // A guard on either side: two members of one `where` group
                // (header), or an `unsafe` one beside a guard, which
                // WhereGuardCheck reports. Never one entity.
                if a->has_where() || b->has_where() {
                    continue
                }

                // Two bodiless generic MEMBERS that differ only in their
                // bounds are two overloads (C++ orders them by constraint);
                // a member list may not repeat a member, so only a file-scope
                // declaration and its definition are one entity with them,
                // and _link holds that pair to one set of bounds.
                if in_type_body && !self._bounds_differ(a, b).is_empty() {
                    continue
                }

                self._link(name, a, b, in_type_body)
            }
        }

        self._stamp_where_groups(group)
        self._check_unsafe_exports(name, group)
    }

    /// The record the first parameter of `f` after `self` names, as the
    /// address of its canonical, and in bit 0 whether `f` takes `self`: one
    /// position to compare. 0 or 1 for a generic `f`, a generic record and
    /// every other type, which more than one spelling may name.
    priv fn _lead_record(self, f: *Declarations::FunctionDecl) -> u64 {
        var at: usize = 0
        if f->params.size() > 0 && !is_null_addr(f->params[0]) && f->params[0]->is_self {
            at = 1
        }

        if f->generic_params.size() > 0 || f->params.size() <= at || is_null_addr(f->params[at]) {
            return at as u64
        }

        var *rt? = dyn_cast_if_present<RecordType>(
            self._param_canonical(f->params[at]),
        )

        if rt == &null || rt->args.size() > 0 || rt->is_dependent() {
            return at as u64
        }

        return (unwrap!(rt) as usize as u64) | (at as u64)
    }

    /// An `ffi` export keeps the name it exports, so an unsafe one cannot
    /// be named apart from a safe namesake (DeclFacts::
    /// decl_unsafe_named_apart), and C++ would rank a call between the two
    /// by parameters alone, across the unsafe axis Sema chose on.
    priv fn _check_unsafe_exports(self,
                                  const name:  string,
                                  const group: [*Declarations::FunctionDecl]) {
        for var i: usize = 0; i < group.size(); ++i {
            var *f = (group)[i]
            if !f->is_unsafe() || !f->has_ffi_linkage() || f->is_poisoned() || self._foreign(f) {
                continue
            }

            var *g? = decl_safe_namesake_of(f)
            if g == &null {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::R090E,
                f->range.start,
                f"'{name}' is an unsafe 'ffi' export beside a safe function of its name: C++ callers could not tell the two apart",
            )

            b.first(f->range)
            b.note(
                DiagCode(DiagID::R090N),
                unwrap!(g)->range.start,
                "the safe function is declared here",
            )->child_first(unwrap!(g)->range)

            b.emit()
            f->poison()
        }
    }

    /// # R(a) across extension blocks

    /// Every `extend` block of one target in this file, in one namespace and
    /// under one gate, adds to one member list: code generation emits them
    /// all as one scope struct (Speller::ext_scope_name). A member two such
    /// blocks both declare is one member declared twice, as it is inside one
    /// block, and gets the same error. Only this file's blocks are compared:
    /// a member an imported file's extension also declares is an ambiguity
    /// at the use (SC064E), not an error here.
    priv fn _merge_extensions(self, tu: *TranslationUnit) {
        var exts: [*Declarations::ExtensionDecl]
        resolved_extensions_in(tu, &exts)
        // Blocks of two records are never one scope struct, so only those of
        // one record pair up; every other target shares key 0. Pairs go in
        // file order.
        var types           = TypeUtil(self.sc)
        var slot            = llvm::DenseMap<u64, u32>()
        var groups: [[u32]]
        var group:  [u32]
        var pos:    [usize]
        for var i: usize = 0; i < exts.size(); ++i {
            var *rt? = dyn_cast_if_present<RecordType>(
                canon_unqual(unwrap!(exts[i]->target)->canonical),
            )

            var key: u64 = 0
            if rt != &null && rt->decl != &null {
                var *rd? = NameLookup::representative(
                    types.pattern_of(rt->decl),
                )

                if rd != &null {
                    key = (rd as usize as u64)
                }
            }

            if slot.find(key) == slot.end() {
                slot[key] = groups.size() as u32
                groups.push([])
            }

            var g = slot.find(key)->second
            group.push(g)
            pos.push(groups[g as usize].size())
            groups[g as usize].push(i as u32)
        }

        for var i: usize = 0; i < exts.size(); ++i {
            var *g = &groups[group[i] as usize]
            for var j = pos[i] + 1; j < g->size(); ++j {
                self._merge_ext_pair(exts[i], exts[(*g)[j] as usize])
            }
        }
    }

    /// The namespace an extension block's scope struct is emitted in: its
    /// module (one entity however often the file reopens it), or null for
    /// the file's top level.
    priv fn _ext_home(self, e: *Declarations::ExtensionDecl) -> *Decl? {
        var *p? = e->dc_parent
        if p == &null {
            return &null
        }

        var *o? = p->owner_decl()
        if o == &null {
            return &null
        }

        return NameLookup::representative(o)
    }

    /// Blocks `ea` and `eb` (ea first in the file): when they are one scope
    /// struct for one target, each name both declare is judged as R(a)
    /// judges one cell, pairing only members of different blocks.
    priv fn _merge_ext_pair(self,
                            ea: *Declarations::ExtensionDecl,
                            eb: *Declarations::ExtensionDecl) {
        if ea->dc_symbols == &null || eb->dc_symbols == &null {
            return
        }

        if self._ext_home(ea) != self._ext_home(eb) {
            return
        }

        if !decl_ext_same_gate(ea, eb) {
            return
        }

        var da: *Decl = ea
        var db: *Decl = eb
        if self.sc->eval_branches.exclusive(da, db) {
            return
        }

        var gen = decl_generic_params(da).size() > 0
        if gen != (decl_generic_params(db).size() > 0) {
            return
        }

        var *ta? = canon_unqual(unwrap!(ea->target)->canonical)
        var *tb? = canon_unqual(unwrap!(eb->target)->canonical)
        var sub  = Substitution(self.sc)
        if gen {
            if !decl_unbounded(ea) || !decl_unbounded(eb) {
                return
            }

            // `extend <T> Box<T>` twice: each block owns its `T`, so eb's
            // target and members are read over ea's parameters.
            if !sub.bind_redecl(da, db) {
                return
            }

            tb = sub.substitute(unwrap!(eb->target)->canonical)
            if tb == &null {
                return
            }

            tb = canon_unqual(tb)
        }

        if ta == &null || tb == &null {
            return
        }

        // `V<*X>` beside `V<unsafe *X>` (or `V<usize>` beside `V<u64>`,
        // `[*P]` beside `[unsafe *P]`): two targets to Kairo, one class to
        // the backend, whose members an extension adds to, so a member both
        // declare with one signature is one C++ member declared twice. Only
        // records: any other target's block is a scope struct of its own
        // (Speller::ext_scope_name), so `extend u64` and `extend usize`
        // declaring one member never meet in the backend.
        var twin = ta != tb
        var tu   = TypeUtil(self.sc)
        if twin
            && (!isa_and_present<RecordType>(ta)
                || !isa_and_present<RecordType>(tb)
                || !tu.cxx_same(ta, tb, true)) {
            return
        }

        var own_a = ""
        var own_b = ""
        if twin {
            own_a = tu.str_plain(ta) + "::"
            own_b = tu.str_plain(unwrap!(eb->target)->canonical) + "::"
        }

        var rows: [SymbolTable::Entry]
        unwrap!(eb->dc_symbols)->collect_entries(&rows)
        for var i: usize = 0; i < rows.size(); ++i {
            if is_null_addr(rows[i].cell) {
                continue
            }

            var *cell_a? = unwrap!(ea->dc_symbols)->lookup(rows[i].name)
            if cell_a == &null {
                continue
            }

            var ga = self._fn_group(cell_a)
            var gb = self._fn_group(rows[i].cell)
            if ga.size() == 0 || gb.size() == 0 {
                continue
            }

            var name = rows[i].name.describe(self.sc->ctx)
            if ga[0]->is_operator {
                name = "op " + OperatorFacts::symbol(ga[0])
            }

            for var x: usize = 0; x < ga.size(); ++x {
                for var y: usize = 0; y < gb.size(); ++y {
                    if twin {
                        self._twin_ext_members(
                            name,
                            ga[x],
                            gb[y],
                            gen,
                            &sub,
                            own_a,
                            own_b,
                        )

                        continue
                    }

                    self._merge_ext_members(name, ga[x], gb[y], gen, &sub)
                }
            }
        }
    }

    /// One member of each of two blocks of one scope struct, with R(a)'s
    /// skips: a poisoned side, sibling `eval if` branches, two transfer
    /// constructors, a `where` group.
    priv fn _merge_ext_members(self,
                               const name: string,
                               a:          *Declarations::FunctionDecl,
                               b:          *Declarations::FunctionDecl,
                               gen:        bool,
                               sub:        *Substitution) {
        if a->is_poisoned() || b->is_poisoned() {
            return
        }

        if self.sc->eval_branches.exclusive(a, b) {
            return
        }

        if a->transfer != Declarations::TransferKind::NotTransfer
            && b->transfer != Declarations::TransferKind::NotTransfer {
            return
        }

        if a->has_where() || b->has_where() {
            return
        }

        if gen {
            if self._ext_member_same(a, b, sub) {
                self._link(name, a, b, true)
            }

            return
        }

        if !self._one_entity(a, b) {
            self._check_move_overload(name, a, b)
            if !b->is_poisoned() {
                self._check_cxx_collision(name, a, b, null, "", "")
            }

            return
        }

        if !self._bounds_differ(a, b).is_empty() {
            return
        }

        self._link(name, a, b, true)
    }

    /// One member of each of two blocks whose targets are one class only to
    /// the backend (_merge_ext_pair's `twin`). They are never one Kairo
    /// entity and never candidates of one call, so nothing links and no
    /// move-overload rule applies: the one question is whether the backend
    /// would declare them as one member. `own_a` / `own_b` name each
    /// block's target in the message.
    priv fn _twin_ext_members(self,
                              const name:  string,
                              a:           *Declarations::FunctionDecl,
                              b:           *Declarations::FunctionDecl,
                              gen:         bool,
                              sub:         *Substitution,
                              const own_a: string,
                              const own_b: string) {
        if a->is_poisoned() || b->is_poisoned() {
            return
        }

        if self.sc->eval_branches.exclusive(a, b) {
            return
        }

        if a->has_where() || b->has_where() {
            return
        }

        var s: *Substitution? = null
        if gen {
            s = sub
        }

        self._check_cxx_collision(name, a, b, s, own_a, own_b)
    }

    /// Members `a` and `b` of two generic blocks, `b` read over `a`'s
    /// block's parameters through `sub`, have one signature (the rule of
    /// _same_signature). Two with generic parameters of their own are one
    /// member only as two definitions of one template (_one_template), with
    /// the blocks' and their own parameters bound together.
    priv fn _ext_member_same(self,
                             a:   *Declarations::FunctionDecl,
                             b:   *Declarations::FunctionDecl,
                             sub: *Substitution) -> bool {
        var s:  *Substitution = sub
        var own               = Substitution(self.sc)
        if a->generic_params.size() > 0 || b->generic_params.size() > 0 {
            var *ea? = decl_extension_of(a)
            var *eb? = decl_extension_of(b)
            if ea == &null || eb == &null || !a->has_body() || !b->has_body() {
                return false
            }

            if !own.bind_redecl(unwrap!(ea), unwrap!(eb)) || !own.bind_redecl(a, b) || !self._one_template(a, b, &own) {
                return false
            }

            s = &own
        }

        if a->is_variadic != b->is_variadic || a->params.size() != b->params.size() {
            return false
        }

        if OperatorFacts::is_postfix(a) != OperatorFacts::is_postfix(b) {
            return false
        }

        if self._is_conversion(a) && self._is_conversion(b) {
            var *ra? = self._return_canonical(a)
            var *rb? = self._return_canonical(b)
            if ra == &null || rb == &null {
                return false
            }

            rb = s->substitute(rb)
            if rb == &null || canon_unqual(ra) != canon_unqual(rb) {
                return false
            }
        }

        var const_is_identity = OperatorFacts::is_subscript(a)
            || OperatorFacts::is_arrow(a)
            || OperatorFacts::is_iteration(a)
        if const_is_identity && a->is_const() != b->is_const() {
            return false
        }

        for var i: usize = 0; i < a->params.size(); ++i {
            var *pa = a->params[i]
            var *pb = b->params[i]
            if is_null_addr(pa) || is_null_addr(pb) || pa->type_ == &null || pb->type_ == &null {
                return false
            }

            var *ca? = unwrap!(pa->type_)->canonical
            var *cb? = unwrap!(pb->type_)->canonical
            if ca == &null || cb == &null {
                return false
            }

            cb = s->substitute(cb)
            if cb == &null {
                return false
            }

            if pa->is_self != pb->is_self {
                return false
            }

            if pa->is_self {
                if !const_is_identity {
                    ca = canon_unqual(ca)
                    cb = canon_unqual(cb)
                }

                if ca != cb {
                    return false
                }

                continue
            }

            var sa = self._param_shape(pa, ca, false, false)
            var sb = self._param_shape(pb, cb, false, false)
            if sa.mode != sb.mode || sa.ty != sb.ty {
                return false
            }
        }

        return true
    }

    /// Stamp `where_lead` on every member of each `where` group in one cell.
    /// A group is the safe, unpoisoned functions sharing a guarded
    /// function's signature; its lead is the first of them in the cell,
    /// which holds a scope's declarations in source order. Runs after the
    /// pairwise loop, so a second fallback is already poisoned (R029E) and
    /// stays out, and so is anything else that loop rejected.
    priv fn _stamp_where_groups(self, const group: [*Declarations::FunctionDecl]) {
        for var i: usize = 0; i < group.size(); ++i {
            var *g = (group)[i]
            if !g->has_where() || g->is_unsafe() || g->is_poisoned() {
                continue
            }

            if g->where_lead != &null {
                continue
            }

            var lead: *Declarations::FunctionDecl? = null
            for var j: usize = 0; j < group.size(); ++j {
                var *m = (group)[j]
                if m->is_unsafe() || m->is_poisoned() {
                    continue
                }

                if m != g && !self._one_entity(m, g) && !self._alpha_same(m, g) {
                    continue
                }

                if lead == &null {
                    lead = m
                }

                m->where_lead = lead
            }
        }
    }

    /// The distinct FunctionDecls in a cell, or empty if the cell is not
    /// all-function.
    ///
    /// The identity guard is NOT a name dedup: a cell legitimately holds
    /// many different decls under one name, but the SAME *Decl twice is a
    /// walk bug upstream, and judging it here would report a function as a
    /// redefinition of itself. Same guard, same reason, as N(a).
    priv fn _fn_group(self, cell: *OverloadCell) -> [*Declarations::FunctionDecl] {
        var out: [*Declarations::FunctionDecl]
        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null {
                continue
            }

            if d->kind == DeclKind::RecoveryDecl { // parse recovery; diagnosed.
                continue
            }

            var *f? = dyn_cast<Declarations::FunctionDecl>(d)
            if f == &null { // not all-fn: N(a) owns it.
                return []
            }

            // A function specialization is its own entity and never links
            // into the primary's chain; pairing it is OverloadResolution's.
            if NameLookup::is_specialization(d) {
                continue
            }

            var seen = false
            for var j: usize = 0; j < out.size(); ++j {
                if out[j] == f {
                    seen = true
                    break
                }
            }

            if seen {
                continue
            }

            out.push(f)
        }

        return out
    }

    /// # function specializations

    /// Every scope, as _merge_in walks them: each cell holding an explicit
    /// function specialization (`fn <> p<i32>()`) is paired with its primary.
    priv fn _pair_specs_in(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        var type_body = dc->is_type_scope()
        if dc->dc_symbols != &null {
            var rows: [SymbolTable::Entry]
            unwrap!(dc->dc_symbols)->collect_entries(&rows)
            for var i: usize = 0; i < rows.size(); ++i {
                self._pair_specs(rows[i], type_body)
            }
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            if type_body && isa<Declarations::VisibilityGroupDecl>(d) {
                continue
            }

            for_each_unwrapped_decl(d, fn (x: *Decl) { self._descend(x) })
        }
    }

    /// A full specialization of a generic function is the C++ explicit
    /// specialization of one primary template in the same scope
    /// ([temp.expl.spec]): its arguments fill every generic parameter of the
    /// primary, and its signature is the primary's with them substituted.
    /// Pairing sets `instantiated_from` to the primary's representative,
    /// which is what codegen spells the specialization from. A call still
    /// resolves to the primary (OverloadResolution never takes a
    /// specialization as a candidate), exactly as C++ selects among primary
    /// templates only; the body that runs is the specialization's, chosen
    /// by C++ from the emitted `template <>` declaration.
    priv fn _pair_specs(self, e: SymbolTable::Entry, in_type_body: bool) {
        if is_null_addr(e.cell) {
            return
        }

        var specs: [*Declarations::FunctionDecl]
        var prims: [*Declarations::FunctionDecl]
        for var i: usize = 0; i < e.cell->size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                e.cell->get(i),
            )

            if f == &null || f->is_poisoned() {
                continue
            }

            if f->spec_kind == Declarations::SpecKind::Explicit {
                specs.push(f)
                continue
            }

            if NameLookup::is_specialization(f) || f->generic_params.size() == 0 {
                continue
            }

            var *r = cast<Declarations::FunctionDecl>(
                unwrap!(NameLookup::representative(f)),
            )

            var seen = false
            for var j: usize = 0; j < prims.size(); ++j {
                if prims[j] == r {
                    seen = true
                    break
                }
            }

            if !seen {
                prims.push(r)
            }
        }

        // `extend G<u8> { fn <U> m(self) ... }`: an extension member of one
        // instance that has a class method's name and signature replaces that
        // method's body for the instance; it is no overload beside it.
        for var i: usize = 0; i < e.cell->size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                e.cell->get(i),
            )

            if f != &null
                && !f->is_poisoned()
                && f->spec_kind != Declarations::SpecKind::Explicit
                && f->member_spec_of == &null
                && decl_extension_of(f) != &null {
                self._pair_instance_member(f)
            }
        }

        if specs.is_empty() {
            return
        }

        var name = e.name.describe(self.sc->ctx)
        if specs[0]->is_operator {
            name = "op " + OperatorFacts::symbol(specs[0])
        }

        // No primary in the specialization's own scope: at file scope, a
        // function specialization may specialize an imported primary
        // (generics.mdx, Function specializations). A record's may not: it
        // is extended instead.
        if prims.is_empty() && !in_type_body && e.name.is_ident() {
            self._imported_prims(specs[0], e.name.payload, &prims)
        }

        for var i: usize = 0; i < specs.size(); ++i {
            if decl_instantiated_from(unsafe (specs[i] as *Decl)) == &null {
                self._pair_spec(name, specs[i], &prims)
            }
        }

        // Two specializations for one argument list are one entity: a
        // declaration and its definition, or a redefinition (_link). Two
        // whose lists differ only in what the backend cannot tell apart
        // (`pick<*P>` and `pick<unsafe *P>`) are one C++ specialization
        // defined twice: R052E.
        var tu = TypeUtil(self.sc)
        for var i: usize = 0; i < specs.size(); ++i {
            var *a = specs[i]
            if a->is_poisoned() {
                continue
            }

            for var j: usize = i + 1; j < specs.size(); ++j {
                var *b = specs[j]
                if b->is_poisoned() || b->canonical_decl() == a->canonical_decl() {
                    continue
                }

                if self._same_spec(a, b, false) {
                    self._link(name, a, b, in_type_body)
                    continue
                }

                if self._same_spec(a, b, true) {
                    var ka = self._spec_label(name, a)
                    var kb = self._spec_label(name, b)
                    tu.report_cxx_twin(
                        a,
                        b,
                        f"'{ka}' and '{kb}' are the same C++ specialization on this target",
                        f"'{ka}' declared here",
                    )
                }
            }
        }
    }

    /// `a` and `b` specialize one primary at the same arguments; with `cxx`,
    /// at arguments that are one C++ type each (TypeUtil::cxx_same).
    priv fn _same_spec(self,
                       a:   *Declarations::FunctionDecl,
                       b:   *Declarations::FunctionDecl,
                       cxx: bool) -> bool {
        var *pa? = decl_instantiated_from(a)
        var *pb? = decl_instantiated_from(b)
        if pa == &null || pa != pb || a->spec_args.size() != b->spec_args.size() {
            return false
        }

        var tu = TypeUtil(self.sc)
        for var i: usize = 0; i < a->spec_args.size(); ++i {
            var *ta = a->spec_args[i]
            var *tb = b->spec_args[i]
            if is_null_addr(ta)
                || is_null_addr(tb)
                || ta->canonical == &null
                || tb->canonical == &null {
                return false
            }

            if ta->canonical == tb->canonical {
                continue
            }

            if !cxx || !tu.cxx_same(ta->canonical, tb->canonical, true) {
                return false
            }
        }

        return true
    }

    /// `pick<*P>`: a function specialization's name with its arguments.
    priv fn _spec_label(self, const name: string, f: *Declarations::FunctionDecl) -> string {
        var tu = TypeUtil(self.sc)
        var s  = name.copy() + "<"
        for var i: usize = 0; i < f->spec_args.size(); ++i {
            if i > 0 {
                s += ", "
            }

            var *t? = f->spec_args[i]
            if t != &null {
                s += tu.str_plain(unwrap!(t)->canonical)
            }
        }

        return s + ">"
    }

    priv fn _pair_spec(self,
                       const name: string,
                       s:          *Declarations::FunctionDecl,
                       prims:      *[*Declarations::FunctionDecl]) {
        var sd: *Decl = s
        // `extend <T> G<T> { fn <> m<i32>(self) ... }`: a specialization of a
        // class-body method, written in an extension of the class.
        if prims->is_empty() && decl_extension_of(sd) != &null {
            self._pair_member_spec(name, s)
            return
        }

        if prims->is_empty() {
            self.sc->diag->report(
                DiagID::R042E,
                s->range.start,
                f"'{name}' is declared as a specialization, but no primary template named '{name}' is visible here",
            ).first(s->name.range)->emit()
            s->poison()
            return
        }

        // C++ writes the member of an unspecialized class template's
        // explicit specialization only inside the class, and Kairo emits
        // member definitions out of line, where the enclosing parameters
        // would be left free ([temp.expl.spec]/17).
        var *dc? = sd->semantic_dc
        while dc != &null && dc->dc_owner != &null {
            if decl_generic_params(dc->dc_owner).size() > 0 {
                self.sc->diag->report(
                    DiagID::SC116E,
                    s->range.start,
                    f"an explicit specialization of '{name}' inside a generic type or extension is not supported; specialize a method of a generic class in an extension of it: `fn <> {name}<...>` in `extend <T> G<T>` for every instance, or the method itself in `extend G<X>` for one",
                ).first(s->name.range)->emit()
                s->poison()
                return
            }

            dc = unwrap!(dc->dc_owner)->semantic_dc
        }

        if s->is_operator {
            self.sc->diag->report(
                DiagID::SC116E,
                s->range.start,
                f"an explicit specialization of '{name}' is not yet supported",
            ).first(s->name.range)->emit()
            s->poison()
            return
        }

        var matches: [*Declarations::FunctionDecl]
        for var i: usize = 0; i < prims->size(); ++i {
            if self._spec_matches((*prims)[i], s) {
                matches.push((*prims)[i])
            }
        }

        if matches.size() != 1 {
            var what = if (matches.is_empty()) => ("matches no primary template")
                       else => "matches more than one primary template"
            var b = self.sc->diag->report(
                DiagID::SC330E,
                s->range.start,
                f"explicit specialization of '{name}' {what}: its generic arguments and signature must be a primary's with those arguments substituted",
            )

            b.first(s->name.range)
            var cands = if (matches.is_empty()) => (prims) else => (&matches)
            for var i: usize = 0; i < cands->size(); ++i {
                b.note(
                    DiagCode(DiagID::SC330N),
                    (*cands)[i]->range.start,
                    "primary template is here",
                )->child_first((*cands)[i]->name.range)
            }

            b.emit()
            s->poison()
            return
        }

        var *p   = matches[0]
        var what = self._spec_disagrees(p, s)
        if what.size() > 0 {
            var b = self.sc->diag->report(
                DiagID::SC330E,
                s->range.start,
                f"explicit specialization of '{name}' differs from its primary template in {what}",
            )

            b.first(s->name.range)
            b.note(
                DiagCode(DiagID::SC330N),
                p->range.start,
                "primary template is here",
            )->child_first(p->name.range)
            b.emit()
            s->poison()
            return
        }

        decl_set_instantiated_from(sd, p)
        // Away from its primary's module the specialization is in no scope
        // the primary's users read: the registry carries it to every TU that
        // declares the primary (EmitPlan::_admit_specs).
        if NameLookup::tu_of(sd->semantic_dc) != NameLookup::tu_of(
            p->semantic_dc,
        ) {
            self.sc->instances->register_fn_spec(
                NameLookup::representative(p),
                sd,
            )
        }
    }

    /// The generic functions named `imm` that the import overlay of `s`'s
    /// file brings in, when `s` is written at that file's top level.
    priv fn _imported_prims(self,
                            s:     *Declarations::FunctionDecl,
                            imm:   u32,
                            prims: *[*Declarations::FunctionDecl]) {
        var *dc?                 = s->semantic_dc
        var *tu?                 = self.sc->tu
        var tu_dc: *DeclContext? = tu
        if dc == &null || tu == &null || dc != tu_dc {
            return
        }

        if tu->import_overlay == &null {
            return
        }

        var *cell? = unwrap!(tu->import_overlay)->lookup_ident(imm)
        if cell == &null {
            return
        }

        for var i: usize = 0; i < cell->size(); ++i {
            var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
                cell->get(i),
            )

            if f == &null
                || f->is_poisoned()
                || f->generic_params.size() == 0
                || NameLookup::is_specialization(f) {
                continue
            }

            var *r = cast<Declarations::FunctionDecl>(
                unwrap!(NameLookup::representative(f)),
            )

            var seen = false
            for var j: usize = 0; j < prims->size(); ++j {
                if (*prims)[j] == r {
                    seen = true
                    break
                }
            }

            if !seen {
                prims->push(r)
            }
        }
    }

    /// # member specializations

    /// The class `f`'s extension extends, and that extension's target, when
    /// the target is a Kairo class (or struct) record whose body is its
    /// primary's: no partial or explicit specialization of the record
    /// supplies it. Null otherwise.
    priv fn _member_owner(self, f: *Declarations::FunctionDecl) -> *Decl? {
        self._mo_rt = &null
        var *ext? = decl_extension_of(f)
        if ext == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
            return &null
        }

        var *rt? = dyn_cast_if_present<RecordType>(
            canon_unqual(unwrap!(ext->target)->canonical),
        )

        if rt == &null || rt->decl == &null {
            return &null
        }

        var *cls? = rt->decl
        if decl_is_instance(cls) {
            cls = decl_instantiated_from(cls)
        }

        cls = NameLookup::representative(cls)
        if cls == &null
            || (!isa<Declarations::ClassDecl>(cls) && !isa<Declarations::StructDecl>(cls))
            || NameLookup::is_specialization(cls)
            || NameLookup::tu_of(cls->semantic_dc) == &null {
            return &null
        }

        var *body? = self.sc->record_body(rt)
        if body != &null && NameLookup::representative(body) != cls {
            return &null
        }

        self._mo_rt = rt
        return cls
    }

    /// The class-body methods of `cls` named as `f`.
    priv fn _class_methods_named(self,
                                 cls: *Decl,
                                 f:   *Declarations::FunctionDecl,
                                 out: *[*Declarations::FunctionDecl]) {
        var tu = TypeUtil(self.sc)
        var nm = tu.decl_name(f)
        var ms = decl_methods(cls)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if is_null_addr(m) || m->is_poisoned() || m->is_operator {
                continue
            }

            if tu.decl_name(m) != nm {
                continue
            }

            var *r = cast<Declarations::FunctionDecl>(
                unwrap!(NameLookup::representative(m)),
            )

            var seen = false
            for var j: usize = 0; j < out->size(); ++j {
                if (*out)[j] == r {
                    seen = true
                    break
                }
            }

            if !seen {
                out->push(r)
            }
        }
    }

    /// `f`'s signature is `m`'s with the class's parameters read as `xs`
    /// and `m`'s own as `ys`: the same parameter types and modes, return
    /// type, receiver and qualifiers.
    priv fn _member_sig_matches(self,
                                cls: *Decl,
                                m:   *Declarations::FunctionDecl,
                                f:   *Declarations::FunctionDecl,
                                xs:  *[*Type],
                                ys:  *[*Type]) -> bool {
        if m->params.size() != f->params.size() || m->is_variadic || f->is_variadic {
            return false
        }

        if m->is_method() != f->is_method()
            || m->is_const() != f->is_const()
            || m->is_unsafe() != f->is_unsafe()
            || m->is_eval() != f->is_eval()
            || m->is_panic() != f->is_panic()
            || m->is_noreturn != f->is_noreturn {
            return false
        }

        var sub = Substitution(self.sc)
        for var i: usize = 0; i < xs->size(); ++i {
            sub.bind(cls, i as u32, (*xs)[i])
        }

        var links: [*Decl]
        NameLookup::collect_chain(m, &links)
        for var l: usize = 0; l < links.size(); ++l {
            var *cur = cast<Declarations::FunctionDecl>(links[l])
            for var j: usize = 0; j < ys->size() && j < cur->generic_params.size(); ++j {
                sub.bind(links[l], j as u32, (*ys)[j])
            }
        }

        for var i: usize = 0; i < m->params.size(); ++i {
            var *pp = m->params[i]
            var *fp = f->params[i]
            if is_null_addr(pp) || is_null_addr(fp) || pp->is_self != fp->is_self {
                return false
            }

            if pp->is_self {
                continue
            }

            if pp->mode != fp->mode || pp->type_ == &null || fp->type_ == &null {
                return false
            }

            var *pc? = unwrap!(pp->type_)->canonical
            var *fc? = unwrap!(fp->type_)->canonical
            if pc == &null || fc == &null {
                return false
            }

            var *pt? = sub.substitute(pc)
            if pt == &null || canon_unqual(pt) != canon_unqual(fc) {
                return false
            }
        }

        // An inferred return (an expression body with no `->`) is known only
        // after the typer; the C++ check sees it.
        if self._return_unwritten(m) || self._return_unwritten(f) {
            return true
        }

        var *mr? = self._return_canonical(m)
        var *fr? = self._return_canonical(f)
        if mr == &null || fr == &null {
            return false
        }

        var *mt? = sub.substitute(mr)
        return mt != &null && canon_unqual(mt) == canon_unqual(fr)
    }

    /// Why `m` cannot be specialized from an extension, or "".
    priv fn _member_spec_refused(self,
                                 cls: *Decl,
                                 m:   *Declarations::FunctionDecl,
                                 ext: *Declarations::ExtensionDecl?) -> string {
        var tu = TypeUtil(self.sc)
        if tu.decl_name(m) == tu.decl_name(cls) {
            return "of a constructor"
        }

        if m->abi == Declarations::AbiKind::Virtual
            || m->abi == Declarations::AbiKind::Override
            || m->overrides_virtual {
            return "of a virtual method"
        }

        if m->requires_clause != &null || decl_requires_clause(ext) != &null {
            return "under a `requires` clause or bounds"
        }

        for var i: usize = 0; i < m->generic_params.size(); ++i {
            var *gp = m->generic_params[i]
            if is_null_addr(gp) || gp->is_pack || gp->is_const_param {
                return "of a method with a pack or value parameter"
            }
        }

        var cgs = decl_generic_params(cls)
        for var i: usize = 0; i < cgs.size(); ++i {
            if is_null_addr(cgs[i]) || cgs[i]->is_pack || cgs[i]->is_const_param {
                return "of a member of a class with a pack or value parameter"
            }
        }

        var *dc? = cls->semantic_dc
        while dc != &null && dc->dc_owner != &null {
            if decl_generic_params(dc->dc_owner).size() > 0 {
                return "of a member of a class nested in a generic one"
            }

            dc = unwrap!(dc->dc_owner)->semantic_dc
        }

        return ""
    }

    priv fn _member_refuse(self,
                           f:          *Declarations::FunctionDecl,
                           const name: string,
                           const why:  string) {
        self.sc->diag->report(
            DiagID::SC116E,
            f->range.start,
            f"a specialization of '{name}' {why} is not yet supported",
        ).first(f->name.range)->emit()
        f->poison()
    }

    /// The target's arguments when they are concrete (`extend G<u8>`), or
    /// the extension's own parameters when the target is the identity
    /// pattern (`extend <T> G<T>`); false for any other pattern. `fixed`:
    /// the target names one instance.
    priv fn _member_target_args(self,
                                cls:   *Decl,
                                rt:    *RecordType,
                                ext:   *Declarations::ExtensionDecl?,
                                xs:    *[*Type],
                                fixed: *bool) -> bool {
        var cgs = decl_generic_params(cls)
        var egs = decl_generic_params(ext)
        if rt->args.size() != cgs.size() {
            return false
        }

        if egs.size() == 0 {
            for var i: usize = 0; i < rt->args.size(); ++i {
                if is_null_addr(rt->args[i]) || rt->args[i]->is_dependent() {
                    return false
                }

                xs->push(rt->args[i])
            }

            *fixed = true
            return true
        }

        if egs.size() != cgs.size() {
            return false
        }

        var *xr? = NameLookup::representative(ext)

        for var i: usize = 0; i < egs.size(); ++i {
            var *gp? = self.sc->types->generic_param(xr, i as u32, false)
            if rt->args[i] != gp {
                return false
            }

            xs->push(unwrap!(gp))
        }

        *fixed = false
        return true
    }

    /// `fn <> m<i32>` in an extension of the class that declares the generic
    /// method `m`: every instance the extension covers (`extend <T> G<T>`,
    /// or one, `extend G<u8>`) takes this body for those arguments.
    priv fn _pair_member_spec(self, const name: string, s: *Declarations::FunctionDecl) {
        var *cls? = self._member_owner(s)
        var *rt?  = self._mo_rt
        var *ext? = decl_extension_of(s)
        if cls == &null {
            self.sc->diag->report(
                DiagID::R042E,
                s->range.start,
                f"'{name}' is declared as a specialization, but no primary template named '{name}' is visible here",
            ).first(s->name.range)->emit()
            s->poison()
            return
        }

        var xs:   [*Type]
        var fixed         = false
        if !self._member_target_args(cls, unwrap!(rt), ext, &xs, &fixed) {
            self._member_refuse(
                s,
                name,
                "in an extension of a pattern other than every instance (`extend <T> G<T>`) or one instance",
            )

            return
        }

        var ms: [*Declarations::FunctionDecl]
        self._class_methods_named(cls, s, &ms)
        var matches: [*Declarations::FunctionDecl]
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if m->generic_params.size() != s->spec_args.size() || m->generic_params.size() == 0 {
                continue
            }

            var ys: [*Type]
            var ok          = true
            for var j: usize = 0; j < s->spec_args.size(); ++j {
                var *a = s->spec_args[j]
                if is_null_addr(a) || a->canonical == &null || unwrap!(a->canonical)->is_dependent() {
                    ok = false
                    break
                }

                ys.push(unwrap!(a->canonical))
            }

            if ok && self._member_sig_matches(cls, m, s, &xs, &ys) {
                matches.push(m)
            }
        }

        if matches.size() != 1 {
            var what = if (matches.is_empty()) => ("matches no generic method of its class")
                       else => "matches more than one generic method of its class"
            var b = self.sc->diag->report(
                DiagID::SC330E,
                s->range.start,
                f"explicit specialization of '{name}' {what}: its generic arguments and signature must be the method's with those arguments substituted",
            )

            b.first(s->name.range)
            var cands = if (matches.is_empty()) => (&ms) else => (&matches)
            for var i: usize = 0; i < cands->size(); ++i {
                b.note(
                    DiagCode(DiagID::SC330N),
                    (*cands)[i]->range.start,
                    "primary template is here",
                )->child_first((*cands)[i]->name.range)
            }

            b.emit()
            s->poison()
            return
        }

        var *m  = matches[0]
        var why = self._member_spec_refused(cls, m, ext)
        if why.size() > 0 {
            self._member_refuse(s, name, why)
            return
        }

        s->member_spec_of = m
        decl_set_instantiated_from(s, m)

        self.sc->instances->register_fn_spec(m, s)
    }

    /// An extension member of one instance of a generic class (`extend
    /// G<u8> { fn <U> m(self) ... }`) with a class method's name and, at
    /// that instance, its signature: it replaces the method's body for that
    /// instance, for every argument list of the method's own parameters.
    /// One that does not match stays an ordinary extension member.
    priv fn _pair_instance_member(self, f: *Declarations::FunctionDecl) {
        var *cls? = self._member_owner(f)
        var *rt?  = self._mo_rt
        if cls == &null || decl_generic_params(cls).size() == 0 {
            return
        }

        var *ext?         = decl_extension_of(f)
        var xs:   [*Type]
        var fixed         = false
        if !self._member_target_args(cls, unwrap!(rt), ext, &xs, &fixed) || !fixed {
            return
        }

        var ms: [*Declarations::FunctionDecl]
        self._class_methods_named(cls, f, &ms)
        var *fr? = NameLookup::representative(f)
        for var i: usize = 0; i < ms.size(); ++i {
            var *m = ms[i]
            if m->generic_params.size() != f->generic_params.size() {
                continue
            }

            var ys: [*Type]
            for var j: usize = 0; j < f->generic_params.size(); ++j {
                ys.push(unwrap!(self.sc->types->generic_param(fr, j as u32, false)))
            }

            if !self._member_sig_matches(cls, m, f, &xs, &ys) {
                continue
            }

            var tu  = TypeUtil(self.sc)
            var why = self._member_spec_refused(cls, m, ext)
            if why.size() > 0 {
                self._member_refuse(f, tu.decl_name(f), why)

                return
            }

            for var j: usize = 0; j < f->generic_params.size(); ++j {
                var *gp = f->generic_params[j]
                if is_null_addr(gp) || gp->is_pack || gp->is_const_param {
                    self._member_refuse(
                        f,
                        tu.decl_name(f),
                        "of a method with a pack or value parameter",
                    )

                    return
                }
            }

            f->member_spec_of = m
            self.sc->instances->register_fn_spec(m, f)

            return
        }
    }

    /// `s`'s arguments fill `p`'s generic parameters one for one, and
    /// `s`'s parameters are `p`'s with them substituted, mode for mode.
    priv fn _spec_matches(self,
                          p: *Declarations::FunctionDecl,
                          s: *Declarations::FunctionDecl) -> bool {
        if p->generic_params.size() != s->spec_args.size() || s->generic_params.size() > 0 {
            return false
        }

        if p->is_variadic || s->is_variadic || p->params.size() != s->params.size() {
            return false
        }

        var *sub? = self._spec_substitution(p, s)
        if sub == &null {
            return false
        }

        for var i: usize = 0; i < p->params.size(); ++i {
            var *pp = p->params[i]
            var *sp = s->params[i]
            if is_null_addr(pp) || is_null_addr(sp) || pp->type_ == &null || sp->type_ == &null {
                return false
            }

            if pp->is_self != sp->is_self || pp->mode != sp->mode {
                return false
            }

            var *pc? = unwrap!(pp->type_)->canonical
            var *sc? = unwrap!(sp->type_)->canonical
            if pc == &null || sc == &null {
                return false
            }

            var *pt? = sub->substitute(pc)
            if pt == &null || canon_unqual(pt) != canon_unqual(sc) {
                return false
            }
        }

        return true
    }

    /// `p`'s generic parameters bound to `s`'s arguments, on every link
    /// of `p`'s chain: a parameter's canonical names the link that was the
    /// representative when T resolved it. Null when an argument is not a
    /// resolved concrete type.
    priv fn _spec_substitution(self,
                               p: *Declarations::FunctionDecl,
                               s: *Declarations::FunctionDecl) -> *Substitution? {
        for var i: usize = 0; i < p->generic_params.size(); ++i {
            var *gp = p->generic_params[i]
            var *a  = s->spec_args[i]
            if is_null_addr(gp) || gp->is_pack || gp->is_const_param {
                return &null
            }

            if is_null_addr(a) || a->canonical == &null || unwrap!(a->canonical)->is_dependent() {
                return &null
            }
        }

        self._spec_sub = Substitution(self.sc)
        var links: [*Decl]
        NameLookup::collect_chain(p, &links)
        for var l: usize = 0; l < links.size(); ++l {
            var *cur = cast<Declarations::FunctionDecl>(links[l])
            for var i: usize = 0; i < cur->generic_params.size(); ++i {
                self._spec_sub.bind(
                    links[l],
                    i as u32,
                    s->spec_args[i]->canonical,
                )
            }
        }

        return &self._spec_sub
    }

    /// What `s`, already matching `p`'s parameters, disagrees with `p`
    /// on, or "" when nothing: C++ gives an explicit specialization the
    /// primary's function type with the arguments substituted, and Kairo
    /// types every call against the primary's declaration.
    priv fn _spec_disagrees(self,
                            p: *Declarations::FunctionDecl,
                            s: *Declarations::FunctionDecl) -> string {
        if p->is_const() != s->is_const() {
            return "'const'"
        }

        if p->is_unsafe() != s->is_unsafe() {
            return "'unsafe'"
        }

        if p->is_async() != s->is_async() {
            return "'async'"
        }

        if p->is_eval() != s->is_eval() {
            return "'eval'"
        }

        if p->is_panic() != s->is_panic() {
            return "'panic'"
        }

        if p->is_noreturn != s->is_noreturn {
            return "its return type"
        }

        // An inferred return (an expression body with no `->`) is known only
        // after the typer; the C++ type check sees it.
        if self._return_unwritten(p) || self._return_unwritten(s) {
            return ""
        }

        var *pr? = self._return_canonical(p)
        var *sr? = self._return_canonical(s)
        if pr == &null || sr == &null {
            return "its return type"
        }

        var *sub? = self._spec_substitution(p, s)
        if sub == &null {
            return "its return type"
        }

        var *pt? = sub->substitute(pr)
        if pt == &null || pt != sr {
            return "its return type"
        }

        return ""
    }

    /// # R(b): out-of-line definitions

    /// `fn Class::method` never entered a table. N(a) resolved the
    /// qualifier and set semantic_dc to the owning type, then stopped:
    /// picking WHICH overload the definition defines needs signatures.
    ///
    /// A definition matching no in-class signature is an error HERE. N(a)'s
    /// check was weaker on purpose: it only asked whether the NAME exists
    /// in the type, which passes for `fn Foo::bump(x: i32)` against an
    /// in-class `fn bump()`.
    ///
    /// `late`: those written in a branch of an `eval if` the late fold
    /// decided (run_late), else every other one.
    priv fn _merge_out_of_line(self, tu: *TranslationUnit, late: bool) {
        for var i: usize = 0; i < tu->out_of_line.size(); ++i {
            var *d = *tu->out_of_line.get(i)
            if is_null_addr(d) || self.sc->eval_branches.filed(d) != late {
                continue
            }

            if d->is_poisoned() { // N(a) diagnosed the qualifier.
                continue
            }

            var *f? = dyn_cast<Declarations::FunctionDecl>(d)
            if f == &null {
                continue
            }

            if f->semantic_dc == &null { // unattached; N(a) diagnosed.
                continue
            }

            var *home?  = f->semantic_dc
            var *owner? = unwrap!(home)->owner_decl()
            var nm = if (f->is_operator) => ("op " + OperatorFacts::symbol(f))
                     else => self.sc->ctx->get_spelling(f->name)
            var *cell? = self._name_cell(unwrap!(home), f)
            // No such name: N(a) diagnosed it, or left it to the late run.
            var group: [*Declarations::FunctionDecl]
            if cell != &null {
                group = self._fn_group(unwrap!(cell))
            } else if !late {
                continue
            }

            // Generic overloads differing only in their constraints share a
            // shape: the one whose constraints agree is the declaration this
            // defines. Any other same-shape one is the fallback, and _link
            // then reports what it disagrees about.
            var hit: *Declarations::FunctionDecl? = null
            for var j: usize = 0; j < group.size(); ++j {
                if group[j] == f {
                    continue
                }

                if !self._same_signature(group[j], f) {
                    continue
                }

                if hit == &null {
                    hit = group[j]
                }

                if self._bounds_differ(group[j], f, true).is_empty() {
                    hit = group[j]
                    break
                }
            }

            if hit == &null {
                var hm = self._dc_name(home)
                // A C++ class template's members exist per instance, so no
                // signature matches here; "does not match" would send the
                // user hunting for a typo. EmitIR::_foreign_def reports the
                // same gap for a static member, which does match.
                if decl_in_cxx_template(owner) {
                    var b = self.sc->diag->report(
                        DiagID::SC116E,
                        f->range.start,
                        f"defining '{hm}::{nm}' in Kairo is not yet supported: it is a member of a C++ class template",
                    )

                    b.first(f->range, "write this definition in C++")
                    b.note(
                        DiagCode(DiagID::SC116N),
                        unwrap!(owner)->range.start,
                        declared_here(),
                    )->child_first(unwrap!(owner)->range)
                    b.emit()
                    f->poison()
                    continue
                }

                var b = self.sc->diag->report(
                    DiagID::R031E,
                    f->range.start,
                    f"out-of-line definition of '{nm}' does not match any declaration in '{hm}'",
                )

                b.first(f->range)
                // `p: *[u8; W]`, W undecided: the parameter has no type to
                // compare until the late fold, which runs after this match.
                // The note names that cause; nothing reports it later.
                for var i: usize = 0; i < f->params.size(); ++i {
                    var *pd = f->params[i]
                    if !is_null_addr(pd) && pd->type_ != &null && unwrap!(pd->type_)->waits_for_fold() {
                        b.note(
                            DiagCode(DiagID::R031N),
                            pd->range.start,
                            "this parameter's type reads an 'eval' constant that an 'eval if' not decided yet declares; it cannot take part in the match",
                        )->child_first(unwrap!(pd->type_)->range)
                        break
                    }
                }

                b.emit()
                f->poison()
                continue
            }

            // An out-of-line def is in no table, so `cell` holds only the
            // IN-CLASS declaration: two out-of-line definitions of one
            // member never meet through it. They meet on the CHAIN, because
            // the first one linked into it, so ask the chain before
            // linking this one in, or the second links as happily as the
            // first and nothing collides.
            //
            // Checked here rather than in _link because _link's both-bodies
            // branch compares `cur` against `prev` only, and `prev` is the
            // bodyless in-class declaration in both passes.
            var unsafe *prior = hit->definition()
            if prior != &null && (prior as usize) != (f as usize) {
                var b = self.sc->diag->report(
                    DiagID::R029E,
                    f->range.start,
                    f"redefinition of '{nm}'",
                )

                b.first(f->range)->note(
                    DiagCode(DiagID::R029N),
                    prior->range.start,
                    f"previous definition of '{nm}' is here",
                )->child_first(prior->range)
                self.sc->note_macro_origin(&b, f)
                b.emit()
                f->poison()
                continue
            }

            // A default belongs to the in-class declaration: the class is the
            // interface, and an out-of-line definition may sit in a file some
            // callers never import, so a default here would apply to some calls
            // and not others. Cleared once diagnosed, so _check_defaults_once
            // does not report the same default a second time and CallLowering
            // never mints a thunk for it. f is NOT poisoned: it still links, so
            // its body resolves and uses of the method do not cascade.
            for var j: usize = 0; j < f->params.size(); ++j {
                var *p = f->params[j]
                if is_null_addr(p) || p->default_val == &null {
                    continue
                }

                // An unnamed parameter's name is the empty Token, which
                // asserts when spelled.
                var what = if (p->unname) => (f"parameter {j}")
                           else => f"'{self.sc->ctx->get_spelling(p->name)}'"
                self.sc->diag->report(
                    DiagID::R056E,
                    unwrap!(p->default_val)->range.start,
                    f"a default argument for {what} cannot be written on an out-of-line definition; write it on the in-class declaration",
                ).first(unwrap!(p->default_val)->range)->note(
                    DiagCode(DiagID::R056N),
                    hit->range.start,
                    "the in-class declaration, where defaults go",
                )->child_first(hit->range)->emit()
                p->default_val = &null
            }

            // How visible a member is belongs to the in-class declaration
            // too: a keyword here would be a second answer, and every reader
            // takes the declaration's (DeclFacts::visibility_decl). Cleared
            // once diagnosed, so the declaration's is the only one left.
            if f->visibility != VisibilityKind::None && unwrap!(home)->is_type_scope() {
                var vr = f->visibility_range()
                var b = self.sc->diag->report(
                    DiagID::R071E,
                    if (vr.is_valid()) => (vr.start) else => f->range.start,
                    f"a visibility keyword cannot be written on the out-of-line definition of '{nm}'; it takes the visibility of its in-class declaration",
                )

                if vr.is_valid() {
                    b.first(vr)
                    b.remove(vr, "remove the keyword")
                }

                b.note(
                    DiagCode(DiagID::R071N),
                    hit->range.start,
                    "the in-class declaration, where the visibility goes",
                )->child_first(hit->range)
                b.emit()
                f->set_visibility(VisibilityKind::None, SourceRange::invalid())
            }

            // File-scope rule, deliberately: the out-of-line definition is
            // not part of the member-specification, so it may legally pair
            // with the in-class declaration.
            self._link(nm, hit, f, false)
        }
    }

    /// The cell of `f`'s name in `home`, where an out-of-line `f` is
    /// defined (R(b)) or a header twin of `f` would be declared (R(d)).
    priv fn _name_cell(self, home: *DeclContext, f: *Declarations::FunctionDecl) -> *OverloadCell? {
        // Same lazy-fill hazard as N(a): a partly filled imported table
        // hands back a cell missing the overload this def defines.
        var *owner? = home->owner_decl()
        if owner != &null {
            MemberLookup::ensure_filled(self.sc, owner)
        }

        // Cross-TU safe (see NameResolution::_attach_out_of_line): a raw
        // lookup_symbol with this TU's imm probes an imported record's
        // table with the wrong key and returns ANOTHER member's cell.
        // An operator's name is its op_token (NameResolution::
        // _attach_out_of_line): its empty name token is never spelled.
        var ml = MemberLookup(self.sc)
        var nm = if (f->is_operator) => ("") else => self.sc->ctx->get_spelling(f->name)
        return ml.in_scope(
            home,
            NameLookup::member_key(self.sc->ctx, f, home),
            nm,
        )
    }

    /// # R(d): header twins

    /// A TU with no header behind it (no ForeignInstantiate) has nothing to
    /// collide with. One Speller for the TU: it caches the module segments.
    priv fn _check_header_twins(self, tu: *TranslationUnit) {
        if self.sc->foreign == &null {
            return
        }

        var psym: *PreprocessorSymbolTable? = unwrap!(self.sc->foreign)->psym
        if psym == null {
            return
        }

        var cg = CodegenContext(self.sc->ctx, &null, psym, &null)
        var sp = Speller(&cg)
        self._check_header_twins_in(tu, &sp)
    }

    /// Every free function of `dc` and of the `module` blocks under it.
    priv fn _check_header_twins_in(self, dc: *DeclContext?, sp: *Speller) {
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if is_null_addr(d) {
                continue
            }

            for_each_unwrapped_decl(
                d,
                fn (x: *Decl) {
                    if isa<Declarations::ModuleDecl>(x) {
                        self._check_header_twins_in(
                            NameLookup::context_of(x),
                            sp,
                        )

                        return
                    }

                    var *f? = dyn_cast<Declarations::FunctionDecl>(x)
                    if f != &null {
                        self._check_header_twin(unwrap!(f), sp)
                    }
                },
            )
        }
    }

    /// `f` against the functions a header declares in the C++ namespace
    /// `f` is spelled in (Speller::ns_segments, the backend's own answer),
    /// reached from the file as the qualifier of `fn lib::detail::f` is
    /// (NameLookup::walk_qualifier). A twin has the C++ signature the
    /// backend writes for `f` (the exact form of _same_signature): a
    /// Kairo `const x: T` of a record is the header's `const T&`, a plain
    /// `x: T` its `T`. An `ffi` function may redeclare its twin, and takes
    /// its `noexcept`: C++ rejects a redeclaration that leaves it out. An
    /// `ffi "c"` one is C's by name alone, in whatever namespace.
    priv fn _check_header_twin(self, f: *Declarations::FunctionDecl, sp: *Speller) {
        if f->is_poisoned()
            || f->is_out_of_line()
            || f->clang_decl != &null
            || f->is_operator
            || f->generic_params.size() > 0
            || NameLookup::is_specialization(f)
            || Speller::member_owner(f, true) != &null {
            return
        }

        if f->is_ffi_c() {
            var *h? = unwrap!(self.sc->foreign)->header_c_function(
                self.sc->ctx->get_spelling(f->name),
            )

            f->ffi_noexcept    = h != &null && h->ffi_noexcept
            f->ffi_header_twin = ForeignInstantiate::decl_c_unspecified(h)
            return
        }

        var segs = sp->ns_segments(f)
        if segs.size() == 0 {
            return
        }

        var imms: [u32]
        for var i: usize = 0; i < segs.size(); ++i {
            imms.push(self.sc->imm_table()->find_ident(segs[i]))
        }

        var nt                     = decl_name_tok(f).range
        var file_dc: *DeclContext? = self.sc->tu
        var path = self.sc->lookup.walk_qualifier(
            file_dc,
            imms,
            segs,
            nt.start.id,
        )

        if path.size() < segs.size() {
            return
        }

        var *ns? = path[path.size() - 1]
        if !isa_and_present<Declarations::ModuleDecl>(ns) {
            return
        }

        var *home? = NameLookup::context_of(ns)
        if home == &null {
            return
        }

        var *cell? = self._name_cell(unwrap!(home), f)
        if cell == &null {
            return
        }

        var nm    = self.sc->ctx->get_spelling(f->name)
        var group = self._fn_group(cell)
        for var j: usize = 0; j < group.size(); ++j {
            var *cxx = group[j]
            if cxx == f || !self._cxx_owned(cxx) || !self._same_signature(cxx, f, true) {
                continue
            }

            if f->has_ffi_linkage() {
                f->ffi_noexcept = cxx->ffi_noexcept
                return
            }

            // `::lib::detail::twice` -> `lib::detail::`, the qualifier the
            // header's own name carries.
            var q = decl_cxx_spelling(cxx)
            if q.starts_with("::") {
                q = q[2..q.size()].copy()
            }

            if !q.ends_with(nm) {
                continue
            }

            var qual = q[0..q.size() - nm.size()].copy()
            var b = self.sc->diag->report(
                DiagID::R091E,
                nt.start,
                f"'{nm}' has the signature of the C++ function '{q}' a header declares; a plain function cannot redeclare it, define it with its qualified name",
            )

            b.first(nt, f"a second declaration of '{q}'")
            b.note(DiagCode(DiagID::R091N), cxx->range.start, declared_here())->child_first(
                cxx->range,
            )

            b.insert(nt.start, qual, f"define '{q}' with its qualified name")
            b.emit()
            f->poison()
            return
        }
    }

    /// True when `d`'s names live outside this TU: another TU's decl, or
    /// (post-extraction) a decl clang owns. Mirrors
    /// TypeResolution::_foreign: same question, same answer.
    priv fn _foreign(self, d: *Decl) -> bool {
        var *c? = NameLookup::ctx_of(d)
        return c != &null && c != self.sc->ctx
    }

    /// # signature identity

    /// Two GENERIC functions whose signatures are one up to the names of
    /// their generic parameters (`fn <T> f(x: T, n: i32)` twice): each
    /// parameter's canonical, read over `a`'s parameters (Substitution::
    /// bind_alpha), is `a`'s, mode for mode. Only a `where` group asks
    /// (Compiler/Spec/Generics.md#where-groups-on-generic-functions); _same_signature keeps saying no to dependent pairs.
    priv fn _alpha_same(self,
                        a: *Declarations::FunctionDecl,
                        b: *Declarations::FunctionDecl) -> bool {
        if a->generic_params.size() == 0 || a->generic_params.size() != b->generic_params.size() {
            return false
        }

        if a->is_variadic != b->is_variadic || a->params.size() != b->params.size() {
            return false
        }

        if a->is_operator || b->is_operator {
            return false
        }

        var sub = Substitution(self.sc)
        if !sub.bind_alpha(a, b) {
            return false
        }

        for var i: usize = 0; i < a->params.size(); ++i {
            var *pa = a->params[i]
            var *pb = b->params[i]
            if is_null_addr(pa) || is_null_addr(pb) || pa->type_ == &null || pb->type_ == &null {
                return false
            }

            if pa->is_self != pb->is_self || pa->mode != pb->mode {
                return false
            }

            var *ca? = unwrap!(pa->type_)->canonical
            var *cb? = unwrap!(pb->type_)->canonical
            if ca == &null || cb == &null {
                return false
            }

            var *sb? = sub.substitute(cb)
            if sb == &null || canon_unqual(sb) != canon_unqual(ca) {
                return false
            }
        }

        return true
    }

    /// See the header for what is in and what is out, and why each
    /// exclusion is load-bearing.
    priv fn _same_signature(self,
                            a:     *Declarations::FunctionDecl,
                            b:     *Declarations::FunctionDecl,
                            exact: bool = false) -> bool {
        // Generic arity first: `fn <T> f(x: T)` and `fn f(x: i32)` are not
        // one entity however their parameters canonicalize. Cheap, and it
        // short-circuits the dependent cases below.
        if a->generic_params.size() != b->generic_params.size() {
            return false
        }

        // The trailing pack is part of the function type. In practice the
        // pack parameter is IN params with a VariadicPackType, so the loop
        // below would catch it. This is a cheap guard against a shape
        // where the flag is set without a corresponding param node.
        if a->is_variadic != b->is_variadic {
            return false
        }

        if a->params.size() != b->params.size() {
            return false
        }

        // Prefix and postfix `++`/`--` are one name cell and two entities.
        if OperatorFacts::is_postfix(a) != OperatorFacts::is_postfix(b) {
            return false
        }

        // `op as` is overloaded on its TARGET (casting.mdx, User-Defined
        // Conversions): `-> i32` and `-> i64` take the same `self` and are
        // two conversions, as `operator int` and `operator long` are two to
        // C++. The return type is the identity here and nowhere else; an
        // inferred one (expression body) is not known yet and keeps the
        // old answer.
        if self._is_conversion(a) && self._is_conversion(b) {
            var *ra? = self._return_canonical(a)
            var *rb? = self._return_canonical(b)
            if !self._return_unwritten(a)
                && !self._return_unwritten(b)
                && ra != &null
                && rb != &null
                && canon_unqual(ra) != canon_unqual(self._alpha_ret(a, b, rb)) {
                return false
            }
        }

        // Two declarations of one GENERIC function name their parameters
        // independently: each `T` is a GenericParamType owned by its own
        // decl, so the canonicals never meet by pointer. Read `b`'s
        // signature over `a`'s parameters first (Substitution::
        // bind_redecl); a pair whose parameter lists cannot be aligned
        // (kinds, value types, packs) is two overloads, as before.
        // A param neither binds is an enclosing type's (`T` in `fn <T, U>
        // Vec<T>::first_as`): the same decl on both sides, so it stays and
        // compares as itself. Unbound it substituted to null, and a generic
        // method of a generic class never matched its definition.
        var gen = a->generic_params.size() > 0
        var sub = Substitution(self.sc)
        sub.keep_unbound = true
        if gen && !sub.bind_redecl(a, b) {
            return false
        }

        // `@copy` beside `@move` (see header). Both marked only: an unmarked
        // decl of the same shape is either an out-of-line definition that did
        // not repeat the marker, which must still find its declaration, or an
        // unmarked transfer shape, which ClassLifecycle reports (SC110E).
        // Only R(b) reaches here with two marked decls; R(a) keeps them apart
        // before asking.
        if a->transfer != Declarations::TransferKind::NotTransfer
            && b->transfer != Declarations::TransferKind::NotTransfer
            && a->transfer != b->transfer {
            return false
        }

        // `unsafe` is part of identity (see header)
        if a->is_unsafe() != b->is_unsafe() {
            return false
        }

        var fa = self._foreign(a)
        var fb = self._foreign(b)
        // Const-ness participates in signature identity for FOREIGN decls
        // and `[]` only. Kairo source may not declare const
        // overloads otherwise (see header), so for any other Kairo-authored
        // decl a const mismatch is one entity with two contracts and
        // _check_modifiers_agree reports it. C++ has no such rule and the
        // STL leans on it hard (begin()/begin() const, the operator[]
        // pairs), so an extracted header's pairs are two entities and must
        // not merge; a Kairo `op []` is the same pair by design. By KIND
        // (is_subscript), whatever the return: a value `op []` returning
        // `[T;]` and `[const T;]` is a const pair as much as a place is.
        // `op []=` has no const pair: it is the place form whatever
        // the receiver, so it is held to the named-method rule. `op ->` has
        // the same exemption as `op []` (operator-overloading.mdx: the two
        // place operators may overload on receiver const-ness), and so does
        // the iteration `op in (self)`: a loop over a const object takes its
        // `op in (const self)`, over a mutable one its `op in (self)`.
        var const_is_identity = fa
            || fb
            || OperatorFacts::is_subscript(a)
            || OperatorFacts::is_subscript(b)
            || OperatorFacts::is_arrow(a)
            || OperatorFacts::is_arrow(b)
            || OperatorFacts::is_iteration(a)
            || OperatorFacts::is_iteration(b)
        if const_is_identity {
            if a->is_const() != b->is_const() {
                return false
            }
        }

        // Exactly one side owned by clang: its reference kinds are read as
        // modes. Keyed on _cxx_owned, NOT _foreign: an out-of-line Kairo def
        // of a method imported into THIS TU is the case the mapping exists
        // for, and _foreign (another TU) is false for it.
        var oa    = self._cxx_owned(a)
        var ob    = self._cxx_owned(b)
        var mixed = oa != ob

        for var i: usize = 0; i < a->params.size(); ++i {
            var *pa = a->params[i]
            var *pb = b->params[i]
            if is_null_addr(pa) || is_null_addr(pb) {
                return false
            }

            if pa->type_ == &null || pb->type_ == &null {
                return false
            }

            var *ca? = unwrap!(pa->type_)->canonical
            var *cb? = unwrap!(pb->type_)->canonical
            if ca == &null || cb == &null { // dependent: M2's.
                return false
            }

            if gen {
                cb = sub.substitute(cb)
                if cb == &null {
                    return false
                }
            }

            if pa->is_self || pb->is_self {
                if pa->is_self != pb->is_self {
                    return false
                }

                // A receiver's cv is in its canonical: a const method's self
                // is `const Record`, and for a FOREIGN pair or a place
                // operator it is identity: begin() / begin() const are two
                // entities. Kairo permits no other const overloads (header),
                // so a Kairo-authored pair differing only there is one entity
                // with two contracts, and _check_modifiers_agree reports it.
                var strip = !const_is_identity
                if strip {
                    ca = canon_unqual(ca)
                    cb = canon_unqual(cb)
                }

                if ca != cb {
                    return false
                }

                continue
            }

            var sa = self._param_shape(pa, ca, oa, mixed, exact, a)
            var sb = self._param_shape(pb, cb, ob, mixed, exact, b)
            if sa.mode != sb.mode || sa.pass != sb.pass {
                return false
            }

            if sa.ty != sb.ty {
                return false
            }
        }

        return true
    }

    /// R(a)'s question: `a` and `b` are declarations of ONE function. The
    /// signature agrees, and two generic DEFINITIONS also have to be one
    /// template (_one_template). Otherwise they are two overloads: a `where`
    /// group's members (WhereGuardCheck judges them together, fallbacks
    /// included) or a pair ordered or told apart by constraints. R(b) asks
    /// _same_signature directly: an out-of-line definition always pairs
    /// with a bodiless in-class declaration.
    priv fn _one_entity(self,
                        a: *Declarations::FunctionDecl,
                        b: *Declarations::FunctionDecl) -> bool {
        if !self._same_signature(a, b) {
            return false
        }

        if a->generic_params.size() == 0 || !a->has_body() || !b->has_body() {
            return true
        }

        if a->has_where() || b->has_where() {
            return false
        }

        var sub = Substitution(self.sc)
        sub.keep_unbound = true // an enclosing type's param: _same_signature
        return sub.bind_redecl(a, b) && self._one_template(a, b, &sub)
    }

    /// Two generic definitions of one signature that are one C++ template:
    /// one return type and one set of constraints, `b`'s read over `a`'s
    /// parameters through `sub`. The template head lists the `impl` bounds,
    /// then the `derives` bounds, then the value predicates, each in clause
    /// order: a different order across the three is the same template, a
    /// different order within one is not.
    priv fn _one_template(self,
                          a:   *Declarations::FunctionDecl,
                          b:   *Declarations::FunctionDecl,
                          sub: *Substitution) -> bool {
        if !self._return_unwritten(a) && !self._return_unwritten(b) {
            var *ra? = self._return_canonical(a)
            var *rb? = self._return_canonical(b)
            if ra == &null || rb == &null {
                return false
            }

            if rb->is_dependent() {
                rb = sub->substitute(rb)
            }

            if ra != rb {
                return false
            }
        }

        var ka: [ClauseKey]
        var kb: [ClauseKey]
        self._clause_keys(a, &null, &ka)
        self._clause_keys(b, sub, &kb)
        if ka.size() != kb.size() {
            return false
        }

        for var kind: u8 = 0; kind < 3; ++kind {
            var x: string
            var y: string
            for var i: usize = 0; i < ka.size(); ++i {
                if ka[i].kind == kind {
                    x.push_string(ka[i].key)
                    x.push_string(";")
                }

                if kb[i].kind == kind {
                    y.push_string(kb[i].key)
                    y.push_string(";")
                }
            }

            if x != y {
                return false
            }
        }

        return true
    }

    /// `a` and `b`, of two files of one module several files pin, are one
    /// function defined twice: both have a body, and the signature and the
    /// bounds agree. So is a pair of one `where` group, guarded on either
    /// side: the group's one dispatcher is built from one file's members.
    /// Overloads, and a declaration in one file defined in the other, are
    /// not.
    pub fn defined_twice(self,
                         a: *Declarations::FunctionDecl,
                         b: *Declarations::FunctionDecl) -> bool {
        if !a->has_body() || !b->has_body() {
            return false
        }

        if !self._same_signature(a, b) && !self._alpha_same(a, b) {
            return false
        }

        return a->has_where() || b->has_where() || self._bounds_differ(a, b).is_empty()
    }

    /// `op as`: the one operator whose return type is part of its identity.
    priv fn _is_conversion(self, f: *Declarations::FunctionDecl) -> bool {
        return f->is_operator && OperatorFacts::op_kind(f) == TokenKind::KwAs
    }

    /// `t`, a type written over `b`'s generic parameters, read over `a`'s
    /// (Substitution::bind_redecl): what to compare against a type of `a`.
    /// `t` unchanged for a non-generic pair, or one that cannot be aligned
    /// (the comparison then fails on its own); null if a component does not
    /// substitute.
    priv fn _alpha_ret(self,
                       a: *Declarations::FunctionDecl,
                       b: *Declarations::FunctionDecl,
                       t: *Type?) -> *Type? {
        if t == &null || a->generic_params.size() == 0 || !t->is_dependent() {
            return t
        }

        var sub = Substitution(self.sc)
        sub.keep_unbound = true // an enclosing type's param: _same_signature
        if !sub.bind_redecl(a, b) {
            return t
        }

        return sub.substitute(t)
    }

    /// Two declarations of one function, already found one entity by
    /// _same_signature, that disagree about their constraints.
    /// functions-declarations.mdx: a definition and its forward declaration
    /// "must match exactly". The conjuncts of the two requires clauses (the
    /// inline bounds are in them by now, RequiresDesugar) are compared as
    /// sets of keys, `cur`'s read over `prev`'s parameters. With `all` false
    /// only the bounds of a generic pair are compared: what orders two
    /// member overloads. Empty when they agree, else what disagrees.
    priv fn _bounds_differ(self,
                           prev: *Declarations::FunctionDecl,
                           cur:  *Declarations::FunctionDecl,
                           all:  bool = false) -> string {
        var n = prev->generic_params.size()
        if n != cur->generic_params.size() || (n == 0 && !all) {
            return ""
        }

        var sub = Substitution(self.sc)
        sub.keep_unbound = true // an enclosing type's param: _same_signature
        if n > 0 && !sub.bind_redecl(prev, cur) {
            return ""
        }

        var a: [ClauseKey]
        var b: [ClauseKey]
        self._clause_keys(prev, &null, &a)
        self._clause_keys(cur, &sub, &b)

        // a C++ decl's own clause is clang's, its not in this tree
        var values = all && !self._cxx_owned(prev) && !self._cxx_owned(cur)
        // bounds first cuz they name the param at fault
        for var pass: u8 = 0; pass < 2; ++pass {
            if pass == 1 && !values {
                break
            }

            var at = self._unmatched(a, b, pass == 0)
            var p  = -1 as i32
            if at >= 0 {
                p = a[at as usize].param
            } else {
                at = self._unmatched(b, a, pass == 0)
                if at < 0 {
                    continue
                }

                p = b[at as usize].param
            }

            if pass == 0 && p >= 0 {
                var nm = self.sc->ctx->get_spelling(
                    cur->generic_params[p as usize]->name,
                )

                return f"different bounds on generic parameter '{nm}'; " + "a declaration and its definition must name the same bounds"
            }

            return "a different 'requires' clause; a declaration and its definition must state the same constraints"
        }

        return ""
    }

    /// The first of `x`, among its bounds or its value predicates, that no
    /// conjunct of `y` states, or -1. A conjunct whose key is not `known`
    /// proves no difference, on either side.
    priv fn _unmatched(self, const x: [ClauseKey], const y: [ClauseKey], bounds: bool) -> i32 {
        for var i: usize = 0; i < x.size(); ++i {
            if (x[i].kind < 2) != bounds || !x[i].known {
                continue
            }

            var hit = false
            for var j: usize = 0; j < y.size(); ++j {
                if y[j].key == x[i].key || (!y[j].known && (y[j].kind < 2) == bounds) {
                    hit = true
                    break
                }
            }

            if !hit {
                return i as i32
            }
        }

        return -1
    }

    /// The key of each conjunct of `f`'s requires clause, in clause order,
    /// its types read through `sub` when given.
    priv fn _clause_keys(self,
                         f:          *Declarations::FunctionDecl,
                         sub:        *Substitution?,
                         @inout out: [ClauseKey]) {
        var leaves: [*Expr]
        self._flat_conjuncts(f->requires_clause, &leaves)
        for var i: usize = 0; i < leaves.size(); ++i {
            var k = ClauseKey()
            var *c? = dyn_cast_if_present<ConstraintExpr>(
                strip_parens(leaves[i]),
            )

            if c != &null {
                k.kind = if (c->is_derives()) => (1 as u8) else => (0 as u8)
                var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
                if id != &null {
                    k.param = self._generic_index(f, id->resolved_decl)
                }
            }

            k.key = self._expr_key(f, leaves[i], sub, &k.known)
            out.push(k)
        }
    }

    /// TypeUtil's conjuncts, through parentheses as well.
    priv fn _flat_conjuncts(self, e: *Expr?, @inout out: [*Expr]) {
        var leaves: [*Expr]
        conjuncts(strip_parens(e), &leaves)
        for var i: usize = 0; i < leaves.size(); ++i {
            var *inner? = strip_parens(leaves[i])
            var *leaf   = leaves[i]
            if inner != leaf {
                self._flat_conjuncts(inner, &out)
            } else {
                out.push(leaf)
            }
        }
    }

    priv fn _generic_index(self, f: *Declarations::FunctionDecl, d: *Decl?) -> i32 {
        for var i: usize = 0; i < f->generic_params.size(); ++i {
            var g: *Decl = f->generic_params[i]
            if d == g {
                return i as i32
            }
        }

        return -1
    }

    /// `e`, part of `f`'s requires clause, spelled so that parentheses, a
    /// type alias and the names of `f`'s parameters do not show. `known`
    /// turns false where the key may miss that two spellings agree. A node
    /// that is not read keys as itself, so it matches no other node.
    priv fn _expr_key(self,
                      f:            *Declarations::FunctionDecl,
                      e0:           *Expr?,
                      sub:          *Substitution?,
                      @inout known: bool) -> string {
        var *e? = strip_parens(e0)
        if e == &null {
            known = false
            return "?"
        }

        var *c? = dyn_cast<ConstraintExpr>(e)
        if c != &null {
            var lhs   = self._expr_key(f, c->lhs, sub, &known)
            var rhs   = self._type_key(c->rhs, sub, &known)
            var bound = if (c->is_derives()) => ("derives") else => "impl"
            return f"({lhs} {bound} {rhs})"
        }

        var *id? = dyn_cast<NamedIdentExpr>(e)
        if id != &null {
            var *d? = id->resolved_decl
            var out = ""
            var g   = self._generic_index(f, d)
            if g >= 0 {
                out = f"g{g}"
            } else if isa_and_present<Declarations::ParamDecl>(d) {
                for var i: usize = 0; i < f->params.size(); ++i {
                    var p: *Decl = f->params[i]
                    if d == p {
                        out = f"p{i}"
                    }
                }
            }

            if out.is_empty() {
                if d != &null {
                    var *r? = NameLookup::representative(d)
                    out = f"d{unwrap!(r) as usize}"
                } else if id->candidate_cell != &null {
                    out = f"s{unwrap!(id->candidate_cell) as usize}"
                } else {
                    known = false
                    out   = "n" + id->ctx->get_spelling(id->name)
                }
            }

            for var i: usize = 0; i < id->generic_args.size(); ++i {
                var *a = id->generic_args.get(i)
                out += "," + self._type_key(a->ty, sub, &known)
            }

            return out
        }

        var *bin? = dyn_cast<BinaryOperatorExpr>(e)
        if bin != &null {
            var tk = bin->op_token.kind
            if tk == TokenKind::KwAnd {
                tk = TokenKind::OpAmpAmp
            } else if tk == TokenKind::KwOr {
                tk = TokenKind::OpPipePipe
            } else if tk == TokenKind::KwNotEq {
                tk = TokenKind::OpExclaimEqual
            }

            var l = self._expr_key(f, bin->lhs, sub, &known)
            var r = self._expr_key(f, bin->rhs, sub, &known)
            return f"({l} {tk as u32} {r})"
        }

        var *un? = dyn_cast<UnaryOperatorExpr>(e)
        if un != &null {
            var tk = un->op_token.kind
            if tk == TokenKind::KwNot {
                tk = TokenKind::OpExclaim
            }

            var x = self._expr_key(f, un->operand, sub, &known)
            return f"({tk as u32} {x})"
        }

        var *num? = dyn_cast<IntegerLiteralExpr>(e)
        if num != &null && !num->is_big() {
            return f"i{num->get_value_hi()}:{num->get_value_lo()}"
        }

        var *flag? = dyn_cast<BooleanLiteralExpr>(e)
        if flag != &null {
            return if (flag->value) => ("true") else => "false"
        }

        var *size? = dyn_cast<SizeOfExpr>(e)
        if size != &null {
            return "sizeof " + self._type_key(size->type_arg, sub, &known)
        }

        var *align? = dyn_cast<AlignOfExpr>(e)
        if align != &null {
            return "alignof " + self._type_key(align->type_arg, sub, &known)
        }

        var *type_of? = dyn_cast<TypeOfExpr>(e)
        if type_of != &null {
            return "typeof " + self._expr_key(f, type_of->operand, sub, &known)
        }

        var *call? = dyn_cast<CallExpr>(e)
        if call != &null {
            var out = self._expr_key(f, call->callee, sub, &known) + "("
            for var i: usize = 0; i < call->args.size(); ++i {
                out += self._expr_key(f, call->args[i], sub, &known) + ","
            }

            return out + ")"
        }

        var *ch? = dyn_cast<ChainExpr>(e)
        if ch != &null {
            var out    = "::"
            var head   = false
            var *base? = ch->base
            if base != &null {
                out = self._expr_key(f, base, sub, &known)
                var *h? = dyn_cast<NamedIdentExpr>(base)
                head = h != &null
                    && (self._generic_index(f, h->resolved_decl) >= 0
                        || isa_and_present<Declarations::ParamDecl>(
                            h->resolved_decl,
                        ))
            }

            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *st    = ch->steps.get(i)
                var *name? = st->name
                if name == &null || st->has_arg_list() {
                    known = false
                    out += f".{st as usize}"
                    continue
                }

                // `::` path not off a param might be the qualified name of
                // what another decl names plainly
                if st->access_kind == ChainExpr::AccessKind::ColonColon && !head {
                    known = false
                }

                out += f".{st->access_kind as u8}{name->ctx->get_spelling(name->name)}"
            }

            return out
        }

        known = false
        return f"x{e as usize}"
    }

    /// The key of `written`'s canonical type, read through `sub` when given.
    priv fn _type_key(self, written: *Type, sub: *Substitution?, @inout known: bool) -> string {
        var t: *Type? = null
        if !is_null_addr(written) {
            t = written->canonical
        }

        if t != &null && sub != &null && t->is_dependent() {
            t = sub->substitute(t)
        }

        if t == &null {
            known = false
            return f"?{written as usize}"
        }

        return f"y{t as usize}"
    }

    /// One entity, one set of constraints (see _bounds_differ).
    priv fn _check_bounds_agree(self,
                                const name: string,
                                prev:       *Declarations::FunctionDecl,
                                cur:        *Declarations::FunctionDecl) {
        var what = self._bounds_differ(prev, cur, true)
        if what.is_empty() {
            return
        }

        self.sc->diag->report(
            DiagID::R061E,
            cur->range.start,
            f"'{name}' redeclared with {what}",
        ).first(cur->range)->note(
            DiagCode(DiagID::R061N),
            prev->range.start,
            previously_declared_here(),
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// True when clang owns `d`: an `ffi` import, from this TU or another
    /// (FFILinkage::is_imported: it carries a USR). Distinct from _foreign,
    /// which asks only "another TU" and is false for a header imported here.
    priv fn _cxx_owned(self, d: *Declarations::FunctionDecl) -> bool {
        return d->is_imported()
    }

    /// The (mode, type) a value parameter is judged on. Top-level cv is
    /// stripped as in C++ ([dcl.fct]/5). A foreign decl's mode is always
    /// Value; against a KAIRO decl its C++ reference kind is read as the
    /// mode it spells, so `void f(int&)` in a header and `fn S::f(self,
    /// @inout x: i32)` are one entity. Foreign-vs-foreign keeps the
    /// reference in the type: `b(int&)` / `b(const int&)` stay two.
    ///
    /// `exact` compares C++ signatures instead: a foreign decl's reference
    /// and a Kairo decl's are both a ParamPass (`of`'s parameter as the
    /// backend writes it), so a header `f(const T&)` is a Kairo `const x: T`
    /// of a record and never a by-value `x: T`, which is `f(T)` to C++.
    priv fn _param_shape(self,
                         p:       *Declarations::ParamDecl,
                         c:       *Type,
                         foreign: bool,
                         mixed:   bool,
                         exact:   bool = false,
                         of:      *Declarations::FunctionDecl? = null) -> SigShape {
        var out = SigShape()
        out.mode = p->mode
        out.ty   = canon_unqual(c)
        if exact && !foreign {
            out.mode = ParamMode::Value
            out.pass = Speller::decl_param_pass(p, of)
            return out
        }

        if !(foreign && (mixed || exact)) {
            return out
        }

        if isa<CXXLValueRefType>(c) {
            var *r = cast<CXXLValueRefType>(c)->referee
            out.ty = canon_unqual(r)
            out.pass = if (canon_has_const(r)) => (ParamPass::ConstRef) else => ParamPass::Ref
        } else if isa<CXXRValueRefType>(c) {
            out.ty   = canon_unqual(cast<CXXRValueRefType>(c)->referee)
            out.pass = ParamPass::RRef
        }

        if exact {
            return out
        }

        if out.pass == ParamPass::Ref {
            out.mode = ParamMode::Inout
        } else if out.pass == ParamPass::RRef {
            out.mode = ParamMode::Move
        }

        out.pass = ParamPass::Value
        return out
    }

    /// Two overloads whose ONLY difference is by-value vs `@move` on some
    /// parameter. C++ tells `f(T)` from `f(T&&)`; a Kairo call cannot:
    /// `@move` has no marker, so `f(x)` is the same text for both and
    /// nothing can choose. Error at the second declaration. Kairo-authored
    /// pairs only: an imported pair is clang's and legal there.
    ///
    /// A pair that ALSO differs in `@inout`-ness at some position is a
    /// genuine overload: `f(&a, b)` and `f(a, b)` choose.
    priv fn _check_move_overload(self,
                                 const name: string,
                                 a:          *Declarations::FunctionDecl,
                                 b:          *Declarations::FunctionDecl) {
        if self._foreign(a) || self._foreign(b) {
            return
        }

        if a->generic_params.size() != b->generic_params.size() {
            return
        }

        if a->is_variadic != b->is_variadic {
            return
        }

        if a->params.size() != b->params.size() {
            return
        }

        var differs       = false
        var pos:    usize = 0
        for var i: usize = 0; i < a->params.size(); ++i {
            var *pa = a->params[i]
            var *pb = b->params[i]
            if is_null_addr(pa) || is_null_addr(pb) {
                return
            }

            if pa->is_self != pb->is_self {
                return
            }

            var *ca? = self._param_canonical(pa)
            var *cb? = self._param_canonical(pb)
            if ca == &null || cb == &null {
                return
            }

            if ca != cb {
                return
            }

            if pa->is_self {
                continue
            }

            var ia = pa->mode == ParamMode::Inout
            var ib = pb->mode == ParamMode::Inout
            if ia != ib { // distinguishable at the call.
                return
            }

            if pa->mode != pb->mode {
                differs = true
                pos     = i
            }
        }

        if !differs {
            return
        }

        var pn = self.sc->ctx->get_spelling(b->params[pos]->name)
        // Adjacent f-strings do not concatenate: explicit `+`.
        self.sc->diag->report(
            DiagID::R054E,
            b->range.start,
            f"'{name}' cannot be overloaded on {LangAttrs::quoted(LangAttrs::param_move())}: a {LangAttrs::quoted(LangAttrs::param_move())} argument is written " + "with no marker, so a call could not choose between these declarations",
        ).first(b->range)->note(
            DiagCode(DiagID::R054N),
            a->range.start,
            f"the other declaration is here; they differ only in the passing mode of '{pn}'",
        )->child_first(a->range)->emit()
        b->poison()
    }

    /// # C++ signature collision

    /// Two overloads Kairo tells apart but the emitted C++ cannot: every
    /// parameter lowers to the same C++ type, so the generated file would
    /// declare one C++ function twice: a redefinition clang reports
    /// against code nobody wrote. Reported here, against the source, at the
    /// second decl.
    ///
    /// The lowering compared is the BUILTIN table only: `usize` and
    /// `isize` are distinct Kairo types that lower to `size_t` / `ptrdiff_t`,
    /// which are the fixed-width integers of the target's pointer width.
    /// Records, pointers and references compare by canonical pointer, as
    /// signature identity does; dependent signatures are M2's, as above.
    ///
    /// Kairo-authored pairs only: two imported decls are distinct C++
    /// already (clang said so), and an imported decl is never emitted.
    ///
    /// `sub`, when given, reads `b`'s parameters over `a`'s generic
    /// extension block's (two blocks of one class, _twin_ext_members).
    /// `own_a` / `own_b` go in front of each name in the message, empty
    /// for two overloads of one scope.
    priv fn _check_cxx_collision(self,
                                 const name:  string,
                                 a:           *Declarations::FunctionDecl,
                                 b:           *Declarations::FunctionDecl,
                                 sub:         *Substitution?,
                                 const own_a: string,
                                 const own_b: string) {
        if self._foreign(a) || self._foreign(b) {
            return
        }

        // the two sides of the unsafe axis: two C++ names when the unsafe
        // one is named apart; an `op as` or an ffi export is not, and its
        // pair collides like any other, and a ctor's is told apart by the
        // unsafe tag (_tag_unsafe_ctor, below)
        if a->is_unsafe() != b->is_unsafe()
            && (decl_unsafe_named_apart(a) || decl_unsafe_named_apart(b)) {
            return
        }

        // OperatorSignatureCheck refuses the unsafe one; a collision on top
        // would only repeat it
        if decl_unsafe_dtor(a) || decl_unsafe_dtor(b) {
            return
        }

        if a->generic_params.size() != b->generic_params.size() {
            return
        }

        if a->is_variadic != b->is_variadic {
            return
        }

        if a->params.size() != b->params.size() {
            return
        }

        // Postfix `++`/`--` gets C++'s `int` dummy, prefix does not: two
        // different C++ parameter lists however the Kairo ones compare.
        if OperatorFacts::is_postfix(a) != OperatorFacts::is_postfix(b) {
            return
        }

        // Two `op as`: `operator int()` and `operator long()`: the target
        // type IS the C++ name, so they never share a signature.
        if self._is_conversion(a) && self._is_conversion(b) {
            return
        }

        // `@copy` beside `@move`: `const X&` / `X&` against `X&&` in C++,
        // though both `other`s still read as by-value here (the stamp that
        // says so comes after this pass). Two marked ctors never get here
        // (_merge_cell); this keeps a marked one apart from an unmarked one.
        if a->transfer != b->transfer {
            return
        }

        // A mode difference is a C++ difference (`T` vs `T&` vs `T&&`): no
        // collision possible, whatever the types lower to.
        for var i: usize = 0; i < a->params.size(); ++i {
            if !is_null_addr(a->params[i])
                && !is_null_addr(b->params[i])
                && a->params[i]->mode != b->params[i]->mode {
                return
            }
        }

        var tu = TypeUtil(self.sc)
        for var i: usize = 0; i < a->params.size(); ++i {
            var *ca? = self._param_canonical(a->params[i])
            var *cb? = self._param_canonical(b->params[i])
            if sub != &null && cb != &null {
                cb = unwrap!(sub)->substitute(cb)
            }

            if ca == &null || cb == &null {
                return
            }

            if !tu.cxx_same(ca, cb, true) {
                return
            }
        }

        if self._tag_unsafe_ctor(a, b) {
            return
        }

        var ka = own_a.copy()
        var kb = own_b.copy()
        var cx = own_a.copy()
        ka += self._kairo_sig(name, a)
        kb += self._kairo_sig(name, b)
        cx += self._cxx_sig(name, a)
        tu.report_cxx_twin(
            a,
            b,
            f"'{ka}' and '{kb}' have the same C++ signature '{cx}' on this target",
            f"'{ka}' declared here",
        )
    }

    /// A safe and an unsafe ctor C++ would see as one: the unsafe one's
    /// backend form takes the unsafe tag last (FunctionDecl::unsafe_ctor_tag),
    /// so the pair stands. Only a ctor whose one declaration is its in-class
    /// definition: its backend form replaces it in the class. A transfer
    /// ctor keeps the shape C++ gives that kind, and a pack stays the last
    /// parameter. False, leaving the collision, for anything else.
    priv fn _tag_unsafe_ctor(self,
                             a: *Declarations::FunctionDecl,
                             b: *Declarations::FunctionDecl) -> bool {
        if a->is_unsafe() == b->is_unsafe() {
            return false
        }

        var *u = if a->is_unsafe() => a else => b
        if !decl_is_ctor(u)
            || u->transfer != Declarations::TransferKind::NotTransfer
            || u->is_variadic
            || u->has_ffi_linkage()
            || u->is_out_of_line()
            || !u->is_this_definition
            || (u->first_decl() as usize) != (u as usize)
            || (u->next_in_chain() as usize) != (u as usize)
            || self.sc->well_known->get(WellKnownType::UnsafeTag) == &null {
            return false
        }

        u->unsafe_ctor_tag = true
        return true
    }

    priv fn _param_canonical(self, p: *Declarations::ParamDecl?) -> *Type? {
        if p == &null || p->type_ == &null {
            return &null
        }

        var *c? = unwrap!(p->type_)->canonical
        return if (p->is_self) => (c) else => canon_unqual(c)
    }

    /// `f(u64, i32)`: value parameters only, the receiver is implied.
    priv fn _kairo_sig(self, const name: string, f: *Declarations::FunctionDecl) -> string {
        var tu    = TypeUtil(self.sc)
        var s     = name.copy() + "("
        var first = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if !first {
                s += ", "
            }

            first = false
            s += tu.str_plain(self._param_canonical(p))
        }

        return s + ")"
    }

    /// The same, as the lowering spells it: EmitIR's builtin spellings.
    priv fn _cxx_sig(self, const name: string, f: *Declarations::FunctionDecl) -> string {
        var tu    = TypeUtil(self.sc)
        var s     = name.copy() + "("
        var first = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if !first {
                s += ", "
            }

            first = false
            var *c? = tu.cxx_lowered(self._param_canonical(p))
            if isa_and_present<BuiltinType>(c) {
                s += builtin_info(cast<BuiltinType>(unwrap!(c))->builtin)->cxx
            } else {
                s += tu.str_plain(c)
            }
        }

        return s + ")"
    }

    /// # agreement across a linked chain

    /// Return type is not in the signature, which is exactly why it must be
    /// checked here: two decls that matched on parameters are ONE entity,
    /// so a differing return type is a conflict, not an overload.
    priv fn _check_return_agrees(self,
                                 const name: string,
                                 prev:       *Declarations::FunctionDecl,
                                 cur:        *Declarations::FunctionDecl) {
        if self._return_unwritten(prev) || self._return_unwritten(cur) {
            return
        }

        // FIXME(noreturn): `-> !` may be encoded as is_noreturn with a null
        // return_type, in which case it canonicalizes to void here and a
        // `-> !` / `-> void` pair merges silently. _check_modifiers_agree
        // catches it as a modifier disagreement; if `!` becomes
        // a real return type, delete that half and let this one report it. See Tests/sema/redecl_merge/kairo-only/.
        var *rp? = self._return_canonical(prev)
        var *rc? = self._return_canonical(cur)
        if rp == &null || rc == &null { // dependent or diagnosed.
            return
        }

        if rp == rc {
            return
        }

        // `-> *T` defining an imported member declared `T&` (CXX-REF): C++
        // keeps its reference, the Kairo body returns the pointer.
        if prev->is_imported() && OperatorFacts::ptr_implements_lref(rc, rp) {
            cur->cxx_ref_return = true
            return
        }

        // `-> T` on both links of a generic chain: two decls' own `T`s.
        if self._alpha_ret(prev, cur, rc) == rp {
            return
        }

        var at = if (cur->return_type != &null) => (unwrap!(cur->return_type)->range) else => cur->range
        var prev_at = if (prev->return_type != &null) => (unwrap!(prev->return_type)->range)
                      else => prev->range

        // A definition of an imported function where either side is a C++
        // reference: the one spelling that matches is the fix-it.
        if prev->is_imported() && (Self::_is_cxx_ref(rp) || Self::_is_cxx_ref(rc)) {
            var tu   = TypeUtil(self.sc)
            var want = tu.return_fix(cur->return_type, rp)
            var have = tu.return_str(rc)
            if cur->return_type != &null && unwrap!(cur->return_type)->range.is_valid() {
                have = self.sc->ctx->get_spelling(unwrap!(cur->return_type)->range)
            }

            var b = self.sc->diag->report(
                DiagID::SC294E,
                at.start,
                f"'{name}' returns '{have}', but its C++ declaration returns '{want}'",
            )

            b.first(at)
            if cur->return_type != &null {
                b.fix(at, want, f"return '{want}', as the C++ declaration does")
            }

            // An imported declaration's return type has no range of its own.
            var decl_at = if (prev_at.is_valid()) => (prev_at) else => prev->range
            b.note(
                DiagCode(DiagID::SC294N),
                decl_at.start,
                "the C++ declaration, whose return it must match",
            )

            b.child_first(decl_at)
            b.emit()
            cur->poison()
            return
        }

        self.sc->diag->report(
            DiagID::R037E,
            at.start,
            f"'{name}' declared with a different return type; the parameter types "
            "are identical, so this is a redeclaration, not an overload",
        ).first(at)->note(
            DiagCode(DiagID::R037N),
            prev_at.start,
            "previously declared with this return type",
        )->child_first(prev_at)->emit()
        cur->poison()
    }

    /// The canonical a non-expr-bodied function returns: the declared
    /// type's canonical, or void when the return type was omitted, so an
    /// omitted `-> void` and an explicit one compare equal.
    priv static fn _is_cxx_ref(c: *Type) -> bool {
        var *u? = canon_unqual(c)
        return u != &null && (isa<CXXLValueRefType>(u) || isa<CXXRValueRefType>(u))
    }

    /// `f` is `= expr` with no written return type: it is inferred by
    /// TypeInference, which runs after R, so its null is "not yet knowable"
    /// and not "void", and there is nothing to compare.
    priv fn _return_unwritten(self, f: *Declarations::FunctionDecl) -> bool {
        return f->body_kind == Declarations::FnBodyKind::Expr && f->return_type == &null
    }

    priv fn _return_canonical(self, f: *Declarations::FunctionDecl) -> *Type? {
        if f->return_type == &null {
            return self.sc->builtin(BuiltinKind::Void)
        }

        return unwrap!(f->return_type)->canonical
    }

    /// Each parameter's default may be SPECIFIED exactly once across the
    /// whole chain. NOT a comparison of the expressions: two textually
    /// identical defaults are still an error, and comparing arbitrary
    /// default expressions for equivalence is not decidable anyway. A later
    /// declaration MAY add a default to a parameter that lacks one, which is
    /// why this tests for BOTH being present rather than for disagreement.
    ///
    /// Defaults ACCUMULATE left to right across a chain, so the check must
    /// reach every earlier link, not just the immediately previous one.
    /// _merge_cell's pairwise loop already compares every pair, which is
    /// what makes that work.
    ///
    /// Arity already matches (the caller only reaches here when
    /// _same_signature returned true), so the parallel index is safe.
    priv fn _check_defaults_once(self,
                                 prev: *Declarations::FunctionDecl,
                                 cur:  *Declarations::FunctionDecl) {
        for var i: usize = 0; i < cur->params.size(); ++i {
            var *pp = prev->params[i]
            var *pc = cur->params[i]
            if is_null_addr(pp) || is_null_addr(pc) {
                continue
            }

            if pp->default_val == &null || pc->default_val == &null {
                continue
            }

            var pn = self.sc->ctx->get_spelling(pc->name)
            self.sc->diag->report(
                DiagID::R040E,
                unwrap!(pc->default_val)->range.start,
                f"redefinition of default argument for '{pn}'",
            ).first(unwrap!(pc->default_val)->range)->note(
                DiagCode(DiagID::R040N),
                unwrap!(pp->default_val)->range.start,
                "previous default argument is here",
            )->child_first(unwrap!(pp->default_val)->range)->emit()
            cur->poison()
        }
    }

    /// One entity, one linkage. A chain that disagrees would emit two
    /// different symbols for one function, which the linker resolves by
    /// accident or not at all.
    priv fn _check_linkage_agrees(self,
                                  const name: string,
                                  prev:       *Declarations::FunctionDecl,
                                  cur:        *Declarations::FunctionDecl) {
        // A definition that names no linkage takes its declaration's; two
        // named ones are two symbols. A header's is clang's business
        var two = !self._cxx_owned(prev)
            && !self._cxx_owned(cur)
            && prev->has_ffi_linkage()
            && cur->has_ffi_linkage()
            && prev->ffi_linkage != cur->ffi_linkage

        if prev->abi == cur->abi && !two {
            return
        }

        self.sc->diag->report(
            DiagID::R038E,
            cur->range.start,
            f"'{name}' redeclared with a different ABI",
        ).first(cur->range)->note(
            DiagCode(DiagID::R038N),
            prev->range.start,
            previously_declared_here(),
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// Modifiers that change what the function MEANS must agree across a
    /// chain. `final` is excluded: it does not change the contract.
    ///
    /// `inline` is in, though C++ permits adding it on a later declaration,
    /// because in Kairo it decides where the body is EMITTED: an importer
    /// reads it off the in-class declaration (the member list), the home TU
    /// off the definition. Disagreeing, the importer skips the body while
    /// the home object holds a definition only if it happened to use it:
    /// an undefined reference, or not, by accident. Only Kairo links are
    /// held to it; a C++ declaration's inline is clang's business.
    ///
    /// `const` is here rather than in _same_signature because Kairo does
    /// not permit const overloading (see the header). Two links
    /// disagreeing about const are one entity with two contracts. An
    /// `[]`, `->` or iteration `in` pair never reaches here: const is its
    /// identity, keyed on operator kind (is_subscript, is_arrow,
    /// is_iteration), place or value alike.
    ///
    /// A `where` guard never reaches here: a guarded pair is a dispatch
    /// group, not a chain (_merge_cell), and WhereGuardCheck holds its
    /// members to the agreement this function holds a chain to.
    priv fn _check_modifiers_agree(self,
                                   const name: string,
                                   prev:       *Declarations::FunctionDecl,
                                   cur:        *Declarations::FunctionDecl) {
        var what = ""
        if !self._foreign(prev) && !self._foreign(cur) && prev->is_const() != cur->is_const() {
            what = "const"
        } else if prev->is_async() != cur->is_async() {
            what = "async"
        } else if prev->is_eval() != cur->is_eval() {
            what = "eval"
        } else if prev->is_panic() != cur->is_panic() {
            what = "panic"
        } else if prev->is_noreturn != cur->is_noreturn {
            what = "noreturn"
        } else if !self._cxx_owned(prev)
            && !self._cxx_owned(cur)
            && prev->is_inline() != cur->is_inline() {
            what = "inline"
        } else if !self._cxx_owned(prev)
            && !self._cxx_owned(cur)
            && prev->is_const_fn != cur->is_const_fn {
            what = "const"
        } else if !self._cxx_owned(prev)
            && !self._cxx_owned(cur)
            && prev->is_volatile() != cur->is_volatile() {
            what = "volatile"
        }

        if what.size() == 0 {
            return
        }

        self.sc->diag->report(
            DiagID::R039E,
            cur->range.start,
            f"'{name}' redeclared with a different '{what}' qualifier; the "
            "parameter types are identical, so this is one function",
        ).first(cur->range)->note(
            DiagCode(DiagID::R039N),
            prev->range.start,
            previously_declared_here(),
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// Who may name a function is one answer for its whole chain. A later
    /// declaration that writes no keyword takes the earlier one's; one that
    /// writes another contradicts it. A member's out-of-line definition may
    /// write none at all (R071E)
    priv fn _check_visibility_agrees(self,
                                     const name: string,
                                     prev:       *Declarations::FunctionDecl,
                                     cur:        *Declarations::FunctionDecl) {
        if cur->visibility == VisibilityKind::None
            || cur->is_out_of_line()
            || self._cxx_owned(prev)
            || self._cxx_owned(cur) {
            return
        }

        var had = prev->visibility
        if had == VisibilityKind::None {
            had = prev->first_decl()->visibility
        }

        if had == VisibilityKind::None {
            had = default_visibility_of(prev)
        }

        if had == cur->visibility {
            return
        }

        self.sc->diag->report(
            DiagID::R039E,
            cur->range.start,
            f"'{name}' redeclared as '{visibility_word(cur->visibility)}'; the parameter types are identical, so this is one function",
        ).first(cur->range)->note(
            DiagCode(DiagID::R039N),
            prev->range.start,
            f"previously declared here as '{visibility_word(had)}'",
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// The calling convention is part of what a call through any of the
    /// chain's declarations does: a caller that saw one declaration saves
    /// the registers ITS convention says the callee clobbers, so a chain
    /// that disagrees miscompiles every call made through the other one.
    /// Not part of _same_signature: a convention alone never makes two
    /// declarations distinct overloads (C++ cannot overload on it either),
    /// so a same-signature pair that differs only here lands in this check.
    priv fn _check_conv_agrees(self,
                               const name: string,
                               prev:       *Declarations::FunctionDecl,
                               cur:        *Declarations::FunctionDecl) {
        if prev->call_conv == cur->call_conv {
            return
        }

        var now    = self._conv_phrase(cur->call_conv)
        var before = self._conv_phrase(prev->call_conv)
        self.sc->diag->report(
            DiagID::R039E,
            cur->range.start,
            f"'{name}' redeclared with {now}; the " + "parameter types are identical, so this is one function",
        ).first(cur->range)->note(
            DiagCode(DiagID::R039N),
            prev->range.start,
            f"previously declared here with {before}",
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// `@always_inline` is held to one value across the chain, as `inline`
    /// is: every head of the function carries it or none does, so the head
    /// an importer reads and the one the home TU defines agree. Against
    /// `@no_inline` on another link it is the contradiction ASTParse
    /// reports on one declaration (SC400E); both on one link is ASTParse's.
    priv fn _check_always_inline_agrees(self,
                                        const name: string,
                                        prev:       *Declarations::FunctionDecl,
                                        cur:        *Declarations::FunctionDecl) {
        var ai = LangAttrs::quoted(LangAttrs::always_inline())
        var ni = LangAttrs::quoted(LangAttrs::no_inline())
        var split = !(prev->always_inline && prev->no_inline)
            && !(cur->always_inline && cur->no_inline)
            && ((prev->always_inline && cur->no_inline) || (cur->always_inline && prev->no_inline))

        if split {
            var *ad = if (cur->always_inline) => (cur) else => prev
            var *nd = if (cur->always_inline) => (prev) else => cur
            var *e? = AttrFacts::find(ad, LangAttrs::always_inline())
            var at  = if (e != &null) => (unwrap!(e)->range) else => ad->range
            var b = self.sc->diag->report(
                DiagID::SC400E,
                at.start,
                f"'{name}': " + ai.copy() + " and " + ni.copy() + " contradict each other",
            )

            b.first(at)
            b.note(
                nd->range.start,
                f"another declaration of '{name}' is marked " + ni.copy(),
            )->child_first(nd->range)
            if e != &null {
                b.remove(at, "remove " + ai.copy())
            }

            b.emit()
            return
        }

        if prev->always_inline == cur->always_inline {
            return
        }

        var now = if (cur->always_inline) => (ai.copy()) else => "no " + ai.copy()
        var before = if (prev->always_inline) => (ai.copy()) else => "no " + ai.copy()
        self.sc->diag->report(
            DiagID::R039E,
            cur->range.start,
            f"'{name}' redeclared with {now}; the " + "parameter types are identical, so this is one function",
        ).first(cur->range)->note(
            DiagCode(DiagID::R039N),
            prev->range.start,
            f"previously declared here with {before}",
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// The target features are part of what a call through any of the
    /// chain's declarations may assume of the CPU: every declaration
    /// states the same `@target`. They are no overload axis, so a pair that
    /// differs only here is one function and lands in this check.
    priv fn _check_target_agrees(self,
                                 const name: string,
                                 prev:       *Declarations::FunctionDecl,
                                 cur:        *Declarations::FunctionDecl) {
        var now    = self._target_phrase(cur)
        var before = self._target_phrase(prev)
        if now == before {
            return
        }

        // The effective feature sets decide, not the text: `"avx2,fma"` and
        // `"fma,avx2"` are one set. Without an oracle for the target only
        // the text can say.
        if target_words(self.sc).ok {
            var a = fn_set(self.sc, prev)
            var b = fn_set(self.sc, cur)
            if set_minus(a, b).is_empty() && set_minus(b, a).is_empty() {
                return
            }
        }

        self.sc->diag->report(
            DiagID::SC462E,
            cur->range.start,
            f"'{name}' is redeclared with different target features: {now} here, {before} before",
        ).first(cur->range)->note(
            prev->range.start,
            f"previous declaration of '{name}' is here",
        )->child_first(prev->range)->emit()
        cur->poison()
    }

    /// One declaration's own `@target` string for a message, quoted, or
    /// `none`.
    priv fn _target_phrase(self, f: *Declarations::FunctionDecl) -> string {
        var *e? = AttrFacts::find(f, LangAttrs::target())
        if e == &null || unwrap!(e)->args.size() != 1 {
            return "none"
        }

        var *sl? = dyn_cast_if_present<StringLiteralExpr>(unwrap!(e)->args[0])
        if sl == &null {
            return "none"
        }

        return "'" + AttrFacts::string_text(sl) + "'"
    }

    /// `'@preserve_most'`, or the default convention, for a message.
    priv fn _conv_phrase(self, cc: u8) -> string {
        if cc == 0 {
            return "the default calling convention"
        }

        return "'@" + LangAttrs::call_conv_name(cc) + "'"
    }

    /// # linking

    /// Two same-signature declarations of one function: link them, make
    /// them agree, and apply the scope's repeat rule.
    ///
    /// At FILE scope the agreement checks run BEFORE the repeat rule and
    /// none of them return early, because they are independent facts about
    /// the same pair: a chain with both a return-type conflict and two
    /// bodies should report both. Putting them after would skip them in
    /// exactly the case with the most to say.
    ///
    /// In a TYPE BODY the member rule runs FIRST and returns, because it
    /// subsumes them: any same-signature repeat in a member list is already
    /// an error, so also reporting that the two disagree about const or
    /// return type is a second diagnostic for one mistake with the same fix.
    ///
    /// A diagnosed loser is POISONED but keeps its `is_this_definition`
    /// flag, matching clang (Sema marks a redefinition invalid via
    /// setInvalidDecl and never clears isThisDeclarationADefinition). The
    /// chain therefore holds two flagged links after a redefinition, and
    /// `definition()` stays unambiguous only because the ring is in
    /// insertion order and returns the earlier one. Read a chain through
    /// `definition()`; a consumer that tests `is_this_definition` directly
    /// must check `is_poisoned()` first, exactly as clang's CodeGen skips
    /// invalid decls.
    ///
    /// Idempotent by construction: linking is skipped when the two already
    /// share a chain, and retarget_canonical recomputes the same target on
    /// a second run (LSP contract, same as N(a)::_link_group).
    priv fn _link(self,
                  const name:   string,
                  prev:         *Declarations::FunctionDecl,
                  cur:          *Declarations::FunctionDecl,
                  in_type_body: bool) {
        if cur->canonical_decl() != prev->canonical_decl() {
            cur->set_prev(unsafe (prev as unsafe *Declarations::FunctionDecl))
        }

        // [class.mem]: a member-specification may not declare the same
        // member twice, with or without a body. The out-of-line definition
        // is the only legal way to split declaration from definition, and
        // it is not in this table.
        //
        // This SUBSUMES the agreement checks below: any same-signature
        // repeat in a member list is already an error, so also reporting
        // that the two disagree about const or return type is a second
        // diagnostic for one mistake, with the same fix.
        if in_type_body {
            var b = self.sc->diag->report(
                DiagID::R041E,
                cur->range.start,
                f"class member '{name}' cannot be redeclared",
            )

            b.first(cur->range)->note(
                DiagCode(DiagID::R041N),
                prev->range.start,
                "previous declaration is here",
            )->child_first(prev->range)
            self.sc->note_macro_origin(&b, cur)
            b.emit()
            cur->poison()
            return
        }

        self._check_return_agrees(name, prev, cur)
        self._check_bounds_agree(name, prev, cur)
        self._check_defaults_once(prev, cur)
        self._check_linkage_agrees(name, prev, cur)
        self._check_modifiers_agree(name, prev, cur)
        self._check_visibility_agrees(name, prev, cur)
        self._check_conv_agrees(name, prev, cur)
        self._check_always_inline_agrees(name, prev, cur)

        // Two bodies are R029E below, whatever their target features.
        if !(prev->has_body() && cur->has_body()) {
            self._check_target_agrees(name, prev, cur)
        }

        if prev->has_body() && cur->has_body() {
            var b = self.sc->diag->report(
                DiagID::R029E,
                cur->range.start,
                f"redefinition of '{name}'",
            )

            b.first(cur->range)->note(
                DiagCode(DiagID::R029N),
                prev->range.start,
                f"previous definition of '{name}' is here",
            )->child_first(prev->range)
            self.sc->note_macro_origin(&b, cur)
            b.emit()
            cur->poison()
            if cur->generic_params.size() > 0 {
                // contained: no lookup and no 'where' group takes a poisoned
                // overload, so the file's other groups are still judged
                self.sc->contained_errors += 1
            }

            return
        }

        // canonical = the definition if the chain has one, else the first
        // link (which retarget_canonical leaves as-is via first_decl).
        var unsafe *def = prev->definition()
        prev->retarget_canonical(
            if (def != &null) => (def) else => prev->first_decl(),
        )
    }

    /// # inline needs a body

    /// `inline` puts the body in the interface: every TU that declares the
    /// function defines it. One with no definition on its chain is declared
    /// `inline` in C++ with a definition nowhere, so every call is an
    /// undefined reference. Run per TU after the merges, so the definition
    /// has to be in the declaring file, which it must anyway: an importer
    /// of that file is exactly who compiles the body, and it never sees a
    /// definition written in some other file that imports the class.
    ///
    /// `= default` / `= delete` / `= virtual` are definitions as far as C++
    /// is concerned (or need none), so only a missing body is reported.
    priv fn _check_inline_defined_in(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._check_inline_defined(*dc->dc_decls.get(i))
        }
    }

    /// A visibility group, an `eval` block and an `ffi` block declare into
    /// the scope they sit in, so what they hold is checked as that scope's.
    priv fn _check_inline_defined(self, d: *Decl) {
        for_each_unwrapped_decl(d, fn (x: *Decl) { self._check_inline_decl(x) })
    }

    priv fn _check_inline_decl(self, d: *Decl?) {
        if d == &null || d->is_poisoned() {
            return
        }

        if isa<Declarations::ModuleDecl>(d) {
            self._check_inline_defined_in(cast<Declarations::ModuleDecl>(d))

            return
        }

        if isa<Declarations::ExtensionDecl>(d) {
            var *x = cast<Declarations::ExtensionDecl>(d)
            for var i: usize = 0; i < x->methods.size(); ++i {
                self._check_inline_fn(x->methods[i])
            }

            return
        }

        if isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d) {
            var methods = decl_methods(d)
            for var i: usize = 0; i < methods.size(); ++i {
                self._check_inline_fn(methods[i])
            }

            // Nested records only: the methods were just checked off the list.
            var *inner? = NameLookup::context_of(d)
            if inner == &null {
                return
            }

            for var i: usize = 0; i < inner->dc_decls.size(); ++i {
                var *nd = *inner->dc_decls.get(i)
                if is_null_addr(nd) {
                    continue
                }

                if isa<Declarations::FunctionDecl>(nd) {
                    continue
                }

                self._check_inline_defined(nd)
            }

            return
        }

        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        if f != &null {
            self._check_inline_fn(f)
        }
    }

    priv fn _check_inline_fn(self, f: *Declarations::FunctionDecl?) {
        if f == &null || f->is_poisoned() {
            return
        }

        if !f->is_inline() || f->has_body() {
            return
        }

        if self._cxx_owned(f) { // the body is on clang's side.
            return
        }

        // A poisoned definition still counts: it was diagnosed already (an
        // inline mismatch poisons the out-of-line def), and this would be a
        // second error for the same mistake.
        if f->definition() != &null {
            return
        }

        var nm = self.sc->ctx->get_spelling(f->name)
        self.sc->diag->report(
            DiagID::R062E,
            f->range.start,
            f"'{nm}' is declared inline but has no body; inline puts the body in the interface, so it must be defined in this file",
        ).first(f->range)->emit()
    }

    /// # helpers

    priv fn _dc_name(self, dc: *DeclContext?) -> string {
        if dc == &null {
            return "<null scope>"
        }

        if dc->is_translation_unit() {
            return "<tu>"
        }

        var *owner? = dc->owner_decl()
        if owner == &null {
            return "<anon scope>"
        }

        var tok = decl_name_tok(owner)
        if tok.kind == TokenKind::TkUnknown {
            return "<anon scope>"
        }

        return self.sc->ctx->get_spelling(tok)
    }
}
