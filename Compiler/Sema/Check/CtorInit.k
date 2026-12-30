/// --- The Kairo Project ------------------------ Sema/Check/CtorInit.k --- ///
///
/// A const field, and a field whose type has no default, is
/// initialized by its record's constructor before the object is
/// used; and the constructor's body is cut where that happens
/// (FunctionDecl::ci_split).
///
///   \detail
///     classes.md: a `const` member with no initializer at its declaration
///     gets exactly one assignment, in the constructor; one with an
///     initializer gets none. C++ has no assignment to a const member at
///     all: its value must exist at the mem-initializer list, before the
///     first statement runs.
///
///     A field with no initializer whose type has no default (variables.mdx:
///     `bool`, an enum with payloads, a record with no usable default
///     constructor, an array of any of those; Substitution::why_no_default) is
///     the same problem from the other side: C++ cannot build it before the
///     body runs, so the constructor's FIRST whole write (`self.f = e`) is
///     its initializer, exactly as a const field's one write is. Later writes
///     are ordinary assignments. An array field is a third case: an array is
///     not assignable (SC071E), so its one whole write in a constructor is
///     its initialization or an error. ExprTyper leaves that write alone
///     (OperatorTyping::type_assign) and this pass decides it. So the body is
///     read in two parts:
///
///       S_pre    every top-level statement up to and including the frontier:
///                the LAST one that assigns a const or array field, or the
///                first after which a field with no default is assigned on
///                every path, whichever is later. It runs before the object
///                exists, against slots (Compiler/Spec/Codegen.md#emitir).
///       S_post   the rest, in the built object.
///
///     The rules follow from "the object does not exist during S_pre":
///
///       - every const field with no declared initializer, and every field
///         with no default and no initializer, is assigned on every path to
///         the end of S_pre; no const or array field is assigned on a path
///         where it may already be (so never inside a loop); an array field
///         S_pre assigns at all it assigns on every path (C++ could not
///         assign it afterwards);
///       - a field with no default is not written in part (`self.f[i] = e`,
///         `self.f.x = e`) before it is built whole, except that a
///         one-dimensional array field of known length may be built
///         element by element: `self.f[k] = e` with k a constant, every k
///         in 0..N-1 exactly once on every path, outside any loop, before
///         f or `self` is read. Each element is a bit of flow state like a
///         field (CtorFlow::elems); f is assigned once its last element is,
///         and each write that builds an element is marked ci_elem_init
///         (EmitIR builds the element in the slot, in place, so source
///         order holds);
///       - in S_pre, `self` appears only as `self.f = e` or as a read of a
///         field already assigned on every path: no method call, no `self`
///         passed or returned, no `&self.f`, no field S_pre never writes;
///       - no `return` in S_pre (it would leave a half-built object).
///
///     A field whose default its generic instance decides (a type
///     parameter, an associated type, a tuple over one; TypeUtil::
///     default_is_dependent) is read the same way when the constructor
///     allows it, so an instance whose type has no default is still built:
///     a trial that counts such fields as having none and reports nothing
///     decides (_split_ctor_dependent); a constructor it rejects is judged
///     without them. An instance whose type nothing builds is then SC173E
///     for each constructor that leaves such a field to its default
///     (_defer_unset, judged by ExtentInstanceCheck).
///
///     The bases are built before S_pre runs (EmitIR::_split_ctor), so in
///     S_pre a field of a base is an initialized field of the object: it is
///     read and written in place, and has no slot. Such fields are tracked
///     after the record's own (_with_inherited), assigned from the start.
///
///     Any non-const field S_pre assigns, and any top-level local of S_pre
///     that S_post reads, rides across in a slot too. Those are the facts
///     written on the constructor for CtorInitLowering and the emitters:
///     ci_split, ci_index, ci_slots, ci_dense.
///
///     Structural, as ReturnPathCheck is: `if`/`else` intersect, a branch
///     without `else` assigns nothing, a loop body may run zero times, a
///     `return` / `panic` / `break` / `continue` / `-> !` call ends its path.
///
///     Separately, any assignment to a const field that is not `self.f = e`
///     in a constructor of the field's own record is an error wherever it is
///     (classes.md: "cfg.MAX_RETRIES = 5 // compile error"), and so is a whole
///     write of an array field in its constructor that is not the one that
///     initializes it (SC071E, the code ExprTyper deferred).
///
///     Codes: SC001E (placeholder) for every rule but that one; SC116E for
///     the shapes the lowering cannot render yet (a generic constructor,
///     `try` / `finally` / `inline` / `jump!` in S_pre, a static or
///     array-typed local carried across, an array field with a length that
///     is a generic parameter).
///
///   Phase: CHECKS, after InitCheck, before FeatureGateCheck. Reads
///          resolved_decl and expression types (`-> !`).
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

import AST::ASTSupport::FrozenList
import AST::Context::DeclContext::DeclContextKind
import AST::Context::InstantiationRegistry::ExtentLiteral
import AST::DeclFacts::{
    decl_generic_params,
    decl_is_generic,
    decl_is_instance,
}
import AST::Kind::StmtKind::StmtKind
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
}
import AST::Node::CanonicalNodes::{
    canon_has_atomic,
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
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    StructDecl,
    TransferKind,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    ClosureExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements
import AST::Node::Types::FixedArrayType
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::Check::BaseInit::{
    CtorReturnFind,
    base_init_stmt,
}
import Sema::Check::ClassLifecycle::{
    ctor_init_is_ctor,
    ctor_init_is_self,
    ctor_init_self_field,
    ctor_own_field_write,
    lifecycle_of,
}
import Sema::Check::ConstEval::ConstEval
import Sema::Resolve::AccessCheck::AccessCheck
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind
import std

/// An array-typed field: assigned once, by its initialization.
pub fn ctor_init_is_array(f: *FieldDecl?) -> bool {
    if f == &null || f->type_ == &null {
        return false
    }

    var *c? = canon_unqual(unwrap!(f->type_)->canonical)
    return c != &null && c->kind == TypeKind::FixedArrayType
}

/// A field written once, by its initialization: const, or an array.
pub fn ctor_init_is_once(f: *FieldDecl?) -> bool {
    return f != &null && (f->is_const() || ctor_init_is_array(f))
}

/// `self.f[k]` exactly (one subscript straight on `self.f`), else null:
/// the target of an element write that may build an array field.
pub fn ctor_init_elem_target(e: *Expr) -> *SubscriptExpr? {
    var *sub? = dyn_cast<SubscriptExpr>(e)
    if sub == &null || is_null_addr(sub->index) || sub->resolved_op != &null {
        return &null
    }

    if !ctor_init_is_array(ctor_init_self_field(sub->base)) {
        return &null
    }

    return sub
}

/// The field a write of PART of it is rooted at: `self.f[i]`, `self.f.x`,
/// `self.f[i].y`. Null for the whole `self.f`, and for anything not rooted
/// at a field of `self`.
pub fn ctor_init_part_root(e: *Expr) -> *FieldDecl? {
    var *x     = e
    var deeper = false
    while !is_null_addr(x) {
        var *sub? = dyn_cast<SubscriptExpr>(x)
        if sub != &null {
            x      = sub->base
            deeper = true
            continue
        }

        var *c? = dyn_cast<ChainExpr>(x)
        if c == &null {
            return &null
        }

        if ctor_init_is_self(c->base) {
            if c->steps.size() == 0 || c->steps.size() == 1 && !deeper {
                return &null
            }

            var *st = c->steps.get(0)
            if st->resolved_decl == &null || !isa_and_present<FieldDecl>(st->resolved_decl) {
                return &null
            }

            var *f = cast<FieldDecl>(unwrap!(st->resolved_decl))
            if f->is_static() {
                return &null
            }

            return f
        }

        x      = unwrap!(c->base)
        deeper = true
    }

    return &null
}

/// Is any field written once (a const or an array, ctor_init_is_once)
/// assigned whole anywhere under a statement? The frontier search.
pub class CtorConstWriteFind derives RecursiveASTVisitor<CtorConstWriteFind> {
    pub var found: bool = false

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        var *f? = ctor_init_self_field(n->lhs)
        if ctor_init_is_once(f) {
            self.found = true
            self.stop  = true
        }

        return true
    }
}

/// The first write of part of field `field` under a statement
/// (ctor_init_part_root), for the note on a field never built whole.
pub class CtorPartWriteFind derives RecursiveASTVisitor<CtorPartWriteFind> {
    pub var field: *FieldDecl? = null
    pub var at:    SourceRange
    pub var found: bool        = false

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if ctor_init_part_root(n->lhs) == self.field {
            self.found = true
            self.at    = n->range
            self.stop  = true
        }

        return true
    }
}

/// Every field written as `self.f = ...` under a statement, and where first;
/// and each of `elems` written as `self.f[k] = ...` (built element by
/// element, CtorInitCheck::_elem_ok).
pub class CtorFieldWriteFind derives RecursiveASTVisitor<CtorFieldWriteFind> {
    pub var fields: [*FieldDecl]
    pub var at:     [SourceRange]
    pub var elems:  [*FieldDecl]

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        var *f? = ctor_init_self_field(n->lhs)
        if f == &null && n->op_token.kind == TokenKind::OpEqual {
            var *sub? = ctor_init_elem_target(n->lhs)
            if sub != &null {
                var *ef? = ctor_init_self_field(sub->base)
                for var i: usize = 0; i < self.elems.size(); ++i {
                    if self.elems[i] == ef {
                        f = ef
                        break
                    }
                }
            }
        }

        if f == &null {
            return true
        }

        for var i: usize = 0; i < self.fields.size(); ++i {
            if self.fields[i] == f {
                return true
            }
        }

        self.fields.push(f)
        self.at.push(n->range)
        return true
    }
}

/// Every field of a base named `self.f...` under a statement, through the
/// constructor's own `self` (`self_decl`): a local class's methods have
/// another one. `own` is the record's own fields.
pub class CtorInheritedFind derives RecursiveASTVisitor<CtorInheritedFind> {
    pub var self_decl: *Decl?                 = null
    pub var own:       FrozenList<*FieldDecl>
    pub var fields:    [*FieldDecl]

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var *b? = dyn_cast_if_present<NamedIdentExpr>(n->base)
        if b == &null || b->resolved_decl != self.self_decl || n->steps.size() == 0 {
            return true
        }

        var *d? = n->steps.get(0)->resolved_decl
        if d == &null || !isa<FieldDecl>(d) || cast<FieldDecl>(d)->is_static() {
            return true
        }

        var *f = cast<FieldDecl>(d)
        for var i: usize = 0; i < self.own.size(); ++i {
            if self.own[i] == f {
                return true
            }
        }

        for var i: usize = 0; i < self.fields.size(); ++i {
            if self.fields[i] == f {
                return true
            }
        }

        self.fields.push(f)
        return true
    }
}

/// Every decl a name under a statement resolves to: what S_post reads.
pub class CtorNameFind derives RecursiveASTVisitor<CtorNameFind> {
    pub var decls: [*Decl]

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if n->resolved_decl != &null {
            self.decls.push(unwrap!(n->resolved_decl))
        }

        return true
    }
}

/// Any `self` at all under a closure: inside S_pre a closure may outlive
/// the slots it would read, so it gets no `self`.
pub class CtorSelfFind derives RecursiveASTVisitor<CtorSelfFind> {
    pub var at:    SourceRange
    pub var found: bool        = false

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if ctor_init_is_self(n) {
            self.found = true
            self.at    = n->range
            self.stop  = true
        }

        return true
    }
}

/// Whether a field (or an element) is assigned on the paths that
/// reach a point: on none, on some, on every one. One value, so
/// "definitely but not maybe" has no encoding.
pub enum FieldInit derives u8 {
    No = 0, ///< on no path.
    Maybe,  ///< on some path, not every one.
    Yes,    ///< on every path.
}

/// Where two paths join: assigned where both assigned it, maybe-assigned
/// where either may have.
fn field_init_meet(a: FieldInit, b: FieldInit) -> FieldInit {
    if a == FieldInit::Yes && b == FieldInit::Yes {
        return FieldInit::Yes
    }

    if a == FieldInit::No && b == FieldInit::No {
        return FieldInit::No
    }

    return FieldInit::Maybe
}

/// Per field of the record (index = the field's position in the record's
/// field list). `dead`: no path reaches here, so the state is every field
/// assigned (the identity of the meet).
pub struct CtorFlow {
    pub var fields: [FieldInit]
    pub var dead:   bool        = false
    /// The same per element of each array field built element by element,
    /// field i's elements at CtorInitCheck::_ebase[i].
    pub var elems: [FieldInit]
}

extend CtorFlow {
    /// A duplicate: every field copied.
    pub fn copy(const self) -> Self {
        var out = CtorFlow()
        out.fields = self.fields.copy()
        out.dead   = self.dead
        out.elems  = self.elems.copy()
        return out
    }
}

/// One thing the expression scan saw `self` do, in evaluation order.
pub enum CtorEventKind derives u8 {
    Write = 0,     ///< `self.f = e`, after e's own events.
    CompoundWrite, ///< `self.f op= e`: a read, then a write.
    Read,          ///< `self.f` / `self.f.<more>`.
    SelfUse,       ///< `self` as a whole: a call, an argument, `&self.f`.
    PartWrite,     ///< `self.f[i] = e` / `self.f.x = e`: f must exist already.
    ElemWrite,     ///< `self.f[k] = e`, f an array field: may build element k.
}

pub struct CtorEvent {
    pub var kind:  CtorEventKind = CtorEventKind::Read
    pub var field: *FieldDecl?   = null
    pub var at:    SourceRange
    /// ElemWrite, Write: the write itself (for ElemWrite its subscript is
    /// the index).
    pub var node: *AssignOperatorExpr? = null
}

/// The expression-level half of the walk: every `self` under an expression
/// (or a statement the walk does not take apart) as an event, in
/// evaluation order: the right side of an assignment before its target.
/// It records and never judges: CtorInitCheck replays the events against
/// the flow state, so this class needs nothing from that one.
pub class CtorExprScan derives RecursiveASTVisitor<CtorExprScan> {
    pub var events: [CtorEvent]

    priv fn _push(self,
                  k:    CtorEventKind,
                  f:    *FieldDecl?,
                  at:   SourceRange,
                  node: *AssignOperatorExpr? = null) {
        var e = CtorEvent{}
        e.kind  = k
        e.field = f
        e.at    = at
        e.node  = node
        self.events.push(e)
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        var *f? = ctor_init_self_field(n->lhs)
        if f == &null {
            var *pf? = ctor_init_part_root(n->lhs)
            if pf == &null {
                return true
            }

            if !is_null_addr(n->rhs) {
                self.dispatch_expr(n->rhs)
            }

            self._scan_part(n->lhs)
            if n->op_token.kind == TokenKind::OpEqual && ctor_init_elem_target(n->lhs) != &null {
                self._push(CtorEventKind::ElemWrite, pf, n->range, n)
                return false
            }

            self._push(CtorEventKind::PartWrite, pf, n->range)
            return false
        }

        if !is_null_addr(n->rhs) {
            self.dispatch_expr(n->rhs)
        }

        var k = if (n->op_token.kind == TokenKind::OpEqual) => (CtorEventKind::Write)
                else => CtorEventKind::CompoundWrite
        self._push(k, f, n->range, n)
        return false
    }

    /// The operands of a part write's target other than its root `self.f`:
    /// the subscripts, and any base that is not `self`.
    priv fn _scan_part(self, e: *Expr) {
        var *x = e
        while !is_null_addr(x) {
            var *sub? = dyn_cast<SubscriptExpr>(x)
            if sub != &null {
                if !is_null_addr(sub->index) {
                    self.dispatch_expr(sub->index)
                }

                x = sub->base
                continue
            }

            var *c? = dyn_cast<ChainExpr>(x)
            if c == &null || ctor_init_is_self(c->base) {
                return
            }

            x = unwrap!(c->base)
        }
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if !ctor_init_is_self(n->base) {
            return true
        }

        var f: *FieldDecl? = null
        if n->steps.size() > 0 {
            var *st = n->steps.get(0)
            if st->resolved_decl != &null
                && isa_and_present<FieldDecl>(st->resolved_decl)
                && !cast<FieldDecl>(unwrap!(st->resolved_decl))->is_static() {
                f = cast<FieldDecl>(unwrap!(st->resolved_decl))
            }
        }

        if f == &null {
            self._push(CtorEventKind::SelfUse, &null, n->range)
            return false
        }

        self._push(CtorEventKind::Read, f, n->range)
        return false
    }

    /// Bare `self`, and a field named bare: a read like `self.f` (the check
    /// ignores a field of another record).
    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if ctor_init_is_self(n) {
            self._push(CtorEventKind::SelfUse, &null, n->range)
            return true
        }

        var *d? = n->resolved_decl
        if d != &null && isa<FieldDecl>(d) && !cast<FieldDecl>(d)->is_static() {
            self._push(CtorEventKind::Read, cast<FieldDecl>(d), n->range)
        }

        return true
    }

    /// `&self.f`: the slot's address, which dies with S_pre.
    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->op_token.kind == TokenKind::OpAmp && ctor_init_self_field(n->operand) != &null {
            self._push(CtorEventKind::SelfUse, &null, n->range)
            return false
        }

        return true
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        var f = CtorSelfFind()
        if n->body_block != &null {
            f.dispatch_stmt(n->body_block)
        }

        if n->body_expr != &null {
            f.dispatch_expr(n->body_expr)
        }

        if f.found {
            self._push(CtorEventKind::SelfUse, &null, f.at)
        }

        return false
    }
}

pub class CtorInitCheck derives RecursiveASTVisitor<CtorInitCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil

    // The constructor under analysis (one at a time).
    priv var _owner: *Decl?         = null
    priv var _ctor:  *FunctionDecl? = null
    /// The record's own fields, then the fields of its bases the body
    /// names through `self` (_with_inherited); _own counts the first part.
    priv var _fields:   FrozenList<*FieldDecl>
    priv var _own:      usize                  = 0
    priv var _st:       CtorFlow
    priv var _loops:    u32                    = 0
    priv var _failed:   bool                   = false
    priv var _frontier: SourceRange
    priv var _written:  [*FieldDecl]                   ///< every field S_pre writes.
    priv var _first_at: [SourceRange]                  ///< parallel: its first write.
    /// Per field, where it was first assigned on the path being walked
    /// (valid while maybe[i]); the note on a second assignment.
    priv var _assigned_at: [SourceRange]
    /// The walk that finds the frontier runs before the one that judges
    /// S_pre: it reports nothing and approves nothing.
    priv var _quiet: bool = false
    /// The fields _split_ctor_dependent's trial treats as having no default.
    priv var _dependent: [*FieldDecl]
    /// Only const fields drive the frontier: the diagnostics keep saying
    /// "const field", as they did before any other field could.
    priv var _const_only: bool = true
    /// Every whole write of an array field the walk decided: one that
    /// initializes it, or one it already reported. Any other one in a
    /// constructor is SC071E (visit_assign_operator_expr). Ranges, not
    /// nodes: an instance's constructor is a copy of its pattern's.
    priv var _approved: [SourceRange]
    /// The array fields whose write the walk reported, so the end of the
    /// walk does not report the same field's paths again.
    priv var _erred: [*FieldDecl]
    /// Per field (by index): where its elements start in CtorFlow::elems, or
    /// usize(-1) for a field not built element by element (_elem_ok); its
    /// element count; and per element, where it was first built on the path
    /// being walked (the note on a second write).
    priv var _ebase: [usize]
    priv var _elen:  [usize]
    priv var _eat:   [SourceRange]
    priv var _ce:    ConstEval

    // The function being traversed, for the stray-assignment rule.
    priv var _fn: *FunctionDecl? = null

    fn CtorInitCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
        self._ce = ConstEval(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// # traversal: records, and the function each assignment sits in

    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        self._record(n, n->fields, n->methods)
        return true
    }

    fn visit_struct_decl(self, n: *StructDecl) -> bool {
        self._record(n, n->fields, n->methods)
        return true
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var *saved? = self._fn
        self._fn = n
        var *r = RecursiveASTVisitor<CtorInitCheck>::traverse_function_decl(
            self,
            n,
        )

        self._fn = saved
        return r
    }

    /// The stray-assignment rule (file header). `self.f = e` in a
    /// constructor of f's record is the analysis's business, not this one's.
    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        self._array_write(n)
        self._field_assign(n)
        var *c? = dyn_cast<ChainExpr>(n->lhs)
        if c == &null || c->steps.size() == 0 {
            return true
        }

        var *st = c->steps.get(c->steps.size() - 1)
        if st->resolved_decl == &null || !isa_and_present<FieldDecl>(st->resolved_decl) {
            return true
        }

        var *f = cast<FieldDecl>(unwrap!(st->resolved_decl))
        if f->is_static() || !f->is_const() {
            return true
        }

        if ctor_own_field_write(self.sc, self._fn, n->lhs) == f {
            return true
        }

        var nm = self.sc->ctx->get_spelling(f->name)
        var b = self.sc->diag->report(
            DiagID::SC171E,
            n->range.start,
            f"cannot assign to const field '{nm}'",
        )

        b.first(n->range)
        b.note(
            f->range.start,
            f"'{nm}' is const: only a constructor of its own record initializes it, once",
        )->child_first(f->name.range)
        b.emit()
        return true
    }

    /// The whole write of an array field ExprTyper let through in a
    /// constructor of the field's record (OperatorTyping::type_assign): an
    /// initialization the walk approved, or an assignment, which an array
    /// does not have.
    priv fn _array_write(self, n: *AssignOperatorExpr) {
        if n->op_token.kind != TokenKind::OpEqual {
            return
        }

        var *f? = ctor_own_field_write(self.sc, self._fn, n->lhs)
        if !ctor_init_is_array(f) {
            return
        }

        for var i: usize = 0; i < self._approved.size(); ++i {
            if self._approved[i] == n->range {
                return
            }
        }

        var nm = self.sc->ctx->get_spelling(unwrap!(f)->name)
        var b = self.sc->diag->report(
            DiagID::SC071E,
            n->range.start,
            "an array is not assignable; assign its elements, or go through a slice",
        )

        b.first(n->range)
        b.note(
            unwrap!(f)->range.start,
            f"only the constructor's first whole write of '{nm}', before the object is used, initializes it",
        )->child_first(f->name.range)
        b.emit()
    }

    /// `self.f = e` in a constructor of f's record that does not build f
    /// (not ci_init: after f exists, or in a constructor that is not
    /// split) assigns it. ClassLifecycle leaves these writes here, since
    /// only this pass knows which one builds; a const or array field has
    /// its own rules above. A poisoned right side is MoveCheck's SC182E
    /// (an lvalue that cannot be copied), which already covers the write.
    priv fn _field_assign(self, n: *AssignOperatorExpr) {
        if n->ci_init || n->op_token.kind != TokenKind::OpEqual || n->rhs->is_poisoned() {
            return
        }

        var *f? = ctor_own_field_write(self.sc, self._fn, n->lhs)
        if f == &null || unwrap!(f)->is_const() || ctor_init_is_array(f) {
            return
        }

        lifecycle_of(self.sc)->refuse_assign(n)
    }

    /// # one record

    priv fn _record(self,
                    d:       *Decl,
                    fields:  FrozenList<*FieldDecl>,
                    methods: FrozenList<*FunctionDecl>) {
        if d->is_poisoned() || decl_is_instance(d) {
            return
        }

        var index: u32 = 0
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) || m->is_poisoned() || !ctor_init_is_ctor(self.sc, m) {
                continue
            }

            var *def = m
            if !m->has_body() {
                def = unsafe (m->definition() as *FunctionDecl)
            }

            if is_null_addr(def) || def->is_poisoned() {
                continue
            }

            var split = self._split_ctor_dependent(d, fields, def, index)
                || self._split_ctor(d, fields, def, index)
            self._defer_unset(d, fields, def)
            self._judge_left_out(fields, def)
            if split {
                index += 1
                // The in-class declaration carries the facts too: the class
                // definition is written from it (InterfaceEmitter).
                if def != m {
                    m->ci_split = def->ci_split
                    m->ci_index = def->ci_index
                    m->ci_slots = def->ci_slots
                    m->ci_dense = def->ci_dense
                }
            }
        }
    }

    /// A field whose default the instance decides (TypeUtil::
    /// default_is_dependent) is initialized by the constructor's first
    /// whole write, as one with no default is, when the constructor meets
    /// every rule for that on its own: then each instance builds the field
    /// from that value, so one with no default is built at all. A constructor
    /// that does not (a branch leaves the field to its default, a method call
    /// comes first) is judged without such fields, and its instances are
    /// value-initialized as before. The trial reports nothing and leaves no
    /// trace when it fails; true when it split the constructor.
    priv fn _split_ctor_dependent(self,
                                  owner:  *Decl,
                                  fields: FrozenList<*FieldDecl>,
                                  f:      *FunctionDecl,
                                  index:  u32) -> bool {
        self._dependent.clear()
        if f->body_kind != FnBodyKind::Block || f->body_block == &null {
            return false
        }

        // A record declared in a function body is emitted at namespace
        // scope, where a split constructor of a generic one is not spelled
        // as a constructor: left as it is.
        var *dc? = owner->semantic_dc
        if dc != &null
            && (dc->is_function()
                || dc->dc_kind == DeclContextKind::Block
                || dc->dc_kind == DeclContextKind::Lambda) {
            return false
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd)
                || fd->is_static()
                || fd->is_const()
                || fd->is_anonymous_union
                || fd->init != &null
                || fd->type_ == &null
                || unwrap!(fd->type_)->canonical == &null {
                continue
            }

            if self._tu.default_is_dependent(unwrap!(fd->type_)->canonical) {
                self._dependent.push(fd)
            }
        }

        if self._dependent.size() == 0 {
            return false
        }

        // The trial reports into a sink of its own, which is dropped.
        var approved = self._approved.size()
        var *sink    = @create BufferedDiagSink()
        var *real    = self.sc->diag
        self.sc->diag = sink
        var split = self._split_ctor(owner, fields, f, index)
        self.sc->diag = real

        var clean = split && !self._failed && sink->size() == 0
        sink->discard()
        @destroy sink
        self._dependent.clear()
        if !clean {
            self._approved.truncate(approved)
            f->ci_split = 0
        }

        return clean
    }

    /// A field whose default the instance decides, which constructor `f`
    /// does not build (no dense slot), is value-initialized: recorded under
    /// its generic for ExtentInstanceCheck. Not for a defaulted or generic
    /// constructor, which an instance compiles only where it is called.
    priv fn _defer_unset(self, owner: *Decl, fields: FrozenList<*FieldDecl>, f: *FunctionDecl) {
        var *reg? = self.sc->instances
        if reg == &null
            || !decl_is_generic(owner)
            || f->body_kind == FnBodyKind::Delete
            || f->body_kind == FnBodyKind::Default
            || decl_generic_params(f).size() > 0 {
            return
        }

        var writes = CtorFieldWriteFind()
        if f->body_block != &null {
            writes.dispatch_stmt(f->body_block)
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd)
                || fd->is_static()
                || fd->is_const()
                || fd->is_anonymous_union
                || fd->init != &null
                || fd->type_ == &null
                || unwrap!(fd->type_)->canonical == &null
                || !self._tu.default_is_dependent(unwrap!(fd->type_)->canonical) {
                continue
            }

            if self._builds(f, fd) {
                continue
            }

            var x = ExtentLiteral()
            x.owner = NameLookup::representative(owner)
            x.type_       = unwrap!(fd->type_)->canonical
            x.at          = f->name.range
            x.unset_field = fd
            x.unset_ctor  = f
            for var j: usize = 0; j < writes.fields.size(); ++j {
                if writes.fields[j] == fd {
                    x.unset_written = true
                }
            }

            unwrap!(reg)->add_extent_literal(x)
        }
    }

    /// Constructor `f` builds field `fd` from the value it assigns, on every
    /// path
    priv fn _builds(self, f: *FunctionDecl, fd: *FieldDecl) -> bool {
        if f->ci_split == 0 {
            return false
        }

        for var j: usize = 0; j < f->ci_slots.size(); ++j {
            if f->ci_slots[j] == fd && f->ci_dense[j] {
                return true
            }
        }

        return false
    }

    /// A field that constructor `f` does not build is built before the body,
    /// by a constructor of no arguments that nothing names: AccessCheck
    /// judges it, once a constructor. A defaulted transfer builds each field
    /// from the other object's
    priv fn _judge_left_out(self, fields: FrozenList<*FieldDecl>, f: *FunctionDecl) {
        if self._failed
            || f->body_kind == FnBodyKind::Delete
            || f->body_kind == FnBodyKind::Default && f->transfer != TransferKind::NotTransfer {
            return
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if is_null_addr(fd)
                || fd->is_const()
                || !Substitution(self.sc).built_from_nothing(fd)
                || self._builds(f, fd) {
                continue
            }

            if AccessCheck(self.sc).check_left_out(f, fd->type_, fd) {
                return
            }
        }
    }

    /// Analyze one constructor body; true when it was split (facts written).
    priv fn _split_ctor(self,
                        owner: *Decl,
                        own:   FrozenList<*FieldDecl>,
                        f:     *FunctionDecl,
                        index: u32) -> bool {
        // The bases are built before S_pre runs (EmitIR::_split_ctor): a
        // base's field is read and written in place there.
        var fields = self._with_inherited(own, f)
        self._owner  = owner
        self._ctor   = f
        self._fields = fields
        self._own    = own.size()
        self._failed = false
        self._loops  = 0
        self._erred.clear()

        var cname = self._tu.decl_name(owner)
        var at    = f->name.range
        self._const_only = true

        if f->body_kind == FnBodyKind::Delete {
            return false
        }

        if f->body_kind == FnBodyKind::Default {
            // A defaulted transfer constructor copies or moves every field,
            // which builds each one: nothing is left to initialize.
            if f->transfer != TransferKind::NotTransfer {
                return false
            }

            for var i: usize = 0; i < fields.size(); ++i {
                var *fd = fields[i]
                if !self._required(fd) {
                    continue
                }

                var nm = self.sc->ctx->get_spelling(fd->name)
                if fd->is_const() {
                    var b = self.sc->diag->report(
                        DiagID::SC173E,
                        at.start,
                        f"a defaulted constructor of '{cname}' cannot initialize const field '{nm}'",
                    )

                    b.first(at)
                    b.note(
                        fd->range.start,
                        f"'{nm}' is declared here {fd->no_value_text()}; give it one, or write the constructor",
                    )->child_first(fd->name.range)
                    b.emit()
                } else {
                    var why = self._why(fd)
                    var b = self.sc->diag->report(
                        DiagID::SC173E,
                        at.start,
                        f"a defaulted constructor of '{cname}' cannot initialize field '{nm}', and {why}",
                    )

                    b.first(at)
                    b.note(
                        fd->range.start,
                        f"'{nm}' is declared here {fd->no_value_text()}; give it one, or write the constructor",
                    )->child_first(fd->name.range)
                    b.emit()
                }
            }

            return false
        }

        if f->body_kind != FnBodyKind::Block || f->body_block == &null {
            if self._has_required(fields) {
                self._gate(
                    at,
                    "a constructor with an expression body on a record with a field it must initialize",
                )
            }

            return false
        }

        var stmts = unwrap!(f->body_block)->body
        self._elem_layout(fields)

        // The frontier: the last statement assigning a field written once
        // (const or array); and, for each field with no default written
        // more often, the first statement after which it is assigned on
        // every path (a quiet walk), or failing that its last write, so the
        // walk below reports the path that misses it.
        var frontier = usize::MAX
        for var i: usize = 0; i < stmts.size(); ++i {
            var w = CtorConstWriteFind()
            w.dispatch_stmt(stmts[i])
            if w.found {
                frontier = i
            }
        }

        for var i: usize = 0; i < stmts.size(); ++i {
            var wf0 = CtorFieldWriteFind()
            wf0.dispatch_stmt(stmts[i])
            for var j: usize = 0; j < wf0.fields.size(); ++j {
                var *wfj = wf0.fields[j]
                if !wfj->is_const() && ctor_init_is_array(wfj) {
                    self._const_only = false
                }
            }
        }

        for var i: usize = 0; i < fields.size(); ++i {
            if self._required(fields[i]) && !fields[i]->is_const() {
                self._const_only = false
            }
        }

        var settle = self._settle(fields, stmts)
        for var i: usize = 0; i < fields.size(); ++i {
            if settle[i] == usize::MAX {
                continue
            }

            if frontier == usize::MAX || settle[i] > frontier {
                frontier = settle[i]
            }
        }

        if frontier == usize::MAX {
            for var i: usize = 0; i < fields.size(); ++i {
                var *fd = fields[i]
                if !self._required(fd) {
                    continue
                }

                self._missing(fd, cname, at, stmts)
            }

            return false
        }

        if decl_generic_params(f).size() > 0 {
            self._gate(
                at,
                self._t(
                    "a generic constructor that initializes a const field",
                    "a generic constructor that initializes a field in place",
                ),
            )

            return false
        }

        self._frontier = stmts[frontier]->range

        // What S_pre writes, anywhere: the slot set, and which reads of a
        // not-yet-assigned field are "later" rather than "never".
        var wf = CtorFieldWriteFind()
        wf.elems = self._elem_fields()
        for var i: usize = 0; i <= frontier; ++i {
            wf.dispatch_stmt(stmts[i])
        }

        self._written  = wf.fields
        self._first_at = wf.at

        // The walk.
        self._reset_flow(fields.size())
        for var i: usize = 0; i <= frontier; ++i {
            self._stmt(stmts[i])
        }

        if !self._st.dead {
            for var i: usize = 0; i < fields.size(); ++i {
                var *fd = fields[i]
                if self._st.fields[i] == FieldInit::Yes {
                    continue
                }

                // A field whose write the walk reported already: one error.
                if self._required(fd) && !fd->is_const() && self._has_erred(fd) {
                    continue
                }

                var nm = self.sc->ctx->get_spelling(fd->name)
                if self._required(fd) && fd->is_const() {
                    var b = self.sc->diag->report(
                        DiagID::SC173E,
                        at.start,
                        f"const field '{nm}' is not initialized on every path through the constructor of '{cname}'",
                    )

                    b.first(at)
                    b.note(
                        fd->range.start,
                        f"'{nm}' is declared here; assign it on every branch (an 'if' needs its 'else'), or give it an initializer",
                    )->child_first(fd->name.range)
                    b.emit()
                    self._failed = true
                } else if self._required(fd) && !self._is_written(fd) {
                    self._missing(fd, cname, at, stmts)
                    self._failed = true
                } else if self._required(fd) && self._elems_begun(i) {
                    var why = self._why(fd)
                    var n   = self._elen[i]
                    var b = self.sc->diag->report(
                        DiagID::SC173E,
                        at.start,
                        f"array field '{nm}' is built element by element, but {self._missing_elems(i)} not initialized on every path through the constructor of '{cname}', and {why}",
                    )

                    b.first(at)
                    b.note(
                        fd->range.start,
                        f"'{nm}' has {n} elements; write each one once ('self.{nm}[k] = ...' for every k from 0 to {n - 1}) on every path, or assign it whole",
                    )->child_first(fd->name.range)
                    b.emit()
                    self._failed = true
                } else if self._required(fd) {
                    var why = self._why(fd)
                    var b = self.sc->diag->report(
                        DiagID::SC173E,
                        at.start,
                        f"field '{nm}' is not initialized on every path through the constructor of '{cname}', and {why}",
                    )

                    b.first(at)
                    b.note(
                        fd->range.start,
                        f"'{nm}' is declared here; assign it on every branch (an 'if' needs its 'else'), or give it an initializer",
                    )->child_first(fd->name.range)
                    b.emit()
                    self._failed = true
                } else if ctor_init_is_array(fd) && self._is_written(fd) && !self._has_erred(fd) {
                    // `if (set) this->f = ...` is how S_post takes a field
                    // assigned on some paths, and an array has no `=`.
                    var b = self.sc->diag->report(
                        DiagID::SC173E,
                        at.start,
                        f"array field '{nm}' is initialized on some paths through the constructor of '{cname}' only; an array is not assignable, so its one initialization must be on every path",
                    )

                    b.first(at)
                    b.note(
                        fd->range.start,
                        f"'{nm}' is declared here; assign it on every branch (an 'if' needs its 'else'), or on none",
                    )->child_first(fd->name.range)
                    b.emit()
                    self._failed = true
                }
            }
        }

        // Top-level locals of S_pre that S_post reads ride across in slots.
        var reads = CtorNameFind()
        for var i: usize = frontier + 1; i < stmts.size(); ++i {
            reads.dispatch_stmt(stmts[i])
        }

        var crossing: [*Decl]
        for var i: usize = 0; i <= frontier; ++i {
            var *ds? = dyn_cast<Statements::DeclStmt>(stmts[i])
            if ds == &null || is_null_addr(ds->decl) || !isa<VariableDecl>(ds->decl) {
                continue
            }

            var *v   = cast<VariableDecl>(ds->decl)
            var used = false
            for var j: usize = 0; j < reads.decls.size(); ++j {
                if reads.decls[j] == v {
                    used = true
                    break
                }
            }

            if !used {
                continue
            }

            if v->is_static() {
                self._gate(
                    v->name.range,
                    "a static local declared before a constructor's " + self._last() + " and used after it",
                )

                continue
            }

            var *vc? = if (v->type_ != &null
                                 && unwrap!(v->type_)->canonical != &null) => (canon_unqual(
                                 unwrap!(v->type_)->canonical,
                             ))
                             else => &null
            if vc != &null && vc->kind == TypeKind::FixedArrayType {
                self._gate(
                    v->name.range,
                    "an array local declared before a constructor's " + self._last() + " and used after it",
                )

                continue
            }

            crossing.push(v)
        }

        if self._failed {
            return false
        }

        // The facts. Fields in declaration order (the mem-initializers'
        // order), then the locals in source order.
        var slots: [*Decl]
        var dense          = llvm::SmallVector<u8, 8>()
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            // A base's field is written in place: the base exists.
            if !self._is_written(fd) || i >= self._own {
                continue
            }

            slots.push(fd)
            dense.push_back(
                (self._st.dead || self._st.fields[i] == FieldInit::Yes) as u8,
            )
        }

        for var i: usize = 0; i < crossing.size(); ++i {
            slots.push(crossing[i])
            dense.push_back(1)
        }

        f->ci_split = ((frontier + 1) as u32)
        f->ci_index = index
        f->ci_slots.from_vec(const &slots, self.sc->ctx)
        f->ci_dense.from_buf(
            unsafe (dense.data() as unsafe *bool),
            dense.size(),
            self.sc->ctx,
        )

        return true
    }

    /// # the walk over S_pre

    priv fn _stmt(self, s: *Stmt?) {
        if s == &null {
            return
        }

        // `Base::Base(self, ...)`: the base's mem-initializer, built before
        // any field (BaseInitCheck admitted it, and judged its `self`).
        if base_init_stmt(s) != &null {
            return
        }

        // An `@allocator` guard or arena takeover: part of the
        // object's life, moved to the head of S_post (CtorInitLowering), so
        // neither a use of `self` here nor a statement the frontier counts.
        if self.sc->scoped_lead.count(s as usize as u64) != 0 {
            return
        }

        match s->kind {
            case StmtKind::RecoveryStmt {
                return
            } case StmtKind::CompoundStmt {
                self._block(cast<Statements::CompoundStmt>(s))
            } case StmtKind::UnsafeBlockStmt {
                self._block(cast<Statements::UnsafeBlockStmt>(s)->body)
            } case StmtKind::ContextBindingStmt {
                var *cb = cast<Statements::ContextBindingStmt>(s)
                self._scan_expr(cb->value)
                self._block(cb->body)
            } case StmtKind::ExpressionStmt {
                var *es = cast<Statements::ExpressionStmt>(s)
                self._scan_expr(es->expr)
                if !is_null_addr(es->expr)
                    && es->expr->type_ != &null
                    && self._tu.is_never(es->expr->type_) {
                    self._st.dead = true
                }
            } case StmtKind::ReturnStmt {
                var *r = cast<Statements::ReturnStmt>(s)
                self._scan_expr(r->value)
                self._on_return(s->range)
                self._st.dead = true
            } case StmtKind::PanicStmt {
                self._scan_stmt(s)
                self._st.dead = true
            } case StmtKind::StaticAssertStmt {
                self._scan_stmt(s)
                if cast<Statements::StaticAssertStmt>(s)->unknown_body {
                    self._st.dead = true
                }
            } case StmtKind::BreakStmt {
                self._st.dead = true
            } case StmtKind::ContinueStmt {
                self._st.dead = true
            } case StmtKind::ConditionalStmt {
                var *c = cast<Statements::ConditionalStmt>(s)
                self._scan_expr(c->cond)
                var before = self._st.copy()
                self._block(c->then_)
                var then_st = std::move(self._st) // assigned again on the next line.
                self._st = before
                if c->else_ != &null {
                    self._stmt(c->else_)
                }

                self._meet(then_st)
            } case StmtKind::MatchStmt {
                var *m = cast<Statements::MatchStmt>(s)
                self._scan_expr(m->scrutinee)
                var before = self._st.copy()
                var acc    = CtorFlow()
                var first  = true
                for var i: usize = 0; i < m->cases.size(); ++i {
                    var *mc = m->cases.get(i)
                    self._st = before.copy()
                    self._scan_expr(mc->guard)
                    if mc->body != &null {
                        self._block(mc->body)
                    } else {
                        self._scan_expr(mc->expression)
                    }

                    if first {
                        acc   = self._st.copy()
                        first = false
                    } else {
                        var cur = std::move(self._st) // assigned again on the next line.
                        self._st = acc
                        self._meet(cur)
                        acc = self._st.copy()
                    }
                }

                if first {
                    acc = before.copy()
                }

                self._st = acc
                if !m->is_exhaustive {
                    self._meet(before)
                }
            } case StmtKind::LabeledStmt {
                self._stmt(cast<Statements::LabeledStmt>(s)->inner)
            } case StmtKind::LoopStmt {
                self._loop(cast<Statements::LoopStmt>(s)->body)
            } case StmtKind::WhileLoopStmt {
                var *w = cast<Statements::WhileLoopStmt>(s)
                self._scan_expr(w->cond)
                self._loop(w->body)
            } case StmtKind::IndexedForStmt {
                var *fs = cast<Statements::IndexedForStmt>(s)
                if fs->init != &null {
                    self._stmt(fs->init)
                }

                self._scan_expr(fs->cond)
                self._loop_with_update(fs->body, fs->update)
            } case StmtKind::RangedForStmt {
                var *rf = cast<Statements::RangedForStmt>(s)
                self._scan_expr(rf->iterable)
                self._loop(rf->body)
            } case StmtKind::TryCatchStmt {
                self._gate(
                    s->range,
                    "'try' before a constructor's " + self._last(),
                )
            } case StmtKind::FinallyStmt {
                self._gate(
                    s->range,
                    "'finally' before a constructor's " + self._last(),
                )
            } case StmtKind::InlineBlockStmt {
                self._gate(
                    s->range,
                    "an 'inline' block before a constructor's " + self._last(),
                )
            } case StmtKind::LabelIntrinsicStmt {
                self._gate(
                    s->range,
                    "'label!' before a constructor's " + self._last(),
                )
            } case StmtKind::JumpIntrinsicStmt {
                self._gate(
                    s->range,
                    "'jump!' before a constructor's " + self._last(),
                )
            } default {
                self._scan_stmt(s)
            }
        }
    }

    priv fn _block(self, b: *Statements::CompoundStmt?) {
        if b == &null {
            return
        }

        for var i: usize = 0; i < b->body.size(); ++i {
            self._stmt(b->body[i])
        }
    }

    /// A body that may run zero times or many: what it assigns is at most
    /// maybe-assigned after it, and a const field may not be assigned in it.
    priv fn _loop(self, body: *Statements::CompoundStmt) {
        self._loop_with_update(body, &null)
    }

    priv fn _loop_with_update(self, body: *Statements::CompoundStmt, update: *Expr?) {
        var before = self._st.copy()
        self._loops += 1
        self._block(body)
        self._scan_expr(update)
        self._loops -= 1
        var after = std::move(self._st) // assigned again on the next line.
        self._st = before
        // A body that may run assigns maybe: what it assigned is at least
        // Maybe after the loop, and nothing more.
        for var i: usize = 0; i < self._st.fields.size(); ++i {
            if !after.dead
                && after.fields[i] != FieldInit::No
                && self._st.fields[i] == FieldInit::No {
                self._st.fields[i] = FieldInit::Maybe
            }
        }

        for var i: usize = 0; i < self._st.elems.size(); ++i {
            if !after.dead
                && after.elems[i] != FieldInit::No
                && self._st.elems[i] == FieldInit::No {
                self._st.elems[i] = FieldInit::Maybe
            }
        }
    }

    /// The meet of two paths: assigned where both assigned it, maybe-assigned
    /// where either may have. A dead path is the identity.
    priv fn _meet(self, const other: CtorFlow) {
        if other.dead {
            return
        }

        if self._st.dead {
            self._st = other.copy()
            return
        }

        for var i: usize = 0; i < self._st.fields.size(); ++i {
            self._st.fields[i] = field_init_meet(
                self._st.fields[i],
                other.fields[i],
            )
        }

        for var i: usize = 0; i < self._st.elems.size(); ++i {
            self._st.elems[i] = field_init_meet(
                self._st.elems[i],
                other.elems[i],
            )
        }
    }

    priv fn _scan_expr(self, e: *Expr?) {
        if e == &null {
            return
        }

        var sc = CtorExprScan()
        sc.dispatch_expr(e)
        self._replay(&sc.events)
        var rf = CtorReturnFind()
        rf.dispatch_expr(e)
        for at in rf.at {
            self._on_return(at)
        }
    }

    priv fn _scan_stmt(self, s: *Stmt?) {
        if s == &null {
            return
        }

        var sc = CtorExprScan()
        sc.dispatch_stmt(s)
        self._replay(&sc.events)
        var rf = CtorReturnFind()
        rf.dispatch_stmt(s)
        for at in rf.at {
            self._on_return(at)
        }
    }

    /// A `return` that leaves the constructor before its object exists.
    priv fn _on_return(self, at: SourceRange) {
        if self._quiet {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC174E,
            at.start,
            self._t(
                "a constructor cannot return before its last const field is initialized",
                "a constructor cannot return before it has initialized its fields",
            ),
        )

        b.first(at)
        b.note(
            self._frontier.start,
            self._t(
                "the last const field is initialized here; the object exists only after it",
                "the last field is initialized here; the object exists only after it",
            ),
        )->child_first(self._frontier)
        b.emit()
        self._failed = true
    }

    priv fn _replay(self, ev: *[CtorEvent]) {
        for var i: usize = 0; i < ev->size(); ++i {
            var e = (*ev)[i]
            match e.kind {
                case CtorEventKind::Write {
                    self._on_write(unwrap!(e.field), e.at, false, e.node)
                } case CtorEventKind::CompoundWrite {
                    self._on_write(unwrap!(e.field), e.at, true, e.node)
                } case CtorEventKind::Read {
                    self._on_read(unwrap!(e.field), e.at)
                } case CtorEventKind::PartWrite {
                    self._on_part_write(unwrap!(e.field), e.at)
                } case CtorEventKind::ElemWrite {
                    self._on_elem_write(unwrap!(e.field), e.node)
                } default {
                    self._on_self_use(e.at)
                }
            }
        }
    }

    /// # events replayed from the expression scan

    /// `self.f = e` (`compound`: `self.f op= e`), after e was scanned.
    priv fn _on_write(self,
                      f:        *FieldDecl,
                      at:       SourceRange,
                      compound: bool,
                      node:     *AssignOperatorExpr?) {
        var i = self._index(f)
        if i == usize::MAX {
            return
        }

        if compound {
            self._on_read(f, at)
        }

        if self._quiet || i >= self._own {
            // Nothing is reported while quiet. A base's field is not this
            // constructor's to initialize: its write is an assignment, and
            // one to a const or an array is refused as anywhere else.
        } else if !f->is_const() && ctor_init_is_array(f) && !compound {
            var nm = self.sc->ctx->get_spelling(f->name)
            self._approved.push(at)
            if self._loops > 0 {
                var b = self.sc->diag->report(
                    DiagID::SC071E,
                    at.start,
                    f"array field '{nm}' is initialized inside a loop; an array is not assignable, so its one initialization cannot repeat",
                )

                b.first(at)
                b.note(
                    f->range.start,
                    f"'{nm}' is declared here; initialize it before the loop",
                )->child_first(f->name.range)
                b.emit()
                self._erred.push(f)
                self._failed = true
            } else if self._st.fields[i] != FieldInit::No {
                var b = self.sc->diag->report(
                    DiagID::SC071E,
                    at.start,
                    f"an array is not assignable; '{nm}' may already be initialized here",
                )

                b.first(at)
                var prev = self._assigned_at[i]
                if prev.is_valid() {
                    b.note(
                        prev.start,
                        "initialized here first; assign its elements instead",
                    )->child_first(prev)
                }

                b.emit()
                self._erred.push(f)
                self._failed = true
            } else {
                self._array_gate(f, at)
            }
        } else if f->is_const() {
            var nm = self.sc->ctx->get_spelling(f->name)
            if ctor_init_is_array(f) {
                self._approved.push(at)
            }

            if f->init != &null {
                var b = self.sc->diag->report(
                    DiagID::SC172E,
                    at.start,
                    f"const field '{nm}' has an initializer at its declaration, so the constructor cannot assign it",
                )

                b.first(at)
                b.note(
                    unwrap!(f->init)->range.start,
                    "its initializer is here; remove it, or this assignment",
                )->child_first(unwrap!(f->init)->range)
                b.emit()
                self._failed = true
            } else if self._loops > 0 {
                var b = self.sc->diag->report(
                    DiagID::SC172E,
                    at.start,
                    f"const field '{nm}' is initialized inside a loop, which may run more than once or not at all",
                )

                b.first(at)
                b.emit()
                self._failed = true
            } else if self._st.fields[i] != FieldInit::No {
                var b = self.sc->diag->report(
                    DiagID::SC172E,
                    at.start,
                    f"const field '{nm}' may already be initialized here; a const field is initialized exactly once",
                )

                b.first(at)
                var prev = self._assigned_at[i]
                if prev.is_valid() {
                    b.note(prev.start, "initialized here first")->child_first(
                        prev,
                    )
                }

                b.emit()
                self._failed = true
            } else if ctor_init_is_array(f) {
                self._array_gate(f, at)
            }
        }

        // unassigned on every path and outside a loop: this write builds f.
        // Every write builds an atomic f: a store into a slot no path has
        // filled is lost, and the value it replaces has nothing to destroy.
        if node != &null && !self._quiet {
            node->ci_init = !compound
                && i < self._own
                && (self._is_atomic(f) || self._loops == 0 && self._st.fields[i] == FieldInit::No)
        }

        if self._st.fields[i] == FieldInit::No {
            self._assigned_at[i] = at
        }

        self._st.fields[i] = FieldInit::Yes
    }

    priv fn _is_atomic(self, f: *FieldDecl) -> bool {
        return f->type_ != &null && canon_has_atomic(unwrap!(f->type_)->canonical)
    }

    /// A read of `self.f` (or `self.f.<more>`).
    priv fn _on_read(self, f: *FieldDecl, at: SourceRange) {
        var i = self._index(f)
        if i == usize::MAX {
            return
        }

        if self._st.fields[i] == FieldInit::Yes || self._quiet {
            return
        }

        var nm = self.sc->ctx->get_spelling(f->name)
        if self._elems_begun(i) {
            // Built element by element and not finished: its slot holds
            // elements that do not exist yet.
            var b = self.sc->diag->report(
                DiagID::SC175E,
                at.start,
                f"'{nm}' is read before all of its elements are initialized: {self._missing_elems(i)} not initialized yet on every path",
            )

            b.first(at)
            var first = self._assigned_at[i]
            if first.is_valid() {
                b.note(
                    first.start,
                    f"'{nm}' starts being built here; read it after its last element is written",
                )->child_first(first)
            }

            b.emit()
        } else if self._is_written(f) {
            var b = self.sc->diag->report(
                DiagID::SC175E,
                at.start,
                f"'{nm}' is read before it is initialized on every path",
            )

            b.first(at)
            for var j: usize = 0; j < self._written.size(); ++j {
                if self._written[j] != f {
                    continue
                }

                b.note(
                    self._first_at[j].start,
                    f"'{nm}' is first assigned here",
                )->child_first(self._first_at[j])

                break
            }

            b.emit()
        } else {
            var b = self.sc->diag->report(
                DiagID::SC175E,
                at.start,
                self._t(
                    f"'{nm}' cannot be read before every const field is initialized: the object does not exist yet",
                    f"'{nm}' cannot be read before the constructor has initialized its fields: the object does not exist yet",
                ),
            )

            b.first(at)
            b.note(
                self._frontier.start,
                self._t(
                    f"the last const field is initialized here; read '{nm}' after it",
                    f"the last field is initialized here; read '{nm}' after it",
                ),
            )->child_first(self._frontier)
            b.emit()
        }

        self._failed = true
    }

    /// `self.f[i] = e`, `self.f.x = e`: a write into f, which must exist.
    /// One with no default exists only once it is built whole; any other
    /// field not assigned yet is a read of the object that does not exist.
    priv fn _on_part_write(self, f: *FieldDecl, at: SourceRange) {
        var i = self._index(f)
        if i == usize::MAX {
            return
        }

        if self._st.fields[i] == FieldInit::Yes || self._quiet {
            return
        }

        if !self._required(f) || f->is_const() {
            self._on_read(f, at)
            return
        }

        var nm  = self.sc->ctx->get_spelling(f->name)
        var why = self._why(f)
        var b = self.sc->diag->report(
            DiagID::SC175E,
            at.start,
            f"'{nm}' is written in part before it is initialized, and {why}",
        )

        b.first(at)
        b.note(
            f->range.start,
            f"'{nm}' is declared here {f->no_value_text()}; the constructor must build it whole first ('self.{nm} = ...'), or give it an initializer",
        )->child_first(f->name.range)
        var how = self._part_note(f)
        if how.size() > 0 {
            b.note(DiagCode(DiagID::SC175N), at.start, how)->child_first(at)
        }

        b.emit()
        self._failed = true
    }

    /// `self.f[k] = e`, f an array field. Field `f` built element by
    /// element (_elem_ok) and not yet whole: this builds element k, once,
    /// with k a constant, outside any loop. A field already built whole: an
    /// ordinary element assignment. Any other: a write of part of f.
    priv fn _on_elem_write(self, f: *FieldDecl, n: *AssignOperatorExpr?) {
        var i = self._index(f)
        if i == usize::MAX || n == &null {
            return
        }

        if self._st.fields[i] == FieldInit::Yes {
            return
        }

        if self._ebase[i] == usize::MAX {
            self._on_part_write(f, n->range)
            return
        }

        var *sub = cast<SubscriptExpr>(n->lhs)
        var nm   = self.sc->ctx->get_spelling(f->name)
        var len  = self._elen[i]
        var at   = n->range
        var c    = self._ce.value_or_exact(sub->index)
        var ok   = c.ok && !c.overflow && !c.neg && c.mag < (len as u64)
        var k    = if (ok) => (c.mag as usize) else => (0)
        if self._quiet {
            // nothing is reported while quiet
        } else if self._loops > 0 {
            var b = self.sc->diag->report(
                DiagID::SC176E,
                at.start,
                f"an element of '{nm}' is initialized inside a loop; each element of an array field built element by element is written exactly once, with a constant index",
            )

            b.first(at)
            b.note(
                f->range.start,
                f"'{nm}' has no default; write 'self.{nm}[0] = ...' through 'self.{nm}[{len - 1}] = ...' outside the loop, or assign it whole ('self.{nm} = [...]')",
            )->child_first(f->name.range)
            b.emit()
            self._erred.push(f)
            self._failed = true
            ok           = false
        } else if !c.ok || c.overflow {
            var b = self.sc->diag->report(
                DiagID::SC176E,
                sub->index->range.start,
                f"the index of an element write that builds '{nm}' must be a constant",
            )

            b.first(sub->index->range)
            b.note(
                f->range.start,
                f"'{nm}' has no default, so the constructor builds it whole ('self.{nm} = [...]') or writes each of its {len} elements once with a constant index",
            )->child_first(f->name.range)
            b.emit()
            self._erred.push(f)
            self._failed = true
        } else if !ok {
            var b = self.sc->diag->report(
                DiagID::SC176E,
                sub->index->range.start,
                f"index {self._ce.str(c)} is out of range for '{nm}', which has {len} elements",
            )

            b.first(sub->index->range)
            b.emit()
            sub->poison() // reported: ArrayIndexCheck skips it.
            self._erred.push(f)
            self._failed = true
        } else if self._st.elems[self._ebase[i] + k] != FieldInit::No {
            var b = self.sc->diag->report(
                DiagID::SC176E,
                at.start,
                f"element {k} of '{nm}' may already be initialized here; each element is initialized exactly once before '{nm}' is whole",
            )

            b.first(at)
            var prev = self._eat[self._ebase[i] + k]
            if prev.is_valid() {
                b.note(
                    DiagCode(DiagID::SC176N),
                    prev.start,
                    "initialized here first",
                )->child_first(prev)
            }

            b.emit()
            self._failed = true
            ok           = false
        } else {
            n->ci_elem_init = true
        }

        if !ok {
            return
        }

        var e = self._ebase[i] + k
        if self._st.elems[(e)] == FieldInit::No {
            self._eat[(e)] = at
        }

        self._st.elems[(e)] = FieldInit::Yes
        if self._st.fields[i] == FieldInit::No {
            self._assigned_at[i] = at
            self._st.fields[i]   = FieldInit::Maybe
        }

        var whole = true
        for var j: usize = 0; j < self._elen[i]; ++j {
            if self._st.elems[self._ebase[i] + j] != FieldInit::Yes {
                whole = false
                break
            }
        }

        if whole {
            self._st.fields[i] = FieldInit::Yes
        }
    }

    /// `self` as a whole: a method call, an argument, a return, an address.
    priv fn _on_self_use(self, at: SourceRange) {
        if self._quiet {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC175E,
            at.start,
            self._t(
                "'self' is used before every const field is initialized",
                "'self' is used before the constructor has initialized its fields",
            ),
        )

        b.first(at)
        b.note(
            self._frontier.start,
            self._t(
                "the last const field is initialized here; the object exists only after it, so move this use below it",
                "the last field is initialized here; the object exists only after it, so move this use below it",
            ),
        )->child_first(self._frontier)
        b.emit()
        self._failed = true
    }

    /// # helpers

    /// `own`, then every field of a base `f`'s body names as `self.x`.
    priv fn _with_inherited(self,
                            own: FrozenList<*FieldDecl>,
                            f:   *FunctionDecl) -> FrozenList<*FieldDecl> {
        if f->body_block == &null {
            return own
        }

        var find = CtorInheritedFind()
        find.own = own
        for var i: usize = 0; i < f->params.size(); ++i {
            if !is_null_addr(f->params[i]) && f->params[i]->is_self {
                find.self_decl = f->params[i]
            }
        }

        if find.self_decl == &null {
            return own
        }

        find.dispatch_stmt(f->body_block)
        if find.fields.size() == 0 {
            return own
        }

        var all: [*FieldDecl] = []
        for var i: usize = 0; i < own.size(); ++i {
            all.push(own[i])
        }

        for var i: usize = 0; i < find.fields.size(); ++i {
            all.push(find.fields[i])
        }

        var out = own
        out.from_vec(const &all, self.sc->ctx)
        return out
    }

    priv fn _index(self, f: *FieldDecl) -> usize {
        for var i: usize = 0; i < self._fields.size(); ++i {
            if self._fields[i] == f {
                return i
            }
        }

        return usize::MAX
    }

    priv fn _has_erred(self, f: *FieldDecl) -> bool {
        for var i: usize = 0; i < self._erred.size(); ++i {
            if self._erred[i] == f {
                return true
            }
        }

        return false
    }

    priv fn _is_written(self, f: *FieldDecl) -> bool {
        for var i: usize = 0; i < self._written.size(); ++i {
            if self._written[i] == f {
                return true
            }
        }

        return false
    }

    /// A field the constructor must assign: no declared initializer, and
    /// const or of a type with no default.
    priv fn _required(self, f: *FieldDecl?) -> bool {
        if f == &null || f->is_static() || f->is_anonymous_union || f->init != &null {
            return false
        }

        // A base's field is its own constructor's to initialize.
        var i = self._index(f)
        if i != usize::MAX && i >= self._own {
            return false
        }

        // refused where it is declared (InitCheck): one error
        if !Substitution(self.sc).why_default_refused(unwrap!(f)).is_empty() {
            return false
        }

        for var j: usize = 0; j < self._dependent.size(); ++j {
            if self._dependent[j] == f {
                return true
            }
        }

        return f->is_const() || self._why(f).size() > 0
    }

    /// Why `f`'s type has no default (Substitution::why_no_default); empty
    /// when it has one, or is not known.
    priv fn _why(self, f: *FieldDecl) -> string {
        if f->type_ == &null || unwrap!(f->type_)->canonical == &null {
            return ""
        }

        return Substitution(self.sc).why_no_default(unwrap!(f->type_)->canonical)
    }

    /// The first statement after which each field with no default that is
    /// written more than once is assigned on every path (usize(-1) for
    /// none, and for every other field), by a walk over the whole body
    /// that reports nothing. A field that never settles falls back to its
    /// last whole write, so the reporting walk reaches the path missing it.
    priv fn _settle(self, fields: FrozenList<*FieldDecl>, stmts: FrozenList<*Stmt>) -> [usize] {
        var out: [usize]
        var any          = false
        for var i: usize = 0; i < fields.size(); ++i {
            out.push(usize::MAX)
            if self._settles(fields[i]) {
                any = true
            }
        }

        if !any {
            return out
        }

        self._quiet = true
        self._written.clear()
        self._first_at.clear()
        self._reset_flow(fields.size())
        for var s: usize = 0; s < stmts.size(); ++s {
            self._stmt(stmts[s])
            for var i: usize = 0; i < fields.size(); ++i {
                var *fd = fields[i]
                if out[i] != usize::MAX || !self._settles(fd) {
                    continue
                }

                if self._st.dead || self._st.fields[i] == FieldInit::Yes {
                    out[i] = s
                }
            }

            if self._st.dead {
                break
            }
        }

        self._quiet  = false
        self._failed = false
        for var i: usize = 0; i < fields.size(); ++i {
            var *fd = fields[i]
            if out[i] != usize::MAX || !self._settles(fd) {
                continue
            }

            for var s: usize = 0; s < stmts.size(); ++s {
                var w = CtorFieldWriteFind()
                w.elems = self._elem_fields()
                w.dispatch_stmt(stmts[s])
                for var j: usize = 0; j < w.fields.size(); ++j {
                    if w.fields[j] == fd {
                        out[i] = s
                    }
                }
            }
        }

        return out
    }

    priv fn _reset_flow(self, n: usize) {
        self._st = CtorFlow()
        self._assigned_at.clear()
        // A base's field exists before the constructor's own code runs.
        for var i: usize = 0; i < n; ++i {
            self._st.fields.push(
                if (i >= self._own) => (FieldInit::Yes) else => FieldInit::No,
            )

            self._assigned_at.push(SourceRange::invalid())
        }

        self._eat.clear()
        for var i: usize = 0; i < self._elen.size(); ++i {
            if self._ebase[i] == usize::MAX {
                continue
            }

            for var k: usize = 0; k < self._elen[i]; ++k {
                self._st.elems.push(FieldInit::No)
                self._eat.push(SourceRange::invalid())
            }
        }
    }

    /// The constructor never assigns required field `fd` whole.
    priv fn _missing(self,
                     fd:          *FieldDecl,
                     const cname: string,
                     at:          SourceRange,
                     stmts:       FrozenList<*Stmt>) {
        var nm = self.sc->ctx->get_spelling(fd->name)
        if fd->is_const() {
            var b = self.sc->diag->report(
                DiagID::SC173E,
                at.start,
                f"constructor of '{cname}' does not initialize const field '{nm}'",
            )

            b.first(at)
            b.note(
                fd->range.start,
                f"'{nm}' is declared here {fd->no_value_text()}; assign it in every constructor, or give it one",
            )->child_first(fd->name.range)
            b.emit()
            return
        }

        var why = self._why(fd)
        var b = self.sc->diag->report(
            DiagID::SC173E,
            at.start,
            f"constructor of '{cname}' does not initialize field '{nm}', and {why}",
        )

        b.first(at)
        b.note(
            fd->range.start,
            f"'{nm}' is declared here {fd->no_value_text()}; assign it whole in every constructor ('self.{nm} = ...'), or give it one",
        )->child_first(fd->name.range)
        // Writing its elements one by one is the likely attempt: they need
        // the whole value to exist first.
        var pw = CtorPartWriteFind()
        pw.field = fd
        for var s: usize = 0; s < stmts.size(); ++s {
            pw.dispatch_stmt(stmts[s])
            if pw.found {
                break
            }
        }

        if pw.found {
            b.note(
                pw.at.start,
                f"this writes part of '{nm}', which does not exist until it is built whole",
            )->child_first(pw.at)
            var how = self._part_note(fd)
            if how.size() > 0 {
                b.note(DiagCode(DiagID::SC173N), pw.at.start, how)->child_first(
                    pw.at,
                )
            }
        }

        b.emit()
    }

    /// Why a write of part of array field `f` does not build it, when f is
    /// an array: only whole elements count, and only of an array built
    /// element by element. Empty for any other field.
    priv fn _part_note(self, f: *FieldDecl) -> string {
        if !ctor_init_is_array(f) {
            return ""
        }

        var nm = self.sc->ctx->get_spelling(f->name)
        var i  = self._index(f)
        if i != usize::MAX && self._ebase[i] != usize::MAX {
            return f"only a whole element written with a constant index ('self.{nm}[0] = ...') builds part of '{nm}'; a write into an element (a field of it, or a nested index) needs the element to exist first"
        }

        return f"'{nm}' cannot be built element by element: only a one-dimensional array of a known length can; assign it whole"
    }

    /// # element by element

    /// An array field the constructor may build one element at a time: one
    /// it must initialize, not const (its one write is whole), of a known
    /// length (each element gets a bit), of elements that are not arrays
    /// (`init_at` takes an element by value, which an array cannot be).
    priv fn _elem_ok(self, f: *FieldDecl) -> bool {
        if !self._required(f) || f->is_const() || !ctor_init_is_array(f) {
            return false
        }

        var *a = cast<FixedArrayType>(unwrap!(canon_unqual(unwrap!(f->type_)->canonical)))
        if !a->has_number() {
            return false
        }

        if is_null_addr(a->element) || canon_unqual(a->element) == &null {
            return false
        }

        if unwrap!(canon_unqual(a->element))->kind == TypeKind::FixedArrayType {
            return false
        }

        var n = a->size_bits
        return n > 0 && n <= (65536 as u64)
    }

    /// _ebase / _elen for the record's fields, once per constructor.
    priv fn _elem_layout(self, fields: FrozenList<*FieldDecl>) {
        self._ebase.clear()
        self._elen.clear()
        var next: usize = 0
        for var i: usize = 0; i < fields.size(); ++i {
            if !self._elem_ok(fields[i]) {
                self._ebase.push(usize::MAX)
                self._elen.push(0 as usize)
                continue
            }

            // _elem_ok bounds the extent at 65536, so the narrowing is exact.
            var n = cast<FixedArrayType>(
                unwrap!(canon_unqual(unwrap!(fields[i]->type_)->canonical)),
            )->size_bits as usize
            self._ebase.push(next)
            self._elen.push(n)
            next += n
        }
    }

    priv fn _elem_fields(self) -> [*FieldDecl] {
        var out: [*FieldDecl]
        for var i: usize = 0; i < self._fields.size(); ++i {
            if self._ebase[i] != usize::MAX {
                out.push(self._fields[i])
            }
        }

        return out
    }

    /// A field whose frontier is where it is first whole on every path
    /// (_settle): one written more than once, or one built element by
    /// element.
    priv fn _settles(self, f: *FieldDecl) -> bool {
        if !self._required(f) {
            return false
        }

        if !ctor_init_is_once(f) {
            return true
        }

        var i = self._index(f)
        return i != usize::MAX && self._ebase[i] != usize::MAX
    }

    /// Some element of field `i` may be built on the path walked so far.
    priv fn _elems_begun(self, i: usize) -> bool {
        if i >= self._ebase.size() || self._ebase[i] == usize::MAX {
            return false
        }

        for var k: usize = 0; k < self._elen[i]; ++k {
            if self._st.elems[self._ebase[i] + k] != FieldInit::No {
                return true
            }
        }

        return false
    }

    /// "element 1 is" / "elements 1, 3 and 4 are": the elements of field
    /// `i` not built on every path walked so far.
    priv fn _missing_elems(self, i: usize) -> string {
        var miss: [usize]
        for var k: usize = 0; k < self._elen[i]; ++k {
            if self._st.elems[self._ebase[i] + k] != FieldInit::Yes {
                miss.push(k)
            }
        }

        if miss.size() == 1 {
            return f"element {miss[0]} is"
        }

        var out = "elements "
        for var j: usize = 0; j < miss.size(); ++j {
            if j > 0 {
                out += if (j + 1 == miss.size()) => (" and ") else => ", "
            }

            out += f"{miss[j]}"
        }

        return out + " are"
    }

    /// An array field the lowering cannot initialize in place: its
    /// mem-initializer lists the elements, so it needs their count at every
    /// level of an array of arrays.
    priv fn _array_gate(self, f: *FieldDecl, at: SourceRange) {
        var *t? = canon_unqual(unwrap!(f->type_)->canonical)
        while t != &null && unwrap!(t)->kind == TypeKind::FixedArrayType {
            var *a = cast<FixedArrayType>(unwrap!(t))
            if a->extent_param != &null {
                self._gate(
                    at,
                    "initializing an array field whose length is a generic parameter in its constructor",
                )

                return
            }

            if is_null_addr(a->element) {
                return
            }

            t = canon_unqual(a->element)
        }
    }

    /// The const wording while only const fields drive the frontier.
    priv fn _t(self, const_text: string, any_text: string) -> string {
        return if (self._const_only) => (const_text) else => any_text
    }

    priv fn _last(self) -> string {
        return self._t(
            "last const field assignment",
            "last field initialization",
        )
    }

    priv fn _has_required(self, fields: FrozenList<*FieldDecl>) -> bool {
        for var i: usize = 0; i < fields.size(); ++i {
            if self._required(fields[i]) {
                return true
            }
        }

        return false
    }

    priv fn _gate(self, at: SourceRange, const what: string) {
        if self._quiet {
            return
        }

        var b = self.sc->diag->report(
            DiagID::SC116E,
            at.start,
            f"{what} is not yet supported",
        )

        b.first(at)
        b.emit()
        self._failed = true
    }
}
