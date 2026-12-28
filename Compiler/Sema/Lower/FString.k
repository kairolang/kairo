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
///     (`*make().text_ptr()`) is bound into the block ahead of the hole.
///     SequenceLowering keeps it, like every temporary a hole makes, to the
///     end of the statement the f-string stands in.
///
///   \par Writing into a buffer
///     `b.write(f"...")` (FmtBuf::write, `b` a FmtBuf or a pointer to one)
///     makes no buffer and no string: `b` is bound once by reference, ahead
///     of the holes as the call reads it, then one `reserve` of the bound,
///     then the text and puts onto `b` itself; the call is `void`. Every
///     hole that reads state is read before the first byte goes in, so a
///     hole sees `b` as it was before the call. A borrowed hole that would
///     have to be put at its turn keeps the string form, and so does one
///     that is neither a string literal nor a plain name (`f"{b.view()}"`):
///     its bytes may be `b`'s own, which the `reserve` can move. A
///     receiver whose type derives FmtBuf keeps the string form too, as its
///     own members could hide the ones written here.
///
///   \par Borrowed views
///     An f-string passed straight (parentheses aside) to a `const s: string`
///     parameter, inside a function or closure body, is built in a FmtBuf
///     declared just before the statement that holds it, in that
///     statement's block (`var __kairo_fmtK = FmtBuf()`), and the call gets
///     its `view()`: no heap string, no copy. Its holes and puts stay where
///     the f-string is, so nothing is reordered; each evaluation clears the
///     buffer first, so a loop reuses its storage. The statements a body
///     must lead with (a scoped allocator's guard, a base initializer) keep
///     leading, and the buffer dies inside any allocator scope it was made
///     in. A base initializer's or delegating call's arguments keep the
///     string form: a mem-initializer cannot read a body local.
///     Sound because a `const` string parameter is borrowed and cannot be
///     moved out of (SC182E on a return, a store, a copy into a local or a
///     by-value argument): no callee keeps the bytes past the call. One
///     f-string node has one buffer per frame, and its view is consumed by
///     the call before the node can run again.
///
///   \par Deferred holes
///     A hole whose value's type is a generic body's (FormatHole::deferred:
///     a `T`, or a member result through a `: type` parameter) is bound by
///     forwarding reference and put by `::__kairo_fmt_put(buf, arg, name,
///     len, 0)` (CallExpr::fmt_dyn), the preamble template that picks the
///     put at each instance. A concrete struct or enum goes the same way,
///     so its text is written in one place. Every one is first held, in source order, by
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

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::ConformanceRow
import AST::DeclFacts::{
    decl_extension_of,
    decl_generic_params,
}
import AST::ExprFacts::callee_decl
import AST::Kind::ExprKind::to_string
import AST::LangItems::{
    FMT_DEBUG,
    FMT_SHIFT_FLAGS,
    FormatKind,
    LangMembers,
    LowerTargets,
    WellKnownType,
    fmt_spec_base,
    fmt_spec_fill,
    fmt_spec_flags,
    fmt_spec_prec1,
    fmt_spec_width,
    to_string,
}
import AST::Mixin::Annotation::VisibilityKind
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
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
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
import Sema::Check::BaseInit::base_init_ctor_of
import Sema::Check::EffectPropagation::panic_home
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Lower::Sequence::SeqPlan
import Sema::Resolve::AccessCheck::AccessCheck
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
    /// The declarations of the borrowed views' buffers (\par Borrowed
    /// views) made in the statement being walked, for just before it;
    /// _host_on while a statement list of a body is walked (not a
    /// parameter's default, a base initializer or a nested declaration).
    priv var _host:    [*Stmt]
    priv var _host_on: bool    = false
    /// The next transform_stmt is an element of a statement list.
    priv var _list_elem: bool = false
    /// Inside a base initializer's or delegating call's arguments.
    priv var _in_init: bool = false
    /// The f-strings the call being walked passes to a `const string`
    /// parameter (_mark_views); each is taken by its own lowering.
    priv var _views: [*StringLiteralExpr]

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

    fn transform_closure_expr(self, n: *ClosureExpr) -> *Expr {
        var on = self._host_on
        self._host_on = false
        var *out = ASTWriter<FStringLowering>::transform_closure_expr(self, n)
        self._host_on = on
        return out
    }

    /// A declaration other than a variable (a nested function, a type) has
    /// no statement of the enclosing body to put a buffer before.
    fn transform_decl(self, d: *Decl?) -> [*Decl] {
        if dyn_cast_if_present<VariableDecl>(d) != &null {
            return ASTWriter<FStringLowering>::transform_decl(self, d)
        }

        var on = self._host_on
        self._host_on = false
        var out = ASTWriter<FStringLowering>::transform_decl(self, d)
        self._host_on = on
        return out
    }

    /// Each statement of a body's list may hold borrowed views; their
    /// buffers go just before it (transform_stmt).
    fn rebuild_stmt_list(self, old: *FrozenList<*Stmt>) {
        var on    = self._host_on
        var le    = self._list_elem
        var views = self._views.copy()
        self._views.clear()
        self._host_on   = !self._in_init
        self._list_elem = true
        ASTWriter<FStringLowering>::rebuild_stmt_list(self, old)
        self._host_on   = on
        self._list_elem = le
        self._views     = views.copy()
    }

    /// A statement of a list, with the buffers of the views made in it
    /// declared ahead of it in the same list, so a loop header's view
    /// buffer is made before the loop.
    fn transform_stmt(self, sn: *Stmt?) -> [*Stmt] {
        if !self._list_elem {
            return ASTWriter<FStringLowering>::transform_stmt(self, sn)
        }

        self._list_elem = false
        var outer = self._host.copy()
        self._host.clear()
        var out = ASTWriter<FStringLowering>::transform_stmt(self, sn)
        if self._host.size() > 0 {
            var all = self._host.copy()
            for var i: usize = 0; i < out.size(); ++i {
                all.push(out[i])
            }

            out = all.copy()
        }

        self._host      = outer.copy()
        self._list_elem = true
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

        if self._take_view(n) {
            var *v? = self._view(n)
            if v != &null {
                return unwrap!(v)
            }
        }

        return unwrap!(self._lower(n, n, &null))
    }

    /// Whether _mark_views noted `n`; the note is spent.
    priv fn _take_view(self, n: *StringLiteralExpr) -> bool {
        for var i: usize = 0; i < self._views.size(); ++i {
            if self._views[i] == n {
                self._views[i] = self._views[self._views.size() - 1]
                self._views.pop()
                return self._host_on
            }
        }

        return false
    }

    /// The f-strings call `n` passes straight to a `const string`
    /// parameter of the function it calls (\par Borrowed views), noted.
    priv fn _mark_views(self, n: *CallExpr) {
        if !self._host_on {
            return
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        if f == &null || n->arg_map.size() != f->params.size() {
            return
        }

        var *str_o? = self.tu.object_of(self.tu.string_type())
        for var p: usize = 0; p < f->params.size(); ++p {
            var *pd = *f->params.get(p)
            var a   = *n->arg_map.get(p)
            if !pd->is_const || pd->is_pack || a < 0 || (a as usize) >= n->args.size() {
                continue
            }

            if str_o == &null || self.tu.object_of(pd->type_) != str_o {
                continue
            }

            var *lit? = dyn_cast_if_present<StringLiteralExpr>(
                self.tu.strip_parens(*n->args.get(a as usize)),
            )

            if lit != &null && lit->is_format() && lit->parts.size() > 0 {
                self._views.push(unwrap!(lit))
            }
        }
    }

    /// `n` built in a fresh FmtBuf declared before its statement, read as its
    /// `view()` (\par Borrowed views); null when it keeps the string form.
    priv fn _view(self, n: *StringLiteralExpr) -> *Expr? {
        var no_args: [*Type]
        var *buf_t? = self.tu.lang_record(WellKnownType::FmtBuf, &no_args)
        var *ctor?  = self.tu.lang_ctor(WellKnownType::FmtBuf, 0, false)
        if buf_t == &null
            || ctor == &null
            || self._member(LangMembers::fmtbuf_view()) == &null
            || self._member(LangMembers::fmtbuf_clear()) == &null {
            return &null
        }

        var cargs = self.list_builder<*Expr>()
        var *vd = self.plan.synth.local(
            n->range,
            "fmt",
            buf_t,
            self.plan.synth.ctor_call(
                n->range,
                ctor,
                to_string(WellKnownType::FmtBuf),
                &cargs,
                buf_t,
            ),
        )

        var *out? = self._lower(
            n,
            n,
            self.plan.synth.use_of(vd, n->range, Expr::ValueCategory::LValue),
            true,
        )

        if out != &null {
            self._host.push(DeclStmt::create(self.ctx, n->range, vd))
        }

        return out
    }

    /// `b.write(f"...")`: the f-string's text and puts go straight onto `b`
    /// (\par Writing into a buffer). Any other call is walked as usual.
    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        if base_init_ctor_of(n) != &null {
            var on = self._host_on
            var ii = self._in_init
            self._host_on = false
            self._in_init = true
            var *out = ASTWriter<FStringLowering>::transform_call_expr(self, n)
            self._host_on = on
            self._in_init = ii
            return out
        }

        var *lit? = self._write_arg(n)
        if lit == &null {
            self._mark_views(n)
            return ASTWriter<FStringLowering>::transform_call_expr(self, n)
        }

        n->callee = self.transform_child(n->callee)
        ASTWriter<FStringLowering>::transform_string_literal_expr(
            self,
            unwrap!(lit),
        )

        var *into? = self._write_place(n->callee)
        if into != &null {
            var *done? = self._lower(unwrap!(lit), n, into)
            if done != &null {
                return unwrap!(done)
            }
        }

        *n->args.get(0) = unwrap!(self._lower(unwrap!(lit), unwrap!(lit), &null))
        return n
    }

    /// The f-string with holes that call `n` hands FmtBuf::write as its one
    /// argument, through `.` or `->`; null for any other call.
    priv fn _write_arg(self, n: *CallExpr) -> *StringLiteralExpr? {
        if n->args.size() != 1 {
            return &null
        }

        var *lit? = dyn_cast_if_present<StringLiteralExpr>(
            self.tu.strip_parens(*n->args.get(0)),
        )

        if lit == &null
            || !lit->is_format()
            || lit->is_poisoned()
            || lit->type_ == &null
            || lit->imm == &null
            || lit->parts.size() == 0 {
            return &null
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 || ch->has_optional_chaining() {
            return &null
        }

        var ak = ch->steps.get(ch->steps.size() - 1)->access_kind
        if ak != ChainExpr::AccessKind::Dot && ak != ChainExpr::AccessKind::Arrow {
            return &null
        }

        var *w? = self.tu.lang_member(
            WellKnownType::FmtBuf,
            LangMembers::fmtbuf_write(),
            true,
        )

        if w == &null
            || callee_decl(n) != w
            || self._member(LangMembers::fmtbuf_reserve()) == &null {
            return &null
        }

        return lit
    }

    /// FmtBuf's method `name` (LangMembers), or null.
    priv fn _member(self, const name: string) -> *Decl? {
        return self.tu.lang_member(WellKnownType::FmtBuf, name.copy(), true)
    }

    /// The FmtBuf callee `b.write` / `p->write` is called on, as a place
    /// (`*p` through a pointer); null when the chain has no receiver or
    /// the receiver's type is not FmtBuf itself.
    priv fn _write_place(self, callee: *Expr) -> *Expr? {
        var *ch? = dyn_cast_if_present<ChainExpr>(callee)
        if ch == &null {
            return &null
        }

        var *recv? = self.plan.synth.chain_receiver(unwrap!(ch))
        if recv == &null || unwrap!(recv)->type_ == &null {
            return &null
        }

        var *place? = recv
        var *pt?    = self.tu.pointee(unwrap!(recv)->type_)
        if pt != &null {
            place = self.plan.synth.deref(unwrap!(recv)->range, unwrap!(recv), pt)
        }

        // A type deriving FmtBuf could hide the members the puts name.
        var no_args: [*Type]
        var *buf_t? = self.tu.lang_record(WellKnownType::FmtBuf, &no_args)
        if place == &null
            || buf_t == &null
            || self.tu.object_of(unwrap!(place)->type_) != self.tu.object_of(buf_t) {
            return &null
        }

        return place
    }

    /// Checked f-string `n` with holes, lowered in place of `site`: into a
    /// FmtBuf of its own whose `finish()` is the value, or, with `into` (a
    /// FmtBuf place), onto that buffer with no value. Null only with `into`,
    /// when a borrowed hole would be put at its turn: the buffer would show
    /// that text before a later hole runs, so the caller makes a string.
    ///
    /// `as_view`: `into` is a statement's view buffer (\par Borrowed views),
    /// cleared first, and the value is its `view()`.
    priv fn _lower(self,
                   n:       *StringLiteralExpr,
                   site:    *Expr,
                   into:    *Expr?,
                   as_view: bool = false) -> *Expr? {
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

            // A plain enum's hold copies the value and calls nothing.
            forced.push(
                (h->deferred && h->kind == FormatKind::None || h->conv != &null) as u8,
            )
        }

        var early: [u8]
        self.plan.plan(&ops, &early, &places, &forced)
        if into != &null {
            for var i: usize = 0; i < early.size(); ++i {
                if early[i] != 0 && self._borrowed(n->fmt_holes.get(i)) {
                    return &null
                }
            }

            // The holes are borrowed across the `reserve`, which can move
            // the receiver's bytes: only text that cannot be them stays.
            for var i: usize = 0; !as_view && i < n->parts.size(); ++i {
                if self._borrowed(n->fmt_holes.get(i)) && !self._not_receivers(n->parts[i]) {
                    return &null
                }
            }
        }

        // The static bound comes first: a hole put at its turn sizes the
        // buffer before the later holes are bound.
        var bound      = self.static_bound(n)
        var text: [u8]

        var buf:  *VariableDecl? = null
        var done: usize          = 0    // holes put so far.

        // The buffer written into, bound by reference before any hole: the
        // call reads its receiver first.
        var target: *VariableDecl? = null
        if into != &null {
            target = self.plan.synth.local(site->range, "fmt", buf_t, into)
            unwrap!(target)->place_ref = true
            stmts.push(DeclStmt::create(self.ctx, site->range, unwrap!(target)))
            if as_view {
                stmts.push(
                    ExpressionStmt::create(
                        self.ctx,
                        site->range,
                        self._call_on(site->range, unwrap!(target), LangMembers::fmtbuf_clear(), &null),
                    ),
                )
            }
        }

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
                    self._deferred_hold(place, h, unwrap!(str_t)),
                    true,
                    &stmts,
                    e->is_lvalue() && !LowerSynth::pure(e),
                )
            } else if h->conv != &null {
                // `(e).repr()` / `(e).op as()`: a string, bound.
                var *call = self._conv_call(at, e, unwrap!(h->conv), str_t)
                var *vd   = self.plan.synth.local(at, "arg", str_t, call)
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
                // it is (a temporary lives at least as long as the block), so it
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
                // Written into a buffer, a hole that reads state is read
                // before the first byte goes in: it may read that buffer.
                arg = e
                if i < early.size() && early[i] != 0
                    || !LowerSynth::pure(e)
                    || target != &null && !LowerSynth::constant_value(e) {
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
            if self._borrowed(h) && i < early.size() && early[i] != 0 {
                if buf == &null {
                    buf = self._buffer(n, bound, &lens, &stmts, target)
                }

                done = self._puts(n, unwrap!(buf), &args, &lane_vds, done, i + 1, &stmts)
            }
        }

        // 2. The buffer, sized once: the static bound plus the len of every
        // string bound so far. A string bound after a put at its turn is
        // not in it; the buffer grows for it.
        if buf == &null {
            buf = self._buffer(n, bound, &lens, &stmts, target)
        }

        // 3. Text and puts, in order.
        self._puts(n, unwrap!(buf), &args, &lane_vds, done, n->parts.size(), &stmts)

        self._text_after(n, &text, true)
        self._flush_text(n, unwrap!(buf), &text, &stmts)

        if target != &null && !as_view {
            return self.plan.synth.stmt_expr(site, &stmts, site->type_)
        }

        if target != &null {
            stmts.push(
                ExpressionStmt::create(
                    self.ctx,
                    n->range,
                    self._call_on(n->range, unwrap!(target), LangMembers::fmtbuf_view(), str_t),
                ),
            )

            return self.plan.synth.stmt_expr(site, &stmts, n->type_)
        }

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
        return self.plan.synth.stmt_expr(site, &stmts, n->type_)
    }

    /// `buf.<name>(arg)` (no argument when `arg` is null), FmtBuf's method
    /// `name`, typed `t` (void when null).
    priv fn _call_on(self,
                     at:         SourceRange,
                     buf:        *VariableDecl,
                     const name: string,
                     t:          *Type?,
                     arg:        *Expr? = null) -> *Expr {
        var args = self.list_builder<*Expr>()
        if arg != &null {
            args.push(unwrap!(arg))
        }

        var *ty? = t
        if ty == &null {
            ty = self.sc->builtin(BuiltinKind::Void)
        }

        return self.plan.synth.member_call(
            at,
            self.plan.synth.use_of(buf, at, Expr::ValueCategory::LValue),
            self._member(name),
            &args,
            ty,
        )
    }

    /// A string literal or a plain variable or parameter name: a hole whose
    /// bytes are not a FmtBuf's being written. A name bound to a FmtBuf's
    /// view is FmtBuf::view's own limit (valid until written again).
    priv fn _not_receivers(self, e0: *Expr) -> bool {
        var *e? = self.tu.strip_parens(e0)
        if dyn_cast_if_present<StringLiteralExpr>(e) != &null {
            return true
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(e)
        if id == &null {
            return false
        }

        var *d? = unwrap!(id)->resolved_decl
        return dyn_cast_if_present<VariableDecl>(d) != &null
            || dyn_cast_if_present<ParamDecl>(d) != &null
    }

    /// A hole bound by reference, so read where it is: a string, or a
    /// generic hold (a string instance's is a borrow too). A plain enum's
    /// hold, whose `kind` is its number's, is a copy.
    priv fn _borrowed(self, h: *FormatHole) -> bool {
        return h->conv == &null
            && h->kind == (if (h->deferred) => (FormatKind::None) else => FormatKind::String)
    }

    /// The `__kairo_fmtN` local, declared in `stmts`, sized to `bound` plus
    /// the run-time len of each of `lens`; with `into`, that buffer given
    /// one `reserve` of the same size instead.
    priv fn _buffer(self,
                    n:     *StringLiteralExpr,
                    bound: u64,
                    lens:  *[*VariableDecl],
                    stmts: *ListBuilder<*Stmt>,
                    into:  *VariableDecl?) -> *VariableDecl {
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

        if into != &null {
            stmts->push(
                ExpressionStmt::create(
                    self.ctx,
                    n->range,
                    self._call_on(n->range, unwrap!(into), LangMembers::fmtbuf_reserve(), &null, cap),
                ),
            )

            return unwrap!(into)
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
    /// `init` outlive its own `;` (VariableDecl::header_scope).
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
    /// (SeqPlan::extend_receiver_temp), and SequenceLowering keeps it to the
    /// end of the statement.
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

    /// `(e).repr()` or `(e).op as()`: a concrete hole's call of `conv`. Two
    /// kinds of member are called as the requirement, through the row
    /// FormatRule::conversion found: one that is not public, since C++
    /// befriends only the witness, and one of a generic extension, whose
    /// instance the row has.
    priv fn _conv_call(self, at: SourceRange, e: *Expr, conv: *Decl, str_t: *Type?) -> *Expr {
        var row: *ConformanceRow? = null
        var *vt?                  = self.tu.as_value(e->type_)
        var *f?                   = dyn_cast_if_present<FunctionDecl>(conv)
        if vt != &null
            && (decl_generic_params(decl_extension_of(f)).size() > 0
                || AccessCheck(self.sc).visibility_of(conv) != VisibilityKind::Public) {
            var args: [*Type]
            var k = if (f != &null && f->is_operator) => (WellKnownType::ToString)
                    else => WellKnownType::Repr
            row = self.sc->instances->row_find(unwrap!(vt), self.tu.lang_record(k, &args))
        }

        var *recv = ParenExpr::create(self.ctx, at, e)
        recv->adopt_sema(e)
        var none = self.list_builder<*Expr>()
        var *out = self.plan.synth.member_call(
            at,
            recv,
            if (row != &null) => (row->reqs[0]) else => conv,
            &none,
            str_t,
        )

        var *call? = dyn_cast_if_present<CallExpr>(out)
        if call != &null {
            call->witness_row = row
        }

        return out
    }

    /// `::__kairo_fmt_put(e, static_cast<S*>(nullptr))`, lvalue `e` of a
    /// deferred hole held at its turn: per instance a copy of a builtin,
    /// pointer or enum, a string borrowed, a record's `repr()` or `op as`
    /// string called here, and any other record the object itself, read
    /// where it is as a non-copyable operand is. The two-argument overload
    /// of LowerTargets::fmt_dyn; the null `*str_t` only names the string
    /// type for the `op as` row. `e` must be an lvalue, or a record's result
    /// would be a reference to a temporary that ends at the `;`.
    priv fn _deferred_hold(self, e: *Expr, h: *FormatHole, str_t: *Type) -> *Expr {
        var at      = e->range
        var *str_p? = self.sc->types->pointer(str_t)
        var *tag    = NullLiteralExpr::create(self.ctx, at, true)
        tag->type_          = str_p
        tag->value_category = Expr::ValueCategory::RValue

        var cargs = self.list_builder<*Expr>()
        cargs.push(e)
        cargs.push(self.plan.synth.cast_to(at, tag, str_p, CastMode::Unsafe))
        self._repr_only(at, h, &cargs)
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

        // the parts are the repr form already: the flag would make a padded
        // text a quoted string
        var spec = h->spec & ~((FMT_DEBUG as u64) << FMT_SHIFT_FLAGS)
        cargs.push(self.plan.synth.int_literal(at, spec, BuiltinKind::U64))
        self._repr_only(at, h, &cargs)
        return self._fmt_dyn_call(
            at,
            &cargs,
            self.sc->builtin(BuiltinKind::Void),
        )
    }

    /// The argument that leaves the `op as` rows out of a LowerTargets::fmt_dyn
    /// call, for a hole with `?`.
    priv fn _repr_only(self, at: SourceRange, h: *FormatHole, cargs: *ListBuilder<*Expr>) {
        if (fmt_spec_flags(h->spec) & (FMT_DEBUG as u64)) != 0 {
            cargs->push(self.plan.synth.int_literal(at, 0, BuiltinKind::I32))
        }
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
    ///
    /// A float put reserves room past what it prints (its digit slot); the
    /// widest such excess over the holes is added once, as a put meets it
    /// with only the holes before it written.
    pub fn static_bound(self, n: *StringLiteralExpr) -> u64 {
        var bound: u64 = 0
        var slack: u64 = 0
        for var i: usize = 0; i < n->parts.size(); ++i {
            var *h = n->fmt_holes.get(i)
            bound += self._max_bytes(h, n->parts[i])
            var one = self._one_bytes(h, n->parts[i])
            var r   = self._float_reserve(h)
            if r > one && r - one > slack {
                slack = r - one
            }
        }

        var text: [u8]
        self._collect_text(n, &text, &bound)
        return bound + slack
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
        var one = self._one_bytes(h, e)
        // a lane hole: each lane, plus `[`, `]` and a `, ` between lanes
        return if (h->lanes > 0) => ((h->lanes as u64) * (one + 2)) else => one
    }

    /// _max_bytes of one value (one lane of a lane hole), padded.
    priv fn _one_bytes(self, h: *FormatHole, e: *Expr) -> u64 {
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
                m = self._float_max(h->kind, prec1)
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
        return if (padded > m) => (padded) else => m
    }

    /// The longest unpadded text of a float hole. With a precision p: p
    /// digits, a sign, a point and an exponent, inside p + 16. With none,
    /// the shortest text that reads back, from the format's round-trip
    /// digits d and exponent digits x: `-d.ddde-xxx` or `-0.000ddd`
    /// (f64: 17 and 3, so 24, as `-2.2250738585072014e-308`). An `f` hole
    /// of a magnitude far from 1 is longer than this and grows the buffer.
    priv fn _float_max(self, k: FormatKind, prec1: u64) -> u64 {
        if prec1 != 0 {
            return prec1 - 1 + 16
        }

        var d: u64 = 0
        var x: u64 = 0
        match k {
            case FormatKind::F8E4M3, FormatKind::F8E5M2 {
                d = 3
                x = 2
            } case FormatKind::F16 {
                d = 5
                x = 2
            } case FormatKind::BF16 {
                d = 4
                x = 2
            } case FormatKind::F32 {
                d = 9
                x = 2
            } case FormatKind::F64 {
                d = 17
                x = 3
            } case FormatKind::F80 {
                d = 21
                x = 4
            } case FormatKind::F128 {
                d = 36
                x = 4
            } case FormatKind::F256 {
                d = 73
                x = 5
            } default {
                d = 149
                x = 7
            }
        }

        var sci   = d + x + 4
        var fixed = d + 6
        return if (sci > fixed) => (sci) else => fixed
    }

    /// The bytes a float hole's put reserves before it writes (0 for any
    /// other kind): `put_f32` / `put_f64` with no spec 32; every other
    /// float the padded result and a digit slot (FmtBuf::float_open_,
    /// number_slot_), the slot twice the digits the runtime may write.
    /// shortcut: these restate FmtBuf's put_f32/put_f64, float_open_ and
    /// number_slot_ reserves; if those drift, a put grows the buffer.
    priv fn _float_reserve(self, h: *FormatHole) -> u64 {
        if h->deferred {
            return 0
        }

        var prec1: u64 = fmt_spec_prec1(h->spec)
        var p:     u64 = if (prec1 != 0) => (prec1 - 1) else => 0
        var head:  u64 = fmt_spec_width(h->spec) * 4 + 8
        match h->kind {
            case FormatKind::F32, FormatKind::F64 {
                if h->spec == 0 {
                    return 32
                }

                return head + 2 * (p + 48)
            } case FormatKind::F8E4M3, FormatKind::F8E5M2, FormatKind::F16, FormatKind::BF16, FormatKind::F80, FormatKind::F128 {
                return head + 2 * (p + 48)
            } case FormatKind::F256 {
                return head + 2 * (p + 2 * 73 + 24)
            } case FormatKind::F512 {
                return head + 2 * (p + 2 * 149 + 24)
            } default {
                return 0
            }
        }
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
