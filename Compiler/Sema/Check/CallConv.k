/// --- The Kairo Project ------------------------ Sema/Check/CallConv.k --- ///
///
/// Where `@preserve_most` / `@preserve_all` / `@preserve_none` may
/// stand (functions-declarations.mdx, "Calling conventions").
///
///   \detail
///     A calling convention changes which registers a call clobbers, so
///     every caller and the callee must agree on it, and every route a call
///     can take must know it. Each rule below closes a route that would not:
///
///       kind      a constructor, destructor, operator, `main`, generator,
///                 `async` function, closure or `eval fn` is called by code
///                 Kairo does not write (C++ object lifetime, the C runtime,
///                 the coroutine machinery, a lambda's operator(), the
///                 constant evaluator), which calls it with the C convention.
///       virtual   a call through the base's slot uses the base's
///                 convention, so every method in one override set must
///                 have the same one. Checked from each override against
///                 the method it overrides, which covers both directions.
///       boundary  GCC has no spelling for these conventions, so a function
///                 C or C++ can see (an `ffi` declaration, or one that is not
///                 `priv` and therefore lands in the module's C++ header and
///                 `#include "x.k"` interface) cannot carry one. `priv`, and a
///                 function local to another, stays in its own TU.
///       target    LLVM implements them on x86-64 and AArch64 only; clang
///                 merely warns elsewhere and drops the attribute, which
///                 would silently change what a caller may assume.
///
///     That two conventions are on one function is the parser's (SC133E);
///     that a chain's declarations agree is RedeclMerge's (R039E).
///
///   Phase: CHECK (after ExprTyper: `is_generator` is written by X)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::DeclFacts::{
    decl_extension_of,
    decl_is_ctor,
    decl_is_ctor_of,
    decl_is_imported,
    decl_is_instance,
}
import AST::LangItems::{
    LangAttrs,
    entry_point_name,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AbiKind,
    ClassDecl,
    EnumDecl,
    FunctionDecl,
    InterfaceDecl,
}
import AST::Node::Expressions::{
    AttributedExpr,
    ClosureExpr,
}
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::fn_crosses_tu
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::EffectPropagation::{
    overridden_at,
    override_param_shape,
    panic_overridden,
}
import Sema::Check::ParamNearMiss::ParamNearMiss
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// The FunctionDecl::call_conv value attribute `name` sets, or 0.
pub fn call_conv_of_attr(const name: string) -> u8 {
    if name == LangAttrs::preserve_most() {
        return 1
    }

    if name == LangAttrs::preserve_all() {
        return 2
    }

    if name == LangAttrs::preserve_none() {
        return 3
    }

    return 0
}

/// What `f` is when code Kairo does not write enters it (the C runtime
/// `main`, the coroutine machinery, the constant evaluator), as a message
/// names it: `'main'`, `a generator`, `an 'async' function`, `an 'eval
/// fn'`; "" for any other function. Needs ExprTyper's `is_generator`.
pub fn entered_by_runtime_kind(sc: *SemaContext, f: *FunctionDecl) -> string {
    var *dc? = f->semantic_dc
    if dc != &null
        && dc->is_translation_unit()
        && !f->is_method()
        && sc->ctx->get_spelling(f->name) == entry_point_name() {
        return "'main'"
    }

    if f->is_generator {
        return "a generator"
    }

    if f->is_async() {
        return "an 'async' function"
    }

    if f->is_eval() {
        return "an 'eval fn'"
    }

    return ""
}

pub class CallConvCheck derives RecursiveASTVisitor<CallConvCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    priv var _nm: ParamNearMiss

    fn CallConvCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
        self._nm = ParamNearMiss(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// # functions

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) || n->is_poisoned() {
            return true
        }

        self._dispatch_without_slot(n)
        self._ctor_in_extension(n)
        if n->call_conv == 0 {
            return true
        }

        var an = self._attr(n->call_conv)
        var at = n->range

        var kind = self._forbidden_kind(n)
        if kind.size() > 0 {
            var b = self.sc->diag->report(
                DiagID::SC134E,
                at.start,
                f"a calling convention cannot be set on {kind}",
            )

            b.first(at)
            b.note(at.start, f"{an} is on this declaration")
            b.emit()
            return true
        }

        if !self._target_supports() {
            var triple = self.sc->target_name()
            var b = self.sc->diag->report(
                DiagID::SC137E,
                at.start,
                f"{an} is not available on {triple}",
            )

            b.first(at)
            b.note(
                at.start,
                "LLVM implements this calling convention on x86-64 and AArch64 only",
            )

            b.emit()
            return true
        }

        if fn_crosses_tu(n) {
            var b = self.sc->diag->report(
                DiagID::SC136E,
                at.start,
                f"{an} cannot cross the C/C++ boundary: GCC cannot call it",
            )

            b.first(at)
            if n->has_ffi_linkage() {
                b.note(at.start, "this is an ffi declaration")
            } else {
                b.note(
                    at.start,
                    "this function is not 'priv', so it is in the module's C++ header; make it 'priv' to keep it in this file",
                )
            }

            b.emit()
            return true
        }

        return true
    }

    /// The method set rule: `cd`'s overrides against the methods they
    /// override, keyword or not. A plain virtual with no base has nothing to
    /// agree with.
    fn visit_class_decl(self, cd: *ClassDecl) -> bool {
        if is_null_addr(cd) || cd->is_poisoned() || decl_is_imported(cd) {
            return true
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            // One that takes no slot overrides nothing
            // (_dispatch_without_slot reports the keyword on it).
            if is_null_addr(m) || m->is_poisoned() || !self._slotless_kind(m).is_empty() {
                continue
            }

            var keyword = m->abi == AbiKind::Override || m->abi == AbiKind::Virtual
            var can_override = m->abi != AbiKind::Static
                && m->is_method()
                && cd->derives_list.size() > 0
            if !keyword && !can_override {
                continue
            }

            var *base? = panic_overridden(&self._tu, cd, m)
            if base == &null && m->abi == AbiKind::Override {
                self._overrides_nothing(cd, m)
                continue
            }

            if base == &null && can_override {
                self._near_miss_virtual(cd, m)
            }

            // A plain or `virtual` method that matches a base virtual
            // overrides it too: recorded for codegen's `override`.
            if base != &null && can_override && m->abi != AbiKind::Override {
                m->overrides_virtual = true
            }

            if !keyword && base == &null || base != &null && self._overrides_final(cd, m) {
                continue
            }

            m->overrides_cxx = self._root_is_imported(base)

            // An override of an imported `T&` method written `-> *T`:
            // C++ sees the reference (FunctionDecl::cxx_ref_return). Here
            // because this is where an override meets the method it
            // overrides; the flag is read by the Lower passes and codegen.
            // Only a written `virtual` / `override` takes it.
            if keyword
                && base != &null
                && decl_is_imported(base)
                && m->return_type != &null
                && base->return_type != &null
                && OperatorFacts::ptr_implements_lref(
                    unwrap!(m->return_type)->canonical,
                    unwrap!(base->return_type)->canonical,
                ) {
                m->cxx_ref_return = true
            }

            if base == &null || base->call_conv == m->call_conv {
                continue
            }

            var nm     = self._tu.decl_name(m)
            var mine   = self._phrase(m->call_conv)
            var theirs = self._phrase(base->call_conv)
            var b = self.sc->diag->report(
                DiagID::SC135E,
                m->range.start,
                f"'{nm}' has {mine}, but the method it overrides has {theirs}",
            )

            b.first(m->range)
            b.note(
                DiagCode(DiagID::SC135N),
                base->range.start,
                f"overridden method declared here with {theirs}",
            )

            b.child_first(base->range)
            b.emit()
        }

        return true
    }

    /// `m` overrides a `final` method, Kairo's or a C++ one: `final` locks
    /// the slot for every class below. No fix-it, the body it would delete
    /// does work the base's does not. True after the error.
    priv fn _overrides_final(self, cd: *ClassDecl, m: *FunctionDecl) -> bool {
        var bt:  *Type? = null
        var open        = false
        var *f? = overridden_at(&self._tu, cd, m, &bt, false, &open, true)
        if f == &null {
            return false
        }

        var *o? = if (f->semantic_dc != &null) => (unwrap!(f->semantic_dc)->owner_decl())
                       else => &null
        var *oc? = dyn_cast_if_present<ClassDecl>(o)
        // a `final` method that is not virtual itself and has no virtual
        // above it has no slot to lock, `m` overrides some other base's
        if f->abi != AbiKind::Virtual
            && f->abi != AbiKind::Override
            && (oc == &null || panic_overridden(&self._tu, unwrap!(oc), f) == &null) {
            return false
        }

        var nm = if (m->is_operator) => (f"op {OperatorFacts::symbol(m)}")
                 else => self._tu.decl_name(m)
        var cn = self._tu.decl_name(cd)
        var on = self._tu.decl_name(o)
        var b = self.sc->diag->report(
            DiagID::SC001E,
            m->range.start,
            f"'{cn}::{nm}' cannot override '{on}::{nm}', which is 'final'",
        )

        b.first(m->range)
        b.note(
            f->range.start,
            f"declared 'final' here; no class that derives '{on}' can override it",
        )

        b.child_first(f->range)
        b.emit()
        return true
    }

    /// The virtual `b` (what some method overrides) is an imported C++
    /// one, or overrides one through its own bases: the whole chain takes
    /// the parameter types that declaration spells
    /// (FunctionDecl::overrides_cxx).
    priv fn _root_is_imported(self, b: *FunctionDecl?) -> bool {
        var *x?         = b
        var hops: usize = 0
        while x != &null && hops < 64 {
            if decl_is_imported(x) || x->overrides_cxx {
                return true
            }

            var *o? = if (x->semantic_dc != &null) => (unwrap!(x->semantic_dc)->owner_decl())
                            else => &null
            var *oc? = dyn_cast_if_present<ClassDecl>(o)
            if oc == &null {
                return false
            }

            x = panic_overridden(&self._tu, oc, x)
            hops += 1
        }

        return false
    }

    /// `override` on `m`, whose parameter list matches no base virtual of
    /// its name and arity as C++ declares them (SI8): a Kairo `x: D` is a
    /// by-value `D`, not the by-reference `const x: D` a base takes, so the
    /// method overrides nothing. With such a base method, the one the
    /// override was meant for, the fix is the base's parameter form; with
    /// none, the error names what is missing. A base whose methods cannot
    /// be read here (a type parameter, an imported class) leaves it
    /// unreported: the instance or the backend decides.
    priv fn _overrides_nothing(self, cd: *ClassDecl, m: *FunctionDecl) {
        var bt:     *Type? = null
        var open           = false
        var *meant?        = overridden_at(&self._tu, cd, m, &bt, true, &open)

        var nm = self._tu.decl_name(m)

        if meant == &null {
            if !open {
                self._no_base_method(cd, m, nm)
            }

            return
        }

        // The receiver differs (`const self` over a plain-`self` virtual, or
        // the reverse): only the same one overrides (overridden_at).
        if m->is_const() != meant->is_const() {
            var mine   = if (m->is_const()) => ("const self") else => "self"
            var theirs = if (meant->is_const()) => ("const self") else => "self"
            var c = self.sc->diag->report(
                DiagID::SC150E,
                m->range.start,
                f"'{nm}' is marked 'override' but overrides nothing: it takes '{mine}' and the base method takes '{theirs}'",
            )

            c.first(m->range)
            c.note(
                meant->range.start,
                f"the base method of that name, which takes '{theirs}'",
            )

            c.child_first(meant->range)
            c.emit()
            return
        }

        // Every parameter is passed the way the base's is, so a type
        // differs (`*T?` for `*T`, `*const T` for `*T`): name it, and with
        // only safety, nullability or `const` apart, rewrite it.
        if self._passed_alike(m, meant) {
            self._param_type_differs(m, meant, nm)
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC150E,
            m->range.start,
            f"'{nm}' is marked 'override' but overrides nothing: one of its parameters is passed differently from the base method's; an override keeps the base's parameter passing",
        )

        b.first(m->range)
        b.note(
            meant->range.start,
            "the base method of that name; a 'const x: T' parameter is passed by reference and 'x: T' by value",
        )

        b.child_first(meant->range)
        b.emit()
    }

    /// Every parameter of `m` reaches C++ the way `meant`'s does (by value,
    /// `T&`, `T&&`: override_param_shape). A base parameter naming a type
    /// parameter counts as alike: the instance decides.
    priv fn _passed_alike(self, m: *FunctionDecl, meant: *FunctionDecl) -> bool {
        for var i: usize = 0; i < m->params.size() && i < meant->params.size(); ++i {
            var *x? = m->params[i]
            var *y? = meant->params[i]
            if x == &null || y == &null || x->is_self || y->is_self {
                continue
            }

            if x->type_ == &null || y->type_ == &null {
                continue
            }

            var *yt? = unwrap!(y->type_)->canonical
            if yt == &null || unwrap!(yt)->is_dependent() {
                continue
            }

            var xc = false
            var yc = false
            if override_param_shape(x, unwrap!(x->type_)->canonical, &xc) != override_param_shape(y, yt, &yc)
                || xc != yc {
                return false
            }
        }

        return true
    }

    /// SC150E for an `override` passed like `meant` but with another
    /// parameter type: it is a second overload, and a call through the
    /// base never reaches it. The fix-it takes the base's type when only
    /// pointer safety, nullability or `const` differ (ParamNearMiss).
    priv fn _param_type_differs(self, m: *FunctionDecl, meant: *FunctionDecl, const nm: string) {
        var first: usize = 0
        for var i: usize = 0; i < m->params.size(); ++i {
            var *x? = m->params[i]
            var *y? = meant->params[i]
            if x == &null || y == &null || x->is_self || x->type_ == &null || y->type_ == &null {
                continue
            }

            var *yt? = unwrap!(y->type_)->canonical
            if yt == &null || unwrap!(yt)->is_dependent() {
                continue
            }

            if !self._nm.cxx_same(unwrap!(x->type_)->canonical, unwrap!(y->type_)->canonical) {
                first = i
                break
            }
        }

        if first == 0 {
            var b = self.sc->diag->report(
                DiagID::SC150E,
                m->range.start,
                f"'{nm}' is marked 'override' but overrides nothing: its parameter types differ from the base method's",
            )

            b.first(m->range)
            b.note(
                meant->range.start,
                "the base method of that name; an override takes exactly its parameter types",
            )

            b.child_first(meant->range)
            b.emit()
            return
        }

        var *mp    = m->params[first]
        var *bp    = meant->params[first]
        var mine   = self._tu.str(unwrap!(mp->type_)->canonical)
        var theirs = self._tu.str(unwrap!(bp->type_)->canonical)
        var pn     = self._tu.decl_name(mp)
        var b = self.sc->diag->report(
            DiagID::SC150E,
            m->range.start,
            f"'{nm}' is marked 'override' but overrides nothing: parameter '{pn}' is '{mine}' and the base method's is '{theirs}'",
        )

        b.first(unwrap!(mp->type_)->range, f"'{theirs}' in the base")
        if (!self._nm.dependent_sig(meant, 1)) && self._nm.qual_only(m, meant, 1) {
            self._nm.fix_params(
                &b,
                m,
                meant,
                1,
                "take the base method's parameter type",
            )
        }

        b.note(
            meant->range.start,
            "the base method of that name; an override takes exactly its parameter types",
        )

        b.child_first(meant->range)
        b.emit()
    }

    /// SC278W: `m`, written without `override`, has the name and parameter
    /// count of a base virtual it does not override, and their parameters
    /// differ only in pointer nullability or `const` (ParamNearMiss): a
    /// second overload, so a call through the base still runs the base's
    /// method. Skipped when another method of `cd` overrides that virtual
    /// (a deliberate overload beside the override), and for an imported
    /// virtual, as SC278W skips an imported hook.
    priv fn _near_miss_virtual(self, cd: *ClassDecl, m: *FunctionDecl) {
        if m->is_operator
            || m->generic_params.size() > 0
            || decl_is_instance(m)
            || self._nm.dependent_sig(m, 1) {
            return
        }

        var bt:     *Type? = null
        var open           = false
        var *meant?        = overridden_at(&self._tu, cd, m, &bt, true, &open)
        if meant == &null {
            return
        }

        var *b = unwrap!(meant)
        if decl_is_imported(b) || self._nm.dependent_sig(b, 1) || (!self._nm.qual_only(m, b, 1)) {
            return
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *o = cd->methods[i]
            if !is_null_addr(o) && o != m && panic_overridden(&self._tu, cd, o) == b {
                return
            }
        }

        var nm = self._tu.decl_name(m)
        var cn = self._tu.decl_name(cd)
        var *bo? = if (b->semantic_dc != &null) => (unwrap!(b->semantic_dc)->owner_decl())
                         else => &null
        var bn = self._tu.decl_name(bo)

        var w = self.sc->diag->report(
            DiagID::SC278W,
            m->name.range.start,
            f"'{cn}::{nm}' does not override the virtual '{bn}::{nm}': the parameter types differ in pointer nullability or 'const', so a call through '{bn}' still runs '{bn}::{nm}'",
        )

        w.first(m->name.range, f"a second overload of '{nm}', not an override")
        self._nm.mark_params(&w, m, b, 1, "in the base")
        self._nm.fix_params(
            &w,
            m,
            b,
            1,
            "take the base method's parameter type",
        )

        w.note(
            DiagCode(DiagID::SC278N),
            b->name.range.start,
            "the virtual method; to override it, take exactly its parameters",
        )->child_first(b->name.range)

        w.emit()
    }

    /// `override` with no virtual of that name and parameter count in any
    /// base: there is no vtable slot for it to replace.
    priv fn _no_base_method(self, cd: *ClassDecl, m: *FunctionDecl, const nm: string) {
        var cn = self._tu.decl_name(cd)
        var n  = m->params.size()
        for var p: usize = 0; p < m->params.size(); ++p {
            var *x? = m->params[p]
            if x != &null && x->is_self {
                n -= 1
            }
        }

        var params = if (n == 1) => ("1 parameter") else => f"{n} parameters"
        var b = self.sc->diag->report(
            DiagID::SC374E,
            m->range.start,
            f"'{nm}' is marked 'override' but overrides nothing: no base of '{cn}' declares a 'virtual' method '{nm}' taking {params}",
        )

        b.first(m->range)
        if cd->derives_list.size() == 0 {
            b.note(cd->range.start, f"'{cn}' derives from no class")
        } else {
            b.note(
                cd->range.start,
                f"'{cn}' is declared here; none of its bases has a 'virtual' method of that name and parameter count",
            )
        }

        b.child_first(cd->range)
        b.emit()
    }

    /// `virtual` / `override` where no vtable slot exists: on a method an
    /// extension declares (never virtual, overrides nothing: extends.mdx),
    /// or on a function _slotless_kind names. Left alone the keyword would
    /// have no effect. `static` on a free function is not checked here.
    priv fn _dispatch_without_slot(self, n: *FunctionDecl) {
        if n->abi != AbiKind::Virtual && n->abi != AbiKind::Override {
            return
        }

        if decl_is_imported(n) {
            return
        }

        var *ext? = decl_extension_of(n)
        if ext != &null {
            self._report_dispatch_without_slot(
                n,
                "a method declared in an extension",
                self._tu.extended_record(ext),
            )

            return
        }

        var kind = self._slotless_kind(n)
        if !kind.is_empty() {
            self._report_dispatch_without_slot(n, kind, &null)
        }
    }

    /// What `n` is, as a message names it, when it can take no vtable slot
    /// wherever it is declared; "" for a method that can. A member of a
    /// struct or union has lost the keyword in the parser (S112E).
    priv fn _slotless_kind(self, n: *FunctionDecl) -> string {
        if n->generic_params.size() > 0 {
            return "a method with generic parameters of its own"
        }

        var *dc?    = n->semantic_dc
        var *owner? = if (dc != &null) => (dc->owner_decl()) else => &null
        if isa_and_present<InterfaceDecl>(owner) {
            return "a method of an interface"
        }

        if n->is_method() {
            return if (decl_is_ctor(n, self.sc->ctx)) => ("a constructor") else => ""
        }

        // `fn C::f()` at file scope answers through its declaration in C
        if n->is_out_of_line() {
            return ""
        }

        return if (dc != &null && dc->is_type_scope()) => ("a method with no 'self'")
               else => "a function that is not a method"
    }

    /// The error for `_dispatch_without_slot`. `what` names the kind of
    /// function in the message; `td` is the record an extension extends,
    /// null for a function no record owns.
    priv fn _report_dispatch_without_slot(self, n: *FunctionDecl, const what: string, td: *Decl?) {
        var kw = if (n->abi == AbiKind::Virtual) => ("virtual") else => "override"
        var nm = self._tu.decl_name(n)
        var b = self.sc->diag->report(
            DiagID::SC375E,
            n->range.start,
            f"'{nm}' cannot be '{kw}': {what} is never virtual and overrides nothing",
        )

        b.first(n->range)

        // only a class body takes a virtual method; a struct or enum has no
        // methods in its body (extends.mdx)
        if td != &null {
            var tn = self._tu.decl_name(td)
            if isa<ClassDecl>(td) {
                b.note(
                    td->range.start,
                    f"declare '{nm}' in the body of '{tn}' to make it '{kw}'",
                )
            } else {
                b.note(
                    td->range.start,
                    f"'{tn}' is declared here; it has no virtual methods",
                )
            }

            b.child_first(td->range)
        }

        // removal fix-it on its own trailing note, so the error's first note
        // stays right under it
        if n->abi_at.is_valid() {
            b.note(n->abi_at.start, f"'{kw}' has no effect here")
            b.child_first(n->abi_at)
            b.child_fix(n->abi_at, "", f"remove '{kw}'")
        }

        b.emit()
    }

    /// A method an extension declares named after the type it extends
    /// (`extend S { fn S(self) }`): an extension adds no constructor
    /// (extends.mdx). Left alone it would be an ordinary method that no
    /// construction of the type ever runs.
    priv fn _ctor_in_extension(self, n: *FunctionDecl) {
        var *ext? = decl_extension_of(n)
        if ext == &null || decl_is_imported(n) {
            return
        }

        var *td? = self._tu.extended_record(ext)
        if td == &null || !decl_is_ctor_of(n, td, self.sc->ctx) {
            return
        }

        var tn = self._tu.decl_name(td)
        var b = self.sc->diag->report(
            DiagID::SC376E,
            n->range.start,
            f"a constructor of '{tn}' cannot be declared in an extension; an extension adds no constructors",
        )

        b.first(n->range)
        // an enum's body declares variants, never a constructor
        if isa<EnumDecl>(td) {
            b.note(
                td->range.start,
                f"'{tn}' is declared here; give the extension a static factory function instead",
            )
        } else {
            b.note(
                td->range.start,
                f"declare the constructor in the body of '{tn}', or give the extension a static factory function",
            )
        }

        b.child_first(td->range)
        b.emit()
    }

    /// `@preserve_most fn() { ... }`: the attribute reaches a closure as an
    /// expression attribute. FeatureGateCheck leaves a convention on a
    /// closure to this pass, so the user sees the reason instead of "not yet supported".
    fn visit_attributed_expr(self, n: *AttributedExpr) -> bool {
        if is_null_addr(n) || !isa_and_present<ClosureExpr>(n->operand) {
            return true
        }

        var cc = call_conv_of_attr(self.sc->ctx->get_spelling(n->name))
        if cc == 0 {
            return true
        }

        var at = SourceRange::from_bounds(n->range.start, 1 as u32) | n->name.range
        var an = self._attr(cc)
        var b = self.sc->diag->report(
            DiagID::SC134E,
            at.start,
            "a calling convention cannot be set on a closure",
        )

        b.first(at)
        b.remove(at, f"remove {an}")
        b.emit()
        return true
    }

    /// # the rules

    /// What `f` is, when it is a kind no convention may be set on; "" when
    /// it may carry one.
    priv fn _forbidden_kind(self, f: *FunctionDecl) -> string {
        var *dc? = f->semantic_dc
        // An operator's name is its token, which has no spelling to ask
        // for; `op delete` is the destructor.
        if f->is_operator {
            if f->op_token.size() > 0 && f->op_token[0].kind == TokenKind::KwFinally {
                return "a destructor"
            }

            return "an operator"
        }

        if dc != &null && dc->is_type_scope() && f->is_method() {
            var *owner? = dc->owner_decl()
            if owner != &null && self._tu.decl_name(f) == self._tu.decl_name(owner) {
                return "a constructor"
            }
        }

        return entered_by_runtime_kind(self.sc, f)
    }

    /// x86-64 and AArch64, any OS: the archs LLVM implements all three
    /// conventions on. `arm64` is Darwin's spelling of AArch64.
    priv fn _target_supports(self) -> bool {
        var *ci = self.sc->ctx->ci
        if is_null_addr(ci) {
            return true
        }

        var a = ci->target.arch_name.copy()
        if a.size() == 0 { // unresolved: the driver reports the target.
            return true
        }

        return a == "x86_64"
            || a == "amd64"
            || a == "aarch64"
            || a == "arm64"
            || a == "arm64e"
            || a == "aarch64_be"
    }

    /// # spelling

    priv fn _attr(self, cc: u8) -> string {
        return "'@" + LangAttrs::call_conv_name(cc) + "'"
    }

    priv fn _phrase(self, cc: u8) -> string {
        if cc == 0 {
            return "the default calling convention"
        }

        return self._attr(cc)
    }
}
