/// --- The Kairo Project ------------------------ Sema/Check/BaseInit.k --- ///
///
/// A derived class builds each base exactly once, before anything
/// else, by calling the base's constructor by qualified name:
/// `Animal::Animal(self, legs)` (classes-inheritance.md).
///
///   \detail
///     C++ builds a base before the derived constructor's body runs, and
///     the call becomes the constructor's mem-initializer (EmitIR,
///     _mem_inits). So what Kairo admits is exactly what that form can
///     say:
///
///       - a constructor is called by name only as a base initializer: a
///         statement of its own, among the FIRST statements of a
///         constructor of a class the constructor's record is a direct
///         base of, or a virtual base anywhere above ([class.base.init]/2);
///       - its first argument is `self`, and no other argument names
///         `self` (the object does not exist yet: a mem-initializer reading
///         a member reads it uninitialized);
///       - each base at most once.
///
///     And a base must be built somehow: one whose constructors all take
///     arguments (or whose default constructor is deleted) has to be
///     initialized by EVERY constructor of a class deriving it (an
///     implicit one included, which is then no constructor at all). Left to
///     clang, each was CL001E "constructor for 'Dog' must explicitly
///     initialize the base class 'Animal'" in the generated C++. A base
///     that declares no constructor is the same error when its own implicit
///     one cannot exist (a `const` field with no initializer): nothing can
///     build it from nothing. The class is the one place it is reported: a
///     `var d: D` or `D()` of a class whose base was judged here is no
///     second error (TypeUtil::base_checked_at_decl).
///
///     A transfer constructor that is `= default` copies or moves its bases
///     itself, and one with a body builds them like any other constructor.
///     Imported C++ bases are clang's to judge: their constructors are not
///     visible to this question (TypeUtil::default_record).
///     The visibility of the constructor of no arguments that builds a base
///     left out is AccessCheck's (check_left_out).
///
///     A `return` in an argument would leave the constructor before the
///     base exists (CtorReturnFind).
///
///     SC180E (the call rules), SC181E (a base left uninitialized) and
///     SC174E (the `return`).
///
///   Phase: CHECKS, after InitCheck, before CtorInitCheck (which skips the
///          statements this pass admits: they run before S_pre does).
///          Reads X's callee bindings.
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
    decl_is_imported,
    decl_is_instance,
    decl_name_tok,
    decl_pattern,
}
import AST::Node::Base::{
    Decl,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AdtRole,
    ClassDecl,
    FnBodyKind,
    FunctionDecl,
    ParamDecl,
    TransferKind,
}
import AST::Node::Expressions::{
    CallExpr,
    ClosureExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    ExpressionStmt,
    ReturnStmt,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::Tuning::DERIVES_WALK_DEPTH_MAX

/// A method named after the record it is declared in.
pub fn base_init_is_ctor(f: *FunctionDecl?) -> bool {
    if f == &null || f->is_operator || !f->is_method() || f->adt_role != AdtRole::None {
        return false
    }

    var *dc? = f->semantic_dc
    if dc == &null
        || !dc->is_type_scope()
        || dc->dc_owner == &null
        || !isa_and_present<ClassDecl>(dc->dc_owner) {
        return false
    }

    var *fc? = NameLookup::ctx_of(f)
    var *oc? = NameLookup::ctx_of(dc->dc_owner)
    if fc == &null || oc == &null {
        return false
    }

    return fc->get_spelling(f->name) == oc->get_spelling(
        decl_name_tok(dc->dc_owner),
    )
}

/// The constructor `n` calls BY NAME (`Animal::Animal(self, 4)`), or null.
/// A construction (`Animal(4)`) names the type and carries ctor_decl.
pub fn base_init_ctor_of(n: *CallExpr?) -> *FunctionDecl? {
    if n == &null || n->ctor_decl != &null {
        return &null
    }

    var *ch? = dyn_cast<ChainExpr>(n->callee)
    if ch == &null || ch->steps.size() == 0 {
        return &null
    }

    var *st = ch->steps.get(ch->steps.size() - 1)
    if st->access_kind != ChainExpr::AccessKind::ColonColon {
        return &null
    }

    var *f? = dyn_cast_if_present<FunctionDecl>(st->resolved_decl)
    if !base_init_is_ctor(f) {
        return &null
    }

    return f
}

/// The call when `s` is a statement that is only a constructor called by
/// name, else null.
pub fn base_init_stmt(s: *Stmt) -> *CallExpr? {
    var *es? = dyn_cast<ExpressionStmt>(s)
    if es == &null || is_null_addr(es->expr) {
        return &null
    }

    var *n? = dyn_cast<CallExpr>(es->expr)
    if base_init_ctor_of(n) == &null {
        return &null
    }

    return n
}

/// The record a constructor builds, as its pattern's representative.
pub fn base_init_owner(f: *FunctionDecl) -> *Decl? {
    var *dc? = f->semantic_dc
    return NameLookup::representative(decl_pattern(unwrap!(dc)->dc_owner))
}

/// The constructors of `n` whose own text builds its bases and fields, each as
/// its definition, into `out`: a deleted or virtual one runs nothing, and a
/// defaulted copy or move takes them from its source. True when `n` declares a
/// constructor at all.
pub fn base_init_ctors(n: *ClassDecl, @inout out: [*FunctionDecl]) -> bool {
    var any = false
    for var i: usize = 0; i < n->methods.size(); ++i {
        var *m = n->methods[i]
        if is_null_addr(m) || m->is_poisoned() || !base_init_is_ctor(m) {
            continue
        }

        any = true
        var *def = m
        if !m->has_body() {
            def = unsafe (m->definition() as *FunctionDecl)
        }

        if is_null_addr(def) || def->is_poisoned() {
            continue
        }

        if def->body_kind == FnBodyKind::Delete || def->body_kind == FnBodyKind::Virtual {
            continue
        }

        if def->body_kind == FnBodyKind::Default && def->transfer != TransferKind::NotTransfer {
            continue
        }

        out.push(def)
    }

    return any
}

/// What base_init_owner answers for the constructors of the class the base
/// `t` names, null when it names no record.
pub fn base_init_rep(tu: *TypeUtil, t: *Type?) -> *Decl? {
    if t == &null || t->canonical == &null {
        return &null
    }

    var *rd? = tu->record_decl(canon_unqual(t->canonical))
    if rd == &null {
        return &null
    }

    return NameLookup::representative(decl_pattern(rd))
}

/// Constructor `f` has a leading base initializer for `base` (base_init_owner).
pub fn base_init_builds(f: *FunctionDecl, base: *Decl?) -> bool {
    if f->body_kind != FnBodyKind::Block || f->body_block == &null {
        return false
    }

    var stmts = unwrap!(f->body_block)->body
    for var i: usize = 0; i < stmts.size(); ++i {
        var *n? = base_init_stmt(stmts[i])
        if n == &null {
            break
        }

        if base_init_owner(unwrap!(base_init_ctor_of(n))) == base {
            return true
        }
    }

    return false
}

/// Any `self` under an expression.
pub class BaseInitSelfFind derives RecursiveASTVisitor<BaseInitSelfFind> {
    pub var at:    SourceRange
    pub var found: bool        = false

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(n->resolved_decl)
        if p != &null && p->is_self {
            self.found = true
            self.at    = n->range
            self.stop  = true
        }

        return true
    }
}

/// Every `return` under an expression or a statement that leaves the
/// constructor around it. One in a closure or in a function declared there is
/// that body's own.
pub class CtorReturnFind derives RecursiveASTVisitor<CtorReturnFind> {
    pub var at: [SourceRange]

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        self.at.push(n->range)
        return true
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        return false
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        return n
    }
}

pub class BaseInitCheck derives RecursiveASTVisitor<BaseInitCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The base initializers the constructor being walked admitted; any
    /// other call of a constructor by name is an error (visit_call_expr).
    priv var _ok: [*CallExpr]

    fn BaseInitCheck(self, sc: *SemaContext) {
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

    /// # the class: every base that needs it is built

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        if n->is_poisoned() || decl_is_instance(n) || decl_is_imported(n) {
            return true
        }

        var cname                    = self._tu.decl_name(n)
        var defs:    [*FunctionDecl]
        var any_ctor                 = base_init_ctors(n, &defs)
        for var i: usize = 0; i < defs.size(); ++i {
            var *def = defs[i]
            for var j: usize = 0; j < n->derives_list.size(); ++j {
                var *e = n->derives_list.get(j)
                if is_null_addr(e) || is_null_addr(e->base) {
                    continue
                }

                if base_init_builds(def, base_init_rep(&self._tu, e->base)) {
                    continue
                }

                var why = self._needs_init(e->base)
                if why.size() == 0 {
                    AccessCheck(self.sc).check_left_out(def, e->base, &null)
                    continue
                }

                var bname = self._tu.str(canon_unqual(e->base->canonical))
                var b = self.sc->diag->report(
                    DiagID::SC181E,
                    def->name.range.start,
                    f"constructor of '{cname}' does not initialize its base '{bname}', and {why}",
                )

                b.first(def->name.range, "base not initialized")
                var hint = self._no_ctor_hint(e->base, bname)
                if hint.is_empty() {
                    hint = f"'{bname}' is a base here; call one of its constructors first in the body: '{bname}::{self._leaf(e->base)}(self, ...)'"
                }

                b.note(DiagCode(DiagID::SC181N), e->range.start, hint)->child_first(
                    e->range,
                )

                b.emit()
            }
        }

        if any_ctor {
            return true
        }

        // No constructor at all: the implicit one can only default-build a base.
        for var j: usize = 0; j < n->derives_list.size(); ++j {
            var *e = n->derives_list.get(j)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var why = self._needs_init(e->base, true)
            if why.size() == 0 {
                continue
            }

            var bname = self._tu.str(canon_unqual(e->base->canonical))
            var b = self.sc->diag->report(
                DiagID::SC181E,
                n->name.range.start,
                f"'{cname}' has no constructor, so nothing initializes its base '{bname}', and {why}",
            )

            b.first(n->name.range)
            var hint = self._no_ctor_hint(e->base, bname)
            if hint.is_empty() {
                hint = f"'{bname}' is a base here; declare a constructor whose first statement calls one of its own: '{bname}::{self._leaf(e->base)}(self, ...)'"
            }

            b.note(DiagCode(DiagID::SC181N), e->range.start, hint)->child_first(
                e->range,
            )

            b.emit()
        }

        return true
    }

    /// SC181N's text for a base that declares no constructor, so there is
    /// none for the deriving class to call; "" for any other base.
    priv fn _no_ctor_hint(self, t: *Type?, const bname: string) -> string {
        var *brd? = self._tu.base_checked_at_decl(t)
        if brd == &null || self._tu.declares_ctor(brd) {
            return ""
        }

        return f"'{bname}' is a base here and declares no constructor to call; give it one, or make its implicit one possible"
    }

    /// Why base `t` cannot be built from nothing, "" when it can, or when
    /// it is not this check's to judge (TypeUtil::base_checked_at_decl: a
    /// dependent base is its instance's, an imported one clang's, and one
    /// only forward-declared the by-value check's error). `leave_unset`:
    /// the deriving class declares no constructor, so a field of the base
    /// that may stay unset is the class's own, followed to its first read
    /// (Substitution::why_no_default_leaving_unset).
    priv fn _needs_init(self, t: *Type?, leave_unset: bool = false) -> string {
        var *rd? = self._tu.base_checked_at_decl(t)
        if rd == &null {
            return ""
        }

        var *c?  = canon_unqual(unwrap!(t)->canonical)
        var nm   = self._tu.decl_name(rd)
        var *dc? = self._tu.default_ctor_of(rd)
        if dc != &null {
            if dc->body_kind == FnBodyKind::Delete {
                return f"the default constructor of '{nm}' is deleted"
            }

            return ""
        }

        // No default constructor: only a record that declares constructors
        // lost the implicit one. A declared transfer constructor (even a
        // deleted `@copy`) counts, in Kairo as in C++: `X()` is refused
        // for it (CallTyping), and clang would refuse the derived class.
        var *cd           = cast<ClassDecl>(rd)
        var transfer_only = false
        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if is_null_addr(m) || !base_init_is_ctor(m) {
                continue
            }

            if m->transfer == TransferKind::NotTransfer {
                return f"'{nm}' has no default constructor"
            }

            transfer_only = true
        }

        if transfer_only {
            return f"'{nm}' has no default constructor: declaring its transfer constructor removed the implicit one (declare 'fn {nm}(self) = default' to keep it)"
        }

        // No constructor declared: the implicit one exists only when it can
        // build every base and field of its own (the rule `X()` and a field
        // of type X are judged by).
        if leave_unset {
            return Substitution(self.sc).why_no_default_leaving_unset(c)
        }

        return Substitution(self.sc).why_no_default(c)
    }

    /// The base's own name, the constructor's spelling after `::`.
    priv fn _leaf(self, t: *Type) -> string {
        var *rd? = self._tu.record_decl(canon_unqual(t->canonical))
        if rd == &null {
            return "?"
        }

        return self._tu.decl_name(decl_pattern(rd))
    }

    /// # one constructor: its leading base initializers

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var saved = self._ok
        self._ok = []
        if !n->is_poisoned()
            && base_init_is_ctor(n)
            && n->body_kind == FnBodyKind::Block
            && n->body_block != &null {
            self._lead(n)
        }

        var *r = RecursiveASTVisitor<BaseInitCheck>::traverse_function_decl(
            self,
            n,
        )

        self._ok = saved
        return r
    }

    /// Judge the leading run of constructor-by-name statements of `f` and
    /// admit the good ones into _ok.
    priv fn _lead(self, f: *FunctionDecl) {
        var *owner?         = base_init_owner(f)
        var stmts           = unwrap!(f->body_block)->body
        var done:   [*Decl]
        for var i: usize = 0; i < stmts.size(); ++i {
            var *n? = base_init_stmt(stmts[i])
            if n == &null {
                break
            }

            var *ctor? = base_init_ctor_of(n)
            var *base? = base_init_owner(unwrap!(ctor))
            var bname  = self._tu.decl_name(base)
            var cname  = self._tu.decl_name(owner)
            if n->is_poisoned() {
                self._ok.push(n)
                continue
            }

            if base == owner {
                var b = self.sc->diag->report(
                    DiagID::SC180E,
                    n->range.start,
                    f"a constructor of '{cname}' cannot call another of its own constructors; only a base constructor is called by name",
                )

                b.first(n->range)
                b.note(
                    DiagCode(DiagID::SC180N),
                    f->name.range.start,
                    "this constructor builds the object itself",
                )->child_first(f->name.range)
                b.emit()
                self._ok.push(n)
                continue
            }

            if !self._is_base(owner, base, false, 0) {
                var b = self.sc->diag->report(
                    DiagID::SC180E,
                    n->range.start,
                    f"'{bname}' is not a direct or virtual base of '{cname}'; a constructor initializes only those",
                )

                b.first(n->range)
                b.note(
                    DiagCode(DiagID::SC180N),
                    decl_name_tok(base).range.start,
                    named_declared_here(bname),
                )->child_first(decl_name_tok(base).range)
                b.emit()
                self._ok.push(n)
                continue
            }

            var dup = false
            for var k: usize = 0; k < done.size(); ++k {
                if done[k] == base {
                    dup = true
                    break
                }
            }

            if dup {
                var b = self.sc->diag->report(
                    DiagID::SC180E,
                    n->range.start,
                    f"base '{bname}' is initialized twice",
                )

                b.first(n->range)
                b.remove(stmts[i]->range, "remove the second initialization")
                b.emit()
                self._ok.push(n)
                continue
            }

            done.push(unwrap!(base))
            self._args(n, bname)
            self._no_return(n, bname)
            self._ok.push(n)
        }
    }

    /// The object is argument zero and nowhere else.
    priv fn _args(self, n: *CallExpr, const bname: string) {
        if n->args.size() == 0 {
            return
        }

        var *a0   = n->args[0]
        var *p0?  = dyn_cast<NamedIdentExpr>(a0)
        var self0 = false
        if p0 != &null {
            var *pd? = dyn_cast_if_present<ParamDecl>(p0->resolved_decl)
            self0 = pd != &null && pd->is_self
        }

        if !self0 {
            var b = self.sc->diag->report(
                DiagID::SC180E,
                a0->range.start,
                f"a base initializer builds the base part of 'self'; its first argument must be 'self'",
            )

            b.first(a0->range)
            b.fix(a0->range, "self", "pass 'self'")
            b.note(
                DiagCode(DiagID::SC180N),
                n->range.start,
                f"this initializes base '{bname}'",
            )->child_first(n->callee->range)
            b.emit()
            return
        }

        for var i: usize = 1; i < n->args.size(); ++i {
            var s = BaseInitSelfFind()
            s.dispatch_expr(n->args[i])
            if !s.found {
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC180E,
                s.at.start,
                f"'self' cannot be used in the arguments of the initializer of base '{bname}': the object is built only after its bases",
            )

            b.first(s.at)
            b.note(
                DiagCode(DiagID::SC180N),
                n->range.start,
                "base initializers run before any field is initialized",
            )->child_first(n->callee->range)
            b.emit()
            return
        }
    }

    /// The base is built from its arguments, so none of them may leave the
    /// constructor.
    priv fn _no_return(self, n: *CallExpr, const bname: string) {
        var f = CtorReturnFind()
        for var i: usize = 0; i < n->args.size(); ++i {
            f.dispatch_expr(n->args[i])
        }

        for at in f.at {
            var b = self.sc->diag->report(
                DiagID::SC174E,
                at.start,
                f"a constructor cannot return before its base '{bname}' is built",
            )

            b.first(at)
            b.note(
                n->range.start,
                f"'{bname}' is built here, once its arguments are evaluated; the object exists only after it",
            )->child_first(n->callee->range)
            b.emit()
        }
    }

    /// `base` is a direct base of `d`, or (`virt`) a virtual base above.
    priv fn _is_base(self, d: *Decl?, base: *Decl?, virt: bool, depth: u32) -> bool {
        if d == &null || depth > DERIVES_WALK_DEPTH_MAX || !isa<ClassDecl>(d) {
            return false
        }

        var *cd = cast<ClassDecl>(d)
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) {
                continue
            }

            var *bd? = base_init_rep(&self._tu, e->base)
            if bd == &null {
                continue
            }

            if bd == base && (depth == 0 || e->is_virtual) {
                return true
            }

            if self._is_base(bd, base, true, depth + 1) {
                return true
            }
        }

        return false
    }

    /// A constructor called by name anywhere it is not an admitted base
    /// initializer.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        var *ctor? = base_init_ctor_of(n)
        if ctor == &null {
            return true
        }

        for var i: usize = 0; i < self._ok.size(); ++i {
            if self._ok[i] == n {
                return true
            }
        }

        var bname = self._tu.decl_name(base_init_owner(ctor))
        var b = self.sc->diag->report(
            DiagID::SC180E,
            n->range.start,
            f"a constructor is called by name only to initialize a base, as one of the first statements of a constructor of a derived class",
        )

        b.first(n->range)
        b.note(
            DiagCode(DiagID::SC180N),
            ctor->name.range.start,
            f"to build an object of '{bname}', call the type by name instead",
        )->child_first(ctor->name.range)
        b.emit()
        return true
    }
}
