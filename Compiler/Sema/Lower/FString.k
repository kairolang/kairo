/// --- The Kairo Project ------------------------- Sema/Lower/FString.k --- ///
///
/// Every f-string becomes one FmtBuf and straight-line puts.
///
///   \detail
///       f"x={x:>4} v={v}"        // x: i32, v: Vec2 with a user `repr`
///     ->
///       ({
///           var __kairo_arg0 = (v).repr()
///           var __kairo_fmt0 = FmtBuf(16 + __kairo_arg0.len)
///           __kairo_fmt0.text("x=" as unsafe *const u8, 2, 2)
///           __kairo_fmt0.put_i32(x, 0x0400000000000004)
///           __kairo_fmt0.text(" v=" as unsafe *const u8, 3, 3)
///           __kairo_fmt0.put_str(__kairo_arg0, 0)
///           __kairo_fmt0.finish()
///       })
///
///     Every fact the compiler knows is a constant at the call: the text
///     bytes and their counts, the packed spec, the capacity bound (the
///     literal bytes plus each kind's widest print, plus each string's `len`
///     read at run time). Nothing is dispatched on and nothing is parsed.
///
///     X decided everything (`fmt_holes`): the put for each hole, the
///     conversion applied first, the cast, the spec. This pass mints.
///
///   \par Order
///     A hole that is impure, converted, a string, or an address-printed
///     prvalue is bound to a `__kairo_argN` local first, in source order; a
///     pure primitive is read in place unless SequenceLowering's rule
///     (SeqPlan::plan, the holes as operands) binds it: it reads state and a
///     later hole has an effect, so `f"{G}{bump()}"` reads `G` first. So
///     `f"{a()}{b()}"` calls a, then b, and `f"{v}"` on a prvalue record has
///     an address to print. An address-printed lvalue is a place to the
///     rule: its address is bound in order when a later effect could change
///     which object it names (`f"{*p}{repoint()}"`). A string hole is bound
///     by `auto&&` (the string cannot be copied); when the rule binds it, it
///     is put at its turn instead of read late: the buffer is made there and
///     every hole up to it is put, so `f"{S}{set_s()}{S}"` prints the old S
///     first. A deferred hold that the rule binds is put the same way, as a
///     string instance's hold is a borrow too. A string bound after that
///     point is not in the bound; the buffer grows for it. A record
///     temporary a string hole reads through a pointer
///     (`*make().text_ptr()`) is bound into the block ahead of the hole, so
///     it lives until `finish()` like any temporary of a full expression.
///
///   \par Deferred holes
///     A hole whose value's type is a generic body's (FormatHole::deferred:
///     a `T`, or a member result through a `: type` parameter) is bound by
///     forwarding reference and put by `::__kairo_fmt_put(buf, arg, name,
///     len, 0)` (CallExpr::fmt_dyn), the preamble template that picks the
///     put at each instance. Every one is first held, in source order, by
///     `::__kairo_fmt_put(e, tag)` (_deferred_hold), which binds per
///     instance what the concrete hole would have: a copy, a borrowed
///     string, a `repr()` or `op as` string called at its turn, a record.
///
///   \par Postcondition
///     No StringLiteralExpr with is_format() reaches StringLowering or
///     codegen. An f-string with no holes is retyped as a plain literal and
///     left for StringLowering.
///
///   Phase: LOWER, after OperatorLowering, before StringLowering.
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

import AST::Kind::ExprKind::to_string
import AST::LangItems::{
    FormatKind,
    LowerTargets,
    WellKnownType,
    fmt_spec_base,
    fmt_spec_fill,
    fmt_spec_prec1,
    fmt_spec_width,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
}
import AST::Node::Casting::dyn_cast_if_present
import AST::Node::Declarations::{
    FunctionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ParenExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    FormatHole,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    DeclStmt,
    ExpressionStmt,
}
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import Lexer::Immediate::Immediate
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::EffectPropagation::panic_home
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Sequence::SeqPlan
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::LaneRules::as_lane
import Sema::Type::TypeUtil::TypeUtil
import Token::TokenKind::TokenKind

pub class FStringLowering derives ASTWriter<FStringLowering> {
    pub var  sc: *SemaContext
    priv var tu: TypeUtil
    /// Every local this pass makes comes from plan.synth: one counter, or a
    /// `__kairo_argK` _keep_temp binds repeats one made here (CL001E).
    priv var plan: SeqPlan
    /// The deferred holes' value types of the function being lowered, so
    /// far: its FunctionDecl::fmt_deps. A closure's count as its function's.
    priv var _deps: [*Type]

    pub fn FStringLowering(self, sc: *SemaContext) {
        self.sc   = sc
        self.ctx  = sc->ctx
        self.tu   = TypeUtil(sc)
        self.plan = SeqPlan(sc)
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var saved = self.plan.enter_fn(n)
        var sd    = self._deps.copy()
        self._deps.clear()
        var out = ASTWriter<FStringLowering>::transform_function_decl(self, n)
        if self._deps.size() > 0 {
            unwrap!(panic_home(n))->fmt_deps.from_buf(
                unsafe (unwrap!(self._deps.c_ptr_mutable()) as unsafe *(*Type)),
                self._deps.size(),
                self.ctx,
            )
        }

        self._deps = sd
        self.plan.leave_fn(saved)
        return out
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::FString)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<FStringLowering>::run(self, run_tu)
    }

    /// # the rewrite

    fn transform_string_literal_expr(self, n: *StringLiteralExpr) -> *Expr {
        // Holes first: an f-string inside a hole lowers inside its parent.
        var *out = ASTWriter<FStringLowering>::transform_string_literal_expr(
            self,
            n,
        )

        if !n->is_format() {
            return out
        }

        if n->is_poisoned() || n->type_ == &null {
            return out
        }

        if n->imm == &null {
            kairo::std::ice_fail(
                "FStringLowering: f-string with no immediate data",
            )
        }

        if n->parts.size() == 0 {
            return self._retype_plain(n)
        }

        if n->fmt_holes.size() != n->parts.size() {
            kairo::std::ice_fail(
                "FStringLowering: hole facts not parallel to parts; LiteralTyping must record one per hole",
            )
        }

        if n->fmt_ctor == &null
            || n->fmt_text == &null
            || n->fmt_finish == &null
            || n->fmt_len == &null {
            kairo::std::ice_fail(
                "FStringLowering: FmtBuf members unbound; LiteralTyping must bind them",
            )
        }

        var *str_t?          = self.tu.string_type()
        var no_args: [*Type]
        var *buf_t? = self.tu.lang_record(WellKnownType::FmtBuf, &no_args)

        if str_t == &null || buf_t == &null {
            kairo::std::ice_fail(
                "FStringLowering: string / FmtBuf lang items unbound",
            )
        }

        var *usize_t? = self.sc->builtin(BuiltinKind::USize)

        var stmts                      = self.list_builder<*Stmt>()
        var args:     [*Expr] // per hole: what the put reads.
        var lane_vds: [*VariableDecl?] // per hole: a lane vector's bound copy, or null.
        var lens:     [*VariableDecl] // the string locals whose `len` joins the bound.

        // Which holes evaluation order binds, the holes as one node's
        // operands: a deferred or converted hole runs a call of its own. An
        // address-printed lvalue is a place: what an effect can change is
        // which object it names, not its bytes.
        var ops:    [*Expr]
        var places: [u8]
        var forced: [u8]
        for var i: usize = 0; i < n->parts.size(); ++i {
            var h = n->fmt_holes.get(i)
            ops.push(n->parts[i])
            places.push(
                (h->by_addr && !h->deferred && n->parts[i]->is_lvalue()) as u8,
            )

            forced.push((h->deferred || h->conv != &null) as u8)
        }

        var early: [u8]
        self.plan.plan(&ops, &early, &places, &forced)

        // The static bound comes first: a hole put at its turn sizes the
        // buffer before the later holes are bound.
        var bound      = self.static_bound(n)
        var text: [u8]

        var buf:  *VariableDecl? = null
        var done: usize          = 0    // holes put so far.

        // 1. Bind, in source order.
        for var i: usize = 0; i < n->parts.size(); ++i {
            var *h                      = n->fmt_holes.get(i)
            var *e                      = n->parts[i]
            var at                      = e->range
            var arg:     *Expr?         = null
            var lane_vd: *VariableDecl? = null

            if h->deferred {
                // A generic body's value: held at its turn, in source order,
                // as its instance's concrete hole binds it (_deferred_hold);
                // a converted concrete hole calls its `repr()` here too, early
                // or not. Its type is the instance's, so it is never named.
                // The hold reads an lvalue: a prvalue is bound by `auto&&`
                // first, or a record held by reference would outlive it.
                var *place = e
                if !e->is_lvalue() {
                    place = self._bound(at, &null, e, true, &stmts)
                } else {
                    self._keep_temp(e, &stmts)
                }

                arg = self._bound(
                    at,
                    &null,
                    self._deferred_hold(place, unwrap!(str_t)),
                    true,
                    &stmts,
                    e->is_lvalue() && !LowerSynth::pure(e),
                )
            } else if h->conv != &null {
                // `(e).repr()` / `(e).op as()`: a string, bound.
                var *recv = ParenExpr::create(self.ctx, at, e)
                recv->adopt_sema(e)
                var none = self.list_builder<*Expr>()
                var *call = self.plan.synth.member_call(
                    at,
                    recv,
                    h->conv,
                    &none,
                    str_t,
                )

                var *vd = self.plan.synth.local(at, "arg", str_t, call)
                stmts.push(DeclStmt::create(self.ctx, at, vd))

                lens.push(vd)
                arg = self.plan.synth.use_of(
                    vd,
                    at,
                    Expr::ValueCategory::LValue,
                )
            } else if h->kind == FormatKind::String {
                if e->is_lvalue() {
                    self._keep_temp(e, &stmts)
                }

                // Read twice (its len, then its bytes): one local.
                var *vd = self.plan.synth.local(at, "arg", str_t, e)
                // The two-word string is move-only: the hole reads it where
                // it is (a temporary lives to the end of the block), so it
                // is put at its turn when a later hole could write it.
                vd->place_ref = self.sc->well_known->two_word()
                // The temporaries a call in the hole hands by reference to
                // what it returns a pointer into live as long as the read.
                vd->header_scope = e->is_lvalue() && !LowerSynth::pure(e)
                stmts.push(DeclStmt::create(self.ctx, at, vd))

                lens.push(vd)
                arg = self.plan.synth.use_of(
                    vd,
                    at,
                    Expr::ValueCategory::LValue,
                )
            } else if h->by_addr {
                // The value's address: its own if it has one, a local's if not.
                // A place a later hole's effect could move (`*p` after `p`
                // changes) is taken now, its address bound in order.
                var lv   = e->is_lvalue()
                var *obj = e
                if !lv {
                    obj = self._bound(
                        at,
                        self.tu.as_value(e->type_),
                        e,
                        false,
                        &stmts,
                    )
                }

                arg = self.plan.synth.cast_to(
                    at,
                    self.plan.synth.addr_of(obj),
                    usize_t,
                    CastMode::Unsafe,
                )

                if lv && (i < early.size() && early[i] != 0 || !LowerSynth::pure(e)) {
                    arg = self._bound(at, usize_t, unwrap!(arg), false, &stmts)
                }
            } else if h->lanes > 0 {
                // A lane vector or mask is read once, at its turn, and its
                // lanes are put from that copy.
                var *vd = self.plan.synth.local(
                    at,
                    "arg",
                    self.tu.as_value(e->type_),
                    e,
                )

                stmts.push(DeclStmt::create(self.ctx, at, vd))
                lane_vd = vd
                arg = self.plan.synth.use_of(
                    vd,
                    at,
                    Expr::ValueCategory::LValue,
                )
            } else {
                arg = e
                if i < early.size() && early[i] != 0 || !LowerSynth::pure(e) {
                    arg = self._bound(
                        at,
                        self.tu.as_value(e->type_),
                        e,
                        false,
                        &stmts,
                    )
                }

                if h->cast_to != &null {
                    // A pointer to usize is a reinterpretation; an enum to its
                    // underlying integer is a static_cast.
                    var mode = if (h->kind == FormatKind::Ptr) => (CastMode::Unsafe)
                               else => CastMode::Default
                    arg = self.plan.synth.cast_to(at, arg, h->cast_to, mode)
                }
            }

            args.push(arg)
            lane_vds.push(lane_vd)

            // A borrowed string, or a generic hold (a string instance is
            // borrowed too), that a later hole's effect could write: its
            // bytes go into the buffer now, with every hole before it.
            var borrowed = h->deferred || h->conv == &null && h->kind == FormatKind::String
            if borrowed && i < early.size() && early[i] != 0 {
                if buf == &null {
                    buf = self._buffer(n, bound, &lens, &stmts)
                }

                done = self._puts(n, unwrap!(buf), &args, &lane_vds, done, i + 1, &stmts)
            }
        }

        // 2. The buffer, sized once: the static bound plus the len of every
        // string bound so far. A string bound after a put at its turn is
        // not in it; the buffer grows for it.
        if buf == &null {
            buf = self._buffer(n, bound, &lens, &stmts)
        }

        // 3. Text and puts, in order.
        self._puts(n, unwrap!(buf), &args, &lane_vds, done, n->parts.size(), &stmts)

        self._text_after(n, &text, true)
        self._flush_text(n, unwrap!(buf), &text, &stmts)

        // 4. The value.
        var fargs = self.list_builder<*Expr>()
        var *fin = self.plan.synth.member_call(
            n->range,
            self.plan.synth.use_of(unwrap!(buf), n->range, Expr::ValueCategory::LValue),
            n->fmt_finish,
            &fargs,
            str_t,
        )

        stmts.push(ExpressionStmt::create(self.ctx, n->range, fin))
        return self.plan.synth.stmt_expr(n, &stmts, n->type_)
    }

    /// The `__kairo_fmtN` local, declared in `stmts`, sized to `bound` plus
    /// the run-time len of each of `lens`.
    priv fn _buffer(self,
                    n:     *StringLiteralExpr,
                    bound: u64,
                    lens:  *[*VariableDecl],
                    stmts: *ListBuilder<*Stmt>) -> *VariableDecl {
        var *usize_t? = self.sc->builtin(BuiltinKind::USize)
        var cap: *Expr = self.plan.synth.int_literal(
            n->range,
            bound,
            BuiltinKind::USize,
        )

        for var i: usize = 0; i < lens->size(); ++i {
            var none = self.list_builder<*Expr>()
            var *len = self.plan.synth.member_call(
                n->range,
                self.plan.synth.use_of(
                    (*lens)[i],
                    n->range,
                    Expr::ValueCategory::LValue,
                ),
                n->fmt_len,
                &none,
                usize_t,
            )

            var *sum = BinaryOperatorExpr::create(
                self.ctx,
                n->range,
                cap,
                len,
                self.plan.synth.punct(n->range, TokenKind::OpPlus),
            )

            sum->type_          = usize_t
            sum->value_category = Expr::ValueCategory::RValue
            cap                 = sum
        }

        var no_args: [*Type]
        var *buf_t? = self.tu.lang_record(WellKnownType::FmtBuf, &no_args)
        var cargs   = self.list_builder<*Expr>()
        cargs.push(cap)
        var *buf = self.plan.synth.local(
            n->range,
            "fmt",
            buf_t,
            self.plan.synth.ctor_call(
                n->range,
                n->fmt_ctor,
                to_string(WellKnownType::FmtBuf),
                &cargs,
                buf_t,
            ),
        )

        stmts->push(DeclStmt::create(self.ctx, n->range, buf))
        return buf
    }

    /// The text and put of holes `from` up to `to` (exclusive) into `buf`,
    /// in order; returns `to`. Each hole's text is flushed before its put,
    /// so no bytes are pending between two calls.
    priv fn _puts(self,
                  n:     *StringLiteralExpr,
                  buf:   *VariableDecl,
                  args:  *[*Expr],
                  lanes: *[*VariableDecl?],
                  from:  usize,
                  to:    usize,
                  stmts: *ListBuilder<*Stmt>) -> usize {
        var text: [u8]
        for var i: usize = from; i < to; ++i {
            var *h = n->fmt_holes.get(i)
            var *e = n->parts[i]
            self._text_before(n, i, &text)
            self._flush_text(n, buf, &text, stmts)

            if h->deferred {
                stmts->push(
                    ExpressionStmt::create(
                        self.ctx,
                        e->range,
                        self._deferred_put(buf, (*args)[i], h, e),
                    ),
                )

                continue
            }

            // f256 / f512: `v.fmt_put_(&fmt, spec)`, the class's own put
            // (FormatHole::on_value). C++ spells the builtin as the class,
            // so the value is a receiver of it there.
            if h->on_value {
                var vargs = self.list_builder<*Expr>()
                vargs.push(
                    self.plan.synth.addr_of(
                        self.plan.synth.use_of(
                            buf,
                            e->range,
                            Expr::ValueCategory::LValue,
                        ),
                    ),
                )

                vargs.push(
                    self.plan.synth.int_literal(
                        e->range,
                        h->spec,
                        BuiltinKind::U64,
                    ),
                )

                var *vput = self.plan.synth.member_call(
                    e->range,
                    (*args)[i],
                    h->put,
                    &vargs,
                    self.sc->builtin(BuiltinKind::Void),
                )

                stmts->push(ExpressionStmt::create(self.ctx, e->range, vput))
                continue
            }

            if h->lanes > 0 {
                self._lane_puts(n, buf, h, unwrap!((*lanes)[i]), e->range, &text, stmts)
                continue
            }

            var pargs = self.list_builder<*Expr>()
            pargs.push((*args)[i])
            if h->kind == FormatKind::Ptr {
                var name: [u8]
                LowerSynth::push_string(self._ptr_name(e), &name)

                pargs.push(self._bytes_arg(e->range, &name))
                pargs.push(
                    self.plan.synth.int_literal(
                        e->range,
                        name.size() as u64,
                        BuiltinKind::USize,
                    ),
                )
            }

            pargs.push(
                self.plan.synth.int_literal(e->range, h->spec, BuiltinKind::U64),
            )

            var *put = self.plan.synth.member_call(
                e->range,
                self.plan.synth.use_of(
                    buf,
                    e->range,
                    Expr::ValueCategory::LValue,
                ),
                h->put,
                &pargs,
                self.sc->builtin(BuiltinKind::Void),
            )

            stmts->push(ExpressionStmt::create(self.ctx, e->range, put))
        }

        return to
    }

    /// A lane hole's text: `[`, then each lane of the copy `vd` put with the
    /// lane type's put and the hole's spec, `, ` between, then `]`.
    /// The brackets and separators are never padded.
    priv fn _lane_puts(self,
                       n:     *StringLiteralExpr,
                       buf:   *VariableDecl,
                       h:     *FormatHole,
                       vd:    *VariableDecl,
                       at:    SourceRange,
                       text:  *[u8],
                       stmts: *ListBuilder<*Stmt>) {
        var *lv? = as_lane(vd->type_)
        if lv == &null {
            kairo::std::ice_fail(
                "FStringLowering: a lane hole whose copy is no lane vector; FormatRule invariant",
            )
        }

        var lk = if (lv->is_mask) => (BuiltinKind::Bool) else => lv->lane
        for var k: u32 = 0; k < h->lanes; ++k {
            text->push(if (k == 0) => ('[' as u8) else => (',' as u8))
            if k > 0 {
                text->push(' ' as u8)
            }

            self._flush_text(n, buf, text, stmts)
            var *rd = SubscriptExpr::create(
                self.ctx,
                at,
                self.plan.synth.use_of(vd, at, Expr::ValueCategory::LValue),
                self.plan.synth.int_literal(at, k as u64, BuiltinKind::USize),
            )

            rd->in_bounds      = true
            rd->type_          = self.sc->builtin(lk)
            rd->value_category = Expr::ValueCategory::LValue
            var pargs = self.list_builder<*Expr>()
            pargs.push(rd)
            pargs.push(
                self.plan.synth.int_literal(at, h->spec, BuiltinKind::U64),
            )

            var *put = self.plan.synth.member_call(
                at,
                self.plan.synth.use_of(buf, at, Expr::ValueCategory::LValue),
                h->put,
                &pargs,
                self.sc->builtin(BuiltinKind::Void),
            )

            stmts->push(ExpressionStmt::create(self.ctx, at, put))
        }

        text->push(']' as u8)
        self._flush_text(n, buf, text, stmts)
    }

    /// `init` bound to a fresh `__kairo_argN` local in `stmts`, `auto&&`
    /// when `place_ref`; returns the read of it. `lives`: the temporaries of
    /// `init` live to the end of the f-string (VariableDecl::header_scope).
    priv fn _bound(self,
                   at:        SourceRange,
                   t:         *Type?,
                   init:      *Expr,
                   place_ref: bool,
                   stmts:     *ListBuilder<*Stmt>,
                   lives:     bool = false) -> *Expr {
        var *vd = self.plan.synth.local(at, "arg", t, init)
        vd->place_ref    = place_ref
        vd->header_scope = lives
        stmts->push(DeclStmt::create(self.ctx, at, vd))
        return self.plan.synth.use_of(vd, at, Expr::ValueCategory::LValue)
    }

    /// Lvalue hole `e` read through a pointer a record temporary's method
    /// returned (`*make().text_ptr()`, `make().ptr()->name`): `auto&&` keeps
    /// a prvalue alive, not the object a pointer points into, so the
    /// temporary would end at the hole's own `;` while the puts still read
    /// through it. The temporary is bound into the f-string's block first
    /// (SeqPlan::extend_receiver_temp) and lives until `finish()`, the end
    /// of the f-string's full expression.
    priv fn _keep_temp(self, e: *Expr, stmts: *ListBuilder<*Stmt>) {
        var *x? = self.tu.strip_parens(e)
        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
        if u != &null
            && u->is_prefix()
            && u->resolved_op == &null
            && u->op_token.kind == TokenKind::OpStar {
            self.plan.extend_receiver_temp(u->operand, stmts, "arg")
            return
        }

        // `make().text` is a field of the prvalue itself: `auto&&` extends
        // that one, only a pointer step in between loses it.
        var *ch? = dyn_cast_if_present<ChainExpr>(x)
        if ch != &null
            && ch->base != &null
            && unwrap!(ch->base)->type_ != &null
            && self.plan.pointer_typed(ch->base) {
            self.plan.extend_receiver_temp(e, stmts, "arg")
        }
    }

    /// `::__kairo_fmt_put(e, static_cast<S*>(nullptr))`, lvalue `e` of a
    /// deferred hole held at its turn: per instance a copy of a builtin,
    /// pointer or enum, a string borrowed, a record's `repr()` or `op as`
    /// string called here, and any other record the object itself, read
    /// where it is as a non-copyable operand is. The two-argument overload
    /// of LowerTargets::fmt_dyn; the null `*str_t` only names the string
    /// type for the `op as` row. `e` must be an lvalue, or a record's result
    /// would be a reference to a temporary that ends at the `;`.
    priv fn _deferred_hold(self, e: *Expr, str_t: *Type) -> *Expr {
        var at      = e->range
        var *str_p? = self.sc->types->pointer(str_t)
        var *tag    = NullLiteralExpr::create(self.ctx, at, true)
        tag->type_          = str_p
        tag->value_category = Expr::ValueCategory::RValue

        var cargs = self.list_builder<*Expr>()
        cargs.push(e)
        cargs.push(self.plan.synth.cast_to(at, tag, str_p, CastMode::Unsafe))
        return self._fmt_dyn_call(at, &cargs, e->type_)
    }

    /// `::__kairo_fmt_put(buf, arg, name, len, 0)` for a deferred hole
    /// (FormatHole::deferred): C++ picks the put at each instance
    /// (LowerTargets::fmt_dyn). The name is what an address print shows
    /// when the instance has none of its own (InstanceEntry::fmt_types):
    /// the body's spelling, by the concrete rule. The value type is kept
    /// for the instances (FunctionDecl::fmt_deps).
    priv fn _deferred_put(self, buf: *VariableDecl, arg: *Expr, h: *FormatHole, e: *Expr) -> *Expr {
        var at         = e->range
        var name: [u8]
        var spelled = if (e->type_ == &null) => ("value") else => self._ptr_name(e)
        LowerSynth::push_string(spelled, &name)
        self._note_dep(e->type_)
        var cargs = self.list_builder<*Expr>()
        cargs.push(self.plan.synth.use_of(buf, at, Expr::ValueCategory::LValue))
        cargs.push(arg)
        cargs.push(self._bytes_arg(at, &name))
        cargs.push(
            self.plan.synth.int_literal(
                at,
                name.size() as u64,
                BuiltinKind::USize,
            ),
        )

        cargs.push(self.plan.synth.int_literal(at, h->spec, BuiltinKind::U64))
        return self._fmt_dyn_call(
            at,
            &cargs,
            self.sc->builtin(BuiltinKind::Void),
        )
    }

    /// A deferred hole's dependent value type, canonical, once.
    priv fn _note_dep(self, t: *Type?) {
        var *v? = self.tu.object_of(t)
        if v == &null || !unwrap!(v)->is_dependent() {
            return
        }

        for var i: usize = 0; i < self._deps.size(); ++i {
            if self._deps[i] == v {
                return
            }
        }

        self._deps.push(unwrap!(v))
    }

    /// `::__kairo_fmt_put(cargs...)` typed `t` (CallExpr::fmt_dyn): the
    /// callee is a placeholder EmitIR spells as LowerTargets::fmt_dyn.
    priv fn _fmt_dyn_call(self, at: SourceRange, cargs: *ListBuilder<*Expr>, t: *Type?) -> *Expr {
        var *callee = NamedIdentExpr::create(
            self.ctx,
            at,
            self.plan.synth.ident(at, LowerTargets::fmt_dyn()),
        )

        var *call = CallExpr::create(self.ctx, at, callee)
        cargs->freeze_into(&call->args)
        call->fmt_dyn        = true
        call->type_          = t
        call->value_category = Expr::ValueCategory::RValue
        return call
    }

    /// `f"plain"`: a literal with a prefix it does not need. StringLowering
    /// decodes it (`\{` included, unconditionally).
    priv fn _retype_plain(self, n: *StringLiteralExpr) -> *Expr {
        // Format dropped, Raw kept: the set without its Format bit.
        n->string_kind.clear(StringLiteralExpr::StringKind::Format)
        return n
    }

    /// # text

    /// `__kairo_fmtK.text("..." as unsafe *const u8, n, cp)` for the pending
    /// bytes, if any.
    priv fn _flush_text(self,
                        n:     *StringLiteralExpr,
                        buf:   *VariableDecl,
                        text:  *[u8],
                        stmts: *ListBuilder<*Stmt>) {
        if text->size() == 0 {
            return
        }

        var args = self.list_builder<*Expr>()
        args.push(self._bytes_arg(n->range, text))
        args.push(
            self.plan.synth.int_literal(
                n->range,
                text->size() as u64,
                BuiltinKind::USize,
            ),
        )

        args.push(
            self.plan.synth.int_literal(
                n->range,
                LowerSynth::cp_count(*text) as u64,
                BuiltinKind::USize,
            ),
        )

        var *call = self.plan.synth.member_call(
            n->range,
            self.plan.synth.use_of(buf, n->range, Expr::ValueCategory::LValue),
            n->fmt_text,
            &args,
            self.sc->builtin(BuiltinKind::Void),
        )

        stmts->push(ExpressionStmt::create(self.ctx, n->range, call))
        text->clear()
    }

    /// A byte literal as a `*const u8` argument: the C++ literal is
    /// `const char*`, the parameter is `const unsigned char*`.
    priv fn _bytes_arg(self, at: SourceRange, bytes: *[u8]) -> *Expr {
        var *pu8? = self.sc->types->pointer(
            self.sc->types->qualified(
                self.sc->builtin(BuiltinKind::U8),
                QUAL_CONST,
            ),
        )

        return self.plan.synth.cast_to(
            at,
            self.plan.synth.bytes_literal(at, bytes, pu8),
            pu8,
            CastMode::Unsafe,
        )
    }

    /// # holes across a chain
    ///
    ///   Adjacent literals join whatever their prefixes, so a hole can
    ///   sit in any segment of the chain: `"a" f"b{x}" r"\c" f"{y}"`. Each
    ///   segment's text is decoded under its own prefix (its Raw bit), and
    ///   the segments with no hole are text whole.

    /// Hole `i`'s segment; `k` becomes its index within that segment.
    priv fn _seg(self,
                 n:        *StringLiteralExpr,
                 i:        usize,
                 @inout k: usize) -> unsafe *Immediate::StringData {
        k = n->hole_index(i)
        var unsafe *seg = n->hole_segment(i)
        if seg == &null {
            kairo::std::ice_fail(
                "FStringLowering: a part with no hole in the chain; the parser must push one per hole",
            )
        }

        return seg
    }

    /// Raw offset of hole `k`'s `{` in `seg`.
    priv fn _open(self, seg: unsafe *Immediate::StringData, k: usize) -> u32 {
        var r = (*(seg->exprs.begin() + k)).1
        return r.start.raw() - 1
    }

    /// Raw offset of hole `k`'s `}` in `seg`: past the spec, the doc text,
    /// or the expression, whichever the hole has.
    priv fn _close(self, seg: unsafe *Immediate::StringData, k: usize) -> u32 {
        var *hs = &seg->holes[k]
        if hs->spec.is_valid() {
            return hs->spec.end.raw()
        }

        if hs->doc.is_valid() {
            return hs->doc.end.raw()
        }

        return (*(seg->exprs.begin() + k)).1.end.raw()
    }

    priv fn _range(self, a: u32, b: u32) -> SourceRange {
        if b <= a {
            return SourceRange::invalid()
        }

        return SourceRange::from_bounds(
            SourceLocation::from_raw(a),
            SourceLocation::from_raw(b),
        )
    }

    /// The literal bytes before hole `i`, decoded, then the hole's own
    /// `{x=}` text, verbatim. When the hole opens a segment, the bytes before
    /// it are the rest of the previous hole's segment and every segment
    /// between, whole.
    priv fn _text_before(self, n: *StringLiteralExpr, i: usize, out: *[u8]) {
        var        k:   usize = 0
        var unsafe *seg       = self._seg(n, i, &k)
        var        from       = seg->body.start.raw()
        if k > 0 {
            from = self._close(seg, k - 1) + 1
        } else {
            var unsafe *s = n->imm
            if i > 0 {
                var pk: usize = 0
                s = self._seg(n, i - 1, &pk)
                self._decode(
                    n,
                    s,
                    self._range(self._close(s, pk) + 1, s->body.end.raw()),
                    out,
                )

                s = n->next_segment(s)
            }

            while s != &null && s != seg {
                self._decode_whole(n, s, out)
                s = n->next_segment(s)
            }
        }

        self._decode(n, seg, self._range(from, self._open(seg, k)), out)
        self.plan.synth.copy_text(seg->holes[k].doc, &*out)
    }

    /// The bytes after the last hole, then every segment after its own. With
    /// `consume` the chain is spent (one FmtBuf now holds it all).
    priv fn _text_after(self, n: *StringLiteralExpr, out: *[u8], consume: bool) {
        var        k:   usize = 0
        var unsafe *seg       = self._seg(n, n->parts.size() - 1, &k)
        self._decode(
            n,
            seg,
            self._range(self._close(seg, k) + 1, seg->body.end.raw()),
            out,
        )

        var unsafe *s = n->next_segment(seg)
        while s != &null {
            self._decode_whole(n, s, out)
            s = n->next_segment(s)
        }

        if consume {
            n->imm->next = u32::MAX
        }
    }

    /// `seg`'s Raw bit: the node's for the first segment (its kind is the
    /// head's), the segment's own prefix for every other.
    priv fn _raw(self, n: *StringLiteralExpr, seg: unsafe *Immediate::StringData) -> bool {
        if seg == n->imm {
            return n->is_raw()
        }

        return seg->prefix_kind.has(Immediate::TextPrefixKind::Raw)
    }

    priv fn _decode(self,
                    n:   *StringLiteralExpr,
                    seg: unsafe *Immediate::StringData,
                    r:   SourceRange,
                    out: *[u8]) {
        if !self.plan.synth.decode_text(r, self._raw(n, seg), out) {
            kairo::std::ice_fail(
                "FStringLowering: escape the lexer accepted but the decoder does not know; keep Lexer::is_valid_escape and LowerSynth::decode_text in step",
            )
        }
    }

    /// A segment with no hole, all of it: owned text as is, else its body.
    priv fn _decode_whole(self,
                          n:   *StringLiteralExpr,
                          seg: unsafe *Immediate::StringData,
                          out: *[u8]) {
        if seg->has_owned_text() {
            for var i: usize = 0; i < (seg->owned_len as usize); ++i {
                out->push(seg->owned_ptr[i])
            }

            return
        }

        self._decode(n, seg, seg->body, out)
    }

    /// Every literal byte of the f-string, for the bound: exactly the text
    /// step 3 emits. The text itself is re-derived there; the bytes here are
    /// counted only, and the chain is not spent.
    priv fn _collect_text(self, n: *StringLiteralExpr, scratch: *[u8], bound: *u64) {
        for var i: usize = 0; i < n->parts.size(); ++i {
            self._text_before(n, i, scratch)
        }

        self._text_after(n, scratch, false)
        *bound += (scratch->size() as u64)
        scratch->clear()
    }

    /// # the bound

    /// The bytes the buffer reserves before any string's run-time `len`:
    /// each hole's widest print plus every literal byte. kals shows this
    /// number on hover, so it must stay the one `_buffer` is given.
    /// Needs a checked f-string with at least one hole.
    pub fn static_bound(self, n: *StringLiteralExpr) -> u64 {
        var bound: u64 = 0
        for var i: usize = 0; i < n->parts.size(); ++i {
            bound += self._max_bytes(n->fmt_holes.get(i), n->parts[i])
        }

        var text: [u8]
        self._collect_text(n, &text, &bound)
        return bound
    }

    /// Whether hole `h`'s run-time string `len` joins the reserve: a string,
    /// or a `repr()` / `op as` result. A deferred hole is the instance's and
    /// only grows the buffer. Must match the holes step 1 pushes to `lens`.
    pub fn adds_len(self, h: *FormatHole) -> bool {
        return !h->deferred && ((h->conv != &null) || (h->kind == FormatKind::String))
    }

    /// The pointee's spelling for `{p}`, the value's for the address form.
    priv fn _ptr_name(self, e: *Expr) -> string {
        return self.tu.addr_name(self.tu.as_value(e->type_))
    }

    /// The most bytes this hole can print. Wider than any output, never
    /// narrower: the puts still check, but a taken check is a realloc.
    priv fn _max_bytes(self, h: *FormatHole, e: *Expr) -> u64 {
        var width: u64 = fmt_spec_width(h->spec)
        var prec1: u64 = fmt_spec_prec1(h->spec)
        var fill:  u64 = fmt_spec_fill(h->spec)
        var base:  u64 = fmt_spec_base(h->spec)
        var m:     u64 = 0
        // The instance's: a guess. A short buffer only grows.
        if h->deferred {
            return 32
        }

        match h->kind {
            case FormatKind::Bool {
                m = 5
            } case FormatKind::Char { // quoted, escaped.
                m = 6
            } case FormatKind::Byte {
                m = 4
            } case FormatKind::String { // the quotes of `?`; bytes are runtime.
                m = 2
            } case FormatKind::Ptr {
                m = (self._ptr_name(e).size() as u64) + 22
            } case FormatKind::I8, FormatKind::U8 {
                m = self._int_max(8, base)
            } case FormatKind::I16, FormatKind::U16 {
                m = self._int_max(16, base)
            } case FormatKind::I32, FormatKind::U32 {
                m = self._int_max(32, base)
            } case FormatKind::I64, FormatKind::U64 {
                m = self._int_max(64, base)
            } case FormatKind::ISize, FormatKind::USize {
                m = self._int_max(64, base)
            } case FormatKind::I128, FormatKind::U128 {
                m = self._int_max(128, base)
            } case FormatKind::I256, FormatKind::U256 {
                m = self._int_max(256, base)
            } case FormatKind::I512, FormatKind::U512 {
                m = self._int_max(512, base)
            } default {
                // Every float: `%.*Lg` / `%.*Le` of an f80 at precision p.
                var p: u64 = if (prec1 != 0) => (prec1 - 1) else => 6
                m = p + 16
            }
        }

        // Width pads in codepoints; a multibyte fill is up to four bytes each.
        var fill_bytes: u64 = 1
        if fill >= 0x10000 {
            fill_bytes = 4
        } else if fill >= 0x800 {
            fill_bytes = 3
        } else if fill >= 0x80 {
            fill_bytes = 2
        }

        var padded = width * fill_bytes
        var one    = if (padded > m) => (padded) else => m
        // a lane hole: each lane, plus `[`, `]` and a `, ` between lanes
        return if (h->lanes > 0) => ((h->lanes as u64) * (one + 2)) else => one
    }

    /// Digits plus sign plus `0x`: base 10 from the width's decimal digit
    /// count, bases 2/8/16 from bits.
    priv fn _int_max(self, bits: u64, base: u64) -> u64 {
        if base == 1 {
            return bits / 4 + 3
        }

        if base == 2 {
            return (bits + 2) / 3 + 3
        }

        if base == 3 {
            return bits + 3
        }

        match bits {
            case 8 {
                return 4
            } case 16 {
                return 6
            } case 32 {
                return 11
            } case 64 {
                return 21
            } case 128 {
                return 40
            } case 256 {
                return 79
            } default {
                return 156
            }
        }
    }
}
