/// --- The Kairo Project ------------------ Codegen/Spell/Constraints.k --- ///
///
///   Speller, part: constraints and witnesses. Witness and concept names
///   (Compiler/Spec/Witnesses.md), associated types, `requires` clauses, the
///   bound and layout asserts a body or record carries, predicates, and
///   template heads.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts
import AST::ExprFacts::{
    strip_parens,
    typeof_side,
}
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    BoundsState,
    QualifiedType,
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
    BinaryOperatorExpr,
    CallExpr,
    ConstraintExpr,
    ParenExpr,
    SizeOfExpr,
    TypeOfExpr,
    TypeTraitExpr,
    UnaryOperatorExpr,
    type_trait_cxx,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::ReturnStmt
import AST::Node::Types::GenericParamType
import AST::OperatorFacts::OperatorFacts
import Codegen::Spell::Facts
import Codegen::Spell::Records
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend Speller {
    /// # Witnesses (Compiler/Spec/Witnesses.md)

    /// `namespace std`'s segments: where a std::hash adapter is written
    /// (EmitWitness::_std_hash_decl).
    static fn std_ns() -> [string] {
        var v: [string]
        v.push("std")
        return v
    }

    /// `::ns::I_witness`: the class template a bound call goes through.
    fn witness_name(self, iface: *Decl?) -> string {
        return self._iface_qual(iface) + LowerTargets::witness_suffix()
    }

    /// `::ns::I_c`: the concept an interface bound renders as.
    /// An imported C++ concept is its own C++ name (`::Addable`): the bound
    /// IS that concept, and the `I_c` stand-in is written only beside the
    /// Kairo file's own pieces, under the header's module namespace, which
    /// a kcc header layout of the file does not contain ("no member
    /// named 'my_code' in the global namespace").
    fn concept_name(self, iface: *Decl?) -> string {
        var *r? = Speller::rep(iface)
        if DeclFacts::decl_is_imported(r) {
            return DeclFacts::decl_cxx_spelling(r)
        }

        return self._iface_qual(iface) + LowerTargets::concept_suffix()
    }

    /// The concept of `iface` does not decide a conformance alone: it has no
    /// clause for a generic requirement, and its clause for a constructor
    /// takes one that is not public or that converts. A test of it then asks
    /// the witness for the mark of a refused row too.
    static fn concept_is_partial(iface: *Declarations::InterfaceDecl) -> bool {
        if DeclFacts::decl_is_imported(iface) {
            return false
        }

        for var i: usize = 0; i < iface->requirements.size(); ++i {
            var *m? = dyn_cast<Declarations::FunctionDecl>(
                iface->requirements.get(i)->decl,
            )

            if m != &null
                && (m->generic_params.size() > 0 || DeclFacts::decl_is_ctor_requirement(m)) {
                return true
            }
        }

        return false
    }

    /// `::ns::I`, the prefix both names share. An interface nested in a
    /// type would put its witness inside a class, where a specialization
    /// cannot be declared; none reaches here yet.
    priv fn _iface_qual(self, iface: *Decl?) -> string {
        var *r? = Speller::rep(iface)
        if self.owner_types(r).size() > 0 {
            self._ice(
                unwrap!(r)->range,
                "CXXSpell: a witness for an interface nested in a type; no naming rule for it yet",
            )
        }

        var s  = ""
        var ns = self.ns_segments(r)
        for var i: usize = 0; i < ns.size(); ++i {
            s += "::"
            s += ns[i]
        }

        return s + "::" + self.leaf(r)
    }

    /// `typename ::ns::I_witness<B, A...>::Node` for associated type `a`.
    ///
    /// The witness is the BOUND's (`G impl Big`, Big derives Graph:
    /// `Big_witness<G>::Node`), since rows, and so specializations, exist
    /// for the bound, not for the interface that declares the requirement.
    /// A base that is an interface's Self is only ever spelled inside a
    /// witness: there the bare member name (a specialization) or
    /// assoc_self_qual (a concept).
    fn assoc_spelling(self,
                      a:     *AssocType,
                      subst: *InstanceEntry? = null,
                      scope: *Decl? = null) -> string {
        var leaf = self.leaf(a->assoc)
        // A generic associated type is the witness's member alias template
        // (`template <class K> using Map = ...`), named with its arguments.
        var targs = ""
        if a->args.size() > 0 {
            targs = "<"
            for var i: usize = 0; i < a->args.size(); ++i {
                if i > 0 {
                    targs += ", "
                }

                targs += self._type(a->args[i], subst, scope)
            }

            targs += ">"
        }

        var *b? = canon_unqual(a->base)
        if isa_and_present<RecordType>(b)
            && isa_and_present<Declarations::InterfaceDecl>(
                Speller::rep(
                    DeclFacts::decl_pattern(
                        Speller::rep(cast<RecordType>(unwrap!(b))->decl),
                    ),
                ),
            ) {
            if self.assoc_self_qual.size() == 0 {
                return leaf + targs
            }

            if targs.size() > 0 {
                return "typename " + self.assoc_self_qual + "::template " + leaf + targs
            }

            return "typename " + self.assoc_self_qual + "::" + leaf
        }

        var *via? = a->iface
        var *g?   = dyn_cast_if_present<GenericParamType>(b)
        if g != &null {
            var *bt? = self._assoc_bound(g, a)
            if bt != &null {
                via = bt
            }
        }

        // Reached through another associated type (`T::Item::Inner`): the
        // bound of THAT type that requires this one, as Sema read it
        // (AssocType::bounds): rows, and so specializations, exist for the
        // bound, not for the interface that declares the requirement.
        var *ab? = dyn_cast_if_present<AssocType>(b)
        if ab != &null {
            var *bt2? = self._assoc_bound_of(ab, a)
            if bt2 != &null {
                via = bt2
            }
        }

        var *ic? = canon_unqual(via)
        if ic == &null || !isa<RecordType>(ic) {
            self._ice(
                a->range,
                "CXXSpell: an associated type through a non-interface",
            )

            return ""
        }

        var *idecl? = Speller::rep(
            DeclFacts::decl_pattern(Speller::rep(cast<RecordType>(ic)->decl)),
        )

        var q = self.witness_name(idecl) + self.witness_args(
            self.type_specifier(a->base, subst, scope),
            via,
            subst,
        )

        return Speller::_member_type(q, true, leaf, targs)
    }

    /// The bound of associated type `base` (its cached, substituted
    /// bounds) whose interface requires `a`'s associated type, or null.
    priv fn _assoc_bound_of(self, base: *AssocType, a: *AssocType) -> *Type? {
        if base->bounds_state != (BoundsState::Done as u8) {
            return &null
        }

        var *want? = Speller::rep(a->assoc)
        for var i: usize = 0; i < base->bounds.size(); ++i {
            var *bt? = canon_unqual(base->bounds[i])
            if bt == &null || !isa<RecordType>(bt) {
                continue
            }

            var *idecl? = dyn_cast_if_present<Declarations::InterfaceDecl>(
                Speller::rep(
                    DeclFacts::decl_pattern(
                        Speller::rep(cast<RecordType>(bt)->decl),
                    ),
                ),
            )

            if idecl == &null || idecl->compose_state != (Declarations::ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < idecl->requirements.size(); ++j {
                if Speller::rep(idecl->requirements.get(j)->decl) == want {
                    return bt
                }
            }
        }

        return &null
    }

    /// The bound of `g` whose interface requires `a`'s associated type
    /// (itself or through what it derives), or null.
    priv fn _assoc_bound(self, g: *GenericParamType, a: *AssocType) -> *Type? {
        if g->owner == &null {
            return &null
        }

        var cs: [*ConstraintExpr]
        Speller::impl_bounds(
            DeclFacts::decl_requires_clause(Speller::rep(g->owner)),
            &cs,
        )

        var *want? = Speller::rep(a->assoc)
        for var i: usize = 0; i < cs.size(); ++i {
            var *c   = cs[i]
            var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
            if id == &null {
                continue
            }

            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                id->resolved_decl,
            )

            if gp == &null || gp->index != g->param_index {
                continue
            }

            if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                continue
            }

            var *bt? = canon_unqual(c->rhs->canonical)
            if !isa_and_present<RecordType>(bt) {
                continue
            }

            var *idecl? = dyn_cast_if_present<Declarations::InterfaceDecl>(
                Speller::rep(
                    DeclFacts::decl_pattern(
                        Speller::rep(cast<RecordType>(unwrap!(bt))->decl),
                    ),
                ),
            )

            if idecl == &null || idecl->compose_state != (Declarations::ComposeState::Done as u8) {
                continue
            }

            for var j: usize = 0; j < idecl->requirements.size(); ++j {
                if Speller::rep(idecl->requirements.get(j)->decl) == want {
                    return bt
                }
            }
        }

        return &null
    }

    /// `<Self, A...>`: a witness's or concept's arguments for interface
    /// instance `iface`, Self already spelled as `self_s`.
    fn witness_args(self,
                    const self_s: string,
                    iface:        *Type?,
                    subst:        *InstanceEntry? = null) -> string {
        var s   = "<" + self_s
        var v   = self.iface_args(iface)
        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(iface))
        var *of? = if (r != &null) => (Speller::rep(
                       DeclFacts::decl_pattern(Speller::rep(unwrap!(r)->decl)),
                   ))
                   else => &null
        for var i: usize = 0; i < v.size(); ++i {
            s += ", "
            s += self.type_arg(v[i], of, i, subst)
        }

        return s + ">"
    }

    /// The arguments of interface instance `iface`, in parameter order.
    fn iface_args(self, iface: *Type?) -> [*Type] {
        var v:  [*Type]
        var *c?         = canon_unqual(iface)
        if c == &null || !isa<RecordType>(c) {
            return v
        }

        var *r  = cast<RecordType>(c)
        var *d? = r->decl
        if DeclFacts::decl_is_instance(d) {
            var *e? = unwrap!(self._cg->instances)->entry_of(d)
            if e == &null {
                self._ice(
                    unwrap!(d)->range,
                    "CXXSpell: interface instance with no registry entry",
                )
            }

            for var i: usize = 0; i < unwrap!(e)->args.size(); ++i {
                v.push(unwrap!(e)->args[i])
            }

            return v
        }

        for var i: usize = 0; i < r->args.size(); ++i {
            v.push(r->args[i])
        }

        return v
    }

    /// ` requires (::ns::I_c<T> && ...)` for `d`'s interface bounds, one
    /// conjunct per `P impl I<A...>` in clause order, or "". Only bounds on
    /// `d`'s OWN template parameters (template_params: an extension
    /// member's extension's, then its own), read off `d`'s clause and, for
    /// an extension member, its extension's: a class's bound is the class
    /// head's, never repeated on a member that adds no parameter. Every
    /// declaration of the entity (forward declaration, definition, an
    /// out-of-line member's owner head) comes through template_head, so
    /// the heads agree, as [temp.over.link] and the mangled constraint need.
    /// Concepts are tier 0 (EmitPlan), ahead of every head that names one.
    fn requires_clause(self, d: *Decl?) -> string {
        var tps = Speller::template_params(d)
        if tps.size() == 0 {
            return ""
        }

        var cs: [*ConstraintExpr]
        var *x?                   = DeclFacts::decl_extension_of(d)
        if x != &null {
            Speller::impl_bounds(DeclFacts::decl_requires_clause(x), &cs)
        }

        Speller::impl_bounds(DeclFacts::decl_requires_clause(d), &cs)
        // A primary record's head carries none of its interface bounds
        // (bound_asserts): C++ checks a class template's constraints where
        // the template-id is NAMED, and a class names an instance over
        // itself while it is still incomplete (the CRTP base-specifier
        // `class Seven : Mixin<Seven>`, a field `*Holder<Node>` in Node), where
        // no concept on it can hold yet. The bound is Kairo's anyway
        // (D0: ConformanceChecking proved it at the use); the instance's
        // home pins it once the class is complete.
        var deferred = Speller::defers_bounds(d)
        var s        = ""
        for var i: usize = 0; i < cs.size(); ++i {
            var *c = cs[i]
            if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                continue
            }

            var *gp? = Speller::_bound_param(c)
            if gp == &null {
                continue
            }

            if deferred && gp->owner != &null && Speller::rep(gp->owner) == Speller::rep(d) {
                continue
            }

            var mine = false
            for var k: usize = 0; k < tps.size(); ++k {
                if tps[k] == gp {
                    mine = true
                    break
                }
            }

            if !mine {
                continue
            }

            var *rhs? = canon_unqual(c->rhs->canonical)
            if !isa_and_present<RecordType>(rhs) {
                continue
            }

            var *idecl? = Speller::rep(
                DeclFacts::decl_pattern(
                    Speller::rep(cast<RecordType>(unwrap!(rhs))->decl),
                ),
            )

            if !isa_and_present<Declarations::InterfaceDecl>(idecl) {
                continue
            }

            s += if (s.size() == 0) => (" requires (") else => " && "
            var conj = self.concept_name(idecl) + self.witness_args(
                self.tparam_name(gp, Speller::rep(gp->owner)),
                rhs,
                self.pred_subst,
            )

            // A pack's bound holds of every element: a fold, since a
            // constraint naming the pack unexpanded is ill-formed.
            if gp->is_pack {
                conj = "(" + conj + " && ...)"
            }

            s += conj
        }

        // A record's VALUE predicates (`class <T> B requires sizeof T <= 128`)
        // as C++ constraints, so clang rejects a bad instance where it is
        // named (Compiler/Spec/Eval.md#evaluation-model, E10). Only one that names nothing but the
        // record's own parameters, literals and sizeof / alignof is
        // spelled: the head is written before every other declaration, and
        // a constant or function it named would not be declared yet. The
        // rest are static_asserts in the record's body (body_predicates). A
        // function's predicates are its body's static_asserts (EmitIR::_body).
        // An enum's are its ADT record's: the record is written under
        // the enum's own head (InterfaceEmitter::_adt_def).
        if isa_and_present<Declarations::ClassDecl>(d)
            || isa_and_present<Declarations::StructDecl>(d)
            || isa_and_present<Declarations::UnionDecl>(d)
            || isa_and_present<Declarations::EnumDecl>(d) {
            var vps: [*Expr]
            Speller::value_predicates(DeclFacts::decl_requires_clause(d), &vps)

            for var i: usize = 0; i < vps.size(); ++i {
                var t = self._pred_text(vps[i])
                if t.size() == 0 {
                    continue
                }

                s += if (s.size() == 0) => (" requires (") else => " && "
                s += "(" + t + ")"
            }
        }

        // A function's own `derives` bounds: C++ selects among overloads by
        // the same clauses Kairo did (`requires T derives B` beside
        // `!(T derives B)` or `T derives C`), so they are two templates rather than
        // one redefined. A record's stay off its head (mixin_bound_asserts).
        var *fd? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if fd != &null {
            var ds: [*ConstraintExpr]
            Speller::derives_bounds(fd->requires_clause, &ds)
            for var i: usize = 0; i < ds.size(); ++i {
                var *gp? = Speller::_bound_param(ds[i])
                var mine = false
                for var k: usize = 0; k < tps.size(); ++k {
                    if gp != &null && tps[k] == gp {
                        mine = true
                        break
                    }
                }

                var t = if (mine) => (self.derives_text(ds[i], true)) else => ""
                if t.size() == 0 {
                    continue
                }

                s += if (s.size() == 0) => (" requires (") else => " && "
                s += t
            }
        }

        var vps: [*Expr]
        if fd != &null && self.ext_preds_in_head(fd) {
            Speller::extension_predicates(fd, &vps)
        }

        if fd != &null && self.fn_preds_in_head(fd) {
            Speller::value_predicates(fd->requires_clause, &vps)
        }

        for var i: usize = 0; i < vps.size(); ++i {
            s += if (s.size() == 0) => (" requires (") else => " && "
            s += "(" + self._pred_text(vps[i], true) + ")"
        }

        // Parenthesized: what follows the head is often a return type that
        // starts with `::` (`::builtin::Tuple2<...> f(...)`), and C++ reads a
        // `::` after `I_c<T>` as continuing the concept's qualified name --
        // no spacing separates them, only the closing paren.
        if s.size() > 0 {
            s += ")"
        }

        return s
    }

    /// `d` is a generic record PRIMARY, whose interface bounds stay off its
    /// template head (requires_clause). A partial specialization keeps its
    /// clause: there it selects, and dropping it would let C++ pick the
    /// partial where Kairo did not. Functions keep theirs (their concept is
    /// in the mangled name, Compiler/Spec/Witnesses.md#the-concept).
    static fn defers_bounds(d0: *Decl?) -> bool {
        if d0 == &null {
            return false
        }

        var *d? = Speller::rep(d0)
        if !(isa_and_present<Declarations::ClassDecl>(d)
            || isa_and_present<Declarations::StructDecl>(d)
            || isa_and_present<Declarations::UnionDecl>(d)
            || isa_and_present<Declarations::EnumDecl>(d)) {
            return false
        }

        var k = DeclFacts::decl_spec_kind(d)
        return k == Declarations::SpecKind::Primary || k == Declarations::SpecKind::None
    }

    /// Kairo class `d0` has a virtual destructor: its own `virtual` /
    /// `override fn op finally`, or a Kairo base's (C++ makes the derived one
    /// virtual then, written or not). Such a class carries the hidden
    /// `__kairo_layout()` (InterfaceEmitter::_layout_virtual) that
    /// `__builtin_dynamic_size` / `_align` read. An imported base is not
    /// looked into by default: it has no `__kairo_layout()` to override, and
    /// the intrinsic's body refuses a polymorphic T without one. With
    /// `through_imported` a virtual destructor an imported C++ base declares
    /// counts too, for the reader that only needs to know C++ will run a
    /// deleting destructor for the class.
    static fn has_virtual_dtor(d0: *Decl?, depth: u32 = 0, through_imported: bool = false) -> bool {
        if d0 == &null || depth > 64 {
            return false
        }

        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(
            Speller::rep(DeclFacts::decl_pattern(Speller::rep(d0))),
        )

        if cd == &null {
            return false
        }

        var imported = DeclFacts::decl_is_imported(cd)
        if imported && !through_imported {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) || !m->is_operator || m->op_token.size() == 0 {
                continue
            }

            if m->op_token[0].kind != TokenKind::KwFinally {
                continue
            }

            if m->abi == Declarations::AbiKind::Virtual
                || m->abi == Declarations::AbiKind::Override
                || (imported && m->ffi_virtual) {
                return true
            }
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *bc? = canon_unqual(e->base->canonical)
            // A base that is the class's type parameter: what its bound's
            // class has, every argument has. An argument that adds a
            // virtual destructor its bound lacks is refused by Sema
            // (SC352E), so the bound is the whole answer.
            if isa_and_present<GenericParamType>(bc) {
                var *pb? = Speller::param_bound(
                    cast<GenericParamType>(unwrap!(bc)),
                )

                if pb != &null && Speller::has_virtual_dtor(pb->decl, depth + 1, through_imported) {
                    return true
                }

                continue
            }

            if !isa_and_present<RecordType>(bc) {
                continue
            }

            if Speller::has_virtual_dtor(
                cast<RecordType>(unwrap!(bc))->decl,
                depth + 1,
                through_imported,
            ) {
                return true
            }
        }

        return false
    }

    /// The class the first `derives` bound of type parameter `g` names, read
    /// off its owner's requires clause (where RequiresDesugar keeps every
    /// bound); null when it has none.
    static fn param_bound(g: *GenericParamType?) -> *RecordType? {
        if g == &null || g->owner == &null {
            return &null
        }

        var todo = llvm::SmallVector<*Expr?, 8>()
        todo.push_back(DeclFacts::decl_requires_clause(Speller::rep(g->owner)))
        for var i: usize = 0; i < todo.size(); ++i {
            var *x? = todo[i]
            if x == &null {
                continue
            }

            var *b? = dyn_cast<BinaryOperatorExpr>(x)
            if b != &null
                && (b->op_token.kind == TokenKind::OpAmpAmp
                    || b->op_token.kind == TokenKind::KwAnd) {
                todo.push_back(b->lhs)
                todo.push_back(b->rhs)
                continue
            }

            var *c? = dyn_cast<ConstraintExpr>(x)
            if c == &null
                || !c->is_derives()
                || is_null_addr(c->rhs)
                || c->rhs->canonical == &null {
                continue
            }

            var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
            var *gp? = if (id != &null) => (dyn_cast_if_present<Declarations::GenericParamDecl>(
                           id->resolved_decl,
                       ))
                       else => &null
            if gp == &null || gp->index != g->param_index {
                continue
            }

            var *r? = dyn_cast_if_present<RecordType>(
                canon_unqual(c->rhs->canonical),
            )

            if r != &null
                && r->decl != &null
                && isa_and_present<Declarations::ClassDecl>(
                    Speller::rep(DeclFacts::decl_pattern(Speller::rep(r->decl))),
                ) {
                return r
            }
        }

        return &null
    }

    /// A Kairo base of `d0` has a virtual destructor, so `d0`'s
    /// `__kairo_layout()` overrides that base's and says so.
    static fn layout_overrides(d0: *Decl?) -> bool {
        if d0 == &null {
            return false
        }

        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(
            Speller::rep(DeclFacts::decl_pattern(Speller::rep(d0))),
        )

        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *bc? = canon_unqual(e->base->canonical)
            if isa_and_present<GenericParamType>(bc) {
                var *pb? = Speller::param_bound(
                    cast<GenericParamType>(unwrap!(bc)),
                )

                if pb != &null && Speller::has_virtual_dtor(pb->decl, 1) {
                    return true
                }

                continue
            }

            if isa_and_present<RecordType>(bc) && Speller::has_virtual_dtor(cast<RecordType>(unwrap!(bc))->decl, 1) {
                return true
            }
        }

        return false
    }

    /// `static_assert(::ns::I_c<A, ...>, "...");` for each interface bound
    /// requires_clause kept off primary record `d`'s head, at instance
    /// `ie`: written beside the home's explicit instantiation, where the
    /// arguments are complete, so a C++ disagreement with Kairo's check is
    /// still an error there. A pack parameter's bound is not pinned (no one
    /// argument to spell).
    fn bound_asserts(self, d0: *Decl?, ie: *InstanceEntry?) -> [string] {
        var out: [string]
        if ie == &null || !Speller::defers_bounds(d0) {
            return out
        }

        var *d?                   = Speller::rep(d0)
        var cs: [*ConstraintExpr]
        Speller::impl_bounds(DeclFacts::decl_requires_clause(d), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *c = cs[i]
            if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                continue
            }

            var *gp? = Speller::_bound_param(c)
            if gp == &null || gp->is_pack || gp->owner == &null || Speller::rep(gp->owner) != d {
                continue
            }

            var at = (gp->index as usize)
            if at >= ie->args.size() {
                continue
            }

            var *rhs? = canon_unqual(c->rhs->canonical)
            if !isa_and_present<RecordType>(rhs) {
                continue
            }

            var *idecl? = Speller::rep(
                DeclFacts::decl_pattern(
                    Speller::rep(cast<RecordType>(unwrap!(rhs))->decl),
                ),
            )

            if !isa_and_present<Declarations::InterfaceDecl>(idecl) {
                continue
            }

            var subj = self.type_specifier(ie->args[at], &null)
            out.push(
                "static_assert(" + self.concept_name(idecl) + self.witness_args(
                    subj,
                    rhs,
                    ie,
                ) + ", \"Kairo checked this bound at the instance; C++ disagrees\");",
            )
        }

        return out
    }

    /// The `derives` bound of the type parameter class `d` derives (`class
    /// <A derives Base> Hooked derives A`: Base), or null for any other
    /// class.
    static fn mixin_bound(d0: *Decl?) -> *Type? {
        var *d? = Speller::rep(d0)
        if d == &null || !isa<Declarations::ClassDecl>(d) {
            return &null
        }

        var gps   = DeclFacts::decl_generic_params(d)
        var edges = cast<Declarations::ClassDecl>(d)->derives_list
        for var i: usize = 0; i < edges.size(); ++i {
            var *e = edges.get(i)
            var *c? = if (!is_null_addr(e) && !is_null_addr(e->base)) => (e->base->canonical)
                      else => &null
            var *g? = if (c != &null) => (dyn_cast_if_present<GenericParamType>(
                          canon_unqual(c),
                      ))
                      else => &null
            if g == &null || g->owner == &null || Speller::rep(g->owner) != d {
                continue
            }

            var at = (g->param_index as usize)
            if at < gps.size() && !is_null_addr(gps[at]) {
                var bs: [*Type]
                Speller::derives_bounds_of(d, gps[at], unsafe &bs)
                if bs.size() > 0 {
                    return bs[0]
                }
            }
        }

        return &null
    }

    /// The `derives` bounds of `d`'s generic parameter `gp`, from its
    /// requires clause (RequiresDesugar moves the inline `<A derives B>`
    /// there), in clause order.
    static fn derives_bounds_of(d:   *Decl,
                                gp:  *Declarations::GenericParamDecl,
                                out: unsafe *[*Type]) {
        var cs: [*Expr]
        Speller::_conjuncts(DeclFacts::decl_requires_clause(d), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *c? = dyn_cast<ConstraintExpr>(cs[i])
            if c == &null
                || !c->is_derives()
                || is_null_addr(c->rhs)
                || c->rhs->canonical == &null {
                continue
            }

            if Speller::_bound_param(c) == gp {
                out->push(c->rhs)
            }
        }
    }

    /// The `&&` / `and` conjuncts of `e`, in order.
    priv static fn _conjuncts(e: *Expr?, out: *[*Expr]) {
        if e == &null {
            return
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            Speller::_conjuncts(b->lhs, out)
            Speller::_conjuncts(b->rhs, out)
            return
        }

        out->push(e)
    }

    /// `static_assert(__is_base_of(B, A), "...");` for an instance `ie` of
    /// a class that derives its own type parameter `A` (`class <A derives
    /// B> Hooked derives A`), once per `derives` bound of `A`: the body was
    /// checked against B, so the C++ instance must derive it too.
    fn mixin_bound_asserts(self, d0: *Decl?, ie: *InstanceEntry?) -> [string] {
        var out: [string]
        var *d?           = Speller::rep(d0)
        if ie == &null || d == &null || !isa<Declarations::ClassDecl>(d) {
            return out
        }

        var gps   = DeclFacts::decl_generic_params(d)
        var edges = cast<Declarations::ClassDecl>(d)->derives_list
        for var i: usize = 0; i < edges.size(); ++i {
            var *e = edges.get(i)
            var *c? = if (!is_null_addr(e) && !is_null_addr(e->base)) => (e->base->canonical)
                      else => &null
            var *g? = if (c != &null) => (dyn_cast_if_present<GenericParamType>(
                          canon_unqual(c),
                      ))
                      else => &null
            if g == &null || g->is_pack || g->owner == &null || Speller::rep(g->owner) != d {
                continue
            }

            var at = (g->param_index as usize)
            if at >= gps.size() || at >= ie->args.size() || is_null_addr(gps[at]) {
                continue
            }

            var arg         = self._type(ie->args[at], &null)
            var bs: [*Type]
            Speller::derives_bounds_of(d, gps[at], unsafe &bs)
            for var k: usize = 0; k < bs.size(); ++k {
                var bt = self._type(bs[k], &null)
                out.push(
                    "static_assert(" + Speller::is_base_of_text(
                        bt,
                        arg,
                    ) + ", \"Kairo checked this class against the bound '" + bt + "' its argument derives; C++ disagrees\");",
                )
            }
        }

        return out
    }

    /// `static_assert(::ns::I_c<T>, "...");` for each interface bound of the
    /// generic record primary whose constructor `f` is, spelled over the
    /// record's own parameters: the record's C++ head carries none of them
    /// (defers_bounds: a head clause is checked where the template-id is
    /// named, over a CRTP base or a `*Holder<Node>` inside Node while the
    /// argument is still incomplete, and clang rejects those). A
    /// constructor's body is instantiated only when a value is made, when
    /// the argument is complete, so a C++ user making `Holder<Bad>` is told
    /// which bound failed instead of failing inside a witness call.
    /// Empty for anything else, and for a pack's bound (no one argument).
    fn ctor_bound_asserts(self, f: *Declarations::FunctionDecl?) -> [string] {
        var out: [string]
        if f == &null || f->semantic_dc == &null || !unwrap!(f->semantic_dc)->is_type_scope() {
            return out
        }

        var *d? = Speller::rep(unwrap!(f->semantic_dc)->dc_owner)
        if d == &null
            || !Speller::defers_bounds(d)
            || DeclFacts::decl_generic_params(d).size() == 0 {
            return out
        }

        var cs: [*ConstraintExpr]
        Speller::impl_bounds(DeclFacts::decl_requires_clause(d), &cs)
        for var i: usize = 0; i < cs.size(); ++i {
            var *c = cs[i]
            if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                continue
            }

            var *gp? = Speller::_bound_param(c)
            if gp == &null || gp->is_pack || gp->owner == &null || Speller::rep(gp->owner) != d {
                continue
            }

            var *rhs? = canon_unqual(c->rhs->canonical)
            if !isa_and_present<RecordType>(rhs) {
                continue
            }

            var *idecl? = Speller::rep(
                DeclFacts::decl_pattern(
                    Speller::rep(cast<RecordType>(unwrap!(rhs))->decl),
                ),
            )

            if !isa_and_present<Declarations::InterfaceDecl>(idecl) {
                continue
            }

            var tn = self.tparam_name(gp, d)
            var msg = "\x27" + self.leaf(
                d,
            ) + "\x27 requires \x27" + tn + "\x27 to implement \x27" + self.leaf(
                idecl,
            ) + "\x27"
            out.push(
                "static_assert(" + self.concept_name(idecl) + self.witness_args(
                    tn,
                    rhs,
                ) + ", \"" + msg + "\");",
            )
        }

        return out
    }

    /// Every VALUE predicate of requires clause `e` (conjuncts that are not
    /// `T impl I` / `T derives B`), in clause order.
    static fn value_predicates(e: *Expr?, out: *[*Expr]) {
        if e == &null {
            return
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            Speller::value_predicates(b->lhs, out)
            Speller::value_predicates(b->rhs, out)
            return
        }

        if isa<ConstraintExpr>(e) {
            return
        }

        out->push(e)
    }

    /// The value predicates of generic record `d`'s `requires` that its
    /// template head cannot carry (_pred_text is "": one naming an eval
    /// constant or fn, which the head (written in tier 0, before any of
    /// them is declared) cannot name). They are static_asserts in the
    /// record's body instead (InterfaceEmitter::_record_def; an ADT enum's
    /// in its record, _adt_def), evaluated per
    /// instance once the items are defined (EmitPlan::_decl_type_items puts
    /// them ahead of the record). Not on a specialization: its clause
    /// selects, and an assert would turn a non-match into an error.
    fn body_predicates(self, d: *Decl) -> [*Expr] {
        var out: [*Expr]
        if !(isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::EnumDecl>(d)) {
            return out
        }

        if Speller::template_params(d).size() == 0 || Speller::is_record_spec(d) {
            return out
        }

        var vps: [*Expr]
        Speller::value_predicates(DeclFacts::decl_requires_clause(d), &vps)

        for var i: usize = 0; i < vps.size(); ++i {
            if self._pred_text(vps[i]).size() == 0 {
                out.push(vps[i])
            }
        }

        return out
    }

    /// Whether extension member `f`'s head carries the value predicates of
    /// its extension's clause (requires_clause): when every one spells. Two
    /// blocks with opposite clauses then declare two templates, not one
    /// twice. Otherwise they are its body's static_asserts (EmitIR::_body).
    fn ext_preds_in_head(self, f: *Decl?) -> bool {
        var vps: [*Expr]
        Speller::extension_predicates(f, &vps)
        for var i: usize = 0; i < vps.size(); ++i {
            if self._pred_text(vps[i], true).size() == 0 {
                return false
            }
        }

        return vps.size() > 0
    }

    /// The value predicates of the clause of the generic extension `m` is a
    /// member of. A `true` (a folded `__builtin_is_declared`) says nothing
    /// and is left out.
    static fn extension_predicates(m: *Decl?, out: *[*Expr]) {
        var *x? = DeclFacts::decl_extension_of(m)
        if x == &null || DeclFacts::decl_generic_params(x).size() == 0 {
            return
        }

        var vps: [*Expr]
        Speller::value_predicates(DeclFacts::decl_requires_clause(x), &vps)
        for var i: usize = 0; i < vps.size(); ++i {
            var *b? = dyn_cast<BooleanLiteralExpr>(vps[i])
            if b == &null || !b->value {
                out->push(vps[i])
            }
        }
    }

    /// The value predicates of method `m`'s `requires` as a C++20 trailing
    /// requires-clause (` requires (...)`), or "" when they stay its body's
    /// static_asserts (EmitIR::_body). Every home of a generic record writes
    /// its explicit instantiation (`template class B<X>;`), which
    /// instantiates every member body: an assert there would fail for each X the
    /// predicate rejects, whether or not anything called the member.
    /// As a clause, C++ leaves the member out for that X, and only a call is
    /// an error (ConformanceChecking reports it first, in Kairo's words).
    /// Only a non-template, non-virtual member of a generic record (a
    /// member template is never instantiated by the record's, and a virtual
    /// function cannot be constrained), and only when every predicate
    /// spells (_pred_text): the declaration and the out-of-line definition
    /// must carry the same clause, so it is all or none.
    fn member_requires(self, m: *Declarations::FunctionDecl?, owner: *Decl?) -> string {
        if m == &null || owner == &null || m->requires_clause == &null {
            return ""
        }

        if m->generic_params.size() > 0 {
            return ""
        }

        if m->abi == Declarations::AbiKind::Virtual
            || m->abi == Declarations::AbiKind::Override
            || m->body_kind == Declarations::FnBodyKind::Virtual {
            return ""
        }

        if DeclFacts::decl_generic_params(Speller::rep(owner)).size() == 0 {
            return ""
        }

        var vps: [*Expr]
        Speller::value_predicates(m->requires_clause, &vps)
        var s = self._owner_impl_conjuncts(m, owner)
        for var i: usize = 0; i < vps.size(); ++i {
            var t = self._pred_text(vps[i], true)
            if t.size() == 0 {
                return ""
            }

            s += if (s.size() == 0) => (" requires (") else => " && "
            s += "(" + t + ")"
        }

        return if (s.size() > 0) => (s + ")") else => ""
    }

    /// ` requires (::ns::I_c<P> && ...`, unclosed, for each `P impl I` of
    /// member `m`'s clause whose P is a parameter of `owner`, or "". The
    /// instance that does not meet it has no such member, so its body is
    /// never instantiated there.
    priv fn _owner_impl_conjuncts(self, m: *Declarations::FunctionDecl, owner: *Decl) -> string {
        var tps = Speller::template_params(Speller::rep(owner))
        var cs: [*ConstraintExpr]
        Speller::impl_bounds(m->requires_clause, &cs)
        var s = ""
        for var i: usize = 0; i < cs.size(); ++i {
            var *c = cs[i]
            if is_null_addr(c->rhs) || c->rhs->canonical == &null {
                continue
            }

            // The constrained type: a parameter of the owner, or an
            // associated type reached from one (`J::Item impl Eq`).
            var *gp? = Speller::_bound_param(c)
            var *at? = if (gp == &null) => (Speller::_bound_assoc(c)) else => &null
            if at != &null {
                gp = Speller::_assoc_root(at)
            }

            var mine = false
            for var k: usize = 0; gp != &null && k < tps.size(); ++k {
                if tps[k] == gp {
                    mine = true
                    break
                }
            }

            var *rhs? = canon_unqual(c->rhs->canonical)
            if !mine || unwrap!(gp)->is_pack || !isa_and_present<RecordType>(rhs) {
                continue
            }

            var *idecl? = Speller::rep(
                DeclFacts::decl_pattern(
                    Speller::rep(cast<RecordType>(unwrap!(rhs))->decl),
                ),
            )

            if !isa_and_present<Declarations::InterfaceDecl>(idecl) {
                continue
            }

            var subj = if (at != &null) => (self.type_specifier(at))
                       else => self.tparam_name(gp, Speller::rep(unwrap!(gp)->owner))
            s += if (s.size() == 0) => (" requires (") else => " && "
            s += self.concept_name(idecl) + self.witness_args(subj, rhs)
        }

        return s
    }

    /// A call of an `eval fn` whose whole body is `return f<P...>()` with f
    /// imported (`__builtin_is_trivially_copyable<T>()`, whose body is
    /// `return kairo_rt_is_trivially_copyable<T>()`): f at the call's
    /// written arguments, or "". The eval fn is declared after every record,
    /// so a clause inside one cannot name it; the runtime header declaring f
    /// comes before all of them.
    priv fn _pred_call(self, c: *CallExpr?) -> string {
        if c == &null || c->args.size() != 0 || is_null_addr(c->callee) {
            return ""
        }

        var *ce = c->callee
        while !is_null_addr(ce) && isa<ParenExpr>(ce) {
            ce = cast<ParenExpr>(ce)->inner
        }

        var *ni? = dyn_cast<NamedIdentExpr>(ce)
        if ni == &null || ni->resolved_decl == &null {
            return ""
        }

        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(
            Speller::rep(ni->resolved_decl),
        )

        if f == &null || !f->is_eval() || f->generic_params.size() == 0 {
            return ""
        }

        if ni->generic_args.size() != f->generic_params.size() {
            return ""
        }

        var *b? = f->body_block
        if b == &null || b->body.size() != 1 {
            return ""
        }

        var *rs? = dyn_cast<ReturnStmt>(b->body[0])
        if rs == &null || rs->value == &null {
            return ""
        }

        var *ie? = rs->value
        while ie != &null && isa<ParenExpr>(ie) {
            ie = cast<ParenExpr>(ie)->inner
        }

        var *ic? = dyn_cast_if_present<CallExpr>(ie)
        if ic == &null || ic->args.size() != 0 || is_null_addr(ic->callee) {
            return ""
        }

        var *ini? = dyn_cast<NamedIdentExpr>(ic->callee)
        if ini == &null || ini->resolved_decl == &null {
            return ""
        }

        var *target? = Speller::rep(ini->resolved_decl)
        if !DeclFacts::decl_is_imported(target) {
            return ""
        }

        var s = ""
        for var i: usize = 0; i < ini->generic_args.size(); ++i {
            var *ga = ini->generic_args.get(i)
            if is_null_addr(ga->ty) || ga->ty->canonical == &null {
                return ""
            }

            var *c0? = ga->ty->canonical
            while isa_and_present<QualifiedType>(c0) {
                c0 = cast<QualifiedType>(unwrap!(c0))->inner
            }

            var arg = ""
            if isa_and_present<GenericParamType>(c0) {
                // The eval fn's own parameter: the call's argument for it.
                var *g = cast<GenericParamType>(unwrap!(c0))
                if g->owner == &null || (unwrap!(Speller::rep(g->owner)) as usize) != (f as usize) {
                    return ""
                }

                var k = (g->param_index as usize)
                if k >= ni->generic_args.size() {
                    return ""
                }

                var *wa = ni->generic_args.get(k)
                if is_null_addr(wa->ty) || wa->ty->canonical == &null {
                    return ""
                }

                arg = self._type(wa->ty, self.pred_subst)
            } else {
                if unwrap!(c0)->is_dependent() {
                    return ""
                }

                arg = self._type(ga->ty, self.pred_subst)
            }

            if arg.size() == 0 {
                return ""
            }

            s += if (i == 0) => (arg) else => ", " + arg
        }

        return self.qual_name(target) + "<" + s + ">()"
    }

    /// `P derives B` for a class bound on a template parameter; "" for
    /// anything else (an `impl` test, a pack). In a head (`head`) it is
    /// `::__kairo_derives<P, B>` (LowerTargets::derives_concept), the one
    /// atom clang's overload ordering compares; elsewhere it is
    /// is_base_of_text, which needs no concept. `B` itself satisfies the
    /// bound, as it does in Kairo.
    fn derives_text(self, c: *ConstraintExpr?, head: bool) -> string {
        if c == &null || !c->is_derives() || is_null_addr(c->rhs) || c->rhs->canonical == &null {
            return ""
        }

        var *gp? = Speller::_bound_param(c)
        if gp == &null || gp->is_pack || gp->owner == &null {
            return ""
        }

        var base = self._type(c->rhs, self.pred_subst)
        if base.size() == 0 {
            return ""
        }

        var p = self.tparam_name(gp, Speller::rep(gp->owner))
        if !head {
            return Speller::is_base_of_text(base, p)
        }

        return "::" + LowerTargets::derives_concept() + "<" + p + ", " + base + ">"
    }

    /// `derived` derives `base` (or is it) as a C++ value, valid at every
    /// language level: the body of LowerTargets::derives_concept, a
    /// predicate a head could not carry, and a mixin's bound check.
    static fn is_base_of_text(const base: string, const derived: string) -> string {
        return "__is_base_of(" + base + ", " + derived + ")"
    }

    /// `P impl I<A...>` as `::ns::I_c<P, A...>`, for an interface bound on a
    /// template parameter, and `P derives B` as derives_text; "" for
    /// anything else (a pack).
    priv fn _concept_text(self, c: *ConstraintExpr) -> string {
        if c->is_derives() {
            return self.derives_text(c, true)
        }

        if is_null_addr(c->rhs) || c->rhs->canonical == &null {
            return ""
        }

        var *gp? = Speller::_bound_param(c)
        if gp == &null || gp->is_pack || gp->owner == &null {
            return ""
        }

        var *rhs? = canon_unqual(c->rhs->canonical)
        if !isa_and_present<RecordType>(rhs) {
            return ""
        }

        var *idecl? = Speller::rep(
            DeclFacts::decl_pattern(Speller::rep(cast<RecordType>(unwrap!(rhs))->decl)),
        )

        if !isa_and_present<Declarations::InterfaceDecl>(idecl) {
            return ""
        }

        return self.concept_name(idecl) + self.witness_args(
            self.tparam_name(gp, Speller::rep(gp->owner)),
            rhs,
            self.pred_subst,
        )
    }

    /// Generic function `f`'s value predicates go in its template head
    /// (requires_clause) rather than its body's static_asserts (EmitIR::
    /// _body): when every one spells. C++ then selects among overloads by
    /// the same clauses Kairo did (`requires T impl I` beside `requires
    /// !(T impl I)`), and two overloads that differ only in a predicate are
    /// two templates rather than one redefined. All or none, because the
    /// declaration and the definition carry the same head.
    fn fn_preds_in_head(self, f: *Declarations::FunctionDecl?) -> bool {
        if f == &null || f->requires_clause == &null || f->generic_params.size() == 0 {
            return false
        }

        var vps: [*Expr]
        Speller::value_predicates(f->requires_clause, &vps)
        if vps.size() == 0 {
            return false
        }

        for var i: usize = 0; i < vps.size(); ++i {
            if self._pred_text(vps[i], true).size() == 0 {
                return false
            }
        }

        return true
    }

    /// C++ text of a self-contained predicate (requires_clause), or "".
    /// `concepts` admits `P impl I` as `I_c<P>`: a function's head and a
    /// member's trailing clause are checked where they are called, after
    /// every class is complete; a record's head is not (defers_bounds).
    priv fn _pred_text(self, e0: *Expr?, concepts: bool = false) -> string {
        if e0 == &null {
            return ""
        }

        var *e? = e0
        while e != &null && isa<ParenExpr>(e) {
            e = cast<ParenExpr>(e)->inner
        }

        if e == &null {
            return ""
        }

        if isa<IntegerLiteralExpr>(e) {
            var *lit = cast<IntegerLiteralExpr>(e)
            if lit->imm == &null || lit->get_value_hi() != (0 as u64) {
                return ""
            }

            return f"{lit->get_value_lo()}"
        }

        if isa<BooleanLiteralExpr>(e) {
            return (if (cast<BooleanLiteralExpr>(e)->value) => ("true") else => "false")
        }

        if isa<ConstraintExpr>(e) {
            return if (concepts) => (self._concept_text(cast<ConstraintExpr>(e))) else => ""
        }

        if isa<CallExpr>(e) {
            return self._pred_call(cast<CallExpr>(e))
        }

        if isa<TypeTraitExpr>(e) {
            var *tt = cast<TypeTraitExpr>(e)
            var bi  = type_trait_cxx(tt->fact)
            if bi.size() == 0 || is_null_addr(tt->type_arg) || tt->type_arg->canonical == &null {
                return ""
            }

            return bi + "(" + self._type(tt->type_arg, self.pred_subst) + ")"
        }

        if isa<SizeOfExpr>(e) {
            var *t = cast<SizeOfExpr>(e)->type_arg
            if is_null_addr(t) || t->canonical == &null {
                return ""
            }

            // Kairo's size: 0 for a zero-sized type, which the backend's is not
            if cast<SizeOfExpr>(e)->instance_sized {
                return "::" + LowerTargets::kairo_sizeof() + "<" + self._type(
                    t,
                    self.pred_subst,
                ) + ">"
            }

            return "sizeof(" + self._type(t, self.pred_subst) + ")"
        }

        if isa<AlignOfExpr>(e) {
            var *t = cast<AlignOfExpr>(e)->type_arg
            if is_null_addr(t) || t->canonical == &null {
                return ""
            }

            if cast<AlignOfExpr>(e)->instance_sized {
                return "::" + LowerTargets::kairo_alignof() + "<" + self._type(
                    t,
                    self.pred_subst,
                ) + ">"
            }

            return "alignof(" + self._type(t, self.pred_subst) + ")"
        }

        if isa<NamedIdentExpr>(e) {
            var *gp? = dyn_cast_if_present<Declarations::GenericParamDecl>(
                cast<NamedIdentExpr>(e)->resolved_decl,
            )

            if gp == &null || !gp->is_const_param || gp->owner == &null {
                return ""
            }

            return self.tparam_name(gp, Speller::rep(gp->owner))
        }

        if isa<UnaryOperatorExpr>(e) {
            var *u = cast<UnaryOperatorExpr>(e)
            if u->resolved_op != &null {
                return ""
            }

            var k = u->op_token.kind
            var o = ""
            if k == TokenKind::OpExclaim || k == TokenKind::KwNot {
                o = "!"
            } else if k == TokenKind::OpMinus {
                o = "-"
            } else if k == TokenKind::OpTilde {
                o = "~"
            } else {
                return ""
            }

            var x = self._pred_text(u->operand, concepts)
            if x.size() == 0 {
                return ""
            }

            return o + "(" + x + ")"
        }

        if isa<BinaryOperatorExpr>(e) {
            var *b = cast<BinaryOperatorExpr>(e)
            if b->resolved_op != &null {
                return ""
            }

            // a record's head precedes the types this may name (body_predicates)
            if b->type_cmp_lhs != &null {
                return if (concepts) => (self.type_cmp_text(b, self.pred_subst)) else => ""
            }

            var o = Speller::_pred_op(b->op_token.kind)
            if o.size() == 0 {
                return ""
            }

            var l = self._pred_text(b->lhs, concepts)
            var r = self._pred_text(b->rhs, concepts)
            if l.size() == 0 || r.size() == 0 {
                return ""
            }

            return "(" + l + ") " + o + " (" + r + ")"
        }

        return ""
    }

    /// `typeof T == U` / `!=`: clang compares the two types, per instance in
    /// a template.
    fn type_cmp_text(self, b: *BinaryOperatorExpr, subst: *InstanceEntry? = null) -> string {
        // Sema's answer for two known types, whose untaken branch it dropped:
        // clang has one type for `usize` and `u64`, and for `*T` and
        // `unsafe *T`, and would take that branch
        if !self.names_dependent(b->type_cmp_lhs) && !self.names_dependent(b->type_cmp_rhs) {
            var same = b->type_cmp_lhs == b->type_cmp_rhs
            return if (same == (b->op_token.kind == TokenKind::OpEqualEqual)) => ("true")
                   else => "false"
        }

        var neg = if (b->op_token.kind != TokenKind::OpEqualEqual) => ("!") else => ""
        return neg + "__is_same(" + self._cmp_side(
            b->lhs,
            b->type_cmp_lhs,
            subst,
        ) + ", " + self._cmp_side(b->rhs, b->type_cmp_rhs, subst) + ")"
    }

    /// The type `t` of one side `e` of a comparison. `typeof x` of the
    /// binding of an open `for x in xs` over a pack is spelled by that
    /// binding: a second loop over the same pack has the same canonical, and
    /// pack_elem names the innermost.
    priv fn _cmp_side(self, e: *Expr?, t: *Type?, subst: *InstanceEntry?) -> string {
        var *to? = dyn_cast_if_present<TypeOfExpr>(typeof_side(e))
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            if (to != &null) => (strip_parens(to->operand)) else => &null,
        )

        for var i: usize = 0; id != &null && i < self.pe_var.size(); ++i {
            if self.pe_var[i] != &null
                && self.pe_var[i] == unwrap!(id)->resolved_decl
                && self.pe_gp[i] == t {
                return "__remove_cvref(decltype(" + self.pe_name[i] + "))"
            }
        }

        return self._type(t, subst)
    }

    priv static fn _pred_op(k: TokenKind) -> string {
        match k {
            case TokenKind::OpPlus,       TokenKind::OpMinus,          TokenKind::OpStar,
                 TokenKind::OpSlash,      TokenKind::OpPercent,        TokenKind::OpLess,
                 TokenKind::OpLessEqual,  TokenKind::OpGreater,        TokenKind::OpGreaterEqual,
                 TokenKind::OpEqualEqual, TokenKind::OpExclaimEqual,   TokenKind::OpAmpAmp,
                 TokenKind::KwAnd,        TokenKind::OpPipePipe,       TokenKind::KwOr,
                 TokenKind::OpAmp,        TokenKind::KwBitand,         TokenKind::OpPipe,
                 TokenKind::KwBitor,      TokenKind::OpCaret,          TokenKind::KwXor,
                 TokenKind::OpLessLess,   TokenKind::OpGreaterGreater {
                return OperatorFacts::cxx_symbol(k)
            } default {
                return ""
            }
        }
    }

    /// The generic parameter a conjunct constrains, or null.
    static fn _bound_param(c: *ConstraintExpr) -> *Declarations::GenericParamDecl? {
        var *id? = dyn_cast<NamedIdentExpr>(c->lhs)
        if id == &null {
            return &null
        }

        return dyn_cast_if_present<Declarations::GenericParamDecl>(
            id->resolved_decl,
        )
    }

    /// The associated type conjunct `c` constrains (`J::Item impl Eq`), or
    /// null when its left side names none.
    priv static fn _bound_assoc(c: *ConstraintExpr) -> *AssocType? {
        var *ch? = dyn_cast<ChainExpr>(c->lhs)
        if ch == &null || ch->steps.size() == 0 {
            return &null
        }

        var *st = ch->steps.get(ch->steps.size() - 1)
        if st->resolved_type == &null {
            return &null
        }

        return dyn_cast_if_present<AssocType>(canon_unqual(st->resolved_type))
    }

    /// The generic parameter associated type `a` is reached from at any
    /// depth (`J` of `J::Item::Key`), or null.
    priv static fn _assoc_root(a: *AssocType) -> *Declarations::GenericParamDecl? {
        var *b? = canon_unqual(a->base)
        while b != &null && isa<AssocType>(b) {
            b = canon_unqual(cast<AssocType>(b)->base)
        }

        if b == &null || !isa<GenericParamType>(b) {
            return &null
        }

        var *g = cast<GenericParamType>(b)
        if g->owner == &null {
            return &null
        }

        var gps = DeclFacts::decl_generic_params(g->owner)
        return if ((g->param_index as usize) < gps.size()) => (gps[g->param_index as usize])
               else => &null
    }

    /// Every `impl` conjunct of requires clause `e`, in clause order.
    static fn impl_bounds(e: *Expr?, out: *[*ConstraintExpr]) {
        if e == &null {
            return
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            Speller::impl_bounds(b->lhs, out)
            Speller::impl_bounds(b->rhs, out)
            return
        }

        var *c? = dyn_cast<ConstraintExpr>(e)
        if c != &null && !c->is_derives() {
            out->push(c)
        }
    }

    /// Every `impl` test of requires clause `e`, under `!`, `||` and
    /// parentheses too: a head written from it names each one's concept
    static fn impl_tests(e: *Expr?, out: *[*ConstraintExpr]) {
        if e == &null {
            return
        }

        var *p? = dyn_cast<ParenExpr>(e)
        if p != &null {
            Speller::impl_tests(p->inner, out)
            return
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            Speller::impl_tests(u->operand, out)
            return
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            Speller::impl_tests(b->lhs, out)
            Speller::impl_tests(b->rhs, out)
            return
        }

        Speller::impl_bounds(e, out)
    }

    /// Whether requires clause `e` tests `derives` anywhere, under `!`, `||`
    /// and parentheses too: a head written from it may name LowerTargets::
    /// derives_concept (EmitPlan::needs_derives).
    static fn names_derives(e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        var *p? = dyn_cast<ParenExpr>(e)
        if p != &null {
            return Speller::names_derives(p->inner)
        }

        var *u? = dyn_cast<UnaryOperatorExpr>(e)
        if u != &null {
            return Speller::names_derives(u->operand)
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null {
            return Speller::names_derives(b->lhs) || Speller::names_derives(b->rhs)
        }

        var *c? = dyn_cast<ConstraintExpr>(e)
        return c != &null && c->is_derives()
    }

    /// The `derives` conjuncts of requires clause `e`, in clause order.
    static fn derives_bounds(e: *Expr?, out: *[*ConstraintExpr]) {
        if e == &null {
            return
        }

        var *b? = dyn_cast<BinaryOperatorExpr>(e)
        if b != &null
            && (b->op_token.kind == TokenKind::OpAmpAmp || b->op_token.kind == TokenKind::KwAnd) {
            Speller::derives_bounds(b->lhs, out)
            Speller::derives_bounds(b->rhs, out)
            return
        }

        var *c? = dyn_cast<ConstraintExpr>(e)
        if c != &null && c->is_derives() {
            out->push(c)
        }
    }

    /// Generic parameter `gp` of `owner` by name (rename_tparams).
    fn tparam_name(self, gp: *Declarations::GenericParamDecl, owner: *Decl?) -> string {
        if self.rename_tparams != &null {
            if self._renamed_for != self.rename_tparams {
                self._renamed_for = self.rename_tparams
                self._renamed = Speller::template_params(self.rename_tparams)
            }

            for var i: usize = 0; i < self._renamed.size(); ++i {
                if self._renamed[i] == gp {
                    return LowerTargets::friend_tparam(i)
                }
            }
        }

        return self.tok_name(gp->name, Speller::fid_of(owner))
    }

    /// `template <class T, class... Ts, int N>` for a generic decl; "" otherwise.
    /// `lambda`: the same head with no `template`, as a lambda's is written
    /// (`[]<class T> requires ... (...)`).
    fn template_head(self, d_in: *Decl?, lambda: bool = false) -> string {
        var *d? = d_in
        // A generic function declared and then defined is one entity whose
        // links may name their parameters differently (`fn <U> m` in the
        // class, `fn <W> C::m` out of line). Every canonical `U` / `W` is
        // spelled through the representative (_gparam), so every link's head
        // is the representative's too: one set of names, one requires.
        if isa_and_present<Declarations::FunctionDecl>(d) {
            var *r? = Speller::rep(d)
            if r != &null
                && r != d
                && DeclFacts::decl_generic_params(r).size() == DeclFacts::decl_generic_params(
                    d,
                ).size() {
                d = r
            }
        }

        if Speller::is_fn_spec(d) {
            return "template <> "
        }

        var gps = Speller::template_params(d)
        if gps.size() == 0 {
            return ""
        }

        var s = if (lambda) => ("<") else => "template <"
        for var i: usize = 0; i < gps.size(); ++i {
            var *gp = gps[i]
            if i > 0 {
                s += ", "
            }

            if gp->is_const_param {
                s += self.type_specifier(gp->value_type)
            } else {
                s += "class"
            }

            if gp->is_pack {
                s += "..."
            }

            s += " "
            s += self.tparam_name(gp, d)
        }

        s += ">"
        s += self.void_form_requires(d, self.requires_clause(d))
        s += " "
        return s
    }
}
