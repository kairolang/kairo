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
///     A plain address of a local or a by-value parameter (`return &n`,
///     `return const &s.n`), and a vector or an array that lands as a
///     slice (`return v`), borrow it too. Either is often stored and taken
///     back in one function, so it is reported only where nothing can undo
///     it: returned, itself or held by a local untouched since, or left in
///     a container that outlives it (PendingStore).
///
///     A closure that captures a local or a by-value parameter by pointer
///     (`|*x|`, `|const *x|`, `|*|`, as ClosureCaptures decided) borrows it
///     the same way, so the rules above report it when it leaves the
///     local's block (closures.mdx, Tether and Lifetime Safety). A copy
///     of a local brings what that local borrows; `self`, a static, and a name an enclosing closure already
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
    CaptureMode,
    ClosureExpr,
    IfExpr,
    InitField,
    ListLiteralExpr,
    NamedInitializerExpr,
    RangeExpr,
    SubscriptExpr,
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
    param_borrows,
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
import Sema::Check::ValueSlot::ValueSlot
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
    /// A plain address or a view. It is often stored and put back within
    /// one function, so only a `return` and a container's keep report it.
    pub var soft: bool = false
    /// Held in a record literal's field, which a later store can replace.
    pub var in_literal: bool = false
    /// A closure holds it by copy, not as a pointer capture.
    pub var copied: bool = false
}

/// A view of a local that a container outliving it took (`out.push(v)`):
/// an error once the local's block ends, unless the local or the
/// container is used again before that, which may take the view out.
struct PendingStore {
    pub var at:   *Expr?    = null
    pub var ty:   *Type?    = null
    pub var what: string    = ""
    pub var held: GenBorrow = GenBorrow {}
    pub var into: *Decl?    = null
    /// What is stored, for the message, when neither `at` nor `ty` says.
    pub var kind: string = ""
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
    /// No local of _locals below this index is weak: a use scans from here.
    priv var _weak_from: usize = 0
    /// The current function's declared return type; null when inferred.
    priv var _ret: *Type? = null
    /// The current function, the one around it inside a closure; null
    /// outside any.
    priv var _fn: *FunctionDecl? = null
    /// The parameters of the function or closure whose body is walked.
    priv var _params: FrozenList<*ParamDecl>
    /// The views of the current function's locals still in a container.
    priv var _pending: [PendingStore]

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
            for var i: usize = 0; i < n->held.size(); ++i {
                self._touched(n->held[i].decl)
            }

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
        var s_depth   = self._depth
        var s_locals  = move(self._locals)
        var *s_ret?   = self._ret
        var s_params  = self._params
        var s_pending = move(self._pending)
        var s_weak    = self._weak_from
        self._weak_from = 0
        self._depth     = 0
        self._locals    = []
        self._pending   = []
        self._ret       = ret
        self._params    = params
        if block != &null {
            self.dyn()->traverse_block(unwrap!(block))
        } else if value != &null {
            // `= e` is `return e`.
            self.dyn()->dispatch_expr(value)
            self._check_return(value)
        }

        self._depth     = s_depth
        self._locals    = s_locals
        self._ret       = s_ret
        self._params    = s_params
        self._pending   = s_pending
        self._weak_from = s_weak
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

        self._end_pending()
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
            if b.temp || (b.origin > 0 && !b.soft) {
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

        if (b.soft || b.in_literal) && self._locals.size() < self._weak_from {
            self._weak_from = self._locals.size()
        }

        self._locals.push(
            BlockLocal {
                decl:   d,
                depth:  self._depth,
                origin: b.origin,
                src:    b.at,
                weak:   b.soft || b.in_literal,
            },
        )

        return out
    }

    /// The call's own operands name the container and the local, so its
    /// stores wait until they are walked.
    fn traverse_call_expr(self, n: *CallExpr) -> *CallExpr {
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_call_expr(
            self,
            n,
        )

        if !is_null_addr(n) && !n->is_poisoned() {
            self._note_stores(n)
        }

        return out
    }

    /// A use of `n` ends what rests on nothing having touched it since: a
    /// weak tie of the local itself or to it, and a view waiting in or of it.
    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if !is_null_addr(n) && n->resolved_decl != &null {
            self._touched(n->resolved_decl)
        }

        return true
    }

    priv fn _touched(self, d: *Decl?) {
        var first = self._locals.size()
        for var i = self._weak_from; i < self._locals.size(); ++i {
            if self._locals[i].weak
                && (self._locals[i].decl == d || place_root_decl(self._locals[i].src) == d) {
                self._locals[i].origin = 0
                self._locals[i].weak   = false
            }

            if self._locals[i].weak && i < first {
                first = i
            }
        }

        self._weak_from = first

        var i: usize = 0
        while i < self._pending.size() {
            if self._pending[i].into == d || place_root_decl(self._pending[i].held.at) == d {
                self._pending.swap_remove(i)
            } else {
                i += 1
            }
        }
    }

    /// # the rules

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if !is_null_addr(n) {
            self._check_return(n->value)
        }

        return true
    }

    /// What `lhs = rhs` keeps. A plain address or a view is often stored and
    /// put back in one function, so it is kept only once both sides are
    /// walked, as a call's stores are: a use of either side there must not
    /// let go of it at once. Past the block it waits on _pending (`g = &n`
    /// into a static or an outer local); in the block it ties the local.
    fn traverse_assign_operator_expr(self, n: *AssignOperatorExpr) -> *AssignOperatorExpr {
        if is_null_addr(n) || n->op_token.kind != TokenKind::OpEqual {
            return RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_assign_operator_expr(
                self,
                n,
            )
        }

        var b   = self._kept(n->rhs, n->lhs->type_)
        var why = ""
        if !b.temp && b.origin > 0 {
            var nm = self._borrowed_name(b)
            why = store_outlives(
                &self._tu,
                self._locals,
                n->lhs,
                b.origin,
                nm,
                "the block of " + nm,
            )
        }

        if b.temp {
            self._report(n->rhs, "is assigned", b)
        } else if b.origin > 0 && !b.soft {
            if why != "" {
                self._report(n->rhs, why, b)
            } else {
                // `g = l.gen()` into a local of l's own block (or deeper): g
                // holds a generator over l from here on.
                self._tie_lhs(n->lhs, b, b.in_literal)
            }
        }

        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_assign_operator_expr(
            self,
            n,
        )

        if !b.temp && b.origin > 0 && b.soft {
            if why != "" {
                self._pending.push(
                    PendingStore { at: n->rhs, what: why, held: b, into: place_root_decl(n->lhs) },
                )
            } else {
                self._tie_lhs(n->lhs, b, true)
            }
        }

        return out
    }

    /// `lhs` is a local named whole: it holds `b` from here on (_tie).
    priv fn _tie_lhs(self, lhs_in: *Expr?, const b: GenBorrow, weak: bool) {
        var *lhs? = self._tu.strip_parens(lhs_in)
        if lhs != &null && isa<NamedIdentExpr>(lhs) {
            self._tie(cast<NamedIdentExpr>(lhs)->resolved_decl, b, weak)
        }
    }

    /// Local `d` holds `b` from here on, unless what it holds dies first.
    /// `weak`: a later use of `d` may let go of it.
    priv fn _tie(self, d: *Decl?, const b: GenBorrow, weak: bool) {
        var i = local_index(self._locals, d)
        if i < self._locals.size() && self._locals[i].origin < b.origin {
            self._locals[i].origin = b.origin
            self._locals[i].src    = b.at
            self._locals[i].weak   = weak
            if weak && i < self._weak_from {
                self._weak_from = i
            }
        }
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

        // `pop()` in a method names no `self`.
        var si = self_index(f)
        if si < f->params.size() && !isa<ChainExpr>(n->callee) {
            for var i: usize = 0; i < self._params.size(); ++i {
                if self._params[i]->is_self {
                    self._touched(self._params[i])
                }
            }
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var fl = self._esc.flow(f, i)
            if fl.sink == SINK_NONE {
                continue
            }

            var b = self._param_borrow(n, f, i, false)
            if !b.temp
                && (b.origin == 0
                    || b.soft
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

            // Named by the parameter's type: a vector argument is stored as
            // the slice it converts to.
            self._report(
                self._stored_arg(n, f, i),
                self._stored_by(f),
                b,
                self._param_type(n, f, i),
            )
        }

        return true
    }

    priv fn _stored_arg(self, n: *CallExpr, f: *FunctionDecl, i: usize) -> *Expr? {
        var recv     = false
        var *arg?    = call_param_arg(n, f, i, &recv)
        var *marked? = address_operand(arg)
        return if (marked != &null) => (marked) else => arg
    }

    priv fn _stored_by(self, f: *FunctionDecl) -> string {
        var fd: *Decl = f
        return "is stored by '" + self._tu.decl_name(fd) + "' past the call"
    }

    /// The views of a local that call `n` leaves in an object which outlives
    /// the local's block, onto _pending.
    priv fn _note_stores(self, n: *CallExpr) {
        var *f? = called_fn(n)
        if f == &null {
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var fl = self._esc.flow(f, i)
            if fl.obj_static {
                self._kept_object(n, unwrap!(f), i)
            }

            if fl.sink < 0 || fl.sink_via {
                continue
            }

            var recv  = false
            var *arg? = call_param_arg(n, f, i, &recv)
            var *to?  = self._param_type(n, f, i)
            var b     = if (recv) => (GenBorrow {}) else => self._view(arg, to)
            if b.origin == 0 {
                continue
            }

            var trecv   = false
            var *tgt?   = call_param_arg(n, f, fl.sink as usize, &trecv)
            var *place? = address_operand(tgt)
            var *at?    = if (place != &null) => (place) else => tgt
            var *into?  = place_root_decl(at)
            if into == &null {
                continue
            }

            // A local container that dies no later than the local keeps the
            // view from here on: returned or stored, it takes the view along.
            if !self._sink_outlives(n, f, fl, b.origin) {
                var none: [*Decl?] = []
                var r = place_home(&self._tu, at, none, PlaceRules {})
                if r.home == PlaceHome::Inner && !r.via_pointer {
                    self._tie(into, b, true)
                }

                continue
            }

            if self._handed_on(into) {
                continue
            }

            self._pending.push(
                PendingStore {
                    at: arg,
                    ty: to,
                    what: self._stored_by(unwrap!(f)),
                    held: b,
                    into: into,
                },
            )
        }
    }

    /// `f` keeps a borrow of parameter `i`'s argument object in a static. One
    /// of a temporary dangles once the statement ends. One of a local waits
    /// on _pending, as a stored address does: the object used again
    /// (`a.leave()`) may take it back out, and so may its destructor, so a
    /// type that declares one is left alone.
    priv fn _kept_object(self, n: *CallExpr, f: *FunctionDecl, i: usize) {
        var b = self._param_borrow(n, f, i, true)
        if !b.temp && b.origin == 0 || b.at == &null {
            return
        }

        var *at?  = self._stored_arg(n, f, i)
        var *obj? = unwrap!(b.at)->type_
        if ValueSlot::user_dtor(self._tu.record_decl(obj)) != &null {
            return
        }

        if b.temp {
            self._report(
                at,
                self._stored_by(f),
                b,
                &null,
                SourceLocation::invalid(),
                "reference",
            )

            return
        }

        self._pending.push(
            PendingStore {
                at:   at,
                what: self._stored_by(f),
                held: b,
                into: place_root_decl(b.at),
                kind: "reference",
            },
        )
    }

    /// A live local was made from `d` (`var g = Restore(&out)`) or is a
    /// closure: its destructor or its call may undo a store into `d` with no
    /// use of `d` in sight.
    priv fn _handed_on(self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self._locals.size(); ++i {
            var *v? = dyn_cast_if_present<VariableDecl>(self._locals[i].decl)
            if v == &null {
                continue
            }

            var *made? = self._tu.strip_parens(v->init)
            if isa_and_present<ClosureExpr>(made) {
                return true
            }

            var *c? = dyn_cast_if_present<CallExpr>(made)
            if c == &null {
                continue
            }

            for var k: usize = 0; k < c->args.size(); ++k {
                var *a?     = c->args[k]
                var *place? = address_operand(a)
                if place_root_decl(if (place != &null) => (place) else => a) == d {
                    return true
                }
            }
        }

        return false
    }

    /// The current block ends: each view of one of its locals still in a
    /// container dangles from here. A by-value parameter dies with the body.
    priv fn _end_pending(self) {
        var i: usize = 0
        while i < self._pending.size() {
            if self._pending[i].held.origin < self._depth {
                i += 1
                continue
            }

            self._report(
                self._pending[i].at,
                self._pending[i].what,
                self._pending[i].held,
                self._pending[i].ty,
                SourceLocation::invalid(),
                self._pending[i].kind,
            )

            self._pending.swap_remove(i)
        }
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
        // An element of a vector or a map the function destroys on the way out.
        var *place? = address_operand(value)
        if !b.temp
            && b.origin == 0
            && place != &null
            && !self._tu.is_unsafe_ptr(self._tu.strip_nullable(unwrap!(value)->type_))
            && self._esc.owned_part(place) {
            b = self._held(place, false)
        }

        if b.temp || b.origin > 0 {
            // A vector returned as a slice is named by the slice.
            var *slot? = self._slot(self._ret)
            var sliced = b.soft && self._tu.is_slice(slot)
            self._report(
                value,
                "is returned from the function",
                b,
                if (sliced) => (slot) else => &null,
            )
        }
    }

    /// # queries

    /// What `e` borrows when it lands in a slot of type `slot` (null: its
    /// own type). An owning slot (`[T]`, a string, a scalar) takes a copy
    /// and borrows nothing.
    priv fn _kept(self, e: *Expr?, slot: *Type?) -> GenBorrow {
        if slot != &null && !self._esc.may_borrow(slot, true) {
            return GenBorrow {}
        }

        // Every arm of an `if` lands in the slot: the one that dies first.
        var *ie? = dyn_cast_if_present<IfExpr>(self._tu.strip_parens(e))
        if ie != &null {
            var out = self._shorter(
                self._kept(ie->then_expr, slot),
                self._kept(ie->else_expr, slot),
            )

            for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                out = self._shorter(
                    out,
                    self._kept(ie->else_ifs.get(i)->body, slot),
                )
            }

            return out
        }

        var v = self._view(e, slot)
        return if (v.origin > 0) => (v) else => self._borrow(e)
    }

    /// What a slot declared `t` holds, its `?` aside. A declared type is as
    /// written, and the type queries answer only for its canonical one.
    priv fn _slot(self, t: *Type?) -> *Type? {
        return self._tu.strip_nullable(self._tu.object_of(t))
    }

    /// A vector or an array that lands as the slice `slot`, or a range of
    /// one (`v[i..j]`, a slice whatever slot takes it): a view of the local
    /// or by-value parameter it is, or is a part of.
    priv fn _view(self, e_in: *Expr?, slot: *Type?) -> GenBorrow {
        var *e?   = self._tu.strip_parens(e_in)
        var *sub? = dyn_cast_if_present<SubscriptExpr>(e)
        var range = false
        if sub != &null
            && !is_null_addr(sub->index)
            && isa_and_present<RangeExpr>(self._tu.strip_parens(sub->index)) {
            range = true
            e     = self._tu.strip_parens(sub->base)
        }

        if e == &null
            || !e->is_lvalue()
            || !(range || self._tu.is_slice(self._slot(slot)))
            || !(self._tu.is_vector_like(e->type_) || self._tu.viewable_array(e->type_) != &null)
            || !self._esc.owned_part(e, true) {
            return GenBorrow {}
        }

        var b = self._held(e, false)
        b.soft = true
        return b
    }

    /// `&x` or `const &x.f`: the local or by-value parameter it points
    /// into. An `unsafe` pointer is the programmer's to keep, and an element
    /// of a vector is not followed: its buffer can outlive the variable.
    priv fn _address(self, e: *Expr, place: *Expr?) -> GenBorrow {
        if self._tu.is_unsafe_ptr(self._tu.strip_nullable(e->type_))
            || !self._esc.owned_part(place, true) {
            return GenBorrow {}
        }

        var b = self._held(place, false)
        b.soft = true
        return if (b.temp) => (GenBorrow {}) else => b
    }

    /// What the fields of a record literal borrow, each as its own slot
    /// takes it.
    priv fn _literal(self, fields: FrozenList<InitField>) -> GenBorrow {
        var out = GenBorrow {}
        for var i: usize = 0; i < fields.size(); ++i {
            var *f? = dyn_cast_if_present<FieldDecl>(fields.get(i)->field_decl)
            var *val? = fields.get(i)->value
            if f == &null || val == &null {
                continue
            }

            if !self._tu.is_unsafe_ptr(self._slot(f->type_)) {
                out = self._shorter(out, self._kept(val, f->type_))
            }
        }

        if out.soft && self._moved_along(fields, out) {
            return GenBorrow {}
        }

        out.in_literal = true
        return out
    }

    /// `b` borrows the buffer of a vector that another of `fields` takes
    /// whole (`Pair { v: v, first: p }`): the buffer moves along with it.
    priv fn _moved_along(self, fields: FrozenList<InitField>, const b: GenBorrow) -> bool {
        var *d? = place_root_decl(b.at)
        if d == &null
            || b.at == &null
            || !self._tu.is_vector_like(unwrap!(b.at)->type_) && self._esc.owned_part(b.at, true) {
            return false
        }

        for var i: usize = 0; i < fields.size(); ++i {
            var *f? = dyn_cast_if_present<FieldDecl>(fields.get(i)->field_decl)
            if f == &null || self._tu.is_slice(self._slot(f->type_)) {
                continue
            }

            // `std::move(v)` hands v on as `v` does.
            var *val? = self._tu.strip_parens(fields.get(i)->value)
            var *c?   = dyn_cast_if_present<CallExpr>(val)
            if c != &null && c->args.size() == 1 {
                val = self._tu.strip_parens(c->args[0])
            }

            if (isa_and_present<NamedIdentExpr>(val) || isa_and_present<ChainExpr>(val))
                && place_root_decl(val) == d {
                return true
            }
        }

        return false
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
                return GenBorrow {
                    origin: self._locals[i].origin,
                    at:     self._locals[i].src,
                    soft:   self._locals[i].weak,
                }
            }

            return GenBorrow {}
        }

        if isa<ClosureExpr>(e) {
            return self._captured(cast<ClosureExpr>(e))
        }

        if isa<IfExpr>(e) {
            return self._kept(e, &null)
        }

        if isa<NamedInitializerExpr>(e) {
            return self._literal(cast<NamedInitializerExpr>(e)->fields)
        }

        if isa<AnonInitializerExpr>(e) {
            return self._literal(cast<AnonInitializerExpr>(e)->fields)
        }

        var *place? = address_operand(e)
        if place != &null {
            return self._address(unwrap!(e), place)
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

            // A plain address or view is not followed into the callee,
            // which may walk on from it (`p = p->next`) before it returns.
            if fl.held_val {
                var b = self._param_borrow(c, f, i, false)
                if !b.soft {
                    out = self._shorter(out, b)
                }
            }
        }

        return out
    }

    /// What closure `c` holds by pointer that dies first, read off its
    /// first use of each pointer capture (the name in a named list), and
    /// what a local it copies borrows. `self`, and an enclosing closure's
    /// pointer copied in (`via_ptr`), are not followed.
    priv fn _captured(self, c: *ClosureExpr) -> GenBorrow {
        var out = GenBorrow {}
        if !c->caps_resolved {
            return out
        }

        for var i: usize = 0; i < c->held.size(); ++i {
            var m = c->held[i].mode
            if c->held[i].via_ptr || m == CaptureMode::Receiver {
                continue
            }

            if m != CaptureMode::Ptr && m != CaptureMode::ConstPtr {
                var k = local_index(self._locals, c->held[i].decl)
                if k < self._locals.size() && self._locals[k].origin > 0 {
                    out = self._shorter(
                        out,
                        GenBorrow {
                            origin: self._locals[k].origin,
                            at:     self._locals[k].src,
                            soft:   self._locals[k].weak,
                            copied: true,
                        },
                    )
                }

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
    /// function returns. A `const` one is a copy only where the backend
    /// passes it by value (a scalar, a pointer: param_borrows); `@inout`,
    /// `@move` and `self` are the caller's. One of the function around a
    /// closure is not the closure's to destroy.
    priv fn _own_param(self, d: *Decl?) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        if p == &null || p->is_self || p->mode != ParamMode::Value {
            return false
        }

        for var i: usize = 0; i < self._params.size(); ++i {
            if self._params[i] == p {
                return !p->is_const || self._copied_const(i)
            }
        }

        return false
    }

    /// Parameter `i` of the walked body is a `const` one of the function
    /// itself (not of a closure) that the backend passes by value.
    priv fn _copied_const(self, i: usize) -> bool {
        var *f? = self._fn
        return f != &null
            && i < unwrap!(f)->params.size()
            && unwrap!(f)->params[i] == self._params[i]
            && !param_borrows(unwrap!(f), i)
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
                    at_e:          *Expr?,
                    const what:    string,
                    const b:       GenBorrow,
                    ty:            *Type? = null,
                    stmt_at:       SourceLocation = SourceLocation::invalid(),
                    const kind_as: string = "") {
        if at_e == &null {
            return
        }

        var kind = if (kind_as.is_empty()) => (self._kind(at_e, ty)) else => kind_as.copy()
        var nm   = self._borrowed_name(b)
        var dies = "the temporary is destroyed at the end of the statement"
        var here = f"the {kind} borrows this temporary"
        if b.made != &null {
            here = f"the {kind} borrows the temporary '{self._tu.str(b.made)}' this converts to"
        }

        var borrows = "borrows " + nm
        var *root?  = place_root_decl(b.at)
        var capture = !b.temp && !b.copied && kind == "closure"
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
