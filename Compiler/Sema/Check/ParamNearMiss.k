/// --- The Kairo Project -------------------- Sema/Check/ParamNearMiss.k --- ///
///
/// Two functions of one name whose parameters differ only in pointer
/// nullability or `const` are two overloads, though one was almost
/// certainly meant to be the other: the comparison that says so, shared
/// by the checks that warn about it, and the check for a bodiless free
/// function (SC001W).
///
///   \detail
///     ParamNearMiss compares parameter lists from a starting index: 1 for
///     methods (after `self`), 0 for free functions. Types compare as C++
///     sees them (`*T` and `unsafe *T` are one `T*`; `*T?` is a Null, never
///     a `T*`). A NEAR MISS is a pair whose modes agree everywhere and whose
///     every differing parameter reaches the same pointee through the same
///     number of pointers: only safety, nullability or `const` differ, and
///     rewriting the one type to the other's is the fix. CRTPHookCheck
///     (SC278W) and BodilessNearMissCheck both ask it.
///
///     BodilessNearMissCheck warns on a free function F declared without a
///     body, with no definition on its chain, when a function of the same
///     name and parameter count in the same scope has a body and is a near
///     miss of F (a free function too: an out-of-line method in the same
///     list is another scope's). F is a second overload (functions-overloading.mdx: `*T`
///     and `*T?` are two types), so a call that picks F type-checks and then
///     has nothing to link to. The warning is at F, with a fix-it rewriting
///     F's differing parameter types to the definition's and a note at the
///     definition; `@no_warn(SC001W)` on F keeps a deliberate pair (one
///     defined in another file on purpose).
///
///     Skipped: an F with `ffi` linkage or imported from a header (its body
///     is foreign by design), `inline` (R062E reports it), generic, variadic
///     or operator functions, and a pair in sibling `eval if` branches.
///
///   Phase: CHECK (reads resolved signatures and linked redecl chains)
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

import AST::Context::DeclContext::DeclContext
import AST::DeclFacts::{
    decl_is_imported,
    decl_is_instance,
    for_each_unwrapped_decl,
}
import AST::Mixin::FFILinkage::LinkageKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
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
import AST::Node::Declarations::{
    FunctionDecl,
    ModuleDecl,
}
import AST::Node::Types::{
    NullableType,
    PointerType,
}
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

pub class ParamNearMiss {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil

    fn ParamNearMiss(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    /// `a` and `b` are one C++ parameter type (TypeUtil::cxx_same): `*T`
    /// and `unsafe *T` are one, `*T?` is another, and `usize` is not `u64`
    /// (a near miss differs only in pointer safety, nullability or
    /// `const`). A parameter's own top-level `const` is no part of a C++
    /// signature.
    pub fn cxx_same(self, a: *Type?, b: *Type?) -> bool {
        return self._tu.cxx_same(canon_unqual(a), canon_unqual(b), false)
    }

    /// The parameters from `first` on agree in C++ type and mode.
    pub fn same_params(self, a: *FunctionDecl, b: *FunctionDecl, first: usize) -> bool {
        for var i: usize = first; i < a->params.size(); ++i {
            var *pa = a->params[i]
            var *pb = b->params[i]
            if pa->mode != pb->mode || (!self.cxx_same(self._ty(a, i), self._ty(b, i))) {
                return false
            }
        }

        return true
    }

    /// From `first` on, `a` and `b` (same parameter count) agree in every
    /// mode, and every parameter whose C++ type differs reaches the same
    /// pointee through the same number of pointers: only safety,
    /// nullability or `const` differ, and rewriting `a`'s types to `b`'s is
    /// the fix. With `first` 1 the `self` constness must agree too.
    pub fn qual_only(self, a: *FunctionDecl, b: *FunctionDecl, first: usize) -> bool {
        var differs = false
        for var i: usize = first; i < a->params.size(); ++i {
            if a->params[i]->mode != b->params[i]->mode {
                return false
            }

            var *ta? = self._ty(a, i)
            var *tb? = self._ty(b, i)
            if self.cxx_same(ta, tb) {
                continue
            }

            differs = true
            var da:  u32 = 0
            var db:  u32 = 0
            var *ca?     = self.core(ta, &da)
            var *cb?     = self.core(tb, &db)
            if ca == &null || ca != cb || da != db || da == 0 {
                return false
            }
        }

        if first > 0 && self.self_const(a) != self.self_const(b) {
            return false
        }

        return differs
    }

    /// A secondary label on each parameter of `a` from `first` on whose C++
    /// type or mode differs from `b`'s: `'<b's type>' <side>`.
    pub fn mark_params(self,
                       w:          *DiagBuilder,
                       a:          *FunctionDecl,
                       b:          *FunctionDecl,
                       first:      usize,
                       const side: string) {
        for var i: usize = first; i < a->params.size(); ++i {
            var *ap = a->params[i]
            var *bp = b->params[i]
            var *ta = unwrap!(ap->type_)
            var *tb = unwrap!(bp->type_)
            if (!self.cxx_same(ta->canonical, tb->canonical)) || ap->mode != bp->mode {
                w->second(ta->range, f"'{self._tu.str(tb->canonical)}' {side}")
            }
        }
    }

    /// A fix-it on each parameter of `a` from `first` on whose C++ type
    /// differs from `b`'s, rewriting it to `b`'s type in `a`'s spelling of
    /// the pointee. Only meaningful when qual_only(a, b, first).
    pub fn fix_params(self,
                      w:         *DiagBuilder,
                      a:         *FunctionDecl,
                      b:         *FunctionDecl,
                      first:     usize,
                      const msg: string) {
        for var i: usize = first; i < a->params.size(); ++i {
            var *ta = unwrap!(a->params[i]->type_)
            var *tb = unwrap!(b->params[i]->type_)
            if self.cxx_same(ta->canonical, tb->canonical) {
                continue
            }

            var core = self.core_spelling(ta)
            w->fix(ta->range, self.spell_like(tb->canonical, core), msg)
        }
    }

    /// `t` with pointers, nullables and cv stripped; `depth` counts the
    /// pointers.
    pub fn core(self, t: *Type?, depth: *u32) -> *Type? {
        var *u? = canon_unqual(t)
        var n   = 0u32
        while u != &null && n < 16 {
            n = n + 1
            var *nt? = dyn_cast<NullableType>(u)
            if nt != &null {
                u = canon_unqual(nt->inner)
                continue
            }

            var *pt? = dyn_cast<PointerType>(u)
            if pt != &null {
                (*depth) = (*depth) + 1
                u        = canon_unqual(pt->pointee)
                continue
            }

            break
        }

        return u
    }

    /// The spelling of the innermost written type of `written` (`MatchCase`
    /// in `*MatchCase?`): the name as the fixed file spells it, which the
    /// other declaration's spelling (`Statements::MatchCase`) may not
    /// resolve to here.
    pub fn core_spelling(self, written: *Type) -> string {
        var *w = written
        var n  = 0u32
        while !is_null_addr(w) && n < 16 {
            n = n + 1
            var *nt? = dyn_cast<NullableType>(w)
            if nt != &null && !is_null_addr(nt->inner) {
                w = nt->inner
                continue
            }

            var *pt? = dyn_cast<PointerType>(w)
            if pt != &null && !is_null_addr(pt->pointee) {
                w = pt->pointee
                continue
            }

            break
        }

        var *ctx = self.sc->ctx
        if is_null_addr(w) || is_null_addr(ctx) || (!w->range.is_valid()) {
            return self._tu.str(canon_unqual(self.core(written->canonical, &n)))
        }

        var text = ctx->get_spelling(w->range)
        // A written `const T` pointee keeps its qualifier in the text; the
        // target's constness is spelled by spell_like.
        if text.starts_with("const ") {
            return ctx->get_spelling(
                SourceRange(w->range.start.with_offset(6), w->range.end),
            )
        }

        return text
    }

    /// The canonical `t` spelled around `core` (its innermost record).
    pub fn spell_like(self, t: *Type?, const core: string) -> string {
        var *u?  = canon_unqual(t)
        var *nt? = dyn_cast_if_present<NullableType>(u)
        if nt != &null {
            return self.spell_like(nt->inner, core) + "?"
        }

        var *pt? = dyn_cast_if_present<PointerType>(u)
        if pt != &null {
            var pre = if (pt->is_unsafe_ptr) => ("unsafe *") else => "*"
            if canon_has_const(pt->pointee) {
                pre = pre + "const "
            }

            var inner = self.spell_like(canon_unqual(pt->pointee), core)
            if isa_and_present<NullableType>(canon_unqual(pt->pointee)) {
                return pre + "(" + inner + ")"
            }

            return pre + inner
        }

        return core.copy()
    }

    pub fn self_const(self, f: *FunctionDecl) -> bool {
        var *p = f->params[0]
        return !is_null_addr(p)
            && p->type_ != &null
            && unwrap!(p->type_)->canonical != &null
            && canon_has_const(unwrap!(p->type_)->canonical)
    }

    /// Some parameter type of `f` from `first` on is unresolved, a pack or
    /// names a type parameter: never compared, so never claimed to differ.
    pub fn dependent_sig(self, f: *FunctionDecl, first: usize) -> bool {
        for var i: usize = first; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) || p->type_ == &null || unwrap!(p->type_)->canonical == &null || p->is_pack {
                return true
            }

            if unwrap!(unwrap!(p->type_)->canonical)->is_dependent() {
                return true
            }
        }

        return false
    }

    priv fn _ty(self, f: *FunctionDecl, i: usize) -> *Type? {
        return unwrap!(f->params[i]->type_)->canonical
    }
}

pub class BodilessNearMissCheck {
    pub var  sc:  *SemaContext
    priv var _nm: ParamNearMiss
    /// The scope being collected: its free functions and nested modules.
    priv var _fns:  [*FunctionDecl]
    priv var _mods: [*ModuleDecl]

    fn BodilessNearMissCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._nm = ParamNearMiss(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        self._scope(tu)
    }

    /// One scope's free functions (through visibility groups, `eval` and
    /// `ffi` blocks), then each nested module's.
    priv fn _scope(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        self._fns  = []
        self._mods = []
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            for_each_unwrapped_decl(
                *dc->dc_decls.get(i),
                fn (x: *Decl) { self._collect(x) },
            )
        }

        for var i: usize = 0; i < self._fns.size(); ++i {
            if self._candidate(self._fns[i]) {
                self._check(self._fns[i])
            }
        }

        // _scope refills the members, so the modules are walked from a copy.
        var mods: [*ModuleDecl]
        for var i: usize = 0; i < self._mods.size(); ++i {
            mods.push(self._mods[i])
        }

        for var i: usize = 0; i < mods.size(); ++i {
            self._scope(mods[i])
        }
    }

    priv fn _collect(self, x: *Decl) {
        var *f? = dyn_cast<FunctionDecl>(x)
        if f != &null {
            self._fns.push(f)
        } else if isa<ModuleDecl>(x) {
            self._mods.push(cast<ModuleDecl>(x))
        }
    }

    /// `f` is declared without a body here and defined nowhere on its
    /// chain, and is a Kairo function a near miss can be judged for.
    priv fn _candidate(self, f: *FunctionDecl) -> bool {
        return !f->is_poisoned()
            && (!f->has_body())
            && (!f->has_definition())
            && (!f->is_inline())
            && (!f->is_method())
            && (!f->is_operator)
            && (!f->is_variadic)
            && (!f->is_out_of_line())
            && f->generic_params.size() == 0
            && f->ffi_linkage == LinkageKind::None
            && (!decl_is_imported(f))
            && (!decl_is_instance(f))
            && (!self._nm.dependent_sig(f, 0))
    }

    priv fn _check(self, f: *FunctionDecl) {
        var *ctx                 = self.sc->ctx
        var name                 = ctx->get_spelling(f->name)
        var pick: *FunctionDecl? = null
        for var i: usize = 0; i < self._fns.size(); ++i {
            var *d = self._fns[i]
            if d == f
                || d->is_poisoned()
                || (!d->has_body())
                || d->is_method()
                || d->is_out_of_line()
                || decl_is_instance(d)
                || d->is_operator
                || d->is_variadic
                || d->generic_params.size() > 0
                || d->params.size() != f->params.size()
                || ctx->get_spelling(d->name) != name
                || self.sc->eval_branches.exclusive(f, d)
                || self._nm.dependent_sig(d, 0) {
                continue
            }

            if self._nm.qual_only(f, d, 0) {
                pick = d
                break
            }
        }

        if pick == &null {
            return
        }

        var *def = unwrap!(pick)
        var w = self.sc->diag->report(
            DiagID::SC001W,
            f->name.range.start,
            f"'{name}' is declared without a body and defined nowhere in this file; the definition of '{name}' differs from it only in pointer nullability or 'const', so it is another overload and a call that picks this declaration has nothing to link to",
        )

        w.first(f->name.range, "declared here, never defined")
        for var i: usize = 0; i < f->params.size(); ++i {
            var *fp = unwrap!(f->params[i]->type_)
            var *dp = unwrap!(def->params[i]->type_)
            if !self._nm.cxx_same(fp->canonical, dp->canonical) {
                var want = self._nm.spell_like(
                    dp->canonical,
                    self._nm.core_spelling(fp),
                )

                w.second(fp->range, f"'{want}' in the definition")
            }
        }

        self._nm.fix_params(
            &w,
            f,
            def,
            0,
            "take the definition's parameter type",
        )

        w.note(
            DiagCode(DiagID::SC001N),
            def->name.range.start,
            "the definition; to declare it, take exactly its parameters",
        )->child_first(def->name.range)

        w.emit()
    }
}
