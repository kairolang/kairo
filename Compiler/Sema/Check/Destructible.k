/// --- The Kairo Project ------------------- Sema/Check/Destructible.k --- ///
///
/// A value of a type that cannot be destroyed (classes-lifecycle.mdx,
/// Destructors): such a type is only held through a pointer.
///
///   \detail
///     A type cannot be destroyed when its destructor is `= delete`, when a
///     C++ type's is deleted or not public, or when a base, a by-value
///     field, an element or a `T?` payload of it cannot be
///     (LifecycleFacts::destructible). Everything that holds one by value
///     is an error where it is declared:
///
///       a local, a global or a static           at its name
///       a field                                 at its name
///       a by-value parameter (not `const`,      at its name
///         not `@inout`)
///       a function's return type                at the type
///       a temporary: a call, a construction     at the expression
///         or a literal whose object no
///         declaration above takes over
///
///     A value is a temporary unless it becomes a declared object: the
///     initializer of a local, field or parameter default, a `return`
///     operand, an argument bound to a by-value parameter Kairo declares,
///     a field of an initializer or an element of a literal, a
///     constructor's first write of its own field, or the object `@create`
///     builds. Those are reported at the declaration, or not at all for
///     `@create`, which holds it through a pointer.
///
///     What the declaration cannot show is reported per instance, at the
///     instance's use with its chain (ConformanceChecking): a generic body's
///     local, parameter, return or temporary whose type is a parameter
///     (`var t: T`) and that instance's argument cannot be destroyed
///     (instance_failures). And a generic record's field `var x: T` makes
///     `Box<Pin>` unconstructible: every construction but `@create` is a
///     local or a temporary above; `@create Box<Pin>()` is reported here, a
///     constructor destroys the parts it has built when a later one fails.
///
///     An Unknown fact (a dependent type outside an instance) is never
///     reported: the instance is asked instead.
///
///   Errors: SC001E (placeholder).
///
///   Phase: CHECK, after ExprTyper (expression types, selected callees)
///   and ClassLifecycle (the facts); before every lowering, so it sees what
///   the user wrote.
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
    decl_name,
    decl_pattern,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    CallExpr,
    CxxNewExpr,
    IfExpr,
    ImplicitBoundaryCastExpr,
    ListLiteralExpr,
    NamedInitializerExpr,
    ParenExpr,
    TupleLiteralExpr,
}
import AST::Node::Statements::ReturnStmt
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    LifecycleFailure,
    LifecycleTri,
    ctor_own_field_write,
    lifecycle_of,
}
import Sema::Check::FfiRefReturn::is_cxx_ref_canonical
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet

pub class DestructibleCheck derives RecursiveASTVisitor<DestructibleCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// Instance mode (instance_failures): the instance's arguments, and
    /// where its failures go. Null in TU mode, which reports itself.
    priv var _sub:   *Substitution?       = null
    priv var _out:   *[LifecycleFailure]? = null
    priv var _iname: string               = ""
    /// The function whose body the walk is in (ctor_own_field_write).
    priv var _fn: *FunctionDecl? = null
    /// Values whose object a declaration takes over (file header): never
    /// temporaries. Keyed by address.
    priv var _taken: llvm::DenseSet<u64>
    /// Values `@create` builds: the construction check's, not temporaries.
    priv var _heap: llvm::DenseSet<u64>

    fn DestructibleCheck(self, sc: *SemaContext) {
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

    /// The failures of `body` (a function pattern, or a record pattern's
    /// methods) at the instance `sub` binds, named `iname`: a local,
    /// parameter, return or temporary whose type is dependent and whose
    /// instance type cannot be destroyed. A concrete one was reported with
    /// the pattern.
    fn instance_failures(self,
                         body:        *Decl?,
                         sub:         *Substitution,
                         const iname: string,
                         out:         *[LifecycleFailure]) {
        if body == &null {
            return
        }

        self._sub   = sub
        self._out   = out
        self._iname = iname.copy()
        if isa<ClassDecl>(body) {
            var *n = cast<ClassDecl>(unwrap!(body))
            for var i: usize = 0; i < n->methods.size(); ++i {
                if n->methods[i] != &null {
                    self.dispatch_decl(n->methods[i])
                }
            }
        } else if isa<FunctionDecl>(body) {
            self.dispatch_decl(body)
        }

        self._sub = null
        self._out = null
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var *saved? = self._fn
        self._fn = n
        var *r = RecursiveASTVisitor<DestructibleCheck>::traverse_function_decl(
            self,
            n,
        )

        self._fn = saved
        return r
    }

    /// # declarations

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        self._take(n->init)
        if n->storage == StorageClass::Eval || n->place_ref || n->borrows || n->raw_slot {
            return true
        }

        self._declared(n, n->type_, n->name.range, "holds")

        return true
    }

    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        self._take(n->init)
        self._declared(n, n->type_, n->name.range, "holds")

        return true
    }

    fn visit_param_decl(self, n: *ParamDecl) -> bool {
        self._take(n->default_val)
        if n->is_self || !param_by_value(n) {
            return true
        }

        // an unnamed one has no name token to point at, only its type
        var at = if (n->unname) => n->range else => n->name.range
        self._declared(n, n->type_, at, "takes")

        return true
    }

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if n->return_type == &null || is_cxx_ref_canonical(unwrap!(n->return_type)->canonical) {
            return true
        }

        var *rt = unwrap!(n->return_type)
        self._declared(n, rt, rt->range, "returns")
        return true
    }

    /// SC001E at `at` when `t`, the type of the value `d` declares, cannot
    /// be destroyed; `verb` follows d's label ("variable 'a' holds").
    priv fn _declared(self, d: *Decl, t: *Type?, at: SourceRange, const verb: string) {
        if decl_is_imported(d) || d->is_poisoned() {
            return
        }

        var *it? = self._value_type(t)
        if it == &null {
            return
        }

        var f = lifecycle_of(self.sc)->facts_of_type(it)
        if f.destructible != LifecycleTri::No {
            return
        }

        var ts = self._tu.str(it)
        self._report(
            at,
            f"{self._label(d)} {verb} a '{ts}' by value, which cannot be destroyed: {why_or(f.why_not_destructible)}",
            "a value that cannot be destroyed is only held through a pointer",
            it,
        )
    }

    /// How `d` is named in a message, built only when one is reported: an
    /// unnamed parameter's name token has no text to spell.
    priv fn _label(self, d: *Decl) -> string {
        if isa<ParamDecl>(d) {
            var *p = cast<ParamDecl>(d)
            if p->unname {
                return "an unnamed parameter"
            }

            return f"parameter '{decl_name(d, self.sc->ctx)}'"
        }

        if isa<FieldDecl>(d) {
            return f"field '{decl_name(d, self.sc->ctx)}'"
        }

        if isa<FunctionDecl>(d) {
            return f"function '{decl_name(d, self.sc->ctx)}'"
        }

        return f"variable '{decl_name(d, self.sc->ctx)}'"
    }

    /// # values

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        self._take(n->value)
        return true
    }

    fn visit_cxx_new_expr(self, n: *CxxNewExpr) -> bool {
        if n->init != &null {
            self._heap.insert(unwrap!(n->init) as usize as u64)
            self._take(n->init)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        // A constructor's first write of its own field builds the field,
        // whose declaration reports it. Any other `a = v` assigns from a
        // temporary that is then destroyed.
        if n->lhs != &null && ctor_own_field_write(self.sc, self._fn, n->lhs) != &null {
            self._take(n->rhs)
        }

        return true
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        for var i: usize = 0; i < n->fields.size(); ++i {
            self._take(n->fields.get(i)->value)
        }

        self._value(n)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        for var i: usize = 0; i < n->fields.size(); ++i {
            self._take(n->fields.get(i)->value)
        }

        self._value(n)
        return true
    }

    fn visit_tuple_literal_expr(self, n: *TupleLiteralExpr) -> bool {
        for var i: usize = 0; i < n->elements.size(); ++i {
            self._take(*n->elements.get(i))
        }

        self._value(n)
        return true
    }

    fn visit_list_literal_expr(self, n: *ListLiteralExpr) -> bool {
        for var i: usize = 0; i < n->elements.size(); ++i {
            self._take(*n->elements.get(i))
        }

        self._value(n)
        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(
            callee_decl(n, FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl)),
        )

        // An argument bound to a by-value parameter Kairo declares becomes
        // that parameter, whose declaration reports it. A C++ one is a
        // temporary the caller destroys.
        if f != &null && !decl_is_imported(f) {
            for var i: usize = 0; i < n->arg_map.size() && i < unwrap!(f)->params.size(); ++i {
                var ai  = *n->arg_map.get(i)
                var *p? = unwrap!(f)->params[i]
                if ai < 0 || (ai as usize) >= n->args.size() || p == &null || p->is_self {
                    continue
                }

                if param_by_value(unwrap!(p)) {
                    var *a  = *n->args.get(ai as usize)
                    var *v? = named_call_arg_value(a)
                    self._take(if (v != &null) => (v) else => a)
                }
            }
        }

        // A C++ call returning a reference is a place, not a new value.
        if f != &null
            && unwrap!(f)->return_type != &null
            && is_cxx_ref_canonical(unwrap!(unwrap!(f)->return_type)->canonical) {
            return true
        }

        self._value(n)
        return true
    }

    /// `e`, a new value: SC001E when nothing takes it over and its type
    /// cannot be destroyed; for one `@create` builds, when its record
    /// cannot be constructed.
    priv fn _value(self, e: *Expr) {
        var *it? = self._value_type(e->type_)
        if it == &null {
            return
        }

        var key = e as usize as u64
        if self._heap.contains(key) {
            self._constructed(e, unwrap!(it))
            return
        }

        if self._taken.contains(key) {
            return
        }

        var f = lifecycle_of(self.sc)->facts_of_type(it)
        if f.destructible != LifecycleTri::No {
            return
        }

        self._report(
            e->range,
            f"a temporary '{self._tu.str(it)}' cannot be destroyed: {why_or(f.why_not_destructible)}",
            "this value is destroyed at the end of its statement",
            it,
        )
    }

    /// `@create T(...)` of a generic record's instance whose field or base
    /// cannot be destroyed: the pattern's `var x: T` could not be reported,
    /// and the constructor must destroy what it built if a later part
    /// fails. A record whose own declaration shows the part was reported
    /// there.
    priv fn _constructed(self, e: *Expr, it: *Type) {
        var f = lifecycle_of(self.sc)->facts_of_type(it)
        if f.parts_destructible != LifecycleTri::No {
            return
        }

        var *rd? = self._tu.record_decl(it)
        if rd == &null || !decl_is_instance(rd) {
            return
        }

        var *pat? = decl_pattern(rd)
        if pat == &null || lifecycle_of(self.sc)->facts_of(unwrap!(pat))->parts_destructible == LifecycleTri::No {
            return
        }

        self._report(
            e->range,
            f"cannot construct a '{self._tu.str(it)}': {why_or(f.why_parts_not_destructible)}, and a constructor must be able to destroy every part it has built",
            "constructed here",
            it,
        )
    }

    /// Mark `e`'s object as taken over by a declaration, through the
    /// forms that pass a value on unchanged.
    priv fn _take(self, e: *Expr?) {
        if e == &null {
            return
        }

        self._taken.insert(unwrap!(e) as usize as u64)
        if isa<ParenExpr>(e) {
            self._take(cast<ParenExpr>(unwrap!(e))->inner)
        } else if isa<ImplicitBoundaryCastExpr>(e) {
            self._take(cast<ImplicitBoundaryCastExpr>(unwrap!(e))->original)
        } else if isa<IfExpr>(e) {
            var *ie = cast<IfExpr>(unwrap!(e))
            self._take(ie->then_expr)
            for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                self._take(ie->else_ifs.get(i)->body)
            }

            self._take(ie->else_expr)
        }
    }

    /// # verdicts

    /// The type to judge for a value of `t`, or null: TU mode judges a
    /// concrete type; instance mode a dependent one, at the instance's
    /// arguments, leaving a concrete one to the pattern's report.
    priv fn _value_type(self, t: *Type?) -> *Type? {
        if t == &null {
            return null
        }

        var *c? = canon_unqual(unwrap!(t)->canonical)
        if c == &null {
            c = canon_unqual(t)
        }

        if c == &null {
            return null
        }

        var dep = unwrap!(c)->is_dependent() || unwrap!(c)->is_instantiation_dependent()
        if self._sub == &null {
            return if (dep) => (null) else => c
        }

        if !dep {
            return null
        }

        var *s? = self._sub->substitute(c)
        if s == &null || unwrap!(s)->is_dependent() || unwrap!(s)->is_instantiation_dependent() {
            return null
        }

        return canon_unqual(s)
    }

    /// One error: reported at `at` in TU mode, with a note at the record
    /// that cannot be destroyed; a failure of the instance in instance
    /// mode, whose use is where ConformanceChecking reports it. A plain
    /// parameter the body never changes already gets SC224W's fix-it to
    /// `const`; one it changes may want `@inout`, so none is offered here.
    priv fn _report(self, at: SourceRange, const msg: string, const label: string, it: *Type) {
        var *rd? = self._tu.record_decl(it)
        if self._out != &null {
            var x = LifecycleFailure()
            x.id  = DiagID::SC001E
            x.msg = f"in '{self._iname}', {msg}"
            x.add_note(DiagID::I900N, at, label)
            if rd != &null && unwrap!(rd)->range.is_valid() {
                x.add_note(
                    DiagID::I900N,
                    unwrap!(rd)->range,
                    f"'{self._tu.str(it)}' is declared here",
                )
            }

            self._out->push(x)
            return
        }

        var b = self.sc->diag->report(DiagID::SC001E, at.start, msg.copy())
        b.first(at, label)

        if rd != &null && unwrap!(rd)->range.is_valid() {
            b.note(
                DiagCode(DiagID::I900N),
                unwrap!(rd)->range.start,
                f"'{self._tu.str(it)}' is declared here",
            )->child_first(unwrap!(rd)->range)
        }

        b.emit()
    }
}

/// `p` holds its own object: neither `const` nor `@inout`, which refer to
/// the caller's.
pub fn param_by_value(p: *ParamDecl) -> bool {
    return !p->is_const && p->mode != ParamMode::Inout
}

fn why_or(const why: string) -> string {
    return if (why.is_empty()) => ("it has no usable destructor") else => why.copy()
}
