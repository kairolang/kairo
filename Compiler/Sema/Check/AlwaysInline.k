/// --- The Kairo Project -------------------- Sema/Check/AlwaysInline.k --- ///
///
/// Every call of an `@always_inline` function can be inlined.
///
///   \detail
///     `@always_inline` (FunctionDecl::always_inline, stamped by ASTParse,
///     which also reports it beside `@no_inline` as SC400E) is LLVM's
///     `alwaysinline`. LLVM leaves a call it cannot inline out of line and
///     says nothing, so each way a call can escape inlining is an error
///     here (SC401E, a note at the attribute):
///
///       no body      an `ffi` declaration, a declaration nothing defines,
///                    an interface requirement.
///       dispatch     a virtual method or an override: a call through the
///                    base runs whichever override the object has.
///       coroutine    a generator or an `async` function: a call makes the
///                    frame, and the body runs in the resumptions.
///       interface    a function another file can call (fn_crosses_tu)
///                    whose body is not compiled into its callers
///                    (fn_body_in_dependents): that file has the
///                    declaration only. `inline` puts the body there; a
///                    generic body is there already. `inline` is required,
///                    never implied: it changes what the module exports.
///       recursion    a call path from the body back to the function
///                    (ReachWalk, the handler check's walk): the inlined
///                    body would hold the call again. One walk per
///                    function, never shared: a callee's sum memoized
///                    under another root lacks the cycles back to this one.
///       value        the function used as a value anywhere (passed,
///                    stored, `&f`): a call through the value is indirect.
///                    PanicEffectChecking's walk is the one that tells a
///                    callee from a value, so it reports this one
///                    (always_inline_value_use).
///       target       a call from code not built with every feature the
///                    function's `@target` or file target gives it: the
///                    backend inlines only into a function with the
///                    features, and `unsafe` cannot change that.
///                    TargetCheck compares the two feature sets at each
///                    call, so it reports this one (always_inline_target_call).
///
///   Phase: CHECK (past the Typed barrier: ReachWalk reads bound calls)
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

import AST::DeclFacts::{
    decl_is_imported,
    decl_is_instance,
    decl_is_requirement,
    fn_body_in_dependents,
}
import AST::LangItems::LangAttrs
import AST::Node::Base::Decl
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    AbiKind,
    FunctionDecl,
}
import AST::VisibilityFacts::fn_crosses_tu
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::Attribute::{
    Marking,
    attr_marking,
}
import Sema::Check::EffectPropagation::{
    panic_generator,
    panic_home,
}
import Sema::Check::Handler::{
    ReachKind,
    ReachWalk,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

/// SC401E at `at`: "'@always_inline' function 'f' <why>", labelled `label`,
/// with a note at `again` when valid (where a path comes back to `f`), the
/// note at the attribute `m`, and a fix-it: `inline` written at `inline_at`
/// when valid, else the attribute removed.
priv fn _report(sc:          *SemaContext,
                m:           Marking,
                const nm:    string,
                at:          SourceRange,
                const why:   string,
                const label: string,
                again:       SourceRange = SourceRange::invalid(),
                inline_at:   SourceRange = SourceRange::invalid()) {
    var an = LangAttrs::quoted(LangAttrs::always_inline())
    var b = sc->diag->report(
        DiagID::SC401E,
        at.start,
        an.copy() + " function '" + nm + "' " + why,
    )

    b.first(at, label)
    if again.is_valid() {
        b.note(again.start, "'" + nm + "' is called again here")->child_first(
            again,
        )
    }

    var *e = unwrap!(m.entry)
    b.note(DiagCode(DiagID::SC401N), e->range.start, "the attribute is here")->child_first(
        e->range,
    )

    if inline_at.is_valid() {
        b.insert(inline_at.start, "inline ", "make '" + nm + "' inline")
    } else {
        b.remove(e->range, "remove " + an)
    }

    b.emit()
}

/// The value rule (file header): `d`, named at `at` other than as a call's
/// callee. Called by PanicEffectChecking for every such name.
pub fn always_inline_value_use(sc: *SemaContext, tu: *TypeUtil, at: SourceRange, d: *Decl?) {
    var *f? = dyn_cast_if_present<FunctionDecl>(d)
    if f == &null || !at.is_valid() {
        return
    }

    var m = attr_marking(sc, f, LangAttrs::always_inline())
    if m.entry == &null {
        return
    }

    _report(
        sc,
        m,
        tu->decl_name(f),
        at,
        "is used as a value: a call through the value cannot be inlined",
        "used as a value here",
    )
}

/// The target rule (file header): a call at `at` of `d` from code (`who`)
/// not built with `features` (as TargetCheck names them). True when `d` is
/// `@always_inline` and SC401E is reported, so the caller reports nothing else.
pub fn always_inline_target_call(sc:             *SemaContext,
                                 tu:             *TypeUtil,
                                 at:             SourceRange,
                                 d:              *FunctionDecl,
                                 const features: string,
                                 const who:      string) -> bool {
    if !d->always_inline {
        return false
    }

    var m = attr_marking(sc, d, LangAttrs::always_inline())
    if m.entry == &null {
        return false
    }

    _report(
        sc,
        m,
        tu->decl_name(d),
        at,
        "needs " + features + ", which " + who + " is not built with: its body cannot be inlined there, and 'unsafe' does not change that",
        "called here",
    )

    return true
}

pub class AlwaysInlineCheck derives RecursiveASTVisitor<AlwaysInlineCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The definitions already judged: the attribute may sit on more than
    /// one declaration of a chain.
    priv var _done: llvm::DenseSet<u64>

    fn AlwaysInlineCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Typed)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    fn visit_function_decl(self, f: *FunctionDecl) -> bool {
        if is_null_addr(f)
            || !f->always_inline
            || f->is_poisoned()
            || decl_is_imported(f)
            || decl_is_instance(f) {
            return true
        }

        var *home = unwrap!(panic_home(f))
        var key   = (home as usize) as u64
        if self._done.contains(key) {
            return true
        }

        self._done.insert(key)
        self._check(f, home)
        return true
    }

    priv fn _check(self, f: *FunctionDecl, home: *FunctionDecl) {
        var m = attr_marking(self.sc, f, LangAttrs::always_inline())
        if m.entry == &null {
            return
        }

        var nm   = self._tu.decl_name(f)
        var name = f->name.range
        if !name.is_valid() {
            name = f->range
        }

        if decl_is_requirement(f) {
            _report(
                self.sc,
                m,
                nm,
                name,
                "is an interface requirement, which has no body to inline",
                "",
            )

            return
        }

        if !home->has_body() {
            var why = if (f->has_ffi_linkage()) => ("is an ffi declaration, which has no body to inline")
                      else => "has no body to inline"
            _report(self.sc, m, nm, name, why, "")
            return
        }

        if home->abi == AbiKind::Virtual || f->abi == AbiKind::Virtual {
            _report(
                self.sc,
                m,
                nm,
                name,
                "is virtual: a call through the base runs whichever override the object has, which cannot be inlined",
                "",
            )

            return
        }

        if home->abi == AbiKind::Override
            || home->overrides_virtual
            || f->abi == AbiKind::Override {
            _report(
                self.sc,
                m,
                nm,
                name,
                "overrides a virtual method: a call through the base reaches it indirectly, which cannot be inlined",
                "",
            )

            return
        }

        // A call of either makes a coroutine frame and returns; the body runs
        // in its resumptions, which no call site holds.
        if panic_generator(&self._tu, home) || panic_generator(&self._tu, f) {
            _report(
                self.sc,
                m,
                nm,
                name,
                "is a generator: a call makes its frame, and the body runs in the resumptions, not in the caller",
                "",
            )

            return
        }

        if home->is_async() || f->is_async() {
            _report(
                self.sc,
                m,
                nm,
                name,
                "is async: a call makes its frame, and the body runs in the resumptions, not in the caller",
                "",
            )

            return
        }

        if fn_crosses_tu(f) && !fn_body_in_dependents(f) && !fn_body_in_dependents(home) {
            _report(
                self.sc,
                m,
                nm,
                name,
                "can be called from another file, which sees only its declaration: make it 'inline' so its body is part of the module's interface",
                "",
                SourceRange::invalid(),
                f->range,
            )
        }

        // One report per call in the body that leads back.
        var w = ReachWalk(self.sc)
        w.walk(home)
        var said: [SourceRange]
        for *h in *w.hits() {
            if h->kind != ReachKind::Cycle || h->callee != home {
                continue
            }

            var dup = false
            for var i: usize = 0; i < said.size(); ++i {
                dup = dup || said[i] == h->at
            }

            if dup {
                continue
            }

            said.push(h->at)
            if h->leaf == h->at {
                _report(
                    self.sc,
                    m,
                    nm,
                    h->at,
                    "calls itself: the inlined body would hold the call again",
                    "calls '" + nm + "'",
                )

                continue
            }

            _report(
                self.sc,
                m,
                nm,
                h->at,
                "reaches itself through this call: the inlined body would hold the call again",
                "leads back to '" + nm + "'",
                h->leaf,
            )
        }
    }
}
