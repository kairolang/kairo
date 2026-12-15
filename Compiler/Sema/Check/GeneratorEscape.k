/// --- The Kairo Project ----------------- Sema/Check/GeneratorEscape.k --- ///
///
/// A generator, or a closure that captures by pointer, kept past the life
/// of what it borrows.
///
///   \detail
///     A generator's suspended body keeps references to `self` and to its
///     `@inout`, `@move` and by-reference `const` arguments after the call
///     that made it returns (functions-generators.mdx, Generator lifetimes).
///     A `for` over the call keeps them alive for the loop; a generator value
///     kept longer reads them after they are destroyed. This pass reports one
///     that visibly is:
///
///       over a temporary (`make().gen()`, `L().gen()`), and it initializes
///         a variable, is assigned, or is returned: the temporary dies at
///         the end of its statement;
///       over a local or a by-value parameter, and it is returned, stored
///         to a static, stored through a parameter, or stored to a variable
///         declared outside the local's block;
///       handed to a call that stores it past the call (ParamEscapes): over
///         a temporary, unless it is stored into a temporary that dies with
///         it; over a local, when it is stored to a static or into an
///         object that outlives the local's block.
///
///     "Over" is direct only: the call of a generator, a local holding one
///     (initialized or assigned from such a call or from another such
///     local), or the call of a generator handed such a value as a plain
///     argument, which its frame then owns. A call's result is followed
///     through the callee's summary (ParamEscapes): a function that returns
///     a generator over such an argument, a view of a vector or an array the
///     argument owns (`make().view()`), or the value of a parameter, passes
///     the argument's borrow on, so a slice or another value kept from such a
///     call is judged like a generator. A temporary also stands behind a slice argument made from a slice
///     literal, a temporary array or a temporary vector, and behind the
///     receiver of a method found through a conversion (`v.windows(2)` on
///     a vector runs on the `[T;]` view, a temporary). Otherwise a value
///     handed into a call is not followed. A pointer ends the walk: a
///     generator over `p->x` or `(*p).x` borrows a pointee whose life is
///     not known here, and so does one over a `const` or reference
///     parameter of the walked function.
///
///     A closure that captures a local or a by-value parameter by pointer
///     (`|*x|`, `|const *x|`, `|*|`, as ClosureCaptures decided) borrows it
///     the same way, so the rules above report it when it leaves the
///     local's block (closures.mdx, Tether and Lifetime Safety). A copy
///     capture, `self`, a static, and a name an enclosing closure already
///     holds as a pointer borrow nothing here. A closure's body is judged as
///     a function of its own: what the enclosing function declares is not its
///     to destroy.
///
///   Phase: CHECK (after ExprTyper: reads resolved callees, `is_generator`
///          and `arg_map`; after ClosureCaptures: reads each closure's
///          `held`; before every lowering, so it sees only what the user
///          wrote)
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
import AST::DeclFacts::decl_name_tok
import AST::ExprFacts::is_temporary
import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    CallExpr,
    CaptureMode,
    ClosureExpr,
    ListLiteralExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ReturnStmt,
}
import AST::Node::Types::FunctionPointerType
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::ParamEscape::{
    ParamEscapes,
    ParamFlow,
    SINK_NONE,
    SINK_STATIC,
    call_param_arg,
    called_fn,
    self_index,
}
import Sema::Check::ScopePlace::{
    BlockLocal,
    PlaceHome,
    PlaceRules,
    address_operand,
    end_block_locals,
    local_index,
    place_home,
    place_root_decl,
    pointee_home,
    store_outlives,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::{
    TypeUtil,
    bind_temp_edit,
}
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What a generator value borrows that dies first: a temporary (`temp`),
/// or else what dies with the block at depth `origin`; nothing when
/// neither. `at` is the borrowed expression, where the note goes; `made`
/// is the type a receiver converts to when the temporary is that
/// conversion's result.
struct GenBorrow {
    pub var temp:   bool   = false
    pub var origin: u32    = 0
    pub var at:     *Expr? = null
    pub var made:   *Type? = null
}

pub class GeneratorEscapeCheck derives RecursiveASTVisitor<GeneratorEscapeCheck> {
    pub var  sc:   *SemaContext
    priv var _tu:  TypeUtil
    priv var _esc: ParamEscapes

    /// Block nesting inside the current function body (the body is 1; 0
    /// outside any function).
    priv var _depth: u32 = 0
    /// The current function's locals, in declaration order; a local's
    /// origin is the depth whose end kills what the generator it holds
    /// borrows. A block's locals die with it.
    priv var _locals: [BlockLocal]
    /// The current function's declared return type; null when inferred.
    priv var _ret: *Type? = null
    /// The current function, the one around it inside a closure; null
    /// outside any.
    priv var _fn: *FunctionDecl? = null
    /// The parameters of the function or closure whose body is walked.
    priv var _params: FrozenList<*ParamDecl>

    fn GeneratorEscapeCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
        self._esc.bind(sc)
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

    /// # structure

    /// Each function starts clean: a local never crosses into a nested
    /// function's body, and comes back after it.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) || n->is_poisoned() {
            return false
        }

        var *s_fn? = self._fn
        self._fn = n
        self._walk_body(n->params, n->return_type, n->body_block, n->body_expr)
        self._fn = s_fn
        return false
    }

    /// A closure's body is its own function; the closure as a value is
    /// judged by what it captures (_captured).
    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        if !is_null_addr(n) && !n->is_poisoned() {
            self._walk_body(
                n->params,
                n->return_type,
                n->body_block,
                n->body_expr,
            )
        }

        return false
    }

    priv fn _walk_body(self,
                       params: FrozenList<*ParamDecl>,
                       ret:    *Type?,
                       block:  *CompoundStmt?,
                       value:  *Expr?) {
        var s_depth  = self._depth
        var s_locals = move(self._locals)
        var *s_ret?  = self._ret
        var s_params = self._params
        self._depth  = 0
        self._locals = []
        self._ret    = ret
        self._params = params
        if block != &null {
            self.dyn()->traverse_block(unwrap!(block))
        } else if value != &null {
            // `= e` is `return e`.
            self.dyn()->dispatch_expr(value)
            self._check_return(value)
        }

        self._depth  = s_depth
        self._locals = s_locals
        self._ret    = s_ret
        self._params = s_params
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if is_null_addr(n) {
            return n
        }

        self._depth += 1
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_compound_stmt(
            self,
            n,
        )

        end_block_locals(&self._locals, self._depth)
        self._depth -= 1
        return out
    }

    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        if is_null_addr(n) {
            return n
        }

        var *out? = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_variable_decl(
            self,
            n,
        )

        var d: *Decl = n
        var nm       = "'" + self._tu.decl_name(d) + "'"
        var b        = self._kept(n->init, n->type_)
        if self._depth == 0 || n->storage == StorageClass::Static || n->is_thread {
            if b.temp || b.origin > 0 {
                self._report(
                    n->init,
                    "initializes the static variable " + nm,
                    b,
                )
            }

            return out
        }

        if b.temp {
            self._report(n->init, "initializes " + nm, b, &null, n->range.start)
            b = GenBorrow {}
        }

        self._locals.push(
            BlockLocal { decl: d, depth: self._depth, origin: b.origin, src: b.at },
        )

        return out
    }

    /// # the rules

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if !is_null_addr(n) {
            self._check_return(n->value)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if is_null_addr(n) || n->op_token.kind != TokenKind::OpEqual {
            return true
        }

        var b = self._kept(n->rhs, n->lhs->type_)
        if b.temp {
            self._report(n->rhs, "is assigned", b)
            return true
        }

        if b.origin == 0 {
            return true
        }

        var nm = self._borrowed_name(b)
        var why = store_outlives(
            &self._tu,
            self._locals,
            n->lhs,
            b.origin,
            nm,
            "the block of " + nm,
        )

        if why != "" {
            self._report(n->rhs, why, b)
            return true
        }

        // `g = l.gen()` into a local of l's own block (or deeper): g holds
        // a generator over l from here on, the shorter-lived borrow wins.
        var *lhs? = self._tu.strip_parens(n->lhs)
        if lhs != &null && isa<NamedIdentExpr>(lhs) {
            var i = local_index(
                self._locals,
                cast<NamedIdentExpr>(lhs)->resolved_decl,
            )

            if i < self._locals.size() && self._locals[i].origin < b.origin {
                self._locals[i].origin = b.origin
                self._locals[i].src    = b.at
            }
        }

        return true
    }

    /// A value the callee stores past the call (ParamEscapes): one over a
    /// temporary dangles once the statement ends, unless the place it is
    /// stored into is itself a temporary that dies with it; one over a
    /// local dangles in a static, or in an object declared outside the
    /// local's block, once that block ends.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *f? = called_fn(n)
        if f == &null {
            return true
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var fl = self._esc.flow(f, i)
            if fl.sink == SINK_NONE {
                continue
            }

            var b = self._param_borrow(n, f, i, false)
            if !b.temp
                && (b.origin == 0
                    || (fl.sink != SINK_STATIC && !self._sink_outlives(n, f, fl, b.origin))) {
                continue
            }

            if fl.sink >= 0 && !fl.sink_via {
                var trecv = false
                var *tgt? = call_param_arg(n, f, fl.sink as usize, &trecv)
                if self._held(tgt, trecv).temp {
                    continue
                }
            }

            var recv     = false
            var *arg?    = call_param_arg(n, f, i, &recv)
            var *marked? = address_operand(arg)
            if marked != &null {
                arg = marked
            }

            // Named by the parameter's type: a vector argument is stored as
            // the slice it converts to.
            var fd: *Decl = f
            self._report(
                arg,
                "is stored by '" + self._tu.decl_name(fd) + "' past the call",
                b,
                self._param_type(n, f, i),
            )
        }

        return true
    }

    /// The object call `n` stores into (`fl.sink`, a parameter of `f`)
    /// outlives the block at depth `origin`.
    priv fn _sink_outlives(self,
                           n:        *CallExpr,
                           f:        *FunctionDecl,
                           const fl: ParamFlow,
                           origin:   u32) -> bool {
        var recv  = false
        var *tgt? = call_param_arg(n, f, fl.sink as usize, &recv)
        if tgt == &null {
            return false
        }

        if recv {
            // With no chain the call is on the caller's own `self`. A store
            // through a pointer the receiver holds lands somewhere unknown.
            var *ch? = dyn_cast_if_present<ChainExpr>(tgt)
            if ch == &null || ch->steps.size() == 0 {
                return !fl.sink_via
            }

            var *last = ch->steps.get(ch->steps.size() - 1)
            if fl.sink_via
                || last->access_kind == ChainExpr::AccessKind::ColonColon
                || last->hop_type != &null {
                return false
            }
        }

        var none:    [*Decl?] = []
        var *marked?          = address_operand(tgt)
        if marked != &null {
            tgt = marked
        } else if fl.sink_via {
            var h = pointee_home(&self._tu, tgt, none, PlaceRules {}).home
            return h == PlaceHome::Param || h == PlaceHome::Static
        }

        // A by-value parameter lives as long as the body's own block does.
        var r = place_home(&self._tu, tgt, none, PlaceRules {})
        if r.home == PlaceHome::Param && !r.via_pointer && self._own_param(r.decl) {
            return origin > 1
        }

        return store_outlives(&self._tu, self._locals, tgt, origin, "", "") != ""
    }

    priv fn _check_return(self, value: *Expr?) {
        var b = self._kept(value, self._ret)
        if b.temp || b.origin > 0 {
            self._report(value, "is returned from the function", b)
        }
    }

    /// # queries

    /// What `e` borrows when it lands in a slot of type `slot` (null: its
    /// own type). An owning slot (`[T]`, a string, a scalar) takes a copy
    /// and borrows nothing.
    priv fn _kept(self, e: *Expr?, slot: *Type?) -> GenBorrow {
        if slot != &null && !self._esc.may_borrow(slot) {
            return GenBorrow {}
        }

        return self._borrow(e)
    }

    /// What the generator value `e_in` borrows that dies first: through a
    /// local holding one, or each borrowed parameter of a generator call.
    priv fn _borrow(self, e_in: *Expr?) -> GenBorrow {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return GenBorrow {}
        }

        if isa<NamedIdentExpr>(e) {
            var i = local_index(
                self._locals,
                cast<NamedIdentExpr>(e)->resolved_decl,
            )

            if i < self._locals.size() && self._locals[i].origin > 0 {
                return GenBorrow { origin: self._locals[i].origin, at: self._locals[i].src }
            }

            return GenBorrow {}
        }

        if isa<ClosureExpr>(e) {
            return self._captured(cast<ClosureExpr>(e))
        }

        if !isa<CallExpr>(e) {
            return GenBorrow {}
        }

        var *c  = cast<CallExpr>(e)
        var *f? = called_fn(c)
        if f == &null {
            return GenBorrow {}
        }

        // What the result keeps (ParamEscapes): a generator's frame keeps
        // a reference to each borrowed argument (param_borrows) and a copy of
        // each plain one, so a generator passed there brings what it borrows
        // along; a function passes on what its `return` holds.
        var out = GenBorrow {}
        for var i: usize = 0; i < f->params.size(); ++i {
            var fl = self._esc.flow(f, i)
            if fl.held_obj {
                out = self._shorter(out, self._param_borrow(c, f, i, true))
            }

            if fl.held_val {
                out = self._shorter(out, self._param_borrow(c, f, i, false))
            }
        }

        return out
    }

    /// What closure `c` holds by pointer that dies first, read off its
    /// first use of each pointer capture (the name in a named list). A
    /// copy, `self`, and an enclosing closure's pointer copied in
    /// (`via_ptr`) are not followed.
    priv fn _captured(self, c: *ClosureExpr) -> GenBorrow {
        var out = GenBorrow {}
        if !c->caps_resolved {
            return out
        }

        for var i: usize = 0; i < c->held.size(); ++i {
            var m = c->held[i].mode
            if c->held[i].via_ptr || (m != CaptureMode::Ptr && m != CaptureMode::ConstPtr) {
                continue
            }

            var *at_use? = c->held[i].first_use
            out = self._shorter(out, self._held(at_use, false))
        }

        return out
    }

    /// The borrow of `a` and `b` that dies first.
    priv fn _shorter(self, const a: GenBorrow, const b: GenBorrow) -> GenBorrow {
        if !a.temp && (b.temp || b.origin > a.origin) {
            return b
        }

        return a
    }

    /// The type of parameter `i` of `f` as call `c` reaches it: `T` of a
    /// method of `[T]`, or of an `extend <T> Vector<T>`, is the receiver's
    /// element type.
    priv fn _param_type(self, c: *CallExpr, f: *FunctionDecl, i: usize) -> *Type? {
        var to: *Type? = f->params[i]->type_
        if to != &null && unwrap!(to)->canonical != &null {
            to = unwrap!(to)->canonical
        }

        if to == &null || !unwrap!(to)->is_dependent() {
            return to
        }

        var recv  = false
        var *on?  = call_param_arg(c, f, self_index(f), &recv)
        var *obj? = if (recv) => (self._tu.receiver_type(on)) else => &null
        if obj == &null {
            return to
        }

        var s = Substitution(self.sc)
        s.keep_unbound = true
        var *on_t? = canon_unqual(unwrap!(obj)->canonical)
        s.bind_from_record(on_t)
        s.bind_extension_of(f, dyn_cast_if_present<RecordType>(on_t))
        var *got? = s.substitute(to)
        return if (got != &null) => (got) else => to
    }

    /// `d` is a parameter the walked body holds a copy of: it dies when the
    /// function returns. A `const`, `@inout` or `@move` parameter, and
    /// `self`, are the caller's; one of the function around a closure is not
    /// the closure's to destroy.
    priv fn _own_param(self, d: *Decl?) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        if p == &null || p->is_self || p->is_const || p->mode != ParamMode::Value {
            return false
        }

        for var i: usize = 0; i < self._params.size(); ++i {
            if self._params[i] == p {
                return true
            }
        }

        return false
    }

    /// What call `c` hands parameter `i` of `f`: with `obj` the argument
    /// object itself, else what the argument's value borrows. A slice made
    /// from a slice literal, a temporary array or a temporary vector views
    /// a temporary; a value converted into an owning slot is a copy.
    priv fn _param_borrow(self, c: *CallExpr, f: *FunctionDecl, i: usize, obj: bool) -> GenBorrow {
        var recv  = false
        var *arg? = call_param_arg(c, f, i, &recv)
        var *to?  = self._param_type(c, f, i)

        if obj {
            var b = self._held(arg, recv)
            // A vector or an array passed for a slice: what the callee refers
            // to is the view made for the call.
            if !b.temp
                && !recv
                && arg != &null
                && self._tu.is_slice(to)
                && (self._tu.is_vector_like(arg->type_)
                    || self._tu.viewable_array(arg->type_) != &null) {
                return GenBorrow { temp: true, at: self._tu.strip_parens(arg), made: to }
            }

            return b
        }

        if arg == &null || recv {
            return GenBorrow {}
        }

        var *marked? = address_operand(arg)
        if marked != &null {
            arg = marked
        }

        if self._tu.views_temporary(arg, to) {
            return GenBorrow { temp: true, at: self._tu.strip_parens(arg) }
        }

        if !self._esc.may_borrow(to) {
            return GenBorrow {}
        }

        return self._borrow(arg)
    }

    /// What argument `arg_in` (the value of a named one) hands a reference
    /// parameter: the temporary,
    /// or the local or by-value parameter its place is rooted at. With
    /// `receiver`, `arg_in` is the callee chain of `x.m()` and the receiver
    /// is all of it but the last step.
    priv fn _held(self, arg_in: *Expr?, receiver: bool) -> GenBorrow {
        var *a? = self._tu.strip_parens(arg_in)
        if a == &null {
            return GenBorrow {}
        }

        var *marked? = address_operand(a)
        if marked != &null {
            a = self._tu.strip_parens(marked)
        }

        if a == &null {
            return GenBorrow {}
        }

        // The expression whose life is the receiver's: the chain's base. A
        // call with no chain (`m()` in a method) is on the caller's own
        // `self`, which outlives it.
        var *head? = a
        if receiver {
            var *ch? = dyn_cast_if_present<ChainExpr>(a)
            if ch == &null || ch->base == &null || ch->steps.size() == 0 {
                return GenBorrow {}
            }

            var *last = ch->steps.get(ch->steps.size() - 1)
            if last->access_kind == ChainExpr::AccessKind::ColonColon {
                return GenBorrow {}
            }

            // A method found through a conversion of the receiver (an
            // `@implicit op as`, or an array's slice view) runs on the
            // conversion's result, a temporary.
            if last->hop_type != &null && self._tu.pointee(last->hop_type) == &null {
                return GenBorrow { temp: true, at: ch->base, made: last->hop_type }
            }

            head = ch->base
        }

        // Every local is inner here: the block it dies with is looked up.
        var none: [*Decl?] = []
        var r              = place_home(&self._tu, a, none, PlaceRules {})
        if r.via_pointer || head == &null {
            return GenBorrow {}
        }

        if r.home == PlaceHome::Unknown {
            // A record prvalue, or a member of one; a pointer prvalue's
            // pointee is not the temporary.
            if is_temporary(head) && self._tu.pointee(unwrap!(head)->type_) == &null {
                return GenBorrow { temp: true, at: head }
            }

            return GenBorrow {}
        }

        if r.home == PlaceHome::Inner {
            var i = local_index(self._locals, r.decl)
            if i < self._locals.size() {
                return GenBorrow { origin: self._locals[i].depth, at: head }
            }

            return GenBorrow {}
        }

        // Dies after every local of the body.
        if r.home == PlaceHome::Param && self._own_param(r.decl) {
            return GenBorrow { origin: 1, at: head }
        }

        return GenBorrow {}
    }

    /// `'x'` for the local or parameter `b` borrows, "a temporary" for a
    /// temporary.
    priv fn _borrowed_name(self, const b: GenBorrow) -> string {
        if b.temp {
            return "a temporary"
        }

        return "'" + self._tu.decl_name(place_root_decl(b.at)) + "'"
    }

    /// # reporting

    /// What the escaping value is, for the message: "slice", "generator",
    /// "closure" (a `fn` value), "pointer", a record's type in quotes, or "value".
    /// Read off `ty` when given (a declared type), else off `e`'s type.
    priv fn _kind(self, e: *Expr?, ty: *Type?) -> string {
        var t: *Type? = null
        if ty != &null {
            t = if (unwrap!(ty)->canonical != &null) => (unwrap!(ty)->canonical) else => ty
        } else if e != &null {
            t = unwrap!(e)->type_
        }

        if self._tu.is_slice(t) {
            return "slice"
        }

        if t == &null || self._tu.is_generator_handle(t) {
            return "generator"
        }

        // A `fn` value borrows only through a closure's pointer capture.
        var *ct? = if (unwrap!(t)->canonical != &null) => (unwrap!(t)->canonical) else => t
        if isa_and_present<FunctionPointerType>(ct) {
            return "closure"
        }

        if self._tu.pointee(t) != &null {
            return "pointer"
        }

        if self._tu.record_decl(t) == &null {
            return "value"
        }

        return f"'{self._tu.str(t)}'"
    }

    /// `what`: the rest of "a generator that borrows <x> <what>". `ty`
    /// names what escapes when it is not `at_e`'s own type. `stmt_at`: the
    /// statement a `var` for the temporary can go above, when the value kept
    /// lives in the same block.
    priv fn _report(self,
                    at_e:       *Expr?,
                    const what: string,
                    const b:    GenBorrow,
                    ty:         *Type? = null,
                    stmt_at:    SourceLocation = SourceLocation::invalid()) {
        if at_e == &null {
            return
        }

        var kind = self._kind(at_e, ty)
        var nm   = self._borrowed_name(b)
        var dies = "the temporary is destroyed at the end of the statement"
        var here = f"the {kind} borrows this temporary"
        if b.made != &null {
            here = f"the {kind} borrows the temporary '{self._tu.str(b.made)}' this converts to"
        }

        var borrows = "borrows " + nm
        var *root?  = place_root_decl(b.at)
        var capture = !b.temp && kind == "closure"
        if !b.temp {
            dies = f"{nm} is destroyed at the end of its block"
            if isa_and_present<ParamDecl>(root) {
                dies = f"{nm} is destroyed when the function returns"
            }

            here = f"the {kind} borrows {nm} here"
        }

        if capture {
            borrows = f"captures {nm} by pointer"
            here    = f"{nm} is captured by pointer here"
        }

        var at = at_e->range
        var d = self.sc->diag->report(
            DiagID::SC484E,
            at.start,
            f"a {kind} that {borrows} {what}, but {dies}",
        )

        d.first(at)
        if b.at != &null {
            d.note(unwrap!(b.at)->range.start, here)->child_first(unwrap!(b.at)->range)
            self._name_temp(&d, b, stmt_at)
        }

        var decl_at = decl_name_tok(root).range
        if capture && decl_at.is_valid() {
            d.note(decl_at.start, f"{nm} is declared here")->child_first(
                decl_at,
            )
        }

        d.emit()
    }

    /// The note's fix-it: the temporary in a `var` of its own above the
    /// statement at `stmt_at`. None for a literal, which makes another type
    /// in a `var`, or for a conversion's result.
    priv fn _name_temp(self, d: *DiagBuilder, const b: GenBorrow, stmt_at: SourceLocation) {
        if !b.temp || b.made != &null || b.at == &null || isa<ListLiteralExpr>(b.at) {
            return
        }

        var *at  = unwrap!(b.at)
        var name = ""
        var text = bind_temp_edit(self.sc, at, stmt_at, self._fn, &name)
        if text.is_empty() {
            return
        }

        d->child_fix(
            SourceRange(stmt_at, stmt_at),
            text,
            "bind the temporary to a 'var' first",
        )

        d->child_fix(at->range, name, f"use '{name}'")
    }
}
