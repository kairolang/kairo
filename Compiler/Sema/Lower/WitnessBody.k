/// --- The Kairo Project ------------------- Sema/Lower/WitnessBody.k --- ///
///
/// Witness members a conformer has no member for, built as Kairo.
///
///   \detail
///     A tuple and an enum with payloads meet Eq's `op ==` and the Hash lang
///     item's `hash` with no member to call (ConformanceChecking::
///     _is_tuple_slot, _is_adt_slot): the row's witness is the requirement
///     itself. This pass builds each such member's body as lowered Kairo and
///     puts it on the row (ConformanceRow::bodies). EmitWitness prints it as
///     the member's body, through the printer every lowered body goes
///     through:
///
///       enum with payloads  self == o  ->  self's variant == o's variant
///                           hash       ->  h.write_usize(self's variant as usize)
///       tuple               self == o  ->  self._0 == o._0 && self._1 == o._1 ...
///                           hash       ->  each element's `hash`, in element order
///
///     `==` ignores the payloads (enums.mdx), so equal values hash equal. The
///     variant is read the way the layout keeps it (EnumLayoutQuery). A tuple
///     element is compared in place when its own `==` is a builtin's
///     (ConformanceRow::in_place), else through its witness, as every element's
///     `hash` is.
///
///     A row is program-wide, and the conformer's record is closed in its own
///     TU, so the body lives on the row: an enum or a tuple element from any
///     module, a library or a cache gets the same one. A TU that sees the row
///     (ConformanceRow::seen_by) builds it, once the enum is laid out, as a
///     function of that TU, so its names spell through that TU's table
///     wherever the witness is printed. An enum whose own TU has not lowered
///     yet (across an import cycle) waits for a later TU that sees the row.
///
///     The receiver is a plain parameter typed as EmitWitness declares it,
///     `Self` for `==` and `*Self` for `hash`, so the body reads it as any
///     parameter and codegen has nothing to choose.
///
///   Phase: LOWER, last: what it builds is already the form codegen renders,
///   and no other pass meets it. Again at the end of M2
///   (Sema::_stage_mono_instantiate), for a row recorded after the lowerings.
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

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::ConformanceRow
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_is_requirement,
    payload_enum_of,
}
import AST::LangItems::LowerTargets
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_unqual,
}
import AST::Node::Casting::dyn_cast
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    CompoundStmt,
    ExpressionStmt,
    ReturnStmt,
}
import AST::Visitor::ASTWriter::ListBuilder
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::EnumLayoutQuery
import Sema::Lower::Extension::ExtensionLowering
import Sema::Lower::FnForward::FnForward
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class WitnessBodyLowering {
    pub var  sc:    *SemaContext
    priv var ctx:   *ASTContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    priv var fwd:   FnForward

    fn WitnessBodyLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
        self.fwd   = FnForward(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::WitnessBody)
        self.build()
    }

    /// The bodies of every row this TU sees that has none yet and can have
    /// them here (_ready).
    fn build(self) {
        if self.sc->tu == &null {
            return
        }

        var rows: [*ConformanceRow]
        self.sc->instances->rows_without_bodies(self.sc->ctx->fid, &rows)
        for var i: usize = 0; i < rows.size(); ++i {
            if !self._ready(rows[i]) {
                continue
            }

            var bodies: [*FunctionDecl?]
            self._build(rows[i], &bodies)
            self.sc->instances->row_set_bodies(rows[i], &bodies)
        }
    }

    /// `row`'s bodies can be built now: an enum with payloads is laid out
    /// (EnumLayoutQuery reads its variant). A row that gets none (_build) is
    /// ready at once.
    priv fn _ready(self, row: *ConformanceRow) -> bool {
        var *c? = row->conformer
        if !row->ok || c == &null || unwrap!(c)->is_dependent() {
            return true
        }

        var *en? = payload_enum_of(c)
        return en == &null || EnumLayoutQuery(self.sc).has_layout(en)
    }

    /// `row`'s bodies, parallel to its witnesses: one for each requirement
    /// the conformer meets with the requirement itself and has no builtin
    /// operator for, null for every other. None for a row that is not a
    /// tuple's or an enum with payloads'.
    priv fn _build(self, row: *ConformanceRow, out: *[*FunctionDecl?]) {
        var *c? = row->conformer
        if !row->ok || c == &null || unwrap!(c)->is_dependent() || !row->bodied() {
            return
        }

        for var i: usize = 0; i < row->witnesses.size(); ++i {
            var *m? = if (i < row->reqs.size()) => (dyn_cast<FunctionDecl>(
                          row->reqs[i],
                      ))
                      else => &null
            if m == &null
                || !decl_is_requirement(row->witnesses[i])
                || !self.tu.is_tuple_requirement(m) {
                out->push(&null)
                continue
            }

            out->push(self._body(row, unwrap!(m)))
        }
    }

    /// The function whose body is requirement `m`'s member on `row`: `m`'s
    /// parameters, named and typed as the witness member declares them
    /// (EmitWitness::_member_decl), `Self` the conformer. A function of
    /// this TU that no list holds: nothing else lowers or emits it.
    priv fn _body(self, row: *ConformanceRow, m: *FunctionDecl) -> *FunctionDecl {
        var at                = m->range
        var dc: *DeclContext? = self.sc->tu
        var *f = FunctionDecl::create_synth(
            self.ctx,
            at,
            self.synth.ident(at, self.tu.decl_name(m)),
            dc,
        )

        f->semantic_dc        = dc
        f->lexical_dc         = dc
        f->is_implicit        = true
        f->is_this_definition = true
        f->return_type        = m->return_type

        var ps                 = ListBuilder<*ParamDecl>(self.ctx)
        var recv:  *ParamDecl? = null
        var other: *ParamDecl? = null
        for var k: usize = 0; k < m->params.size(); ++k {
            var *p = m->params[k]
            if is_null_addr(p) {
                continue
            }

            var *q = self.fwd.clone_param(p)
            q->semantic_dc = f
            q->lexical_dc  = f
            q->is_self     = false
            q->name = self.synth.ident(
                at,
                if (p->is_self) => (LowerTargets::witness_receiver_name())
                else => LowerTargets::witness_param(
                    self.tu.param_name(p),
                    p->name.imm != u32::MAX,
                    p->index as usize,
                    k,
                ),
            )

            // The receiver is `const Self&` for an operator and `const Self*`
            // for a method (EmitWitness::_receiver); `==`'s operand is Self
            // too; `hash`'s Hasher stays.
            if p->is_self && !m->is_operator {
                q->type_ = self.sc->types->pointer(row->conformer)
            } else if p->is_self || m->is_operator {
                q->type_ = row->conformer
            }

            if p->is_self {
                recv = q
            } else {
                other = q
            }

            ps.push(q)
        }

        ps.freeze_into(&f->params)
        if recv == &null {
            kairo::std::ice_fail(
                "WitnessBodyLowering: a tuple or enum requirement with no receiver; TypeUtil::is_tuple_requirement admits only Eq's `op ==` and Hash's `hash`",
            )
        }

        var stmts = ListBuilder<*Stmt>(self.ctx)
        if m->is_operator {
            if other == &null {
                kairo::std::ice_fail(
                    "WitnessBodyLowering: `op ==` with no operand",
                )
            }

            stmts.push(
                ReturnStmt::create(
                    self.ctx,
                    at,
                    self._eq(row, m, at, unwrap!(recv), unwrap!(other)),
                ),
            )
        } else {
            self._hash(row, m, at, unwrap!(recv), other, &stmts)
        }

        var *blk = CompoundStmt::create(self.ctx, at)
        stmts.freeze_into(&blk->body)
        f->body_block = blk
        return f
    }

    /// `recv == o`: the variants (an enum with payloads), or every element
    /// in order, stopping at the first unequal one (a tuple).
    priv fn _eq(self,
                row:  *ConformanceRow,
                m:    *FunctionDecl,
                at:   SourceRange,
                recv: *ParamDecl,
                o:    *ParamDecl) -> *Expr {
        var *en? = payload_enum_of(row->conformer)
        if en != &null {
            var *cmp = EnumLayoutQuery(self.sc).same_variant(
                at,
                self._self(m, at, recv),
                self.fwd.param_use(o, at),
                unwrap!(en),
                self.synth.punct(at, TokenKind::OpEqualEqual),
            )

            return self._bool(cmp)
        }

        var all:  *Expr? = null
        var elems        = self.tu.tuple_elems(row->conformer)
        for var i: usize = 0; i < elems.size(); ++i {
            var *et = elems[i]
            var *l  = self._elem(row, at, self._self(m, at, recv), i, et)
            var *r  = self._elem(row, at, self.fwd.param_use(o, at), i, et)
            var e: *Expr = if (self.sc->instances->row_in_place(row, et, m)) => (self._bin(
                               at,
                               l,
                               r,
                               TokenKind::OpEqualEqual,
                           ))
                           else => self._through(row, m, at, et, l, r)
            all = if (all == &null) => (e) else => self._bin(at, unwrap!(all), e, TokenKind::OpAmpAmp)
        }

        if all == &null {
            kairo::std::ice_fail(
                "WitnessBodyLowering: a tuple with no elements; a tuple record has tuple_arity > 0",
            )
        }

        return unwrap!(all)
    }

    /// `hash`'s statements: the variant fed to the Hasher `h` (an enum with
    /// payloads), or each element's `hash` into it, in element order (a
    /// tuple). With no Hasher (the one-word library) an enum returns the
    /// variant as the hash.
    priv fn _hash(self,
                  row:  *ConformanceRow,
                  m:    *FunctionDecl,
                  at:   SourceRange,
                  recv: *ParamDecl,
                  h:    *ParamDecl?,
                  out:  *ListBuilder<*Stmt>) {
        var *en? = payload_enum_of(row->conformer)
        if en != &null {
            var *v = self.synth.cast_to(
                at,
                EnumLayoutQuery(self.sc).variant_of(at, self._self(m, at, recv), unwrap!(en)),
                self.sc->builtin(BuiltinKind::USize),
                CastMode::Default,
            )

            if h == &null {
                out->push(ReturnStmt::create(self.ctx, at, v))
                return
            }

            var *wu  = self._write_usize(unwrap!(h))
            var args = ListBuilder<*Expr>(self.ctx)
            args.push(v)
            var *call = self.synth.member_call(
                at,
                self.fwd.param_use(unwrap!(h), at),
                wu,
                &args,
                self.synth.result_type(wu),
            )

            out->push(ExpressionStmt::create(self.ctx, at, call))
            return
        }

        if h == &null {
            kairo::std::ice_fail(
                "WitnessBodyLowering: a tuple's `hash` with no Hasher; the Hash lang item a tuple meets takes one",
            )
        }

        var elems = self.tu.tuple_elems(row->conformer)
        for var i: usize = 0; i < elems.size(); ++i {
            var *et = elems[i]
            var *call = self._through(
                row,
                m,
                at,
                et,
                self._elem(row, at, self._self(m, at, recv), i, et),
                self._inout(at, unwrap!(h)),
            )

            out->push(ExpressionStmt::create(self.ctx, at, call))
        }
    }

    /// The receiver `recv` as the object: `*self` for a method's pointer.
    priv fn _self(self, m: *FunctionDecl, at: SourceRange, recv: *ParamDecl) -> *Expr {
        var *use = self.fwd.param_use(recv, at)
        return if (m->is_operator) => (use) else => ExtensionLowering(self.sc).deref(use)
    }

    /// Element `i` of tuple `x`, typed `et`.
    priv fn _elem(self,
                  row: *ConformanceRow,
                  at:  SourceRange,
                  x:   *Expr,
                  i:   usize,
                  et:  *Type) -> *Expr {
        var *fd? = self.tu.tuple_field(row->conformer, i)
        if fd == &null {
            kairo::std::ice_fail(
                "WitnessBodyLowering: a tuple element with no field",
            )
        }

        var *f = self.synth.field_of(at, x, fd, et)
        return if (LowerSynth::atomic_place(f)) => (self.synth.atomic_load(f)) else => f
    }

    /// `m` called on element type `et` through its witness of `row`'s
    /// interface, `recv` the element, `arg` the rest: the call
    /// ExtensionLowering makes of a requirement call through a bound.
    priv fn _through(self,
                     row:  *ConformanceRow,
                     m:    *FunctionDecl,
                     at:   SourceRange,
                     et:   *Type,
                     recv: *Expr,
                     arg:  *Expr) -> *Expr {
        var *head = NamedIdentExpr::create(
            self.ctx,
            at,
            self.synth.ident(at, self.tu.decl_name(m)),
        )

        head->resolved_decl = m
        var *call = CallExpr::create(self.ctx, at, head)
        var args  = ListBuilder<*Expr>(self.ctx)
        args.push(arg)
        args.freeze_into(&call->args)
        var ext = ExtensionLowering(self.sc)
        ext.witness_call(
            call,
            head,
            canon_unqual(et),
            row->iface,
            ext.witness_receiver(recv, m, false),
            0,
        )

        call->type_ = if (m->is_operator) => (self.sc->builtin(
                          BuiltinKind::Bool,
                      ))
                      else => self.synth.result_type(m)
        call->value_category = Expr::ValueCategory::RValue
        return call
    }

    /// `&h` as an `@inout` argument: the mode marker, which passes `h`
    /// itself (CallTyping::_commit_marker).
    priv fn _inout(self, at: SourceRange, h: *ParamDecl) -> *Expr {
        var *use = self.fwd.param_use(h, at)
        var *u = UnaryOperatorExpr::create(
            self.ctx,
            at,
            use,
            self.synth.punct(at, TokenKind::OpAmp),
            UnaryOperatorExpr::Fix::Prefix,
        )

        u->is_mode_marker = true
        u->type_          = use->type_
        u->value_category = Expr::ValueCategory::LValue
        return u
    }

    /// The Hasher's `write_usize`, which hashes a variant.
    priv fn _write_usize(self, h: *ParamDecl) -> *FunctionDecl {
        var cands: [*Decl]
        var name = DeclName::ident(
            self.sc->imm_table()->intern_ident_copy(
                LowerTargets::hasher_write_usize(),
            ),
        )

        MemberLookup(self.sc).lookup(self.tu.param_value_type(h), name, &cands)
        var f: *FunctionDecl? = null
        for var i: usize = 0; i < cands.size() && f == &null; ++i {
            f = dyn_cast<FunctionDecl>(cands[i])
        }

        if f == &null {
            kairo::std::ice_fail(
                "WitnessBodyLowering: the Hasher declares no write_usize; Lib/builtin's hash.k does",
            )
        }

        return unwrap!(f)
    }

    /// `l <tok> r`, a builtin compare or `&&`.
    priv fn _bin(self, at: SourceRange, l: *Expr, r: *Expr, tok: TokenKind) -> *Expr {
        return self._bool(
            BinaryOperatorExpr::create(
                self.ctx,
                at,
                l,
                r,
                self.synth.punct(at, tok),
            ),
        )
    }

    /// `e`, typed as the `bool` rvalue a compare is.
    priv fn _bool(self, e: *Expr) -> *Expr {
        e->type_          = self.sc->builtin(BuiltinKind::Bool)
        e->value_category = Expr::ValueCategory::RValue
        return e
    }
}
