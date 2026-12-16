/// --- The Kairo Project ------------ Sema/Check/ConstraintExtraction.k --- ///
///
/// Partition a canonical `requires` clause into conformance
/// constraints vs value predicates.
///
///   \detail
///     Runs AFTER RequiresDesugar, so every decl's constraints live in one
///     place: `requires_clause`, a right-nested `&&` conjunction (plus, for
///     functions, an optional `where_clause` which is a separate runtime
///     concern and is NOT touched here).
///
///     For each generic-param-carrying decl this pass walks the requires
///     conjunction and sorts each leaf conjunct:
///
///       - ConstraintExpr (T impl Foo / T derives Base)
///             -> a CONFORMANCE constraint. Feeds the bound table; checked at
///                the decl's definition (definition-side checking) and at each
///                call site (call-site conformance). `impl` = structural,
///                `derives` = nominal (carries vtable/lineage).
///       - anything else (sizeof T > 10, is_power_of_two(N), ...)
///             -> a VALUE PREDICATE. A compile-time gate checked at
///                instantiation, never a resolution input.
///
///     The result is a ConstraintSet per decl, recorded in SemaContext's bound
///     table under the OWNER decl. Definition-side checking, name binding
///     inside a generic body, and monomorphization read the ConstraintSet;
///     they do NOT re-walk the requires expr. One classification, one home.
///
///   Phase: RESOLVE (T stage, between TypeResolution and ChainBinding --
///          ChainBinding resolves member access through a bound and so reads
///          the table this pass writes).
///
///     This pass does NOT resolve names or types (that is N/T's job, already
///     done by this phase) it only structurally sorts the already-parsed
///     conjuncts by node kind. Classification is therefore total and
///     decidable: is-a-ConstraintExpr or is-not.
///
///     Diagnostics owned here:
///       - a conformance constraint on a TypeAliasDecl: meaningless, an alias
///         has no body to defer resolution into.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ----------------------------------------------------------------- ///

ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::DeclContext
import AST::DeclFacts::{
    decl_generic_params,
    decl_requires_clause,
    scope_decls,
}
import AST::Kind::DeclKind::DeclKind
import AST::Kind::ExprKind::ExprKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FunctionDecl,
    GenericParamDecl,
    InterfaceDecl,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    ConstraintExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Program::TopLevelKind
import AST::Node::Types::GenericParamType
import Diagnostic::Registry::DiagID
import Sema::Check::ConstraintSet::ConstraintSet
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::ArgumentDeduction::Deduction
import Sema::Type::TypeUtil::constraint_conjuncts
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

pub class ConstraintExtraction {
    pub var sc: *SemaContext

    /// Collected sets, one per decl that had a non-empty requires clause
    pub var sets: [ConstraintSet]

    fn ConstraintExtraction(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        // NamesResolved, not TypesResolved: this pass runs INSIDE the T stage,
        // between TypeResolution and ChainBinding, because ChainBinding reads
        // the bound table it writes. Extraction itself needs no canonicals, since
        // it only sorts conjuncts by node kind, and the canonicals its consumers
        // read are already in place by the time TypeResolution returns; only
        // the phase flag has yet to flip.
        self.sc->require_phase(SemaPhase::NamesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        // Through `module` blocks and the other wrappers (scope_decls):
        // without them nothing declared in `module m { }` had its bounds
        // recorded, and every `T impl I` there read as no bound at all.
        var *items         = &unwrap!(tu->program)->items
        var decls: [*Decl]
        for var i: usize = 0; i < items->size(); i++ {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Decl {
                scope_decls(item.as_decl(), &decls)
            }
        }

        for var i: usize = 0; i < decls.size(); i++ {
            self._visit_decl(decls[i])
        }
    }

    priv fn _visit_decl(self, d: *Decl?) {
        if d == &null {
            return
        }

        match d->kind {
            case DeclKind::FunctionDecl {
                var *n = cast<FunctionDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
            } case DeclKind::StructDecl {
                var *n = cast<StructDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
                self._recurse_methods(&n->methods)
            } case DeclKind::ClassDecl {
                var *n = cast<ClassDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
                self._recurse_methods(&n->methods)
            } case DeclKind::InterfaceDecl {
                var *n = cast<InterfaceDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
                self._recurse_methods(&n->methods)
            } case DeclKind::EnumDecl {
                var *n = cast<EnumDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
            } case DeclKind::UnionDecl {
                var *n = cast<UnionDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
                self._recurse_methods(&n->methods)
            } case DeclKind::ExtensionDecl {
                var *n = cast<ExtensionDecl>(d)
                self._extract(d, n->requires_clause, false)
                self._recurse_members(n)
                self._recurse_methods(&n->methods)
            } case DeclKind::TypeAliasDecl {
                // is_alias=true: a conformance constraint here is meaningless,
                // except on an interface's ASSOCIATED type, whose clause is
                // its bounds (`type N impl X`): the type a conformer supplies
                // must meet them.
                var *n = cast<TypeAliasDecl>(d)
                self._extract(d, n->requires_clause, !n->is_associated)
            } default { }
        }
    }

    /// Recurse into a type body's methods. A type body's dc_decls holds only
    /// nested types and visibility-group wrappers; its methods live in the
    /// flat `methods` list (grouped ones included), so they are walked here.
    priv fn _recurse_methods(self, ms: *FrozenList<*FunctionDecl>) {
        for var i: usize = 0; i < ms->size(); i++ {
            self._visit_decl(((*ms->get(i))))
        }
    }

    priv fn _recurse_members(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); i++ {
            self._visit_decl(*dc->dc_decls.get(i))
        }
    }

    /// Partition a requires clause into a ConstraintSet, recording it if it
    /// carried anything. `is_alias` gates the meaningless-conformance error.
    /// An extension's set also holds the bounds its target class puts on
    /// its parameters (_inherit_target_bounds), so it is filed with no
    /// clause of its own too.
    priv fn _extract(self, owner: *Decl, req: *Expr?, is_alias: bool) {
        var _set = ConstraintSet(owner)
        self._collect(req, &_set, is_alias)
        if owner->kind == DeclKind::ExtensionDecl {
            self._inherit_target_bounds(cast<ExtensionDecl>(owner), &_set)
        }

        if !_set.is_empty() {
            self.sets.push(_set.copy())
            // THE bound table. Keyed by the owner decl so a body resolving
            // `x.draw()` on an `x: T` can ask what T's declaration promised
            // without re-walking anyone's requires clause.
            self.sc->bounds[owner as usize as u64] = _set
        }
    }

    /// `extend <K> Box<K>` of `class <T impl Loud> Box` applies only to
    /// instances whose K conforms, so K carries Loud in the extension as if
    /// written `extend <K impl Loud>`. Each `impl` / `derives` conjunct of
    /// the class's own clause whose parameter the target binds to a bare
    /// parameter of the extension is filed under the extension, its bound
    /// read at the target's arguments (`Cmp<T>` is `Cmp<K>`). A parameter
    /// the target binds to anything else (`Box<*X>`, `Box<i32>`) gives
    /// nothing, and neither does a partial specialization's clause, which
    /// selects the partial and bounds no use of the type. Filed here only:
    /// the extension's own clause, which a call's instance is checked
    /// against, stays what was written, so a use on an instance that does
    /// not conform is the class's error alone.
    priv fn _inherit_target_bounds(self, ext: *ExtensionDecl, out: *ConstraintSet) {
        var rec: *Type? = null
        if ext->target != &null {
            rec = canon_unqual(unwrap!(ext->target)->canonical)
        }

        if !isa_and_present<RecordType>(rec) {
            return
        }

        var ded = Deduction(self.sc, &null)
        var *d? = ded.tu.record_decl(rec)
        if d == &null {
            return
        }

        var pat: *Decl? = NameLookup::representative(ded.tu.pattern_of(d))
        if pat == &null {
            return
        }

        ded.bind_own(rec)
        var ed: *Decl             = ext
        var gps                   = decl_generic_params(ed)
        var cs: [*ConstraintExpr]
        constraint_conjuncts(decl_requires_clause(pat), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *k                   = cs[i]
            var id: *NamedIdentExpr? = dyn_cast<NamedIdentExpr>(k->lhs)
            if id == &null || is_null_addr(k->rhs) || k->rhs->canonical == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<GenericParamDecl>(id->resolved_decl)
            if gp == &null || gp->is_pack {
                continue
            }

            var *g? = dyn_cast_if_present<GenericParamType>(
                canon_unqual(ded.lookup(pat, gp->index)),
            )

            if g == &null
                || NameLookup::representative(g->owner) != NameLookup::representative(
                    ed,
                )
                || g->param_index as usize >= gps.size() {
                continue
            }

            var *own = gps[g->param_index as usize]
            if is_null_addr(own) || own->is_pack {
                continue
            }

            var rhs: *Type? = canon_unqual(k->rhs->canonical)
            if unwrap!(rhs)->is_dependent() {
                rhs = canon_unqual(ded.substitute(rhs))
                if rhs == &null {
                    continue
                }
            }

            // A canonical is its own canonical, so readers of `rhs->canonical`
            // see the substituted bound; notes point at the class's conjunct.
            var *lhs = NamedIdentExpr::create(
                self.sc->ctx,
                own->name.range,
                own->name,
            )

            lhs->resolved_decl = own
            var how = if (k->is_derives()) => (TokenKind::KwDerives) else => (TokenKind::KwImpl)
            var *c = ConstraintExpr::create(
                self.sc->ctx,
                k->range,
                lhs,
                unwrap!(rhs),
                Token(k->range, how),
            )

            if c->is_derives() {
                out->derives_constraints.push(c)
            } else {
                out->impl_constraints.push(c)
            }
        }
    }

    /// Flatten the right-nested `&&` conjunction, sorting each leaf. Any binary
    /// `&&` is split; anything else is a leaf conjunct classified by kind.
    priv fn _collect(self, e: *Expr?, _set: *ConstraintSet, is_alias: bool) {
        if e == &null {
            return
        }

        // split `a && b` (and `and`) into its operands
        if e->kind == ExprKind::BinaryOperatorExpr {
            var *b = cast<BinaryOperatorExpr>(e)
            if b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd {
                self._collect(b->lhs, _set, is_alias)
                self._collect(b->rhs, _set, is_alias)
                return
            }
        }

        // leaf: conformance constraint or value predicate
        if e->kind == ExprKind::ConstraintExpr {
            var *c = cast<ConstraintExpr>(e)
            if is_alias {
                self.sc->diag->report(
                    DiagID::SC016W,
                    e->range.start,
                    "a conformance constraint is meaningless on a type alias; "
                    "an alias has no body to resolve members against. Move the "
                    "constraint to the aliased type or a using function",
                ).first(e->range)->emit()
                return // do not record; it's an error
            }

            if c->is_derives() {
                _set->derives_constraints.push(c)
            } else {
                _set->impl_constraints.push(c)
            }

            return
        }

        // everything else is a compile-time value predicate
        _set->value_predicates.push(e)
    }
}
