/// --- The Kairo Project ----------------------- Sema/Lower/Extension.k --- ///
///
/// A call to an extension member becomes the free-function call it
/// is: the receiver is passed as argument zero.
///
///   \detail
///     Every extension member is a static member of its extension scope,
///     `struct N::__kairo_ext_Foo` (Compiler/Spec/Generics.md#partial-selection), with the receiver
///     passed explicitly: `extend Foo { fn m(self, x: i32) }` is
///     `static void m(Foo* self, int x)`. X bound `a.m(x)` to that decl
///     through member lookup; this pass makes the tree say so.
///
///       a.m(x)              m(&a, x)                    an object with an address
///       p->m(x)             m(p, x)
///       (*p).m(x)           m(p, x)
///       self.m(x)           m(self, x)                  `self` is a pointer in C++
///       make().m(x)         m(__kairo_tmp(make()), x)   materialized; lives to the `;`
///       make().f.m(x)       m(__kairo_tmp(make().f), x) a field of a prvalue is one too
///       d.m(x)              m(static_cast<Base*>(&d), x) found on a base: the upcast is written
///       Foo::m(a, x)        m(&a, x)                    `self` positional, same rules
///       Foo::make()         make()                      a static member: the callee only
///
///     An extension OPERATOR is a static `__kairo_op_<name>` taking `X&` /
///     `const X&`; the C++ `operator<sym>` beside the scope is a forwarder for
///     C++ consumers and Kairo never calls it. Its receiver is the OBJECT:
///
///       a == b              operator==(a, b)
///       p->op==(b)          operator==(*p, b)
///       make() == b         operator==(make(), b)               const: `const X&` binds it
///       -make()             operator-(*__kairo_tmp(make()))     non-const: `X&` binds no prvalue
///
///   \par Materialization
///     `__kairo_tmp(e)` is a UnaryOperatorExpr `&` with `materialize` set;
///     EmitIR spells it as the LowerTargets::tmp_addr() helper InterfaceEmitter
///     declares once per preamble. A temporary created for an argument lives
///     to the end of the full-expression ([class.temporary]/4), so the pointer
///     is valid for the call and no StmtExpr (which would copy a record out)
///     is needed. SequenceLowering, next, binds the PRVALUE, never the
///     pointer: a pointer local ends the temporary at its own `;`.
///
///   \par Addressable or not
///     Decided by structure, not by value_category alone: MemberTyping marks
///     every field step an lvalue, and a field of a prvalue is an xvalue C++
///     will not take the address of. A field path is addressable iff its root
///     is; a `->` anywhere re-roots it at a dereference.
///
///   \par No headroom
///     A qualified call into the scope sees only that scope's members, which
///     X already resolved, and no ADL. The receiver is still passed as
///     exactly the extension's target type, so a member found through a base
///     is called with the upcast written. A generic extension's arguments are
///     X's (Deduction::bind_from_extension), registered as the call's
///     instance, and EmitIR spells them; nothing is deduced by clang.
///
///   \par Postcondition
///     No call whose callee is a ChainExpr ending in an extension-member
///     step. Declarations are untouched: emission, friends and the operator
///     prologue are EmitPlan's, InterfaceEmitter's and EmitIR's.
///
///   Phase: LOWER, after CallLowering (arguments in parameter order; the
///   receiver goes in front) and before SequenceLowering (which then sees
///   the receiver as argument zero, the position it had as the chain base).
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

import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
}
import AST::ExprFacts::write_target
import AST::Kind::ExprKind::ExprKind
import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    QUAL_CONST,
    RecordType,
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
    EnumVariantDecl,
    ExtensionDecl,
    FieldDecl,
    FunctionDecl,
    GenericParamDecl,
    InterfaceDecl,
    ParamDecl,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BoundReq,
    CallExpr,
    CastMode,
    ListLiteralExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::ConditionalStmt
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    GenericParamType,
}
import AST::Visitor::ASTWriter::ASTWriter
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::ConversionHop::ConversionHop
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::LaneRules::as_lane
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

pub class ExtensionLowering derives ASTWriter<ExtensionLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    /// Built on the first dependent member call (_dependent_extensions):
    /// its extension index walks every TU's top-level declarations.
    priv var _ml:       MemberLookup
    priv var _ml_ready: bool         = false
    /// _dependent_extensions' answer per name (imm): one TU asks the same
    /// few names (`size`, `push`) at every dependent call.
    priv var _dep_ext_memo: {u32: [*Decl]}
    /// The records a dependent receiver may convert from
    /// (ConversionHop::owners), walked with _ml.
    priv var _hop_owners: [*Type]
    /// The function whose body is walked (_bound_reqs reads its scope).
    priv var _fn: *FunctionDecl? = null

    fn ExtensionLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::Extension)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<ExtensionLowering>::run(self, run_tu)
    }

    /// # the rewrite

    /// A requirement call's witness is read off the receiver's bounds, and
    /// a body's `requires` clause adds to them (TypeUtil::body_clauses).
    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var saved = self.tu.enter_body(n)
        var *was? = self._fn
        self._fn = n
        var out = ASTWriter<ExtensionLowering>::transform_function_decl(self, n)
        self._fn = was
        self.tu.leave_body(saved)
        return out
    }

    /// The taken branch of `eval if T impl I` adds I (TypeUtil::enter_branch).
    fn transform_conditional_stmt(self, n: *ConditionalStmt) -> [*Stmt] {
        if !n->is_eval {
            return ASTWriter<ExtensionLowering>::transform_conditional_stmt(
                self,
                n,
            )
        }

        n->cond = self.transform_child(n->cond)
        var mark = self.tu.enter_branch(n->cond)
        n->then_ = self.transform_block(n->then_)
        self.tu.leave_branch(mark)
        if n->else_ != &null {
            n->else_ = self.transform_stmt_scalar(n->else_)
        }

        return self._one_stmt(n)
    }

    fn transform_list_literal_expr(self, n: *ListLiteralExpr) -> *Expr {
        self._repeat_copy(n)
        return ASTWriter<ExtensionLowering>::transform_list_literal_expr(
            self,
            n,
        )
    }

    /// `[x; n]` of a place whose type is a parameter bounded by Copyable:
    /// each element is `x.copy()`, written here so the walk below gives it
    /// the bound's witness. An instance's copy constructor may be deleted
    /// (`string`), which the place copied as it stands would reach.
    priv fn _repeat_copy(self, n: *ListLiteralExpr) {
        if n->repeat_count == &null || n->elements.size() != 1 || n->is_poisoned() {
            return
        }

        var *x  = n->elements[0]
        var *t? = canon_unqual(x->type_)
        if t == &null || !x->is_lvalue() || !isa<GenericParamType>(t) {
            return
        }

        var *cd? = self.sc->well_known->get(WellKnownType::Copyable)
        var *m?  = self.tu.lang_member(WellKnownType::Copyable, "copy")
        if cd == &null || m == &null {
            return
        }

        var bound = false
        var home  = NameLookup::representative(cd)
        var bs    = Substitution(self.sc).bound_ifaces(t)
        for var i: usize = 0; i < bs.size(); ++i {
            var *r? = dyn_cast_if_present<RecordType>(canon_unqual(bs[i]))
            bound = bound || r != &null && NameLookup::representative(r->decl) == home
        }

        if !bound {
            return
        }

        var none = self.list_builder<*Expr>()
        var els  = self.list_builder<*Expr>()
        els.push(self.synth.member_call(x->range, x, m, &none, x->type_))
        els.freeze_into(&n->elements)
    }

    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        ASTWriter<ExtensionLowering>::transform_call_expr(self, n) // receiver and arguments first.
        if n->is_poisoned() {
            return n
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(
            self.tu.strip_parens(n->callee),
        )

        if ch == &null || ch->steps.size() == 0 {
            return n
        }

        var *st   = ch->steps.get(ch->steps.size() - 1)
        var *f?   = dyn_cast_if_present<FunctionDecl>(st->resolved_decl)
        var *req? = self._requirement_of(f)
        if req != &null {
            if st->access_kind != ChainExpr::AccessKind::ColonColon {
                self._through_witness(n, ch, st, unwrap!(f), req)
            } else if unwrap!(f)->is_method() {
                self._qualified_witness(n, st, f, req)
            } else {
                self._static_witness(n, ch, st, unwrap!(f), req)
            }

            return n
        }

        var *ext? = decl_extension_of(f)
        if ext == &null {
            if st->resolved_decl == &null {
                self._dependent_extensions(n, ch, st)
            }

            return n
        }

        // A generic extension member's arguments are X's, never clang's. A
        // call in a generic body whose receiver names the body's parameters
        // (`v.size()` on a `View<U>`) has no instance: it carries the
        // dependent arguments, and each instance of the body deduces them
        // from the receiver it passes.
        var generic = decl_generic_params(ext).size() > 0
            || unwrap!(f)->generic_params.size() > 0
        if generic
            && n->instance == &null
            && n->dep_args.size() == 0
            && !n->is_instantiation_dependent() {
            kairo::std::ice_fail(
                "ExtensionLowering: a generic extension member called with no registered instance; CallTyping::call_result_type registers it at Selected",
            )
        }

        if st->access_kind == ChainExpr::AccessKind::ColonColon {
            self._qualified(n, st, unwrap!(f), ext)
        } else {
            self._through_receiver(n, ch, st, unwrap!(f), ext)
        }

        return n
    }

    /// `v.size()` on a receiver only the instance types (a `<T: type>` body,
    /// where Sema binds nothing): the member is the instance's to find, and
    /// an extension member is no member of the receiver's class, so the call
    /// as written misses it on a `[T]`. Every extension member of that name
    /// this TU sees goes on the call (CallExpr::dep_ext) for EmitIR to offer
    /// the instance, then each `@implicit op as` the member may be reached
    /// through (`v.get(i)` is the view's), as ConversionHop picks it per
    /// owner; a name neither finds leaves the call as it is.
    priv fn _dependent_extensions(self, n: *CallExpr, ch: *ChainExpr, st: *ChainExpr::Step) {
        if st->candidate_cell != &null
            || st->name == &null
            || st->target != ChainExpr::StepTarget::Name
            || st->generic_args.size() > 0
            || ch->has_optional_chaining()
            || (st->access_kind != ChainExpr::AccessKind::Dot
                && st->access_kind != ChainExpr::AccessKind::Arrow) {
            return
        }

        var imm = self.sc->ctx->get_ident_imm(unwrap!(st->name)->name)
        if imm == u32::MAX {
            return
        }

        self._bound_reqs(n, self.sc->ctx->get_spelling(unwrap!(st->name)->name))
        if self._dep_ext_memo.get(imm) == null {
            if !self._ml_ready {
                self._ml       = MemberLookup(self.sc)
                self._ml_ready = true
                ConversionHop::owners(self.sc, &self._hop_owners)
            }

            var found: [*Decl]
            self._ml.extension_members_named(DeclName::ident(imm), &found)
            var keep: [*Decl]
            for var i: usize = 0; i < found.size(); ++i {
                // A static member takes no receiver: the call cannot reach it.
                var *m? = dyn_cast<FunctionDecl>(found[i])
                if m != &null && unwrap!(m)->is_method() && !unwrap!(m)->is_operator {
                    keep.push(found[i])
                }
            }

            ConversionHop::for_any_receiver(
                self.sc,
                &self._ml,
                &self._hop_owners,
                DeclName::ident(imm),
                &keep,
            )

            self._dep_ext_memo[imm] = keep
        }

        var *keep? = self._dep_ext_memo.get(imm)
        if keep == &null || keep->is_empty() {
            return
        }

        var out = self.list_builder<*Decl>()
        for var i: usize = 0; i < keep->size(); ++i {
            out.push((*keep)[i])
        }

        out.freeze_into(&n->dep_ext)
    }

    /// The requirements named `nm` that the bounds in scope grant, onto the
    /// call (CallExpr::dep_req). The subjects are the type parameters the
    /// body sees, what its clauses constrain (`J::Item impl I`) and the
    /// associated types their bounds declare.
    priv fn _bound_reqs(self, n: *CallExpr, const nm: string) {
        var ts: [*Type]
        var *d?         = (self._fn as *Decl?)
        for var k: u32 = 0; d != &null && k < 64; ++k {
            var gps = decl_generic_params(d)
            for var i: usize = 0; i < gps.size(); ++i {
                var *gp = gps[i]
                if !is_null_addr(gp) && !gp->is_pack && !gp->is_const_param && gp->owner != &null {
                    var *home? = NameLookup::representative(gp->owner)
                    var *t? = self.sc->types->generic_param(
                        home,
                        gp->index,
                        false,
                    )

                    if t != &null {
                        ts.push(t)
                    }
                }
            }

            d = if (d->lexical_dc != &null) => (unwrap!(d->lexical_dc)->owner_decl()) else => &null
        }

        for var i: usize = 0; i < self.sc->clause_bounds.size(); ++i {
            var *ch? = dyn_cast_if_present<ChainExpr>(
                self.tu.strip_parens(self.sc->clause_bounds[i]->lhs),
            )

            if ch != &null && ch->steps.size() > 0 {
                var *a? = ch->steps.get(ch->steps.size() - 1)->resolved_type
                if a != &null && isa_and_present<AssocType>(canon_unqual(a)) {
                    ts.push(unwrap!(canon_unqual(a)))
                }
            }
        }

        var out = self.list_builder<BoundReq>()
        var any = false
        var sub = Substitution(self.sc)
        // the cap ends `type Item impl Src`, which grants itself for ever
        for var i: usize = 0; i < ts.size() && i < 64; ++i {
            var *t = ts[i]
            var bs = sub.bound_ifaces(t)
            for var j: usize = 0; j < bs.size(); ++j {
                var *id? = dyn_cast_if_present<InterfaceDecl>(
                    NameLookup::representative(
                        self.tu.pattern_of(self.tu.record_decl(bs[j])),
                    ),
                )

                if id == &null {
                    continue
                }

                for var k: usize = 0; k < id->requirements.size(); ++k {
                    var *r  = id->requirements.get(k)
                    var *f? = dyn_cast<FunctionDecl>(r->decl)
                    if f != &null {
                        // a panicking one returns a panic result, which a
                        // call with no type has nothing to handle with: the
                        // instance's own method is judged (ExtentInstanceCheck)
                        if f->is_method()
                            && !f->is_operator
                            && !f->is_panic()
                            && self.tu.decl_name(f) == nm {
                            out.push(BoundReq{self_: t, iface: bs[j], req: unwrap!(f)})
                            any = true
                        }

                        continue
                    }

                    var *ta? = dyn_cast<TypeAliasDecl>(r->decl)
                    var *ai? = sub.declaring_iface_of(bs[j], r)
                    if ta == &null || ai == &null || ta->generic_params.size() > 0 {
                        continue
                    }

                    var *at? = canon_unqual(sub.assoc_type(t, unwrap!(ai), ta))
                    if isa_and_present<AssocType>(at) && !(unwrap!(at) in ts) {
                        ts.push(unwrap!(at))
                    }
                }
            }
        }

        if any {
            out.freeze_into(&n->dep_req)
        }
    }

    /// `Foo::m(a, x)`: `self` is argument zero already, as the object.
    priv fn _qualified(self,
                       n:   *CallExpr,
                       st:  *ChainExpr::Step,
                       f:   *FunctionDecl,
                       ext: *ExtensionDecl) {
        n->callee = self._head(st, f)
        if !f->is_method() { // a static member: nothing to pass.
            return
        }

        if n->args.size() == 0 {
            kairo::std::ice_fail(
                "ExtensionLowering: `::` call to an extension member with no receiver argument; CallLowering postcondition",
            )
        }

        var args = self.list_builder<*Expr>()
        args.push(unwrap!(self._receiver(n->args[0], f, ext, false)))
        for var i: usize = 1; i < n->args.size(); ++i {
            args.push(n->args[i])
        }

        args.freeze_into(&n->args)
    }

    /// `a.m(x)` / `p->m(x)`: the chain minus its last step is the receiver.
    priv fn _through_receiver(self,
                              n:   *CallExpr,
                              ch:  *ChainExpr,
                              st:  *ChainExpr::Step,
                              f:   *FunctionDecl,
                              ext: *ExtensionDecl) {
        if ch->has_optional_chaining() {
            kairo::std::ice_fail(
                "ExtensionLowering: `?.` into an extension member; the nullable trio runs after this pass and must hand it a plain receiver first",
            )
        }

        if !f->is_method() {
            kairo::std::ice_fail(
                "ExtensionLowering: a static extension member called through a value; X should have rejected it",
            )
        }

        var via_ptr = st->access_kind == ChainExpr::AccessKind::Arrow
        n->callee = self._head(st, f) // reads `st` before _split drops it from the list.
        var *obj? = self._split(ch)
        var args  = self.list_builder<*Expr>()
        args.push(unwrap!(self._receiver(obj, f, ext, via_ptr)))
        for var i: usize = 0; i < n->args.size(); ++i {
            args.push(n->args[i])
        }

        args.freeze_into(&n->args)
    }

    /// # calls through an interface bound

    /// The interface `f` is a requirement of, or null. The typer binds a
    /// call on a bounded `T` to the requirement itself (Compiler/Spec/Generics.md#partial-selection).
    priv fn _requirement_of(self, f: *FunctionDecl?) -> *InterfaceDecl? {
        if f == &null || f->semantic_dc == &null {
            return &null
        }

        var *home? = (unwrap!(f->semantic_dc))->owner_decl()
        if home == &null {
            return &null
        }

        return dyn_cast_if_present<InterfaceDecl>(
            NameLookup::representative(home),
        )
    }

    /// `a.m(x)` bound to requirement `m` of I: `m(&a, x)`, with the witness
    /// recorded (Compiler/Spec/Witnesses.md#call-sites). The receiver takes the form an extension
    /// member's does (a witness member is declared as the requirement would
    /// be as an extension member of Self), with no upcast: the witness is
    /// keyed on the receiver's own type. A `::` call (`T::make()`,
    /// `I::m(a)`) is not rewritten yet, and EmitIR ICEs on it.
    priv fn _through_witness(self,
                             n:   *CallExpr,
                             ch:  *ChainExpr,
                             st:  *ChainExpr::Step,
                             f:   *FunctionDecl,
                             req: *InterfaceDecl) {
        if ch->has_optional_chaining() {
            kairo::std::ice_fail(
                "ExtensionLowering: `?.` into an interface requirement; the nullable trio runs after this pass and must hand it a plain receiver first",
            )
        }

        if !f->is_method() {
            kairo::std::ice_fail(
                "ExtensionLowering: a static requirement called through a value; X should have rejected it",
            )
        }

        var via_ptr = st->access_kind == ChainExpr::AccessKind::Arrow
        var *head   = self._head(st, f)
        var *obj?   = self._split(ch)
        var *me?    = self._object_type(unwrap!(obj), via_ptr)
        if me == &null {
            kairo::std::ice_fail(
                "ExtensionLowering: an untyped receiver for a requirement call; ExprTyper gate failure",
            )
        }

        // A concrete receiver is the Copyable lang item's `copy` on a type
        // with no `copy` of its own, whose row ConformanceChecking put on
        // the call (_check_copy_call); any other receiver is a bound's.
        var *iface? = if (n->witness_row != &null) => (unwrap!(n->witness_row)->iface)
                      else => self._declaring_iface(me, f)
        self.witness_call(
            n,
            head,
            me,
            iface,
            self.witness_receiver(obj, f, via_ptr),
            0,
        )
    }

    /// `n` as a call of requirement `head` through `me`'s witness of
    /// `iface` (Compiler/Spec/Witnesses.md#call-sites): `recv` becomes
    /// argument zero, ahead of `n`'s arguments from `from` on.
    fn witness_call(self,
                    n:     *CallExpr,
                    head:  *Expr,
                    me:    *Type?,
                    iface: *Type?,
                    recv:  *Expr?,
                    from:  usize) {
        n->callee        = head
        n->witness_self  = me
        n->witness_iface = iface
        var args = self.list_builder<*Expr>()
        args.push(unwrap!(recv))
        for var i: usize = from; i < n->args.size(); ++i {
            args.push(n->args[i])
        }

        args.freeze_into(&n->args)
    }

    /// `T::make(x)` bound to static requirement `make` of I: `make(x)`
    /// through the witness, Self the qualifier, no receiver. The qualifier
    /// is any dependent head a bound reaches the requirement through: a
    /// bounded parameter (`T::make()`) or an associated type
    /// (`T::Item::make()`, `T::Item::Inner::make()`), whose denoted type the
    /// typer left on the step before. Any other `::` form of a requirement
    /// (`I::m(a)`, a method named through `T::`) is left for EmitIR's ICE.
    priv fn _static_witness(self,
                            n:   *CallExpr,
                            ch:  *ChainExpr,
                            st:  *ChainExpr::Step,
                            f:   *FunctionDecl,
                            req: *InterfaceDecl) {
        // CallTyping's qualifier, not a witness: a form left unrewritten
        // must still reach EmitIR's ICE rather than spell a Self-less one.
        n->witness_iface = &null
        if f->is_method() {
            return
        }

        var *me? = self._static_self(ch)
        if me == &null {
            return
        }

        n->callee        = self._head(st, f)
        n->witness_self  = me
        n->witness_iface = self._declaring_iface(me, f)
    }

    /// The dependent Self a static requirement is named through as the LAST
    /// step of `ch`: a bounded parameter (`T::make`) or an associated type
    /// (`T::Item::make`); null for any other head.
    priv fn _static_self(self, ch: *ChainExpr) -> *Type? {
        if ch->base == &null {
            return &null
        }

        var k = ch->steps.size()
        if k == 1 {
            var *q? = dyn_cast_if_present<NamedIdentExpr>(
                self.tu.strip_parens(ch->base),
            )

            if q == &null {
                return &null
            }

            var *gp? = dyn_cast_if_present<GenericParamDecl>(q->resolved_decl)
            if gp == &null || gp->owner == &null {
                return &null
            }

            return self.sc->types->generic_param(
                NameLookup::representative(gp->owner),
                gp->index,
                gp->is_pack,
            )
        }

        if k < 2 {
            return &null
        }

        var *prev = ch->steps.get(k - 2)
        if prev->resolved_type == &null
            || !isa_and_present<AssocType>(canon_unqual(prev->resolved_type)) {
            return &null
        }

        return canon_unqual(prev->resolved_type)
    }

    /// `A::make` used as a VALUE, A bounded: the step records the
    /// witness a `::` call would get (_static_witness), so the function it
    /// denotes is the witness's member, not the requirement, which has no
    /// C++ definition, and named as `I::make` is the interface's. A call's
    /// callee comes through here too, first; the call then replaces it.
    fn transform_chain_expr(self, n: *ChainExpr) -> *Expr {
        ASTWriter<ExtensionLowering>::transform_chain_expr(self, n)
        if n->is_poisoned() || n->steps.size() == 0 {
            return n
        }

        var *st = n->steps.get(n->steps.size() - 1)
        if st->access_kind != ChainExpr::AccessKind::ColonColon {
            return n
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(st->resolved_decl)
        if self._requirement_of(f) == &null || unwrap!(f)->is_method() {
            return n
        }

        var *me? = self._static_self(n)
        if me == &null {
            return n
        }

        st->witness_self  = me
        st->witness_iface = self._declaring_iface(me, f)
        return n
    }

    /// `I::m(a, x)`, the qualified form of a requirement call: `self` is
    /// argument zero already (CallLowering), and takes the receiver form a
    /// `.` call's would. Self is that argument's type: a bounded `T`, or a
    /// concrete conformer whose row ConformanceChecking put on the call.
    priv fn _qualified_witness(self,
                               n:   *CallExpr,
                               st:  *ChainExpr::Step,
                               f:   *FunctionDecl?,
                               req: *InterfaceDecl) {
        if n->args.size() == 0 {
            kairo::std::ice_fail(
                "ExtensionLowering: `I::m` call to a requirement with no receiver argument; CallLowering postcondition",
            )
        }

        var *me? = self._object_type(n->args[0], false)
        if me == &null {
            kairo::std::ice_fail(
                "ExtensionLowering: an untyped receiver for a qualified requirement call; ExprTyper gate failure",
            )
        }

        var *head   = self._head(st, f)
        var *iface? = n->witness_iface
        if isa<GenericParamType>(me) || isa<AssocType>(me) {
            // The bound ConformanceChecking chose by the qualifier; the first
            // bound with the requirement serves only a call that named none.
            if iface == &null {
                iface = self._declaring_iface(me, f)
            }
        } else {
            var *row? = n->witness_row
            if row == &null {
                kairo::std::ice_fail(
                    "ExtensionLowering: a qualified requirement call on a concrete type with no row; ConformanceChecking records it",
                )
            }

            iface = row->iface
        }

        self.witness_call(n, head, me, iface, self.witness_receiver(n->args[0], unwrap!(f), false), 1)
    }

    /// Argument zero of a witness call: the pointer for a named member, the
    /// object for an operator, as _receiver gives an extension member.
    fn witness_receiver(self, obj: *Expr?, f: *FunctionDecl, via_ptr: bool) -> *Expr? {
        var *x? = self.tu.strip_parens(obj)
        if f->is_operator {
            if via_ptr {
                return self.deref(unwrap!(obj))
            }

            if self._is_self(x) {
                return self.deref(self._self_ptr(x))
            }

            if self._addressable(obj) || f->is_const() {
                return obj
            }

            return self.deref(self._addr(unwrap!(obj), true))
        }

        return self._pointer_to(obj, x, via_ptr)
    }

    /// The canonical instance of the interface the call's witness belongs
    /// to: the bound on `me` whose composed requirement list contains
    /// callee `f` (InterfaceComposition). An inherited requirement goes
    /// through the BOUND's witness (`Stream_witness<T>::read`), since every
    /// interface's list holds what it derives. Self must be a generic
    /// parameter: a concrete receiver is bound to the implementing decl, or
    /// carries its row (_through_witness) and is not asked here. Self is a
    /// dependent head: a bounded
    /// parameter, or an associated type (`x.show()` on `x: T::Item` is
    /// `Display_witness<typename Store_witness<T>::Item>`), and its bounds
    /// are Substitution::bound_ifaces', the one list every reader shares.
    priv fn _declaring_iface(self, me: *Type, f: *FunctionDecl?) -> *Type? {
        // A dependent tuple's `==`: no bound is the tuple's own, its witness
        // is Eq's.
        if self.tu.is_tuple(me) && self._has_requirement(self.tu.eq_iface(), f) {
            return self.tu.eq_iface()
        }

        if !isa<GenericParamType>(me) && !isa<AssocType>(me) {
            kairo::std::ice_fail(
                "ExtensionLowering: a requirement call on a receiver that is neither a bounded generic parameter nor an associated type; witness Self must be dependent",
            )
        }

        var bs = Substitution(self.sc).bound_ifaces(me)
        for var i: usize = 0; i < bs.size(); ++i {
            if self._has_requirement(canon_unqual(bs[i]), f) {
                return canon_unqual(bs[i])
            }
        }

        kairo::std::ice_fail(
            "ExtensionLowering: no bound of the receiver requires the callee",
        )
    }

    /// Interface instance `t`'s composed list contains requirement `f`.
    priv fn _has_requirement(self, t: *Type?, f: *FunctionDecl?) -> bool {
        if t == &null || !isa<RecordType>(t) {
            return false
        }

        var *d? = dyn_cast_if_present<InterfaceDecl>(
            NameLookup::representative(
                self.tu.pattern_of(cast<RecordType>(t)->decl),
            ),
        )

        if d == &null {
            return false
        }

        var *fr? = NameLookup::representative(f)
        for var i: usize = 0; i < d->requirements.size(); ++i {
            if NameLookup::representative(d->requirements.get(i)->decl) == fr {
                return true
            }
        }

        return false
    }

    /// The receiver: the chain minus its last step. The ChainExpr node is
    /// reused, truncated, and typed as the value its new last step yields.
    priv fn _split(self, ch: *ChainExpr) -> *Expr? {
        var n = ch->steps.size()
        if n == 1 {
            if ch->base == &null {
                kairo::std::ice_fail(
                    "ExtensionLowering: a member step with no receiver",
                )
            }

            return ch->base
        }

        var *prev = ch->steps.get(n - 2)
        if prev->resolved_type == &null {
            kairo::std::ice_fail(
                "ExtensionLowering: the receiver step has no type; MemberTyping gate failure",
            )
        }

        var variant = prev->resolved_decl != &null
            && isa_and_present<EnumVariantDecl>(prev->resolved_decl)
        var kept = self.list_builder<ChainExpr::Step>()
        for var i: usize = 0; i + 1 < n; ++i {
            kept.push(*ch->steps.get(i))
        }

        kept.freeze_into(&ch->steps)
        ch->type_ = prev->resolved_type
        ch->value_category = if (variant) => (Expr::ValueCategory::RValue)
                             else => Expr::ValueCategory::LValue
        return ch
    }

    /// The callee: a name bound to the member. EmitIR spells it
    /// `::module::m<args>` / `::module::operator==` from the decl and the
    /// call's instance; the token only anchors it, and is the step's own.
    priv fn _head(self, st: *ChainExpr::Step, f: *FunctionDecl?) -> *Expr {
        var tok = Token()
        if st->is_operator() {
            if st->op_tokens.size() == 0 {
                kairo::std::ice_fail(
                    "ExtensionLowering: an operator step with no tokens",
                )
            }

            tok = st->op_tokens[0]
        } else {
            if st->name == &null {
                kairo::std::ice_fail(
                    "ExtensionLowering: a named step with no name",
                )
            }

            tok = unwrap!(st->name)->name
        }

        var *head = NamedIdentExpr::create(self.ctx, st->range, tok)
        head->resolved_decl = f
        // The step's written generic arguments go with it: a dependent call
        // has no instance, and they are all EmitIR has to spell.
        head->generic_args = st->generic_args
        return head
    }

    /// # the receiver

    /// Argument zero: a pointer for a named member, the object for an
    /// operator, in either case of exactly the extension's target type.
    priv fn _receiver(self,
                      obj:     *Expr?,
                      f:       *FunctionDecl,
                      ext:     *ExtensionDecl,
                      via_ptr: bool) -> *Expr? {
        var *x? = self.tu.strip_parens(obj)
        var *up? = self._upcast_to(
            f,
            ext,
            self._object_type(unwrap!(obj), via_ptr),
        )

        if f->is_operator && up == &null {
            if via_ptr {
                return self.deref(unwrap!(obj))
            }

            if self._is_self(x) {
                return self.deref(self._self_ptr(x))
            }

            if self._addressable(obj) || f->is_const() { // `const X&` binds the prvalue.
                return obj
            }

            return self.deref(self._addr(unwrap!(obj), true))
        }

        var *p? = self._pointer_to(obj, x, via_ptr)
        if up != &null {
            p = self.synth.cast_to(unwrap!(p)->range, p, up, CastMode::Default)
        }

        return if (f->is_operator) => (self.deref(unwrap!(p))) else => p
    }

    /// A pointer to the receiver object, in whatever form it already has one.
    priv fn _pointer_to(self, obj: *Expr?, x: *Expr?, via_ptr: bool) -> *Expr? {
        if via_ptr {
            return obj
        }

        if self._is_self(x) {
            return self._self_ptr(x)
        }

        if self._is_deref(x) {
            return cast<UnaryOperatorExpr>(unwrap!(x))->operand
        }

        return self._addr(unwrap!(obj), !self._addressable(obj))
    }

    /// The pointer type to cast the receiver to when it is not the target
    /// itself (a member found through a base), or null. A generic
    /// extension's target is the instance of it that the receiver derives.
    priv fn _upcast_to(self, f: *FunctionDecl, ext: *ExtensionDecl, obj: *Type?) -> *Type? {
        if obj == &null || ext->target == &null || unwrap!(ext->target)->canonical == &null {
            return &null
        }

        var *tgt? = if (decl_generic_params(ext).size() > 0) => (canon_unqual(
                        Substitution(self.sc).extension_receiver(ext, obj),
                    ))
                    else => canon_unqual(unwrap!(ext->target)->canonical)
        if obj == tgt {
            return &null
        }

        var *pointee? = if (f->is_const()) => (self.sc->types->qualified(
                            tgt,
                            QUAL_CONST,
                        ))
                        else => tgt
        return self.sc->types->pointer(pointee)
    }

    /// True when `e` names an object C++ will take the address of. A write of
    /// a place that is none yields none, so `(v[i] = x).m()` reads a copy of the
    /// lane, as `v[i].m()` does.
    priv fn _addressable(self, e_in: *Expr?) -> bool {
        var *e? = self.tu.strip_parens(e_in)
        if e == &null {
            return false
        }

        var *written? = write_target(e)
        if written != &null && !self._addressable(written) {
            return false
        }

        match e->kind {
            case ExprKind::NamedIdentExpr {
                var *d? = cast<NamedIdentExpr>(e)->resolved_decl
                return d != &null
                    && (isa<VariableDecl>(d) || isa<ParamDecl>(d) || isa<FieldDecl>(d))
            } case ExprKind::ChainExpr {
                return self._chain_addressable(cast<ChainExpr>(e))
            } case ExprKind::UnaryOperatorExpr {
                return self._is_deref(e)
            } case ExprKind::UnsafeExpr {
                return self._addressable(cast<UnsafeExpr>(e)->operand)
            } case ExprKind::StmtExpr {
                return false
            } case ExprKind::SubscriptExpr {
                // a lane is no object: `v[i].m()` gets the lane's value, materialized
                var *sub = cast<SubscriptExpr>(e)
                if !is_null_addr(sub->base) && as_lane(sub->base->type_) != &null {
                    return false
                }

                return e->value_category == Expr::ValueCategory::LValue
            } default { // a builtin `[]`, a `T&` result.
                return e->value_category == Expr::ValueCategory::LValue
            }
        }
    }

    /// `a.b.c` is addressable iff its root is. A `->` re-roots it at a
    /// dereference; a `::` step roots it at what it names; a variant is a
    /// value, never an object.
    priv fn _chain_addressable(self, c: *ChainExpr) -> bool {
        var ok = false
        if c->base != &null {
            ok = self._is_self(self.tu.strip_parens(c->base)) || self._addressable(c->base)
        }

        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st = c->steps.get(i)
            var *d? = st->resolved_decl
            match st->access_kind {
                case ChainExpr::AccessKind::Arrow {
                    ok = true
                } case ChainExpr::AccessKind::ColonColon {
                    ok = d != &null && (isa<VariableDecl>(d) || isa<FieldDecl>(d))
                } default { // `.`: a member of whatever the root is.
                    0
                }
            }

            if d != &null && isa<EnumVariantDecl>(d) {
                ok = false
            }

            // a bit-field has no address: a receiver reads it into a temporary
            var *fd? = dyn_cast_if_present<FieldDecl>(d)
            if fd != &null && fd->is_bitfield {
                ok = false
            }
        }

        return ok
    }

    priv fn _is_self(self, e: *Expr?) -> bool {
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(e)
        if ni == &null {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(ni->resolved_decl)
        return p != &null && p->is_self
    }

    priv fn _is_deref(self, e: *Expr?) -> bool {
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(e)
        return u != &null
            && u->is_prefix()
            && u->resolved_op == &null
            && u->op_token.kind == TokenKind::OpStar
    }

    /// `self` read as what it is in C++: a pointer to the receiver. A fresh
    /// node, typed as the pointer; EmitIR spells it `this` or `self`.
    priv fn _self_ptr(self, s_in: *Expr?) -> *Expr {
        var *s = cast<NamedIdentExpr>(unwrap!(s_in))
        if s->type_ == &null {
            kairo::std::ice_fail(
                "ExtensionLowering: untyped `self`; ExprTyper gate failure",
            )
        }

        var *use = NamedIdentExpr::create(self.ctx, s->range, s->name)
        use->resolved_decl  = s->resolved_decl
        use->type_          = self.sc->types->pointer(self._object(s->type_))
        use->value_category = Expr::ValueCategory::RValue
        return use
    }

    /// `&e`, or with `materialize` the address of `e`'s materialized
    /// temporary (`__kairo_tmp(e)`). Keeps `e`'s cv: a const object's
    /// address is a `*const T`.
    priv fn _addr(self, e: *Expr, materialize: bool) -> *Expr {
        if e->type_ == &null {
            kairo::std::ice_fail(
                "ExtensionLowering: untyped receiver; ExprTyper gate failure",
            )
        }

        var *u = UnaryOperatorExpr::create(
            self.ctx,
            e->range,
            e,
            self.synth.punct(e->range, TokenKind::OpAmp),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->type_          = self.sc->types->pointer(self._object(e->type_))
        u->value_category = Expr::ValueCategory::RValue
        u->materialize    = materialize
        return u
    }

    /// `*p`, an lvalue of what `p` points to.
    fn deref(self, p: *Expr) -> *Expr {
        var *pt? = if (p->type_ != &null) => (self.tu.pointee(canon_unqual(p->type_))) else => &null
        if pt == &null {
            kairo::std::ice_fail(
                "ExtensionLowering: dereferencing a receiver that is not a pointer",
            )
        }

        var *d = UnaryOperatorExpr::create(
            self.ctx,
            p->range,
            p,
            self.synth.punct(p->range, TokenKind::OpStar),
            UnaryOperatorExpr::Fix::Prefix,
        )

        d->type_          = pt
        d->value_category = Expr::ValueCategory::LValue
        return d
    }

    /// The object a C++ reference names; anything else as it is, cv kept.
    priv fn _object(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        if isa<CXXLValueRefType>(t) {
            return cast<CXXLValueRefType>(t)->referee
        }

        if isa<CXXRValueRefType>(t) {
            return cast<CXXRValueRefType>(t)->referee
        }

        return t
    }

    /// The receiver's object type, unqualified, for the upcast test.
    priv fn _object_type(self, obj: *Expr, via_ptr: bool) -> *Type? {
        var *t? = self._object(obj->type_)
        if t == &null {
            return &null
        }

        if via_ptr {
            t = self.tu.pointee(canon_unqual(t))
        }

        return if (t != &null) => (canon_unqual(t)) else => &null
    }
}
