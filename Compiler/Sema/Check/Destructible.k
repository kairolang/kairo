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
///     The same places are the ones that make a `K<Q>` outside the class Q
///     that derives it (MixinPart): mixin_objects and instance_mixin_objects
///     collect those for MixinObjectCheck, and with them the objects the list
///     above leaves out: the copy a `for`, `case` or `catch` binder makes, a
///     closure's copy of a parameter that refers to the caller's object, and
///     what `@create` builds.
///
///     An Unknown fact (a dependent type outside an instance) is never
///     reported: the instance is asked instead.
///
///     The same walk decides where an instance holds its `T` by value for
///     the move rule (instance_unmovable): every type parameter may be
///     moved too (generics.mdx), so an instance whose argument cannot be
///     moved (a NON_TRANSFER type) is SC051E at its use where a by-value
///     parameter or a return of the generic is that parameter's type, or
///     where a local or field of that type is initialized from an existing
///     object. A temporary, and a local or field built in place from no
///     initializer or a temporary, is never moved; a record that holds the
///     T by value is itself unmovable, which each move of it reports. A
///     transfer constructor or a function with a `@move` parameter at such
///     a type is left to the call's own error. A `@move` parameter of a
///     generic's `T` at a copy-only class (copy_only_record) is SC001E at
///     the instance's use, as a written `@move` parameter of that class is
///     at its declaration.
///
///   Errors: SC486E.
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

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_is_generic,
    decl_is_imported,
    decl_is_instance,
    decl_name,
    decl_name_tok,
    decl_pattern,
    param_is_plain_value,
}
import AST::ExprFacts::{
    CalleeOpt,
    callee_decl,
    construction_of,
}
import AST::LangItems::LangAttrs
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
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    StorageClass,
    StructDecl,
    TransferKind,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CaptureMode,
    ClosureExpr,
    CxxNewExpr,
    IfExpr,
    ImplicitBoundaryCastExpr,
    InitField,
    ListLiteralExpr,
    MatchExpr,
    NamedInitializerExpr,
    ParenExpr,
    TryCatchExpr,
    TupleLiteralExpr,
    UnsafeExpr,
}
import AST::Node::Patterns::BindingPattern
import AST::Node::PrimaryExpressions::StringLiteralExpr
import AST::Node::Statements::{
    Binding,
    ConditionalStmt,
    DestructuringDeclStmt,
    RangedForStmt,
    ReturnStmt,
    TryCatchStmt,
}
import AST::Node::Types::FunctionPointerType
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
    cannot_move,
    copy_only_move_failure,
    copy_only_record,
    ctor_own_field_write,
    lifecycle_of,
    unmovable_failure,
}
import Sema::Check::FfiRefReturn::is_cxx_ref_canonical
import Sema::Check::ScopePlace::place_root_decl
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::MixinPart::{
    MixinPart,
    MixinParts,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr

/// A place that holds a value with loose mixin parts (MixinPart), or a class
/// that has wrong ones.
pub class MixinHeld {
    pub var at:       SourceRange = SourceRange::invalid()
    pub var node:     u64         = 0 ///< its declaration's or expression's address.
    pub var what:     string ///< "variable 'k' holds a 'K<Q>' by value"; the class's label.
    pub var is_class: bool        = false
    pub var parts:    [MixinPart]

    pub fn MixinHeld(self) { }
}

pub class DestructibleCheck derives RecursiveASTVisitor<DestructibleCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// Instance mode (instance_failures): the instance's arguments, and
    /// where its failures go. Null in TU mode, which reports itself.
    priv var _sub:   *Substitution?       = null
    priv var _out:   *[LifecycleFailure]? = null
    priv var _iname: string               = ""
    /// Move mode (instance_unmovable): the rule is cannot_move, not
    /// destroyable. Only the first failure of the instance is kept.
    priv var _moves:    bool = false
    priv var _reported: bool = false
    /// Mixin mode (mixin_objects): the rule is MixinParts', and every place
    /// goes to `_held`. Null in the other modes.
    priv var _parts: *MixinParts?  = null
    priv var _held:  *[MixinHeld]? = null
    /// The generic whose body the instance walk is in (the note's place).
    priv var _generic: *Decl? = null
    /// The function whose body the walk is in (ctor_own_field_write).
    priv var _fn: *FunctionDecl? = null
    /// The `eval if` branches the instance does not take: no code of it.
    priv var _skip: *llvm::DenseSet<u64>? = null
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
    /// the pattern. `skip`: the `eval if` branches the instance leaves out.
    fn instance_failures(self,
                         body:        *Decl?,
                         sub:         *Substitution,
                         const iname: string,
                         out:         *[LifecycleFailure],
                         skip:        *llvm::DenseSet<u64>) {
        self._skip = skip
        self._instance(body, sub, iname, out, false)
        self._skip = null
    }

    /// The first place `body` moves a value whose type is a parameter that
    /// instance `sub` binds to a type that cannot be moved (cannot_move): a
    /// by-value parameter, the return type, or a local or (for a record) a
    /// field initialized from an existing object (_built_in_place). SC051E
    /// with the type's reason, and a note at the generic saying where.
    fn instance_unmovable(self,
                          body:        *Decl?,
                          sub:         *Substitution,
                          const iname: string,
                          out:         *[LifecycleFailure],
                          skip:        *llvm::DenseSet<u64>) {
        self._moves    = true
        self._reported = false
        self._skip     = skip
        self._instance(body, sub, iname, out, true)
        self._skip  = null
        self._moves = false
    }

    /// Every place of this TU, outside what only an instance decides, that
    /// holds a value with a loose mixin part, and every class with a wrong
    /// one, appended to `out`.
    fn mixin_objects(self, parts: *MixinParts, out: *[MixinHeld]) {
        self._parts = parts
        self._held  = out
        self.run()
        self._parts = null
        self._held  = null
    }

    /// mixin_objects for what `body` holds at the instance `sub` binds.
    fn instance_mixin_objects(self,
                              body:  *Decl?,
                              sub:   *Substitution,
                              parts: *MixinParts,
                              out:   *[MixinHeld],
                              skip:  *llvm::DenseSet<u64>) {
        var none: [LifecycleFailure]
        self._parts = parts
        self._held  = out
        self._skip  = skip
        self._instance(body, sub, "", &none, true)
        self._skip  = null
        self._parts = null
        self._held  = null
    }

    priv fn _instance(self,
                      body:        *Decl?,
                      sub:         *Substitution,
                      const iname: string,
                      out:         *[LifecycleFailure],
                      with_fields: bool) {
        if body == &null {
            return
        }

        self._sub     = sub
        self._out     = out
        self._iname   = iname.copy()
        self._generic = body
        if isa<ClassDecl>(body) {
            var *n = cast<ClassDecl>(unwrap!(body))
            self._members(&n->fields, &n->methods, with_fields)
        } else if isa<StructDecl>(body) {
            var *n = cast<StructDecl>(unwrap!(body))
            self._members(&n->fields, &n->methods, with_fields)
        } else if isa<FunctionDecl>(body)
            || self._held != &null && (isa<EnumDecl>(body) || isa<UnionDecl>(body)) {
            self.dispatch_decl(body)
        }

        self._sub = null
        self._out = null
    }

    /// A record's fields (only when `with_fields`: the destroy rule reads a
    /// field's destructibility from the record's facts) and its methods.
    priv fn _members(self,
                     fields:      *FrozenList<*FieldDecl>,
                     methods:     *FrozenList<*FunctionDecl>,
                     with_fields: bool) {
        for var i: usize = 0; with_fields && i < fields->size(); ++i {
            if !is_null_addr((*fields)[i]) {
                self.dispatch_decl((*fields)[i])
            }
        }

        for var i: usize = 0; i < methods->size(); ++i {
            if !is_null_addr((*methods)[i]) {
                self.dispatch_decl((*methods)[i])
            }
        }
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        // A transfer constructor takes `Self`, which is unmovable because of
        // its fields, reported there; one with a `@move` parameter at an
        // unmovable type is refused at the call (MoveCheck).
        if self._moves
            && (n->transfer != TransferKind::NotTransfer || self._has_unmovable_move_param(n)) {
            return n
        }

        var *saved? = self._fn
        self._fn = n
        var *r = RecursiveASTVisitor<DestructibleCheck>::traverse_function_decl(
            self,
            n,
        )

        self._fn = saved
        return r
    }

    fn traverse_conditional_stmt(self, n: *ConditionalStmt) -> *ConditionalStmt {
        var *skip? = self._skip
        if skip == &null || !n->is_eval {
            return RecursiveASTVisitor<DestructibleCheck>::traverse_conditional_stmt(
                self,
                n,
            )
        }

        if !is_null_addr(n->cond) {
            self.dispatch_expr(n->cond)
        }

        if !unwrap!(skip)->contains(n->then_ as usize as u64) {
            self.traverse_block(n->then_)
        }

        if n->else_ != &null && !unwrap!(skip)->contains(unwrap!(n->else_) as usize as u64) {
            self.dispatch_stmt(n->else_)
        }

        return n
    }

    /// # declarations

    /// What a value in another number type of its field makes ends with the
    /// value, and not with the statement around it. One that makes an object
    /// with a destructor to run is dropped, and one that may, for the instance to
    /// decide, says so (ValueForm::open).
    fn traverse_value_forms(self, f: *InitField) {
        for var i: usize = 0; i < f->forms.size() && self._sub == &null && !self._moves; ++i {
            var *v   = f->forms.get(i)
            var made = _MadeObjects(self.sc)
            made.dispatch_expr(v->of)
            // what only this type makes: `Ob<i64>` where `Ob<i32>` has no destructor
            made.dispatch_expr(v->value)
            v->dropped = v->dropped || made.drops
            v->open.from_vec(&made.open, self.sc->ctx)
        }
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        self._take(n->init)
        if n->storage == StorageClass::Eval && self._held == &null
            || n->place_ref
            || n->borrows
            || n->raw_slot
            || self._built_in_place(n->init) {
            return true
        }

        self._declared(n, n->type_, n->name.range, "holds")

        return true
    }

    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        self._take(n->init)
        if self._built_in_place(n->init) {
            return true
        }

        self._declared(n, n->type_, n->name.range, "holds")

        return true
    }

    fn visit_param_decl(self, n: *ParamDecl) -> bool {
        self._take(n->default_val)
        if n->is_self || !param_by_value(n) {
            return true
        }

        // a transfer constructor's `other` is the caller's object
        if self._held != &null
            && self._fn != &null
            && unwrap!(self._fn)->transfer != TransferKind::NotTransfer {
            return true
        }

        // A pack forwards its arguments, a C++ reference takes none by value.
        if self._moves && (n->is_pack || (n->type_ != &null && is_cxx_ref_canonical(unwrap!(n->type_)->canonical))) {
            return true
        }

        if self._moves && n->mode == ParamMode::Move {
            self._move_param_of_copy_only(n)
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

    /// SC486E at `at` when `t`, the type of the value `d` declares, cannot
    /// be destroyed; `verb` follows d's label ("variable 'a' holds").
    priv fn _declared(self, d: *Decl, t: *Type?, at: SourceRange, const verb: string) {
        if decl_is_imported(d) || d->is_poisoned() {
            return
        }

        var *it? = self._value_type(t)
        if it == &null {
            return
        }

        if self._moves {
            self._declared_unmovable(d, unwrap!(it), verb)
            return
        }

        if self._held != &null {
            var ps = self._loose_parts(unwrap!(it))
            if ps.size() > 0 {
                self._hold(
                    at,
                    d as usize as u64,
                    f"{self._label(d)} {verb} a '{self._tu.str(it)}' by value",
                    ps,
                )
            }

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

    /// Move mode: `d` takes an `it` by value, which cannot be moved. The
    /// error is the one a concrete move gets (unmovable_failure), then a
    /// note at the generic saying where the type is held.
    priv fn _declared_unmovable(self, d: *Decl, it: *Type, const verb: string) {
        if self._reported || !cannot_move(self.sc, it) {
            return
        }

        var ts = self._tu.str(it)
        var gn = decl_name(unwrap!(self._generic), self.sc->ctx)
        var held = if (verb == "holds") => f"moves a '{ts}' into {self._label(d)}"
                   else => f"takes or returns a '{ts}' by value"
        self._push_unmovable(
            unmovable_failure(self.sc, it),
            f"every type parameter may be moved, and '{gn}' {held}",
        )
    }

    /// Move mode: `n` is a `@move` parameter whose type at the instance is
    /// copy-only (copy_only_record): the declaration of such a parameter is
    /// an error, and a generic's `@move x: T` leaves it to each instance.
    priv fn _move_param_of_copy_only(self, n: *ParamDecl) {
        var *it? = self._value_type(n->type_)
        if self._reported || it == &null {
            return
        }

        var *rd? = copy_only_record(self.sc, it)
        if rd == &null {
            return
        }

        var gn = decl_name(unwrap!(self._generic), self.sc->ctx)
        self._push_unmovable(
            copy_only_move_failure(self.sc, unwrap!(rd), self._tu.param_name(n)),
            f"'{gn}' takes a '{self._tu.str(unwrap!(it))}' by '{LangAttrs::at(LangAttrs::param_move())}', so every type it is instantiated with must be movable",
        )
    }

    /// Move mode: `u`, the reason the instance's value cannot be moved,
    /// said at the instance with `held`, a note at the generic, then `u`'s
    /// own notes. Only the first failure of the instance is kept.
    priv fn _push_unmovable(self, u: LifecycleFailure, const held: string) {
        self._reported = true
        var x = LifecycleFailure()
        x.id  = u.id
        x.msg = f"in '{self._iname}', {u.msg}"
        x.add_note(DiagID::I900N, decl_name_tok(unwrap!(self._generic)).range, held)
        for var k: usize = 0; k < u.note_ids.size(); ++k {
            x.add_note(u.note_ids[k], u.note_at[k], u.note_msg[k])
        }

        unwrap!(self._out)->push(x)
    }

    /// Move mode: a local or field initialized by `init` is built in its
    /// own storage, never moved: no initializer (a default construction or
    /// an aggregate initializer's field), or one that names no declared
    /// object (a construction, a call, a literal). Decided by shape, since a
    /// dependent `T()` has no value category yet. Only one filled from an
    /// existing object (`t`, `self.v`, `*p`, `a[i]`) moves it.
    priv fn _built_in_place(self, init: *Expr?) -> bool {
        if !self._moves {
            return false
        }

        return init == &null || place_root_decl(init) == &null
    }

    /// `n` takes by `@move` a parameter whose type at the instance cannot
    /// be moved.
    priv fn _has_unmovable_move_param(self, n: *FunctionDecl) -> bool {
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p? = n->params[i]
            if p == &null || unwrap!(p)->is_self || unwrap!(p)->is_pack || unwrap!(p)->mode != ParamMode::Move {
                continue
            }

            var *pt? = self._value_type(unwrap!(p)->type_)
            if pt != &null && cannot_move(self.sc, pt) {
                return true
            }
        }

        return false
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
            self._heap.insert(
                unwrap!(construction_of(n->init)) as usize as u64,
            )

            self._take(n->init)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        // A constructor's first write of its own field builds the field,
        // whose declaration reports it. Any other `a = v` assigns from a
        // temporary that is then destroyed.
        if !is_null_addr(n->lhs) && ctor_own_field_write(self.sc, self._fn, n->lhs) != &null {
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

    /// `e`, a new value: SC486E when nothing takes it over and its type
    /// cannot be destroyed; for one `@create` builds, when its record
    /// cannot be constructed.
    priv fn _value(self, e: *Expr) {
        // a temporary is built where it is used, never moved
        if self._moves {
            return
        }

        var *it? = self._value_type(e->type_)
        if it == &null {
            return
        }

        var key = e as usize as u64
        if self._held != &null {
            var ps = self._loose_parts(unwrap!(it))
            if ps.size() > 0 && (!self._taken.contains(key) || self._heap.contains(key)) {
                self._hold(
                    e->range,
                    key,
                    f"this expression makes a '{self._tu.str(it)}'",
                    ps,
                )
            }

            return
        }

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

    /// # mixin mode

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        if self._held == &null || self._sub != &null || decl_is_imported(n) || n->is_poisoned() {
            return true
        }

        var none: [*Type]
        var *t? = self.sc->types->record(
            NameLookup::representative(n),
            unsafe &none,
        )

        if t == &null || unwrap!(t)->is_dependent() || decl_is_generic(n) {
            return true
        }

        var ps: [MixinPart]
        unwrap!(self._parts)->wrong_bases(unwrap!(t), &ps)
        if ps.size() > 0 {
            self._hold(
                n->name.range,
                n as usize as u64,
                f"class '{decl_name(n, self.sc->ctx)}'",
                ps,
                true,
            )
        }

        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        self._binders(&n->bindings)
        return true
    }

    fn visit_destructuring_decl_stmt(self, n: *DestructuringDeclStmt) -> bool {
        self._binders(&n->bindings)
        return true
    }

    fn visit_try_catch_stmt(self, n: *TryCatchStmt) -> bool {
        for var i: usize = 0; i < n->arms.size(); ++i {
            self._binder(n->arms.get(i)->decl)
        }

        return true
    }

    fn visit_try_catch_expr(self, n: *TryCatchExpr) -> bool {
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            self._binder(n->catch_arms.get(i)->decl)
        }

        return self._branches_value(n)
    }

    fn visit_match_expr(self, n: *MatchExpr) -> bool {
        return self._branches_value(n)
    }

    fn visit_binding_pattern(self, n: *BindingPattern) -> bool {
        self._binder(n->decl)
        return true
    }

    /// A capture by copy of a parameter that refers to the caller's object,
    /// or of a binder that borrows, is an object of its own. Of any other
    /// variable it copies what that variable's declaration already shows.
    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        if self._held == &null || !n->caps_resolved {
            return true
        }

        for var i: usize = 0; i < n->held.size(); ++i {
            var *h    = n->held.get(i)
            var *use? = h->first_use
            if h->via_ptr
                || h->mode == CaptureMode::Ptr
                || h->mode == CaptureMode::ConstPtr
                || use == &null
                || h->decl == &null {
                continue
            }

            var *p? = dyn_cast_if_present<ParamDecl>(h->decl)
            var *v? = dyn_cast_if_present<VariableDecl>(h->decl)
            if (p == &null || p->is_self || param_by_value(p))
                && (v == &null || !v->borrows && !v->place_ref) {
                continue
            }

            var *it? = self._value_type(use->type_)
            if it == &null {
                continue
            }

            var ps = self._loose_parts(unwrap!(it))
            if ps.size() > 0 {
                self._hold(
                    use->range,
                    use as usize as u64,
                    f"this closure keeps a copy of '{decl_name(unwrap!(h->decl), self.sc->ctx)}', a '{self._tu.str(it)}'",
                    ps,
                )
            }
        }

        return true
    }

    /// The value of a `match` or `try` used as an expression, copied out of
    /// the arm that ran.
    priv fn _branches_value(self, e: *Expr) -> bool {
        if self._held != &null {
            self._value(e)
        }

        return true
    }

    priv fn _binders(self, l: *FrozenList<Binding>) {
        for var i: usize = 0; i < l->size(); ++i {
            self._binder(l->get(i)->decl)
        }
    }

    /// `d`, the declaration a binder introduces, which no walk visits as a
    /// variable of its own.
    priv fn _binder(self, d: *Decl?) {
        if self._held != &null && isa_and_present<VariableDecl>(d) {
            self.visit_variable_decl(cast<VariableDecl>(unwrap!(d)))
        }
    }

    priv fn _loose_parts(self, it: *Type) -> [MixinPart] {
        var ps: [MixinPart]
        unwrap!(self._parts)->held_in(it, &ps)
        return ps
    }

    priv fn _hold(self,
                  at:          SourceRange,
                  node:        u64,
                  const what:  string,
                  const parts: [MixinPart],
                  is_class:    bool = false) {
        var h = MixinHeld()
        h.at       = at
        h.node     = node
        h.what     = what.copy()
        h.is_class = is_class
        h.parts    = parts.copy()
        unwrap!(self._held)->push(h)
    }

    /// # taken values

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
        } else if isa<UnsafeExpr>(e) {
            self._take(cast<UnsafeExpr>(unwrap!(e))->operand)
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
            x.id  = DiagID::SC486E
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

        var b = self.sc->diag->report(DiagID::SC486E, at.start, msg.copy())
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

/// The objects that end with the statement around a value: its temporaries, and
/// what its calls and operators copy into a by-value parameter.
class _MadeObjects derives RecursiveASTVisitor<_MadeObjects> {
    priv var _sc: *SemaContext
    priv var _tu: TypeUtil
    /// How many defaults of parameters the walk is in.
    priv var _in: u32 = 0
    /// One of them has a destructor to run.
    pub var drops: bool = false
    /// The types of those an instance decides.
    pub var open: [*Type]

    fn _MadeObjects(self, sc: *SemaContext) {
        self._sc = sc
        self._tu = TypeUtil(sc)
    }

    fn visit_expr(self, e: *Expr) -> bool {
        var to = self._sc->implicit_conv_targets.find(e as usize as u64)
        if to != self._sc->implicit_conv_targets.end() {
            self._made(to->second)
        }

        // a literal's bytes are static, and a function that is only named owns
        // no closure
        if e->value_category == Expr::ValueCategory::RValue
            && !isa<StringLiteralExpr>(e)
            && (isa<CallExpr>(e) || !isa_and_present<FunctionPointerType>(canon_unqual(e->type_))) {
            self._made(e->type_)
        }

        return !self.drops
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(
            callee_decl(n, FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl)),
        )

        for var i: usize = 0; f != &null && i < n->arg_map.size() && i < unwrap!(f)->params.size(); ++i {
            var *p? = unwrap!(f)->params[i]
            if p == &null || p->is_self || p->is_pack {
                continue
            }

            var ai = n->arg_map[i]
            if ai >= 0 && (ai as usize) < n->args.size() {
                var *a  = n->args[ai as usize]
                var *v? = named_call_arg_value(a)
                self._passed(unwrap!(p), if (v != &null) => unwrap!(v) else => a)
            } else if p->has_default {
                self._made(self._tu.as_value(p->type_))
            } else if p->default_val != &null && self._in < 8 {
                // one default may call for another
                self._in += 1
                self.dispatch_expr(p->default_val)
                self._in -= 1
            }
        }

        return !self.drops
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(n->resolved_op)
        if f != &null && unwrap!(f)->params.size() > 0 {
            self._passed(unwrap!(f)->params[unwrap!(f)->params.size() - 1], n->rhs)
        }

        return !self.drops
    }

    /// `a` is given to parameter `p`. A new value is one of visit_expr's.
    priv fn _passed(self, p: *ParamDecl, a: *Expr) {
        if a->is_lvalue()
            && param_is_plain_value(p)
            && !is_cxx_ref_canonical(unwrap!(p->type_)->canonical) {
            self._made(a->type_)
        }
    }

    priv fn _made(self, t: *Type?) {
        var *c? = canon_unqual(t)
        if c == &null {
            return
        }

        if lifecycle_of(self._sc)->drops(c) {
            self.drops = true
            self.stop  = true
        } else if (c->is_dependent() || c->is_instantiation_dependent())
            && lifecycle_of(self._sc)->facts_of_type(c).trivial_dtor == LifecycleTri::Unknown {
            self.open.push(unwrap!(c))
        }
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
