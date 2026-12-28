/// --- The Kairo Project ----------------- Sema/Check/ClosureCaptures.k --- ///
///
/// What every closure captures, and how: the decision EmitIR renders
/// as the lambda's capture list.
///
///   \detail
///     closures.md, Capture Modes. A closure's FREE bindings (FreeVarScan,
///     CaptureAnalysis.k: used in it, declared outside it) that are
///     automatic (a local or a parameter of an enclosing function or
///     closure) are its captures. A static or a namespace-scope variable
///     is not captured: the lambda names it directly, as any function does.
///     One exception: a script's top-level `var`, used by a closure written
///     in the top-level code with a list that copies it (no list, `|x|`),
///     is captured by copy as a local is; EmitIR spells the copy
///     from the global (`x = ::ns::x`).
///
///         no list        every capture by copy (a MOVE type: moved in,
///                        ownership.md "Default capture")
///         `|*|`          every capture by pointer (`|const *|`: const)
///         `|a, *b|`      exactly the names written, each in its own mode
///         `||`           nothing
///
///     With a named list or `||`, a free binding the list does not name is
///     an error (closures.md: "any reference to an outer variable is a
///     compile error"), with a fix-it that names it. `self` cannot be
///     written in a list (it is a keyword there); it is captured implicitly
///     by every form but `||`, as the pointer it already is (Self).
///
///     Each closure records the result on itself (ClosureExpr::held,
///     caps_resolved). An inner closure sees a binding an enclosing closure
///     holds by pointer AS that pointer (ExprTyper::_capture_view), so its
///     capture copies or converts the pointer (`Held::via_ptr`) instead of
///     taking an address again.
///
///     The free walk of a closure includes the closures nested in it: a
///     binding an inner closure uses is captured by every closure between
///     it and its declaration, each in its own mode, which is what C++
///     requires of nested lambdas as well.
///
///   \par Readers
///     MoveCheck (a capture is a read of the binding where the closure is
///     made; a Move capture moves it), FinallyLowering (a guard inside a
///     closure reaches a pointer capture through the pointer), EmitIR (the
///     capture list).
///
///     A NAMED function declared in a body (a local `fn`, or a method of
///     a local class, struct or union) captures nothing (closures.mdx,
///     Closures vs Inner Functions): a local or a parameter of an enclosing
///     function (`self` included) used in it is an error, and so is a
///     `static` local, which codegen could not reach either: the local
///     declaration is emitted at namespace scope (Compiler/Spec/Codegen.md#emitir, Local
///     declarations). Each use is reported once, by the innermost such
///     function.
///
///   SC001E is the placeholder until the monthly sweep gives the error a code.
///
///   Phase: CHECK, after ExprTyper and ClassLifecycle (MOVE types), before
///   MoveCheck, which reads the result.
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

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::DeclContextKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    canon_has_atomic,
    canon_has_const,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    FunctionDecl,
    ParamDecl,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    CaptureMode,
    ClosureExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::DeclStmt
import AST::Node::Types::FixedArrayType
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::{
    FreeVarScan,
    copies_script_var,
    script_top_var,
}
import Sema::Check::ClassLifecycle::{
    cannot_copy,
    moves_on_pass,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::{
    TypeUtil,
    holds_atomic,
}
import Support::NullAddr::is_null_addr

pub class ClosureCaptures derives RecursiveASTVisitor<ClosureCaptures> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The closures around the one being resolved, innermost last; each is
    /// resolved before anything nested in it.
    priv var _open:     [*ClosureExpr]
    pub var  n_errored: usize          = 0
    /// Uses already reported by an inner function's scan: an enclosing
    /// local function's scan sees them free too.
    priv var _reported: [*NamedIdentExpr]
    /// Functions around the walk: 0 is a script's top-level code, where its
    /// top-level `var`s read as locals.
    priv var _fn_depth: usize = 0

    fn ClosureCaptures(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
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

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        if is_null_addr(n) {
            return n
        }

        self._resolve(n)
        self._open.push(n)
        var *out = RecursiveASTVisitor<ClosureCaptures>::traverse_closure_expr(
            self,
            n,
        )

        self._open.pop()
        return out
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        self._fn_depth += 1
        var *out = RecursiveASTVisitor<ClosureCaptures>::traverse_function_decl(
            self,
            n,
        )

        self._fn_depth -= 1
        return out
    }

    /// # named functions in a body

    /// After what the declaration holds: a function nested in this one is
    /// scanned first, so a use is reported by the innermost function that
    /// makes it, and this scan skips it (_reported).
    fn traverse_decl_stmt(self, n: *DeclStmt) -> *DeclStmt {
        if is_null_addr(n) {
            return n
        }

        var *out = RecursiveASTVisitor<ClosureCaptures>::traverse_decl_stmt(
            self,
            n,
        )

        var *d = n->decl
        if is_null_addr(d) {
            return out
        }

        var *f? = dyn_cast<FunctionDecl>(d)
        if f != &null {
            self._inner_fn(f)
            return out
        }

        var methods: unsafe *FrozenList<*FunctionDecl> = &null
        if isa<ClassDecl>(d) {
            methods = unsafe &cast<ClassDecl>(d)->methods
        } else if isa<StructDecl>(d) {
            methods = unsafe &cast<StructDecl>(d)->methods
        } else if isa<UnionDecl>(d) {
            methods = unsafe &cast<UnionDecl>(d)->methods
        }

        if methods == &null {
            return out
        }

        for var i: usize = 0; i < methods->size(); ++i {
            var *m = (*methods)[i]
            if !is_null_addr(m) {
                self._inner_fn(m)
            }
        }

        return out
    }

    /// `f`'s free locals: every one belongs to a function around it.
    priv fn _inner_fn(self, f: *FunctionDecl) {
        if f->is_poisoned() || f->is_implicit {
            return
        }

        var inner = FreeVarScan()
        inner.dispatch_decl(f)
        for var i: usize = 0; i < inner.free.size(); ++i {
            var *d  = inner.free[i]
            var *at = inner.free_at[i]
            if !self._outer_local(d) {
                continue
            }

            var seen = false
            for var k: usize = 0; k < self._reported.size(); ++k {
                if self._reported[k] == at {
                    seen = true
                    break
                }
            }

            if seen {
                continue
            }

            self._reported.push(at)
            var nm  = self._tu.decl_name(d)
            var fnm = self._tu.decl_name(f)
            var b = self.sc->diag->report(
                DiagID::SC151E,
                at->range.start,
                f"'{fnm}' is a named function declared in a body, and cannot use '{nm}' from the function around it",
            )

            b.first(at->range, "declared outside it")
            b.note(
                d->range.start,
                f"'{nm}' is declared here; a named function captures nothing -- pass it as a parameter, or use a closure",
            )

            b.emit()
            self.n_errored += 1
        }
    }

    /// A local or a parameter of some function: never a global, a field or
    /// a namespace-scope static.
    priv fn _outer_local(self, d: *Decl) -> bool {
        if isa<ParamDecl>(d) {
            return true
        }

        var *v? = dyn_cast<VariableDecl>(d)
        if v == &null {
            return false
        }

        var *dc? = v->semantic_dc
        if dc == &null {
            return true
        }

        return dc->is_function()
            || dc->dc_kind == DeclContextKind::Block
            || dc->dc_kind == DeclContextKind::Lambda
    }

    /// # the decision

    priv fn _resolve(self, n: *ClosureExpr) {
        var scan = FreeVarScan()
        scan.run_closure(n)

        var all_ptr   = false
        var all_const = false
        var named     = false
        for var i: usize = 0; i < n->captures.size(); ++i {
            var *c = n->captures.get(i)
            if c->name == &null {
                if c->by_ptr {
                    all_ptr   = true
                    all_const = c->is_const
                }
            } else {
                named = true
            }
        }

        var held: [ClosureExpr::Held]
        for var i: usize = 0; i < scan.free.size(); ++i {
            var *d      = scan.free[i]
            var *at_use = scan.free_at[i]
            // A script's top-level `var` from its top-level code: a copy
            // when the list asks for one; any other form names the global
            // in place.
            var script_copy = self._fn_depth == 0
                && script_top_var(self.sc->script_root, d)
                && self._open_copy(n, d)
            // Inside a closure that copied it, the name is that closure's
            // copy, a local of the closure: an inner closure captures it as
            // nested closures in a function capture a local, by its own list.
            // An inner `|*|` must write the outer closure's copy, not the
            // script's variable.
            var script_local = self._fn_depth == 0
                && script_top_var(self.sc->script_root, d)
                && self._open.size() > 0
                && copies_script_var(self._open[0], d)
            if (!self._automatic(d)) && (!script_copy) && (!script_local) {
                continue
            }

            var mode = CaptureMode::Copy
            var *p?  = dyn_cast<ParamDecl>(d)
            if p != &null && p->is_self {
                if n->explicit_no_capture {
                    self._not_captured(n, d, at_use)
                    continue
                }

                mode = CaptureMode::Receiver
            } else {
                var k = self._named_index(n, d)
                if k != usize::MAX {
                    var *c = n->captures.get(k)
                    if c->by_ptr {
                        mode = if (c->is_const) => (CaptureMode::ConstPtr) else => CaptureMode::Ptr
                    }
                } else if all_ptr {
                    mode = if (all_const) => (CaptureMode::ConstPtr) else => CaptureMode::Ptr
                } else if named || n->explicit_no_capture {
                    self._not_captured(n, d, at_use)
                    continue
                }

                if mode == CaptureMode::Copy && self._moves(d) {
                    mode = CaptureMode::Move
                }
            }

            var vp = mode != CaptureMode::Receiver && self._via_ptr(d)
            // The name is a pointer already: copying it is the capture,
            // whether the list asked for a copy, a move or a pointer.
            if vp && (mode == CaptureMode::Move || mode == CaptureMode::Ptr) {
                mode = CaptureMode::Copy
            }

            if mode == CaptureMode::Copy && !vp && self._is_atomic(d) {
                self._atomic_captured(d, at_use)
                continue
            }

            if mode == CaptureMode::Copy && !vp && self._array_of_move_only(d) {
                self._array_captured(d, at_use)
                continue
            }

            var h = ClosureExpr::Held()
            h.decl      = d
            h.mode      = mode
            h.via_ptr   = vp
            h.first_use = at_use
            held.push(h)
        }

        n->held.from_vec(const &held, self.sc->ctx)
        n->caps_resolved = true
    }

    /// `n` and every closure around it copy the script variable `d`:
    /// under a `|*|` one the name is that closure's pointer view
    /// (ExprTyper::_capture_view), which the inner closure reads in place.
    priv fn _open_copy(self, n: *ClosureExpr, d: *Decl) -> bool {
        if !copies_script_var(n, d) {
            return false
        }

        for var i: usize = 0; i < self._open.size(); ++i {
            if !copies_script_var(self._open[i], d) {
                return false
            }
        }

        return true
    }

    /// A local or a parameter: what a lambda can capture. A static or a
    /// namespace-scope variable is named directly (FinallyLowering's test).
    priv fn _automatic(self, d: *Decl) -> bool {
        if isa<ParamDecl>(d) {
            return true
        }

        var *v? = dyn_cast<VariableDecl>(d)
        if v == &null {
            return false
        }

        if v->is_static() {
            return false
        }

        var *dc? = v->semantic_dc
        if dc == &null {
            return true
        }

        return dc->is_function()
            || dc->dc_kind == DeclContextKind::Block
            || dc->dc_kind == DeclContextKind::Lambda
    }

    /// The capture-list entry naming `d`, or usize(-1).
    priv fn _named_index(self, n: *ClosureExpr, d: *Decl) -> usize {
        for var i: usize = 0; i < n->captures.size(); ++i {
            var *c = n->captures.get(i)
            if c->name != &null && unwrap!(c->name)->resolved_decl == d {
                return i
            }
        }

        return usize::MAX
    }

    /// A MOVE value captured by copy is moved in (ownership.md): unless the
    /// binding is const, which cannot be moved from (MoveCheck::_const_place).
    priv fn _moves(self, d: *Decl) -> bool {
        var *t? = self._held_type(d)
        var *p? = dyn_cast<ParamDecl>(d)
        var is_const = if (p != &null) => (p->is_const) else => cast<VariableDecl>(d)->is_const()

        if t == &null || t->canonical == &null || is_const {
            return false
        }

        if canon_has_const(t->canonical) {
            return false
        }

        return moves_on_pass(self.sc, t->canonical)
    }

    /// The declared type of the local or parameter `d`.
    priv fn _held_type(self, d: *Decl) -> *Type? {
        var *p? = dyn_cast<ParamDecl>(d)
        if p != &null {
            return if (p->is_pack && p->pack_type != &null) => (p->pack_type) else => p->type_
        }

        return cast<VariableDecl>(d)->type_
    }

    /// `d` is a fixed array whose elements cannot be copied. The array is no
    /// MOVE value to move in (_moves), and copying it copies each element.
    priv fn _array_of_move_only(self, d: *Decl) -> bool {
        var *t? = self._held_type(d)
        if t == &null || t->canonical == &null {
            return false
        }

        var *e? = canon_unqual(t->canonical)
        if e == &null || !isa<FixedArrayType>(e) {
            return false
        }

        while e != &null && isa<FixedArrayType>(e) {
            e = canon_unqual(cast<FixedArrayType>(e)->element)
        }

        return holds_atomic(t->canonical) || moves_on_pass(self.sc, e) || cannot_copy(self.sc, e)
    }

    priv fn _is_atomic(self, d: *Decl) -> bool {
        var *t? = self._held_type(d)
        return t != &null && canon_has_atomic(t->canonical)
    }

    /// SC512E at the use of the atomic `d` a closure captures by copy: each
    /// closure would count in a copy of its own.
    priv fn _atomic_captured(self, d: *Decl, at_use: *NamedIdentExpr) {
        var nm = self._tu.decl_name(d)
        var b = self.sc->diag->report(
            DiagID::SC512E,
            at_use->range.start,
            f"capturing atomic '{nm}' by value would copy its value; capture it by pointer ('|*{nm}|') to share it",
        )

        b.first(at_use->range)
        var at = self._name_range(d)
        if at.is_valid() {
            b.note(at.start, f"'{nm}' is declared here, outside the closure")->child_first(
                at,
            )
        }

        b.emit()
        at_use->poison()
        self.n_errored += 1
    }

    /// SC083E at the use of the array `d` a closure captures by copy.
    priv fn _array_captured(self, d: *Decl, at_use: *NamedIdentExpr) {
        var nm = self._tu.decl_name(d)
        var b = self.sc->diag->report(
            DiagID::SC083E,
            at_use->range.start,
            f"an array is not copyable; '{nm}' holds elements that cannot be copied into the closure, capture it by pointer",
        )

        b.first(at_use->range)
        var at = self._name_range(d)
        if at.is_valid() {
            b.note(at.start, f"'{nm}' is declared here, outside the closure")->child_first(
                at,
            )
        }

        b.emit()
        at_use->poison()
        self.n_errored += 1
    }

    /// The nearest enclosing closure that captures `d` holds it by pointer,
    /// or sees it as one: then `d`'s name in this closure is that pointer.
    priv fn _via_ptr(self, d: *Decl) -> bool {
        var i = self._open.size()
        while i > 0 {
            i = i - 1
            var *c = self._open[i]
            for var k: usize = 0; k < c->held.size(); ++k {
                if c->held[k].decl != d {
                    continue
                }

                var m = c->held[k].mode
                return m == CaptureMode::Ptr || m == CaptureMode::ConstPtr || c->held[k].via_ptr
            }
        }

        return false
    }

    /// # the error

    /// `d` is used in `n`, and `n`'s list (`||` or a named one) does not
    /// capture it.
    priv fn _not_captured(self, n: *ClosureExpr, d: *Decl, at_use: *NamedIdentExpr) {
        var nm      = self._tu.decl_name(d)
        var *p?     = dyn_cast<ParamDecl>(d)
        var is_self = p != &null && p->is_self
        var why = if (n->explicit_no_capture) => ("its capture list is '||', which captures nothing")
                  else => "its capture list does not name it"
        var b = self.sc->diag->report(
            DiagID::SC152E,
            at_use->range.start,
            f"'{nm}' is not captured by this closure: {why}",
        )

        b.first(at_use->range)
        var at = self._name_range(d)
        if at.is_valid() {
            b.note(at.start, f"'{nm}' is declared here, outside the closure")->child_first(
                at,
            )
        }

        if n->explicit_no_capture {
            if n->capture_range.is_valid() {
                if is_self {
                    b.remove(
                        n->capture_range,
                        "capture by default, which takes 'self'",
                    )
                } else {
                    b.fix(
                        n->capture_range,
                        f"|{nm}|",
                        f"capture '{nm}' by copy",
                    )
                }
            }
        } else {
            var last: *NamedIdentExpr? = null
            for var i: usize = 0; i < n->captures.size(); ++i {
                var *c = n->captures.get(i)
                if c->name != &null {
                    last = c->name
                }
            }

            if last != &null {
                b.insert(
                    last->name.range.end,
                    f", {nm}",
                    f"capture '{nm}' by copy",
                )
            }
        }

        b.emit()
        at_use->poison()
        self.n_errored += 1
    }

    priv fn _name_range(self, d: *Decl) -> SourceRange {
        var *p? = dyn_cast<ParamDecl>(d)
        if p != &null {
            return p->name.range
        }

        var *v? = dyn_cast<VariableDecl>(d)
        if v != &null {
            return v->name.range
        }

        return d->range
    }
}
