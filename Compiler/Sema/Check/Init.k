/// --- The Kairo Project ---------------------------- Sema/Check/Init.k --- ///
///
/// Check initializer forms against the type being initialized.
///
///   \detail
///     Covers named initializers, AnonInitializerExpr, aggregate init,
///     and default member initializers. Verifies every field is
///     initialized exactly once, that field names exist, and selects the
///     @copy or @move constructor for each element. Missing-field
///     diagnostics name the fields, not the count.
///
///     Checked so far: a default member initializer reads only fields
///     declared before it. A default keeps the type body's scope, so it may
///     name a sibling bare, and it runs as a C++ default member initializer
///     (FieldInitLowering), in declaration order: a field declared at or
///     after the one being initialized is not built yet when it is read.
///     A static field is no part of an object and is never refused. A
///     static's OWN initializer is the reverse case: it runs once, for no
///     object, so it may read other statics and no instance field at all
///     (its thunk is a static member function; there is no `this`).
///
///     A brace initializer (`Foo{...}`, `{...}` against a target) builds an
///     aggregate field by field, which a class that declares a constructor
///     is not: the constructor is the only way to build one. SC088E. A
///     struct is its fields, so braces build one field by field whatever
///     constructors it declares, none of them run (its memberwise
///     constructor, InterfaceEmitter::_memberwise_ctor). A struct that
///     leaves a field unset is built the same way. With an array field
///     whose length is a value parameter, neither is compiled that way yet
///     (SC116E). A field the braces leave
///     out starts from its type's default, so the type needs one: a record's
///     own declaration answers for its fields (SC371E, below), and a field
///     a generic parameter decides is judged here, at the instance the
///     braces build (`Box<bool>{}`).
///
///     A `var x: T` with no initializer is default-constructed, so T must
///     have a default: a number or a pointer (0, null), a nullable, a
///     record with a usable constructor callable on `self` alone, an enum
///     with a variant of value 0 or an `@open` one, an
///     array of any of those (Substitution::why_no_default). `bool` has no
///     zero state to assume. A record without such a constructor (none
///     at all, or one deleted) is never built, and an enum with
///     payloads has no variant to pick.
///     Kairo has no uninitialized variable: a local of such a type that
///     its scope assigns (`x = e`) starts with no object, is built by that
///     assignment, and cannot be used on a path that has not assigned it
///     (MoveCheck, VariableDecl::starts_empty). One nothing assigns starts
///     empty too and is never built (VariableDecl::never_built): only a use
///     of it is an error, and MoveCheck warns at its declaration when
///     nothing names it. A type parameter, or an associated type of one,
///     that no bound gives a constructor taking no arguments has no default
///     either (Substitution::why_param_no_default): a generic body is judged
///     by its bounds, once. Imported C++ types and other dependent ones are
///     left to clang and to instantiation. A default
///     reached only through defaulted arguments is legal but not compiled
///     yet (SC116E, fix-it `= T()`): the defaults are CallLowering's.
///
///     `var x: T = default` is that same declaration with the word written:
///     same value, same storage. It asks for the object there, so a T with
///     no default is SC519E at the word, a local a later assignment would
///     build and a field a constructor sets included.
///
///     A class or struct that declares no constructor holds every field
///     to the same rule at its declaration: a field with no initializer
///     starts from its type's default whether the record is built by the
///     implicit constructor or by braces, so a field whose type has none
///     is SC371E at the record. A `var x: R` of such a record is then not
///     a second error (TypeUtil::fields_checked_at_decl).
///
///   Phase: CHECKS
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_fields,
    decl_is_imported,
    decl_is_instance,
    decl_pattern,
    holds_unset_fields,
    record_keeps_unset,
}
import AST::ExprFacts::callee_expr_decl
import AST::Kind::DeclKind::DeclKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Casting::{
    cast,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AdtRole,
    ClassDecl,
    EnumDecl,
    EvalBlockDecl,
    FFIBlockDecl,
    FieldDecl,
    FunctionDecl,
    ModuleDecl,
    StructDecl,
    TransferKind,
    VariableDecl,
    VisibilityGroupDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    CallExpr,
    NamedInitializerExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Program::TopLevelKind
import AST::Node::Statements::{
    ConditionalStmt,
    DeclStmt,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::SemaContext::SemaContext
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

/// `n` is `R()` of a type and names no constructor.
pub fn init_is_implicit_construction(tu: *TypeUtil, n: *CallExpr) -> bool {
    return !n->is_poisoned()
        && n->type_ != &null
        && n->args.size() == 0
        && n->ctor_decl == &null
        && !is_null_addr(n->callee)
        && !unwrap!(n->type_)->is_dependent()
        && tu->is_type_decl(callee_expr_decl(n->callee))
}

/// The sibling fields one default reads, each refused if it is not built
/// yet (InitCheck's header).
pub class FieldReadScan derives RecursiveASTVisitor<FieldReadScan> {
    pub var  sc:     *SemaContext
    priv var _field: *FieldDecl

    fn FieldReadScan(self, sc: *SemaContext, field: *FieldDecl) {
        self.sc     = sc
        self._field = field
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if n->resolved_decl == &null || !isa_and_present<FieldDecl>(n->resolved_decl) {
            return true
        }

        var *read = cast<FieldDecl>(unwrap!(n->resolved_decl))
        if self._field->is_static() {
            if read->is_static() {
                return true
            }

            var tu    = TypeUtil(self.sc)
            var mine  = tu.decl_name(self._field)
            var other = tu.decl_name(read)
            var b = self.sc->diag->report(
                DiagID::SC177E,
                n->range.start,
                f"the initializer of static field '{mine}' reads instance field '{other}'; a static belongs to no object",
            )

            b.first(n->range)
            b.note(
                read->range.start,
                f"'{other}' is declared here, without 'static'",
            )->child_first(read->range)

            b.emit()
            return true
        }

        if read->is_static() || read->semantic_dc != self._field->semantic_dc {
            return true
        }

        if read->index < self._field->index {
            return true
        }

        var tu    = TypeUtil(self.sc)
        var mine  = tu.decl_name(self._field)
        var other = tu.decl_name(read)
        if read == self._field {
            var b = self.sc->diag->report(
                DiagID::SC178E,
                n->range.start,
                f"the default of '{mine}' reads '{mine}' itself, which it is still building",
            )

            b.first(n->range)
            b.emit()
            return true
        }

        var b = self.sc->diag->report(
            DiagID::SC178E,
            n->range.start,
            f"the default of '{mine}' reads '{other}', which is declared after it",
        )

        b.first(n->range)
        b.note(
            read->range.start,
            f"'{other}' is declared here; defaults run in declaration order, so it is not built yet when '{mine}' is",
        )->child_first(read->range)
        b.emit()
        return true
    }
}

pub class InitCheck derives RecursiveASTVisitor<InitCheck> {
    pub var sc: *SemaContext

    priv var _tu: TypeUtil

    /// Depth of the `eval if` branches a walk is inside: one left unfolded in
    /// a generic body is checked at each instance for the branch it takes,
    /// as its guard (`__builtin_is_default_constructible<T>()`) decides.
    priv var _eval_if: usize = 0

    fn InitCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); i++ {
            var item = *items->get(i)
            match item.kind {
                case TopLevelKind::Decl {
                    var *d = item.as_decl()
                    self._check_scope_decl(d)
                    self.dispatch_decl(d)
                } case TopLevelKind::Stmt {
                    self.dispatch_stmt(item.as_stmt())
                } case TopLevelKind::Expr {
                    self.dispatch_expr(item.as_expr())
                }
            }
        }
    }

    /// A declaration of a file or of a block that groups declarations
    /// (`module`, `pub { }`, `ffi "c" { }`, `eval { }`): a variable there is
    /// a global whichever holds it
    priv fn _check_scope_decl(self, d: *Decl) {
        if !is_null_addr(d) && d->kind == DeclKind::VariableDecl {
            self._check_plain_default(cast<VariableDecl>(d))
        }
    }

    fn visit_module_decl(self, n: *ModuleDecl) -> bool {
        for var i: usize = 0; i < n->dc_decls.size(); ++i {
            self._check_scope_decl(*n->dc_decls.get(i))
        }

        return true
    }

    fn visit_visibility_group_decl(self, n: *VisibilityGroupDecl) -> bool {
        for var i: usize = 0; i < n->members.size(); ++i {
            self._check_scope_decl(*n->members.get(i))
        }

        return true
    }

    fn visit_ffi_block_decl(self, n: *FFIBlockDecl) -> bool {
        for var i: usize = 0; i < n->body.size(); ++i {
            self._check_scope_decl(*n->body.get(i))
        }

        return true
    }

    fn visit_eval_block_decl(self, n: *EvalBlockDecl) -> bool {
        for var i: usize = 0; i < n->body.size(); ++i {
            self._check_scope_decl(*n->body.get(i))
        }

        return true
    }

    /// Once per field: an instance shares its pattern's fields.
    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        if n->default_init.is_valid() {
            self._check_default_field(n)
            return true
        }

        if n->init == &null && n->is_static() && !n->is_poisoned() {
            self._check_static_default(n)
            return true
        }

        if n->init == &null || n->is_poisoned() || unwrap!(n->init)->is_poisoned() {
            return true
        }

        if self._of_instance(n) {
            return true
        }

        var scan = FieldReadScan(self.sc, n)
        scan.dispatch_expr(n->init)
        return true
    }

    /// Statement-scope `var x: T`. Only a DeclStmt's: a loop binder, a
    /// catch binder or a pattern binding is a VariableDecl with no
    /// initializer too, and each of those is bound, not default-built.
    fn visit_decl_stmt(self, n: *DeclStmt) -> bool {
        if !is_null_addr(n->decl) && n->decl->kind == DeclKind::VariableDecl {
            self._check_plain_default(cast<VariableDecl>(n->decl))
        }

        return true
    }

    /// `= default` asks for the value wherever it is written, a declaration
    /// inside a module, an `ffi` block or a `pub { }` group included
    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if n->default_init.is_valid() {
            self._check_default_init(n)
        }

        return true
    }

    /// `var x: T` with nothing after the type; visit_variable_decl has the
    /// one that writes `= default`
    priv fn _check_plain_default(self, v: *VariableDecl) {
        if !v->default_init.is_valid() {
            self._check_default_init(v)
        }
    }

    fn traverse_conditional_stmt(self, n: *ConditionalStmt) -> *ConditionalStmt {
        if is_null_addr(n) || !n->is_eval {
            return RecursiveASTVisitor<InitCheck>::traverse_conditional_stmt(
                self,
                n,
            )
        }

        ++self._eval_if
        var *out = RecursiveASTVisitor<InitCheck>::traverse_conditional_stmt(
            self,
            n,
        )

        --self._eval_if
        return out
    }

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        self._check_fields_have_defaults(n)
        return true
    }

    fn visit_struct_decl(self, n: *StructDecl) -> bool {
        self._check_fields_have_defaults(n)
        return true
    }

    /// `E()` and `Box<E>()`, judged at the call by CallTyping, which may see
    /// an enum `E` before its variants have values: asked again here.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if !init_is_implicit_construction(&self._tu, n) {
            return true
        }

        var *d?  = self._tu.record_decl(n->type_)
        var *rd? = self._user_record(n->type_)
        if d == &null || decl_is_imported(d) || rd != &null && self._tu.declares_ctor(unwrap!(rd)) {
            return true
        }

        Substitution(self.sc).reject_default_call(n, n->type_)
        return true
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        self._check_brace_init(n)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        self._check_brace_init(n)
        return true
    }

    priv fn _check_brace_init(self, e: *Expr) {
        if e->is_poisoned() || e->type_ == &null {
            return
        }

        var *rd? = self._user_record(e->type_)
        if rd == &null {
            self._check_enum_braces(e)
            return
        }

        var *ctor? = self._first_ctor(rd)
        if ctor == &null || isa<StructDecl>(rd) {
            var memberwise = ctor != &null || record_keeps_unset(rd)
            if memberwise && !self._memberwise_compiled(e, rd, ctor != &null) {
                return
            }

            self._check_omitted_fields(e, rd)
            return
        }

        var nm = self._record_name(rd)
        var b = self.sc->diag->report(
            DiagID::SC088E,
            e->range.start,
            f"'{nm}' declares a constructor, so it cannot be built with a brace initializer",
        )

        b.first(e->range)
        if ctor->transfer == TransferKind::NotTransfer {
            b.note(
                ctor->range.start,
                f"'{nm}' constructor declared here; call it instead: '{nm}(...)'",
            )->child_first(ctor->range)
        } else {
            b.note(
                ctor->range.start,
                f"'{nm}' declares a transfer constructor here; give it a constructor to call, or remove this one to build it from braces",
            )->child_first(ctor->range)
        }

        b.emit()
        e->poison()
    }

    /// `E{}` of an enum, which names no variant, is its default: SC088E when
    /// it has none.
    priv fn _check_enum_braces(self, e: *Expr) {
        if isa<NamedInitializerExpr>(e) {
            var *n = cast<NamedInitializerExpr>(e)
            if n->is_dotted || n->variant_decl != &null {
                return
            }
        }

        var *d? = self._tu.record_decl(e->type_)
        if !isa_and_present<EnumDecl>(d) || unwrap!(e->type_)->is_dependent() {
            return
        }

        var why = self._why_no_default(e->type_)
        if why.is_empty() {
            return
        }

        var nm = self._tu.decl_name(d)
        var b = self.sc->diag->report(
            DiagID::SC088E,
            e->range.start,
            f"'{nm}' cannot be built from empty braces, and {why}",
        )

        b.first(e->range, "name a variant")
        b.note(unwrap!(d)->range.start, f"'{nm}' is declared here")->child_first(
            d->range,
        )

        b.emit()
        e->poison()
    }

    /// Braces on `rd`, a struct with a constructor or a field left unset,
    /// compile: they go through its memberwise constructor, which takes an
    /// array field leaf by leaf, so a length that is a value parameter (in
    /// `rd` or in its pattern, which the backend writes the constructor once
    /// for) has no leaf count. SC116E there.
    priv fn _memberwise_compiled(self, e: *Expr, rd: *Decl, has_ctor: bool) -> bool {
        var *pat? = decl_pattern(rd)
        var fs    = decl_fields(pat)
        for var i: usize = 0; i < fs.size(); ++i {
            if !Speller::param_array_field(fs[i]) {
                continue
            }

            var nm   = self._record_name(rd)
            var what = if (has_ctor) => ("declares a constructor") else => "leaves a field unset"
            var b = self.sc->diag->report(
                DiagID::SC116E,
                e->range.start,
                f"braces on '{nm}', which {what} and has an array field sized by a value parameter, are not yet supported",
            )

            b.first(e->range)
            b.note(fs[i]->range.start, "the array field")->child_first(
                fs[i]->range,
            )

            b.emit()
            e->poison()
            return false
        }

        return true
    }

    /// The fields of `rd`, the body that serves `e`'s record type, that
    /// the brace initializer `e` leaves out: each starts from its type's
    /// default, and one whose type has none there is SC371E at the braces
    /// (Substitution::why_omitted_field_has_no_default, which answers
    /// empty for every field `rd`'s own declaration was judged by, and for
    /// a `var` one that may stay unset: MoveCheck follows that to its first
    /// read).
    priv fn _check_omitted_fields(self, e: *Expr, rd: *Decl) {
        var *given = if (isa<NamedInitializerExpr>(e)) => (&cast<NamedInitializerExpr>(
                         e,
                     )->fields)
                     else => &cast<AnonInitializerExpr>(e)->fields
        var left: [*FieldDecl]
        var whys: [string]
        for f in Substitution(self.sc).omitted_fields(e, rd) {
            var why = Substitution(self.sc).why_omitted_field_has_no_default(
                e->type_,
                f,
            )

            if !why.is_empty() {
                left.push(f)
                whys.push(why)
            }
        }

        for var i: usize = 0; i < left.size(); ++i {
            var *f  = left[i]
            var fnm = self.sc->ctx->get_spelling(f->name)
            var b = self.sc->diag->report(
                DiagID::SC371E,
                e->range.start,
                f"this initializer leaves out field '{fnm}' of '{self._tu.str(e->type_)}', which then needs a default, and {whys[i]}",
            )

            b.first(e->range)
            // `{ .f: 1 }`, braces with no type, spells each field with a dot
            var dot  = if (isa<NamedInitializerExpr>(e)) => "" else => "."
            var none = given->is_empty()
            var at = if (none) => (e->range.end.with_offset(-1))
                     else => given->get(given->size() - 1)->range.end
            // several fix-its at one place in empty braces: each is right alone
            // and beside the others, in any order
            var sep = if (left.size() > 1) => ", " else => ""
            b.insert(
                at,
                if (none) => (f"{dot}{fnm}: ...{sep}") else => f", {dot}{fnm}: ...",
                f"give '{fnm}' a value",
            )

            b.note(
                DiagCode(DiagID::SC371N),
                f->range.start,
                f"'{fnm}' is declared here {f->no_value_text()}; give it a value in the braces",
            )->child_first(f->range)
            b.emit()
            e->poison()
        }
    }

    priv fn _check_default_init(self, v: *VariableDecl) {
        // A local that starts empty is built by its first assignment, and a
        // use before that is MoveCheck's error at the use.
        if v->init != &null || v->is_poisoned() || v->type_ == &null || v->starts_empty {
            return
        }

        // `eval x: T = default`: no value is written, which is SC185E
        var spelled = v->default_init.is_valid()
        if spelled && v->is_eval() {
            return
        }

        var *t? = unwrap!(v->type_)->canonical
        if t == &null {
            return
        }

        // A type parameter no bound gives a default is MoveCheck's delayed
        // init where it can be; here it is a declaration that cannot be built
        // later (a static, a `const`, a constructor's local). A branch of an
        // `eval if` is left to the instance it is taken in.
        var nm  = self.sc->ctx->get_spelling(v->name)
        var why = ""
        if self._eval_if == 0 {
            var s = Substitution(self.sc)
            why = if (spelled) => (s.why_param_default_refused(t)) else => s.why_param_no_default(t)
        }

        // a local's fields are delayed init's: one left unset is an error
        // at its first read (MoveCheck), not here
        if why.size() == 0 {
            var s = Substitution(self.sc)
            s.is_global = !holds_unset_fields(v)
            why = if (s.is_global) => (s.why_no_default(t))
                  else => s.why_no_default_leaving_unset(t)
        }

        if why.size() == 0 {
            // Legal, but not compiled: the defaults are CallLowering's thunks,
            // not C++ default arguments, so the emitted `T x;` finds no
            // nullary constructor. The call spelling goes through CallLowering.
            var *rd? = self._user_record(t)
            if rd == &null {
                return
            }

            var *dc? = self._default_ctor(rd)
            if dc == &null || !self._takes_args(dc) {
                return
            }

            var rn  = self._record_name(rd)
            var how = if (spelled) => ("with '= default'") else => "without an initializer"
            var g = self.sc->diag->report(
                DiagID::SC116E,
                v->range.start,
                f"'{nm}' would be built by a constructor whose arguments all default; declaring it {how} is not yet supported",
            )

            g.first(v->name.range)
            if spelled {
                g.fix(v->default_init, f"{rn}()", "call the constructor")
            } else {
                g.insert(v->range.end, f" = {rn}()", "call the constructor")
            }

            g.emit()
            v->poison()
            return
        }

        if spelled {
            self._refuse_default(nm, v->default_init, t, why)
            v->poison()
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC179E,
            v->range.start,
            f"'{nm}' is declared without an initializer, and {why}; Kairo has no uninitialized variables",
        )

        b.first(v->name.range)
        self._note_instance(&b, t)
        b.insert(v->range.end, " = ...", "initialize it")
        b.emit()
        v->poison()
    }

    /// SC519E at `at`, the word `default` of the declaration of `nm`, whose
    /// type `t` has no default. No fix-it: only the program knows the value
    priv fn _refuse_default(self, const nm: string, at: SourceRange, t: *Type?, const why: string) {
        var b = self.sc->diag->report(
            DiagID::SC519E,
            at.start,
            f"'{nm}' cannot start from a default: {why}",
        )

        b.first(at)
        self._note_instance(&b, t)
        b.emit()
    }

    /// An instance is written nowhere: point at the declaration it takes its
    /// body from. A plain record's own text already names it
    priv fn _note_instance(self, b: *DiagBuilder, t: *Type?) {
        var *rec? = self._tu.record_decl(t)
        if decl_is_instance(rec) && self._user_record(t) != &null {
            self.sc->note_no_body(b, rec, self._tu.str(t))
        }
    }

    /// `var f: T = default`: T has a default, whether or not a constructor
    /// sets the field later. An instance's fields are its pattern's
    priv fn _check_default_field(self, f: *FieldDecl) {
        if f->is_poisoned() || self._of_instance(f) {
            return
        }

        var why = Substitution(self.sc).why_default_refused(f)
        if why.is_empty() {
            return
        }

        self._refuse_default(
            self.sc->ctx->get_spelling(f->name),
            f->default_init,
            unwrap!(f->type_)->canonical,
            why,
        )
    }

    priv fn _of_instance(self, f: *FieldDecl) -> bool {
        var *odc?   = f->semantic_dc
        var *owner? = if (odc != &null) => (odc->owner_decl()) else => &null
        return owner != &null && decl_is_instance(owner)
    }

    /// A record that declares no constructor is built by its implicit
    /// default constructor or by braces, and either way a field left
    /// without an initializer starts from its type's default, so the type
    /// needs one (variables.mdx). One error per such field, at the record,
    /// with the field's initializer as the fix: a use of the record is
    /// then no second error (TypeUtil::fields_checked_at_decl).
    priv fn _check_fields_have_defaults(self, rd: *Decl) {
        if rd->is_poisoned() || !self._tu.fields_checked_at_decl(rd) {
            return
        }

        // A struct cannot declare a constructor: its only fix is the initializer.
        var nm  = self._record_name(rd)
        var how = "give it an initializer"
        if isa<ClassDecl>(rd) {
            how = f"give it an initializer, or declare a constructor of '{nm}' that sets it"
        }

        var fs = decl_fields(rd)
        for var i: usize = 0; i < fs.size(); ++i {
            var *f = fs[i]
            // `= default` is judged at the field (_check_default_field)
            if is_null_addr(f) || f->is_poisoned() || f->default_init.is_valid() {
                continue
            }

            var why = Substitution(self.sc).why_field_has_no_default(f)
            if why.is_empty() {
                continue
            }

            // no value to assume: the field stays unset until a local holding
            // the record sets it, and its first read before that is delayed
            // init's error (MoveCheck)
            if Substitution(self.sc).can_leave_unset(unwrap!(f->type_)->canonical) {
                continue
            }

            var fnm = self.sc->ctx->get_spelling(f->name)
            var init = if (self._tu.is_bool(unwrap!(f->type_)->canonical)) => (" = false") else => (" = ...")
            var b = self.sc->diag->report(
                DiagID::SC371E,
                self._record_name_range(rd).start,
                f"'{nm}' declares no constructor, so field '{fnm}' needs a default, and {why}",
            )

            b.first(self._record_name_range(rd))
            b.note(
                DiagCode(DiagID::SC371N),
                f->range.start,
                f"'{fnm}' is declared here without an initializer; {how}",
            )->child_first(f->range)
            b.insert(f->range.end, init, "initialize the field")
            b.emit()
        }
    }

    /// A static field with no initializer is defined as `T R::s{}`
    /// (InterfaceEmitter::_static_def): the same default a `var x: T` gets,
    /// so the same rule. An instance's statics are its pattern's.
    priv fn _check_static_default(self, f: *FieldDecl) {
        if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
            return
        }

        if self._of_instance(f) {
            return
        }

        var why = self._why_no_default(unwrap!(f->type_)->canonical)
        if why.size() == 0 {
            return
        }

        var nm = self.sc->ctx->get_spelling(f->name)
        var b = self.sc->diag->report(
            DiagID::SC179E,
            f->range.start,
            f"static field '{nm}' is declared without an initializer, and {why}; Kairo has no uninitialized variables",
        )

        b.first(f->name.range)
        b.insert(f->range.end, " = ...", "initialize it")
        b.emit()
    }

    /// Empty when `t` has a default value; otherwise the reason, phrased
    /// to follow "and" in _check_default_init's message. Substitution owns
    /// the answer: CtorInitCheck asks the same question of a field.
    priv fn _why_no_default(self, t: *Type?) -> string {
        return Substitution(self.sc).why_no_default(t)
    }

    /// A Kairo class or struct, pattern side (TypeUtil::default_record).
    priv fn _user_record(self, t: *Type?) -> *Decl? {
        return self._tu.default_record(t)
    }

    priv fn _record_name(self, d: *Decl) -> string {
        if isa<ClassDecl>(d) {
            return self.sc->ctx->get_spelling(cast<ClassDecl>(d)->name)
        }

        return self.sc->ctx->get_spelling(cast<StructDecl>(d)->name)
    }

    priv fn _record_name_range(self, d: *Decl) -> SourceRange {
        if isa<ClassDecl>(d) {
            return cast<ClassDecl>(d)->name.range
        }

        return cast<StructDecl>(d)->name.range
    }

    priv fn _methods(self, d: *Decl) -> unsafe *FrozenList<*FunctionDecl> {
        if isa<ClassDecl>(d) {
            return unsafe &cast<ClassDecl>(d)->methods
        }

        return unsafe &cast<StructDecl>(d)->methods
    }

    /// A constructor: named after the record, not an operator, not an ADT
    /// variant's. Transfer constructors (`@copy`/`@move`) included.
    priv fn _is_ctor(self, m: *FunctionDecl?, const nm: string) -> bool {
        if m == &null || m->is_operator {
            return false
        }

        if m->adt_role != AdtRole::None {
            return false
        }

        return self.sc->ctx->get_spelling(m->name) == nm
    }

    /// The constructor a brace initializer is refused for: an ordinary one
    /// first (the note says to call it), else a transfer constructor. A
    /// `@copy` or `@move` alone counts too: C++ makes any
    /// user-declared constructor, a defaulted or deleted transfer included,
    /// a non-aggregate, and EmitIR has no lowering from the braces to it.
    priv fn _first_ctor(self, d: *Decl) -> *FunctionDecl? {
        var        nm                   = self._record_name(d)
        var unsafe *ms                  = self._methods(d)
        var        xfer: *FunctionDecl? = null
        for var i: usize = 0; i < ms->size(); ++i {
            var *m = (*ms)[i]
            if !self._is_ctor(m, nm) {
                continue
            }

            if m->transfer == TransferKind::NotTransfer {
                return m
            }

            if xfer == &null {
                xfer = m
            }
        }

        return xfer
    }

    priv fn _takes_args(self, m: *FunctionDecl) -> bool {
        for var j: usize = 0; j < m->params.size(); ++j {
            if !m->params[j]->is_self {
                return true
            }
        }

        return false
    }

    /// The constructor callable with no arguments (TypeUtil::default_ctor_of).
    priv fn _default_ctor(self, d: *Decl) -> *FunctionDecl? {
        return self._tu.default_ctor_of(d)
    }
}
