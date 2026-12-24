/// --- The Kairo Project -------------------- Sema/Check/FfiRefReturn.k --- ///
///
/// Where `ffi::ref<T>` / `ffi::mref<T>` may stand, and that an
/// override of a C++ virtual returns what the virtual returns
/// (functions-parameter-modes.mdx "Reference returns from C++";
/// any return, not only a reference), and that an
/// override of a KAIRO virtual returns what C++ accepts for it
/// (SC297E).
///
///   \detail
///     `ffi::ref<T>` (C++ `T&`), `ffi::ref<const T>` (`const T&`) and
///     `ffi::mref<T>` (`T&&`) are not types: nothing in Kairo holds a
///     reference. They spell the return of a function C++ declares, so the
///     only places one may stand are the WHOLE return type of
///
///       an out-of-line definition of an imported function or member
///         (`fn Widget::at(self, i: usize) -> ffi::ref<i32>`), and
///       an override of an imported virtual method.
///
///     Everything else is SC293E: a parameter, a variable, a field, a
///     generic argument, an alias, inside any other type, a closure, an
///     interface, and every function Kairo itself declares. A generic
///     definition (its own or its owner's type parameters) is SC293E too:
///     what the C++ template returns is a question per instance, not
///     answered yet.
///
///     The written node IS the C++ reference type imports build, so the
///     canonical of a legal one equals the C++ declaration's when the two
///     agree. An out-of-line definition that disagrees is RedeclMerge's
///     (SC294E there, with the fix-it); an override's return is compared
///     here, because this is where an override meets the method it
///     overrides. The legacy `-> *T` for a `T&` virtual
///     is left alone: CallConvCheck marks it `cxx_ref_return`.
///
///     A name that stands for a C++ reference (`IntRef` of a header's
///     `using IntRef = int&;`, `vector<i32>::reference`) is the same thing
///     spelled through C++, judged the same way: legal only where an
///     `ffi::ref` would be. A parameter gets the mode it takes instead
///     (`@inout`, none, `@move`). A use of a Kairo alias is not judged
///     again when the alias itself was; a generic one over a dependent C++
///     alias is a reference only at its uses, which are judged.
///
///     A misplaced node is rewritten to its referee's canonical once
///     reported, so the passes after this one see `T` and do not cascade.
///     What the body returns is StmtTyping's (SC295E): it needs the typed
///     expression.
///
///   Errors: SC293E (where it stands), SC294E (an override's mismatch).
///
///   Phase: CHECK, after TypeResolve and RedeclMerge (out-of-line
///   definitions are attached), before ExprTyper: a call of a function
///   whose `ffi::ref` was rejected types as returning `T`.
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

import AST::DeclFacts::{
    decl_generic_params,
    decl_in_cxx_template,
    decl_instantiated_from,
    decl_is_imported,
    peel_ref,
}
import AST::ExprFacts::subscript_prefix
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    canon_has_const,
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
import AST::Node::Declarations::{
    ClassDecl,
    FunctionDecl,
    ParamDecl,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    ParenExpr,
    SubscriptExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::ReturnStmt
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    PointerType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::{
    ParamMode,
    param_mode_prefix,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::EffectPropagation::{
    overridden_at,
    panic_overridden,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::NullnessFlow::null_flow_is_global
import Sema::Type::OverloadResolution::has_opaque_ffi
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

/// `t` is a reference written `ffi::ref<...>` / `ffi::mref<...>`.
pub fn is_ffi_ref_spelled(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    if isa<CXXLValueRefType>(t) {
        return cast<CXXLValueRefType>(t)->ffi_spelled
    }

    if isa<CXXRValueRefType>(t) {
        return cast<CXXRValueRefType>(t)->ffi_spelled
    }

    return false
}

/// `t`'s canonical is a C++ reference (`T&` / `T&&`).
pub fn is_cxx_ref_canonical(t: *Type?) -> bool {
    var *c? = canon_unqual(t)
    return c != &null && (isa<CXXLValueRefType>(c) || isa<CXXRValueRefType>(c))
}

/// `t` is a name for a C++ reference reached through a C++ alias or
/// typedef, or through a Kairo alias whose own definition is not judged.
fn is_cxx_ref_alias_spelled(t: *Type?) -> bool {
    if t == &null || !isa<ChainType>(t) || !is_cxx_ref_canonical(t->canonical) {
        return false
    }

    var *d? = cxx_ref_alias_decl(t)
    if d == &null || decl_is_imported(d) {
        return true
    }

    var *ka? = dyn_cast_if_present<TypeAliasDecl>(d)
    return ka != &null && !kairo_alias_judged(unwrap!(ka))
}

/// The definition of `ka` is where its reference is reported: it is written
/// `ffi::ref` / `ffi::mref`, or it names a C++ reference for every argument.
/// A generic alias over a dependent one (`type <T> KR = Ref<T>`) is a
/// reference only once instantiated, so each use is judged instead. Read
/// off the written type: the canonical of a reported one is degraded.
fn kairo_alias_judged(ka: *TypeAliasDecl) -> bool {
    var *a? = ka->aliased
    if a == &null || is_ffi_ref_spelled(a) {
        return true
    }

    return !(type_dependent(a) || type_dependent(unwrap!(a)->canonical))
}

fn type_dependent(t: *Type?) -> bool {
    return t != &null && (t->is_dependent() || t->is_instantiation_dependent())
}

/// The declaration the last segment of a written name resolved to, or null.
fn cxx_ref_alias_decl(t: *Type?) -> *Decl? {
    var *ct? = dyn_cast_if_present<ChainType>(t)
    if ct == &null {
        return null
    }

    var *seg? = ct->last()
    if seg == &null {
        return null
    }

    return seg->resolved_decl
}

/// `c` (a canonical) with every C++ reference stripped: `int&` and
/// `const int&&` read as `i32` and `const i32`.
fn ref_referee_canonical(c: *Type?) -> *Type? {
    var *r? = c
    while is_cxx_ref_canonical(r) {
        var *u? = canon_unqual(r)
        r = if (isa_and_present<CXXLValueRefType>(u)) => (cast<CXXLValueRefType>(unwrap!(u))->referee)
            else => cast<CXXRValueRefType>(unwrap!(u))->referee
    }

    return r
}

/// The mode a parameter takes for the C++ reference `c` (a canonical):
/// `@inout` for `T&`, none for `const T&` (`x: T` binds one), `@move` for
/// `T&&`.
fn ref_param_mode(c: *Type?) -> ParamMode {
    var *u? = canon_unqual(c)
    if isa_and_present<CXXRValueRefType>(u) {
        return ParamMode::Move
    }

    if isa_and_present<CXXLValueRefType>(u)
        && !canon_has_const(cast<CXXLValueRefType>(unwrap!(u))->referee) {
        return ParamMode::Inout
    }

    return ParamMode::Value
}

/// `t` stands for a C++ reference as written: `ffi::ref` / `ffi::mref`, or
/// a C++ alias of a reference.
fn is_ref_written(t: *Type?) -> bool {
    return is_ffi_ref_spelled(t) || is_cxx_ref_alias_spelled(t)
}

pub class FfiRefReturnCheck derives RecursiveASTVisitor<FfiRefReturnCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The return types judged as such by visit_function_decl; visit_type
    /// reports every other written `ffi::ref`.
    priv var _returns: [*Type]

    fn FfiRefReturnCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// # positions

    fn visit_type(self, t: *Type) -> bool {
        if !is_ref_written(t) {
            return true
        }

        for var i: usize = 0; i < self._returns.size(); ++i {
            if self._returns[i] == t {
                return true
            }
        }

        if !is_ffi_ref_spelled(t) {
            self._report_alias(t, null)
            self._degrade(t)
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC293E,
            t->range.start,
            "'ffi::ref' and 'ffi::mref' are not types: they may only be the whole return type of a definition of a function C++ declares returning a reference",
        )

        b.first(
            t->range,
            "nothing can hold a reference; a pointer ('*T') is the Kairo spelling of an alias",
        )

        b.emit()
        self._degrade(t)
        return true
    }

    /// A parameter written with a C++ alias of a reference: reported here,
    /// where the advice and the fix-it can name the mode it takes. Degraded,
    /// so visit_type no longer sees a reference when the walk reaches it.
    fn visit_param_decl(self, p: *ParamDecl) -> bool {
        if is_null_addr(p) || p->is_self || !is_cxx_ref_alias_spelled(p->type_) {
            return true
        }

        var *t = unwrap!(p->type_)
        self._report_alias(t, p)
        self._degrade(t)
        return true
    }

    /// SC293E for a C++ alias of a reference in a place no reference may
    /// stand, with a note at the alias when its declaration is known. `p`,
    /// when `t` is its type, gets the mode it takes in place of the alias.
    priv fn _report_alias(self, t: *Type, p: *ParamDecl?) {
        var nm = self.sc->ctx->get_spelling(t->range)
        var b = self.sc->diag->report(
            DiagID::SC293E,
            t->range.start,
            f"'{nm}' names a C++ reference, and nothing in Kairo can hold a reference",
        )

        if p == &null {
            b.first(
                t->range,
                "nothing can hold a reference; a pointer ('*T') is the Kairo spelling of an alias",
            )
        } else {
            self._param_mode_fixit(&b, t, unwrap!(p))
        }

        var *d? = cxx_ref_alias_decl(t)
        if d != &null && d->range.is_valid() {
            b.note(
                DiagCode(DiagID::SC293N),
                d->range.start,
                f"'{nm}' is declared as a reference here",
            )

            b.child_first(d->range)
        }

        b.emit()
    }

    /// The label and fix-it for parameter `p` written `t`, a C++ reference:
    /// `r: IntRef` becomes `@inout r: i32` (`r: i32` for `const int&`,
    /// `@move r: i32` for `int&&`). No edit when `p` already has another
    /// mode: which one the author meant is not known.
    priv fn _param_mode_fixit(self, b: *DiagBuilder, t: *Type, p: *ParamDecl) {
        var m = ref_param_mode(t->canonical)
        var ty = self._tu.str(canon_unqual(ref_referee_canonical(t->canonical)))
        var pname = self.sc->ctx->get_spelling(p->name.range)
        var want  = f"{param_mode_prefix(m)}{pname}: {ty}"
        var bare  = p->mode == ParamMode::Value && !p->is_const
        var msg   = f"take the caller's value as '{want}'"
        b->first(t->range, f"a parameter takes a mode instead: '{want}'")
        if !(bare || p->mode == m) {
            return
        }

        if p->mode != m && p->name.range.is_valid() {
            b->insert(p->name.range.start, param_mode_prefix(m), msg)
        }

        b->fix(t->range, ty, msg)
    }

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) || decl_is_imported(n) {
            return true
        }

        var *rt? = n->return_type
        if !is_ref_written(rt) {
            return true
        }

        // Recorded first: a function poisoned by an earlier error still
        // walks its return type, which is not a misplaced one.
        var rt_ = unwrap!(rt)

        self._returns.push(rt_)
        if n->is_poisoned() {
            return true
        }

        var why = self._illegal_owner(n)
        if why.is_empty() {
            return true
        }

        var nm   = self._tu.decl_name(n)
        var what = "'ffi::ref' / 'ffi::mref'"
        if !is_ffi_ref_spelled(rt_) {
            what = f"'{self.sc->ctx->get_spelling(rt_->range)}' (a C++ reference)"
        }

        var b = self.sc->diag->report(
            DiagID::SC293E,
            rt_->range.start,
            f"'{nm}' cannot return {what}: {why}",
        )

        b.first(
            rt_->range,
            "only a definition of a C++-declared function or an override of a C++ virtual returns a reference",
        )

        b.emit()
        self._degrade(rt_)
        return true
    }

    /// Empty when `n` is a place a reference return may be defined; else
    /// why not, worded for the message.
    priv fn _illegal_owner(self, n: *FunctionDecl) -> string {
        if decl_generic_params(n).size() > 0 {
            return "a generic definition cannot spell a C++ reference return yet"
        }

        // An out-of-line definition: what it defines is the chain's first
        // declaration (RedeclMerge linked it there).
        if n->is_out_of_line() {
            var unsafe *first = n->first_decl()
            if first != &null
                && (first as usize) != (n as usize)
                && decl_is_imported(unsafe (first as *FunctionDecl)) {
                var *owner? = first->semantic_dc
                if owner != &null && decl_in_cxx_template(owner->dc_owner) {
                    return "a member of a C++ class template cannot spell a C++ reference return yet"
                }

                return ""
            }

            return "it defines a function Kairo declares, not one C++ declares"
        }

        var *dc?             = n->semantic_dc
        var cd:  *ClassDecl? = null
        if dc != &null && dc->dc_owner != &null {
            cd = dyn_cast_if_present<ClassDecl>(dc->dc_owner)
        }

        if cd == &null || (!n->is_method()) {
            return "it is declared in Kairo, not C++"
        }

        if decl_generic_params(cd).size() > 0 {
            return "a method of a generic class cannot spell a C++ reference return yet"
        }

        var *base? = panic_overridden(&self._tu, cd, n)
        if base == &null || !decl_is_imported(base) {
            return "it overrides no C++ virtual method"
        }

        return ""
    }

    /// Reported: the node reads as its referee from here on.
    /// Through every reference: `ffi::ref<ffi::ref<T>>` reads as `T`, and a
    /// C++ alias of `int&` as `i32`.
    priv fn _degrade(self, t: *Type) {
        var *c? = t->canonical
        if is_ffi_ref_spelled(t) {
            var *r? = peel_ref(t)
            if r == &null || r->canonical == &null {
                return
            }

            c = r->canonical
        }

        if c == &null {
            return
        }

        t->canonical = ref_referee_canonical(c)
    }

    /// # overrides

    /// Each override of an imported virtual returns what the virtual
    /// returns: clang would reject the pair anyway, with a message that
    /// names C++ types and no fix. A reference on either side must match
    /// exactly; any other return as _plain_return_agrees says.
    fn visit_class_decl(self, cd: *ClassDecl) -> bool {
        if is_null_addr(cd) || cd->is_poisoned() || decl_is_imported(cd) {
            return true
        }

        if cd->derives_list.size() == 0 {
            return true
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) || m->is_poisoned() || (!m->is_method()) {
                continue
            }

            var bt:  *Type? = null
            var open        = false
            var *base? = overridden_at(
                &self._tu,
                cd,
                m,
                &bt,
                false,
                &open,
                false,
                true,
            )

            if base == &null {
                continue
            }

            if decl_is_imported(base) {
                self._check_override_return(m, base)
            } else {
                self._check_kairo_override_return(m, base, bt)
            }
        }

        return true
    }

    /// Neither return is a reference: true when C++ accepts the pair or
    /// Kairo cannot tell. Any other mismatch (`-> i64` over `int val()`)
    /// passed Kairo and failed in clang as "virtual function 'val' has a
    /// different return type".
    ///
    /// A pointer to a record on both sides may be a covariant return, legal
    /// in C++ when the override's record derives from the virtual's (and is
    /// complete, and the base accessible and unambiguous): clang judges that
    /// pair, not this check. Top-level qualifiers are ignored on both sides.
    priv fn _plain_return_agrees(self, mc: *Type?, bc: *Type?) -> bool {
        if mc == &null {
            return self._tu.is_void(bc) // no `->`: the override returns void.
        }

        var *mu? = canon_unqual(mc)
        var *bu? = canon_unqual(bc)
        if mu == bu || mu == &null || bu == &null || mu->is_dependent() {
            return true
        }

        var *mp? = self._tu.pointee(mu)
        var *bp? = self._tu.pointee(bu)
        if mp != &null
            && bp != &null
            && self._tu.record_decl(mp) != &null
            && self._tu.record_decl(bp) != &null {
            return true
        }

        return false
    }

    /// `base` belongs to a C++ template, an instance or a specialization of
    /// one, whose types are C++'s spelling of the arguments the `derives`
    /// wrote: `int*` for a `*i32`, `unsigned long` for a `usize`. True when
    /// the returns are one C++ type, or when the base's holds one Kairo cannot
    /// read (`typename Id<T>::type` while `T` is open, a type nested in
    /// another instance).
    priv fn _template_return_agrees(self, mc: *Type?, bc: *Type?, base: *FunctionDecl) -> bool {
        var *dc? = base->semantic_dc
        if dc == &null {
            return false
        }

        var *owner? = dc->owner_decl()
        if decl_instantiated_from(owner) == &null && !decl_in_cxx_template(owner) {
            return false
        }

        return has_opaque_ffi(bc, true)
            || self._tu.cxx_same(canon_unqual(mc), canon_unqual(bc), true)
    }

    priv fn _check_override_return(self, m: *FunctionDecl, base: *FunctionDecl) {
        if base->return_type == &null || unwrap!(base->return_type)->canonical == &null {
            return
        }

        var *bc? = unwrap!(base->return_type)->canonical
        if unwrap!(bc)->is_dependent() {
            return // a C++ template base: clang judges each instance.
        }

        var mc: *Type? = null
        if m->return_type != &null {
            mc = unwrap!(m->return_type)->canonical
            if mc == &null {
                return // diagnosed by T.
            }
        }

        var cxx_ref = is_cxx_ref_canonical(bc)
        var mine = m->return_type != &null
            && (is_ffi_ref_spelled(m->return_type) || is_cxx_ref_canonical(mc))
        if (!cxx_ref) && (!mine) && self._plain_return_agrees(mc, bc) {
            return
        }

        if mc == bc || self._template_return_agrees(mc, bc, base) {
            return
        }

        // The accepted legacy `-> *T` for `T&`: CallConvCheck's.
        if mc != &null && OperatorFacts::ptr_implements_lref(mc, bc) {
            return
        }

        var nm   = self._tu.decl_name(m)
        var want = self._tu.return_fix(m->return_type, bc)
        var have = if (mc != &null) => (self._tu.return_str(mc)) else => "void"
        if m->return_type != &null && unwrap!(m->return_type)->range.is_valid() {
            have = self.sc->ctx->get_spelling(unwrap!(m->return_type)->range)
        }

        var at = if (m->return_type != &null) => (unwrap!(m->return_type)->range) else => m->name.range
        var b = self.sc->diag->report(
            DiagID::SC294E,
            at.start,
            f"'{nm}' returns '{have}', but the C++ virtual it overrides returns '{want}'",
        )

        b.first(at)
        self._return_fixit(&b, m, bc, want, "as the C++ declaration does")

        b.note(
            DiagCode(DiagID::SC294N),
            base->range.start,
            "the C++ virtual it overrides, whose return it must match",
        )

        b.child_first(base->range)
        b.emit()
        // Judged here; visit_type must not report it a second time when the
        // method's own traversal reaches it (a poisoned method is skipped).
        // no `->` (a void return over a non-void virtual): nothing to skip
        if m->return_type != &null {
            self._returns.push(unwrap!(m->return_type))
        }

        m->poison()
    }

    /// The edit that makes `m` return `want` (`bc`, null or void for
    /// none): `-> T` replaced, removed over a `void` virtual, or inserted
    /// after the parameters (and a `panic` specifier, which comes first)
    /// when `m` has none.
    priv fn _return_fixit(self,
                          b:          *DiagBuilder,
                          m:          *FunctionDecl,
                          bc:         *Type?,
                          const want: string,
                          const why:  string) {
        var bvoid   = bc == &null || self._tu.is_void(bc)
        var written = m->return_type != &null && unwrap!(m->return_type)->range.is_valid()
        var after = if (m->panic_range.is_valid()) => (m->panic_range) else => m->params_end
        if written && bvoid {
            if after.is_valid() {
                b->remove(
                    SourceRange::from_bounds(
                        after.end,
                        unwrap!(m->return_type)->range.end,
                    ),
                    f"return nothing, {why}",
                )
            }

            return
        }

        if written {
            b->fix(unwrap!(m->return_type)->range, want, f"return '{want}', {why}")
            return
        }

        if (!bvoid) && after.is_valid() {
            b->insert(after.end, f" -> {want}", f"return '{want}', {why}")
        }
    }

    /// # overrides of a Kairo virtual (SC297E)

    /// An override of a Kairo virtual returns what C++ accepts as an
    /// override of the method it emits: the same type, or a covariant
    /// pointer. The docs have no covariance rule for Kairo classes
    /// (classes-inheritance.mdx), so this is no rule of Kairo's own: it is
    /// clang's verdict on the emitted pair, moved ahead so the error is a
    /// Kairo one with a fix-it instead of CL001E naming C++ types. What
    /// clang accepted, measured on the emitted code, stays legal:
    ///
    ///   - `*D` over `*B`, safe or unsafe on either side, when record D is
    ///     B or derives it (directly or through other bases; `derives priv`
    ///     too, since every C++ base is public) and D's pointee is no more
    ///     const or volatile than B's (`*D` over `*const B` is fine,
    ///     `*const D` over `*B` is not);
    ///   - a pointer to the same non-record type with the same qualifiers.
    ///
    /// Everything else clang rejects: another value type (`-> i64` over
    /// `-> i32`, `-> D` over `-> B`), a pointer to an unrelated record, a
    /// nullable pointer of a derived record (`*D?` over `*B?`: `Null<D*>`
    /// is not covariant), a value over `void` and the reverse.
    priv fn _kairo_return_agrees(self, mc: *Type?, bc: *Type?) -> bool {
        var mvoid = mc == &null || self._tu.is_void(mc)
        var bvoid = bc == &null || self._tu.is_void(bc)
        if mvoid || bvoid {
            return mvoid == bvoid
        }

        var *mu? = canon_unqual(mc)
        var *bu? = canon_unqual(bc)
        if mu == bu || unwrap!(mu)->is_dependent() || unwrap!(bu)->is_dependent() {
            return true
        }

        var *mp? = self._tu.pointee(mu)
        var *bp? = self._tu.pointee(bu)
        if mp == &null || bp == &null {
            return false
        }

        var mq    = canon_quals(mp)
        var bq    = canon_quals(bp)
        var *mpu? = canon_unqual(mp)
        var *bpu? = canon_unqual(bp)
        if self._tu.record_decl(mpu) == &null || self._tu.record_decl(bpu) == &null {
            return mpu == bpu && mq == bq
        }

        // [class.virtual]: the override's class type has the same or less
        // cv-qualification than the base's.
        if (mq & (~bq)) != 0 {
            return false
        }

        return mpu == bpu || Substitution(self.sc).derives_from(mpu, bpu)
    }

    /// The return of a virtual read through `bt`, the base record it was
    /// found in: a type nested in a generic base (`Mode`) is the instance's
    /// (`Sink<f64>::Mode`), which is how an override spells it. The type as it
    /// is while `bt` is open.
    priv fn _return_through(self, bc: *Type, bt: *Type?) -> *Type {
        if bt == &null || !bc->in_generic_owner() {
            return bc
        }

        var sub = Substitution(self.sc)
        sub.bind_from_record(bt)
        var *x? = sub.substitute(bc)
        return if (x == &null || x->is_dependent()) => (bc) else => unwrap!(x)
    }

    priv fn _check_kairo_override_return(self, m: *FunctionDecl, base: *FunctionDecl, bt: *Type?) {
        // `base` has `m`'s `self` constness: the base walk compares it
        // (overridden_at), since a `const self` beside a plain-`self`
        // virtual is another method (classes-inheritance.mdx).
        var bc: *Type? = null
        if base->return_type != &null {
            bc = unwrap!(base->return_type)->canonical
            if bc == &null || bc->is_dependent() {
                return // unresolved (T reported it), or decided per instance.
            }

            bc = self._return_through(unwrap!(bc), bt)
        }

        var mc: *Type? = null
        if m->return_type != &null {
            mc = unwrap!(m->return_type)->canonical
            if mc == &null || mc->is_dependent() {
                return
            }
        }

        if self._kairo_return_agrees(mc, bc) {
            return
        }

        var nm   = self._tu.decl_name(m)
        var want = if (bc != &null) => (self._tu.return_str(bc)) else => "void"
        var have = if (mc != &null) => (self._tu.return_str(mc)) else => "void"
        if m->return_type != &null && unwrap!(m->return_type)->range.is_valid() {
            have = self.sc->ctx->get_spelling(unwrap!(m->return_type)->range)
        }

        var at = if (m->return_type != &null) => (unwrap!(m->return_type)->range) else => m->name.range
        var b = self.sc->diag->report(
            DiagID::SC297E,
            at.start,
            f"'{nm}' returns '{have}', but the virtual it overrides returns '{want}'",
        )

        b.first(at)
        if bc != &null {
            want = self._tu.return_fix(m->return_type, bc)
        }

        self._return_fixit(&b, m, bc, want, "as the overridden method does")

        var bat = if (base->return_type != &null) => (unwrap!(base->return_type)->range)
                  else => base->name.range
        b.note(
            DiagCode(DiagID::SC297N),
            bat.start,
            "the virtual it overrides, whose return it must match",
        )

        b.child_first(bat)
        b.emit()
        m->poison()
    }
}

/// # the returned place (SC295E)

/// The local variable or by-value parameter whose storage `e` names, or
/// null when the place outlives the call: a field of `self`, an element
/// through a pointer or a reference, an `@inout` / `@move` parameter, a
/// global, a dereference, a call that returns a reference. Walks the place
/// down to its root through the steps that stay inside one object (`.`,
/// `[i]` on a value, parentheses, an `unsafe` prefix on a subscript); a
/// step through a pointer or a reference leaves it.
pub fn ref_return_local_root(e: *Expr?) -> *Decl? {
    var *x? = e
    while x != &null {
        if isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
            continue
        }

        // `unsafe v[i]` is the place `v[i]` is
        var *pre? = subscript_prefix(x)
        if pre != &null {
            x = pre->operand
            continue
        }

        if isa<SubscriptExpr>(x) {
            var *b = cast<SubscriptExpr>(x)->base
            if is_null_addr(b) || reaches_out(b->type_) {
                return &null
            }

            x = b
            continue
        }

        if isa<ChainExpr>(x) {
            var *ch = cast<ChainExpr>(x)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var k = ch->steps.get(i)->access_kind
                if k == ChainExpr::AccessKind::Arrow
                    || k == ChainExpr::AccessKind::QuestionArrow
                    || k == ChainExpr::AccessKind::ColonColon {
                    return &null
                }
            }

            if ch->base == &null || reaches_out(unwrap!(ch->base)->type_) {
                return &null
            }

            x = unwrap!(ch->base)
            continue
        }

        if isa<NamedIdentExpr>(x) {
            return local_storage(cast<NamedIdentExpr>(x)->resolved_decl)
        }

        return &null
    }

    return &null
}

/// `t` (an expression's type) is a pointer or a reference: what is
/// reached through it is not part of the object that holds it.
fn reaches_out(t: *Type?) -> bool {
    var *c? = canon_unqual(t)
    return c != &null
        && (isa<PointerType>(c) || isa<CXXLValueRefType>(c) || isa<CXXRValueRefType>(c))
}

/// `d` when it is storage that ends with the call: a local (not
/// `static` or `thread`) variable, or a by-value parameter other than `self`.
fn local_storage(d: *Decl?) -> *Decl? {
    if d == &null {
        return &null
    }

    var *p? = dyn_cast<ParamDecl>(d)
    if p != &null {
        if p->is_self || p->mode != ParamMode::Value || reaches_out(p->type_) {
            return &null
        }

        return d
    }

    // A local has no semantic context (NullnessFlow's rule, shared).
    if (!isa<VariableDecl>(d)) || null_flow_is_global(d) {
        return &null
    }

    return d
}

/// `return a` in a function written to return `ffi::ref<T>` /
/// `ffi::mref<T>`, `declared` its (still reference) canonical: `a` is
/// a place (an lvalue; an xvalue too for `mref`) whose storage outlives
/// the call. A temporary or a local would leave the caller a reference
/// to nothing, which C++ only warns about.
pub fn check_ref_return_value(sc:       *SemaContext,
                              n:        *ReturnStmt?,
                              fd:       *FunctionDecl?,
                              declared: *Type?) {
    if n == &null || n->value == &null || fd == &null || (!is_ffi_ref_spelled(fd->return_type)) {
        return
    }

    var *dc? = canon_unqual(declared)
    if dc == &null || (!is_cxx_ref_canonical(dc)) {
        return // rejected by FfiRefReturnCheck, read as its referee.
    }

    var *v? = n->value
    if unwrap!(v)->is_poisoned() || unwrap!(v)->type_ == &null {
        return
    }

    var cat = unwrap!(v)->value_category
    var ok = cat == Expr::ValueCategory::LValue
        || (isa<CXXRValueRefType>(dc) && cat == Expr::ValueCategory::XValue)
    if !ok {
        var b = sc->diag->report(
            DiagID::SC295E,
            unwrap!(v)->range.start,
            "a reference return returns a place, and this is a temporary: the caller would be left a reference to nothing",
        )

        b.first(
            unwrap!(v)->range,
            "return a variable, a field or an element that outlives the call",
        )

        b.emit()
        return
    }

    var *loc? = ref_return_local_root(v)
    if loc == &null {
        return
    }

    var tu = TypeUtil(sc)
    var nm = tu.decl_name(loc)
    var what = if (isa<ParamDecl>(loc)) => ("a by-value parameter") else => "a local variable"
    var b = sc->diag->report(
        DiagID::SC295E,
        unwrap!(v)->range.start,
        f"'{nm}' is {what}, so the reference returned would outlive it",
    )

    b.first(unwrap!(v)->range, "returned by reference")
    b.note(
        DiagCode(DiagID::SC295N),
        loc->range.start,
        f"'{nm}' is declared here and ends with the call",
    )

    b.child_first(loc->range)
    b.emit()
}
