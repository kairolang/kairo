/// --- The Kairo Project -------------------- Sema/Check/QuadraticLoopLint.k --- ///
///
/// Warn when a loop is quadratic by its form (OPT006W, `-Wquadratic-loop`).
///
///   \detail
///     A container is named by a path: a local, parameter, static or `self`,
///     then fields. It outlives a loop when its root is declared outside the
///     loop and the path is the same object in every iteration: no call, no
///     subscript, and the loop assigns neither the root nor a field on the
///     way (nor clears the container). Only such a container is judged.
///
///       - a linear search: `x in xs` and the library's searching members
///         on `[T]`, a slice or a string (_member);
///       - an insert or remove at an index, on `[T]` or a string, and a
///         `+` that puts text in front of the string it assigns;
///       - an f-string or a `.copy()` that copies the string it assigns;
///       - a loop over a container inside a loop over the same one.
///
///     A site in a block that ends in `return` runs once and is dropped; in
///     one that ends in `break` it belongs to the loop around the one it
///     leaves (_once).
///
///     `s = s + x` moves `s` into the result and appends in place, so it
///     is not reported.
///
///   \par What is NOT seen
///     A search hidden in a called function, a search or an insert in a C++
///     container, and any loop that only a run could tell is slow. A fixed
///     array, a literal and a range with literal bounds have a fixed size and
///     do not count.
///
///   Phase: CHECK (after ExprTyper; reads resolved decls and types)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::strip_parens
import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Casting::{
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    ListLiteralExpr,
    RangeExpr,
    TupleLiteralExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    BreakStmt,
    CompoundStmt,
    ContinueStmt,
    IndexedForStmt,
    IterKind,
    LoopStmt,
    RangedForStmt,
    ReturnStmt,
    WhileLoopStmt,
}
import AST::VisibilityFacts::decl_in_library
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What a site costs; NONE and RESET are answers of _member only.
enum QuadKind derives u8 {
    None,
    Reset, ///< the container starts over: not a site.
    Search,
    Insert,
    Remove,
    Prepend,
    Append,
    Nested,
}

/// A container named by a path.
struct QuadPath {
    var root:     *Decl?
    var prefixes: [u64]  ///< one key for each prefix, the container's last.
    var text:     string ///< as written.
}

/// A candidate that waits for its loop to end: an assignment later in the
/// body still changes which object the path names.
struct QuadSite {
    var kind:      QuadKind
    var range:     SourceRange
    var path:      QuadPath
    var is_string: bool
}

struct QuadFrame {
    var range: SourceRange ///< the loop statement: what it declares is inside.
    var over:  u64         ///< the key of the container it runs over, or 0.
    var since: u64         ///< assignments numbered above this are inside.
    var sites: [QuadSite]
}

/// The pass. Read-only: emits warnings, writes nothing to the AST.
pub class QuadraticLoopLint derives RecursiveASTVisitor<QuadraticLoopLint> {
    /// The unit under check.
    pub var  sc:         *SemaContext
    priv var _tu:        TypeUtil
    priv var _frames:    [QuadFrame]
    priv var _floor:     usize        = 0 ///< frames below it are outside this body.
    priv var _seq:       u64          = 0
    priv var _assigned:  {u64: u64} ///< path key -> its last assignment's number.
    priv var _breaks:    usize        = 0
    priv var _continues: usize        = 0
    priv var _unframed:  usize        = usize::MAX ///< the frames open at the innermost loop without one.

    fn QuadraticLoopLint(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *ci = self.sc->ctx->ci
        if is_null_addr(ci) || !ci->diag.wquadratic_loop {
            return
        }

        var *tu? = self.sc->tu
        if tu == &null || self.sc->in_library() {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
    }

    // --- paths -------------------------------------------------------------

    priv fn _key(self, d: *Decl) -> u64 = d as usize as u64

    /// The key of one more step from the object keyed `head`.
    priv fn _step_key(self, head: u64, d: *Decl) -> u64 {
        return (head ^ self._key(d)) * (0x100000001B3 as u64)
    }

    priv fn _rooted(self, d: *Decl, @inout out: QuadPath) {
        out.root = d
        out.prefixes.clear()
        out.prefixes.push(self._key(d))
    }

    /// Fills `out` with the path `e` names, its last `drop` chain steps left
    /// out; false when `e` is no path.
    priv fn _path(self, e: *Expr?, @inout out: QuadPath, drop: usize = 0) -> bool {
        var *x?  = strip_parens(e)
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        if ni != &null {
            var *d? = ni->resolved_decl
            if drop != 0
                || dyn_cast_if_present<VariableDecl>(d) == &null
                    && dyn_cast_if_present<ParamDecl>(d) == &null {
                return false
            }

            self._rooted(unwrap!(d), &out)
            out.text = self.sc->ctx->get_spelling(ni->range)
            return true
        }

        // `unwrap!(p)` is the object `p` names.
        var *u? = dyn_cast_if_present<UnwrapExpr>(x)
        if u != &null {
            return drop == 0 && self._path(u->operand, &out)
        }

        var *c? = dyn_cast_if_present<ChainExpr>(x)
        if c == &null || c->steps.size() < drop {
            return false
        }

        var head = self._path(c->base, &out)
        var n    = c->steps.size() - drop
        var end = if (c->base != &null) =>
                       (unwrap!(c->base)->range.end) else => c->range.end

        for var i: usize = 0; i < n; ++i {
            var *st = c->steps.get(i)
            if st->target != ChainExpr::StepTarget::Name
                || st->access_kind == ChainExpr::AccessKind::QuestionDot
                || st->access_kind == ChainExpr::AccessKind::QuestionArrow
                || st->resolved_decl == &null {
                return false
            }

            var d:  *Decl = unwrap!(st->resolved_decl)
            var *v?       = dyn_cast_if_present<VariableDecl>(d)
            var *f?       = dyn_cast_if_present<FieldDecl>(d)
            if v != &null && v->is_static() || f != &null && f->is_static() {
                // A static is one object whatever names it.
                self._rooted(d, &out)
                head = true
            } else if head && f != &null {
                out.prefixes.push(
                    self._step_key(out.prefixes[out.prefixes.size() - 1], d),
                )
            } else {
                return false
            }

            end = st->range.end
        }

        if head {
            out.text = self.sc->ctx->get_spelling(
                SourceRange(c->range.start, end),
            )
        }

        return head
    }

    priv fn _last(self, const p: QuadPath) -> u64 = p.prefixes[p.prefixes.size() - 1]

    priv fn _record(self, const p: QuadPath) {
        ++self._seq
        self._assigned.insert(self._last(p), self._seq)
    }

    // --- types and members -------------------------------------------------

    /// The library container `f` is a member of, or COUNT.
    priv fn _container(self, f: *Decl?) -> WellKnownType {
        var *fd? = dyn_cast_if_present<FunctionDecl>(f)
        if fd == &null || !decl_in_library(self._tu.pattern_of(fd)) {
            return WellKnownType::COUNT
        }

        var *rd? = self._tu.method_record(fd)
        for k in [
            WellKnownType::Vector,
            WellKnownType::Slice,
            WellKnownType::String,
            WellKnownType::HashMap,
            WellKnownType::HashSet,
        ] {
            if self._tu.is_lang_decl(rd, k) {
                return k
            }
        }

        return WellKnownType::COUNT
    }

    /// The one table of members that cost the size of their receiver, and of
    /// those that empty it. `x in c` is a search on the same three kinds.
    priv fn _member(self, on: WellKnownType, const name: string) -> QuadKind {
        if name == "clear" && on != WellKnownType::COUNT {
            return QuadKind::Reset
        }

        if on == WellKnownType::Slice {
            if name == "contains" || name == "index_of" || name == "last_index_of" {
                return QuadKind::Search
            }
        } else if on == WellKnownType::Vector {
            if name == "insert" {
                return QuadKind::Insert
            }

            if name == "remove" || name == "drain" {
                return QuadKind::Remove
            }
        } else if on == WellKnownType::String {
            if name == "contains"
                || name == "find"
                || name == "rfind"
                || name == "count"
                || name == "split_once"
                || name == "rsplit_once" {
                return QuadKind::Search
            }

            if name == "insert" {
                return QuadKind::Insert
            }

            if name == "remove_range" {
                return QuadKind::Remove
            }
        }

        return QuadKind::None
    }

    priv fn _object(self, e: *Expr) -> *Type? {
        return self._tu.strip_nullable(self._tu.object_of(e->type_))
    }

    priv fn _is_string(self, e: *Expr) -> bool {
        return self._tu.is_lang(self._object(e), WellKnownType::String)
    }

    /// A list or text literal, or a `const` initialized with one: the size
    /// is fixed by the source.
    priv fn _literal(self, e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        var *l? = dyn_cast_if_present<ListLiteralExpr>(x)
        if l != &null {
            return l->repeat_count == &null
        }

        var *s? = dyn_cast_if_present<StringLiteralExpr>(x)
        if s != &null {
            return s->parts.size() == 0
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(x)
        if ni == &null {
            return false
        }

        var *v? = dyn_cast_if_present<VariableDecl>(ni->resolved_decl)
        return v != &null && v->is_const() && self._literal(v->init)
    }

    /// A container whose size the source fixes.
    priv fn _fixed(self, e: *Expr?) -> bool {
        var *x? = strip_parens(e)
        return x != &null
            && (self._literal(x) || self._tu.element_of(self._object(unwrap!(x))) != &null)
    }

    /// The receiver of the call `c` ends in is a container of fixed size.
    priv fn _fixed_receiver(self, c: *ChainExpr) -> bool {
        var n = c->steps.size()
        if n == 1 {
            return self._fixed(c->base)
        }

        var *t? = c->steps.get(n - 2)->resolved_type
        return self._tu.element_of(
            self._tu.strip_nullable(self._tu.object_of(t)),
        ) != &null
    }

    // --- sites -------------------------------------------------------------

    priv fn _in_loop(self) -> bool = self._frames.size() > self._floor

    priv fn _site(self, kind: QuadKind, r: SourceRange, const p: QuadPath, is_string: bool) {
        self._outside(self._frames.size() - 1, kind, r, p, is_string)
    }

    /// Holds `kind` on the loop `at`, when `p` is declared outside it.
    priv fn _outside(self,
                     at:        usize,
                     kind:      QuadKind,
                     r:         SourceRange,
                     const p:   QuadPath,
                     is_string: bool) {
        if !self._frames[at].range.contains(unwrap!(p.root)->range.start) {
            self._hold(at, kind, r, p, is_string)
        }
    }

    priv fn _hold(self,
                  at:        usize,
                  kind:      QuadKind,
                  r:         SourceRange,
                  const p:   QuadPath,
                  is_string: bool) {
        self._frames[at].sites.push(
            QuadSite {
                kind:      kind,
                range:     r,
                path:      QuadPath {
                    root:     p.root,
                    prefixes: p.prefixes.copy(),
                    text:     p.text.copy(),
                },
                is_string: is_string,
            },
        )
    }

    /// The receiver `e`, `drop` steps off its chain, costs its size here.
    priv fn _use(self, kind: QuadKind, r: SourceRange, e: *Expr?, drop: usize, is_string: bool) {
        var p = QuadPath{}
        if !self._in_loop() || !self._path(e, &p, drop) {
            return
        }

        self._site(kind, r, p, is_string)
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *c? = dyn_cast_if_present<ChainExpr>(strip_parens(n->callee))
        if c == &null || c->steps.size() == 0 {
            return true
        }

        var *st    = c->steps.get(c->steps.size() - 1)
        var *name? = st->name
        if name == &null {
            return true
        }

        var on   = self._container(st->resolved_decl)
        var kind = self._member(on, self.sc->ctx->get_spelling(name->range))
        if kind == QuadKind::None {
            return true
        }

        var p = QuadPath{}
        if !self._path(n->callee, &p, 1) {
            return true
        }

        if kind == QuadKind::Reset {
            self._record(p)
        } else if self._in_loop() {
            if self._fixed_receiver(c) || kind == QuadKind::Remove && self._at_end(n, p) {
                return true
            }

            self._site(kind, n->range, p, on == WellKnownType::String)
        }

        return true
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if n->op_token.kind != TokenKind::KwIn || !self._in_loop() || self._fixed(n->rhs) {
            return true
        }

        var on = self._container(n->resolved_op)
        if on == WellKnownType::Vector
            || on == WellKnownType::Slice
            || on == WellKnownType::String {
            self._use(
                QuadKind::Search,
                n->range,
                n->rhs,
                0,
                on == WellKnownType::String,
            )
        }

        return true
    }

    /// The operands of a `+` chain, leftmost first.
    priv fn _summands(self, e: *Expr?, @inout out: [*Expr]) {
        var *x? = strip_parens(e)
        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(x)
        if b != &null && b->op_token.kind == TokenKind::OpPlus {
            self._summands(b->lhs, &out)
            self._summands(b->rhs, &out)
        } else if x != &null {
            out.push(unwrap!(x))
        }
    }

    priv fn _names(self, e: *Expr?, const p: QuadPath) -> bool {
        var q = QuadPath{}
        return self._path(e, &q) && self._last(q) == self._last(p)
    }

    /// `p.copy()`, or an f-string with a hole that is the string `p` itself.
    priv fn _copies(self, e: *Expr, const p: QuadPath) -> bool {
        var *s? = dyn_cast_if_present<StringLiteralExpr>(e)
        if s == &null {
            var q = QuadPath{}
            return self._called_on(e, "copy", &q) && self._last(q) == self._last(p)
        }

        for var i: usize = 0; i < s->parts.size(); ++i {
            if self._names(*s->parts.get(i), p) {
                return true
            }
        }

        return false
    }

    /// `p = rhs`: a site when it copies `p`, an update when it only adds to
    /// it, and otherwise a new object under the same name.
    priv fn _assign(self, n: *AssignOperatorExpr, const p: QuadPath) {
        if !self._is_string(n->lhs) {
            self._record(p)
            return
        }

        var parts: [*Expr]
        self._summands(n->rhs, &parts)

        var copies   = false
        var prefixed = false
        var first    = parts.size() > 0 && self._names(parts[0], p)
        for var i: usize = 0; i < parts.size(); ++i {
            copies   = copies || self._copies(parts[i], p)
            prefixed = prefixed || (i > 0 && !first && self._names(parts[i], p))
        }

        if self._in_loop() {
            if copies {
                self._site(QuadKind::Append, n->range, p, true)
            } else if prefixed {
                self._site(QuadKind::Prepend, n->range, p, true)
            }
        }

        if !copies && !prefixed && !(first && parts.size() > 1) {
            self._record(p)
        }
    }

    priv fn _written(self, e: *Expr?) {
        var *t? = dyn_cast_if_present<TupleLiteralExpr>(strip_parens(e))
        if t != &null {
            for var i: usize = 0; i < t->elements.size(); ++i {
                self._written(*t->elements.get(i))
            }

            return
        }

        var p = QuadPath{}
        if self._path(e, &p) {
            self._record(p)
        }
    }

    /// A pointer stepped by `+=` or `++` names another object; a number or a
    /// string changed in place does not.
    priv fn _stepped(self, e: *Expr) {
        if !is_null_addr(e) && self._tu.pointer_shape(self._object(e)).depth > 0 {
            self._written(e)
        }
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if is_null_addr(n->lhs) || is_null_addr(n->rhs) {
            return true
        }

        if n->op_token.kind != TokenKind::OpEqual {
            self._stepped(n->lhs)
            return true
        }

        var p = QuadPath{}
        if self._path(n->lhs, &p) {
            self._assign(n, p)
        } else {
            self._written(n->lhs)
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->op_token.kind == TokenKind::OpPlusPlus
            || n->op_token.kind == TokenKind::OpMinusMinus {
            self._stepped(n->operand)
        }

        return true
    }

    // --- loops -------------------------------------------------------------

    /// The path `c`, when `e` is `c.member()`.
    priv fn _called_on(self, e: *Expr?, const member: string, @inout out: QuadPath) -> bool {
        var *call? = dyn_cast_if_present<CallExpr>(strip_parens(e))
        if call == &null || call->args.size() != 0 {
            return false
        }

        var *c? = dyn_cast_if_present<ChainExpr>(strip_parens(call->callee))
        if c == &null || c->steps.size() == 0 {
            return false
        }

        var *st    = c->steps.get(c->steps.size() - 1)
        var *name? = st->name
        return name != &null
            && self.sc->ctx->get_spelling(name->range) == member
            && self._path(call->callee, &out, 1)
    }

    /// `xs.remove(xs.size() - 1)`: a fixed number of elements moves.
    priv fn _at_end(self, n: *CallExpr, const p: QuadPath) -> bool {
        if n->args.size() != 1 {
            return false
        }

        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(
            strip_parens(*n->args.get(0)),
        )

        var q = QuadPath{}
        return b != &null
            && b->op_token.kind == TokenKind::OpMinus
            && dyn_cast_if_present<IntegerLiteralExpr>(strip_parens(b->rhs)) != &null
            && self._called_on(b->lhs, "size", &q)
            && self._last(q) == self._last(p)
    }

    /// `i < c.size()` in a loop's condition.
    priv fn _bounded(self, cond: *Expr?, @inout out: QuadPath) -> bool {
        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(strip_parens(cond))
        return b != &null
            && (b->op_token.kind == TokenKind::OpLess || b->op_token.kind == TokenKind::OpLessEqual)
            && self._called_on(b->rhs, "size", &out)
    }

    /// Opens the loop `range` that runs over `over` (no path: nothing named).
    /// A loop around it that runs over the same container makes it quadratic.
    priv fn _enter(self, range: SourceRange, at: SourceRange, const over: QuadPath) {
        var key: u64 = 0
        if over.root != &null {
            key = self._last(over)
            var i = self._frames.size()
            while i > self._floor {
                --i
                if self._frames[i].over == key
                    && !self._frames[i].range.contains(unwrap!(over.root)->range.start) {
                    self._hold(i, QuadKind::Nested, at, over, false)
                    break
                }
            }
        }

        var sites: [QuadSite]
        self._frames.push(
            QuadFrame { range: range, over: key, since: self._seq, sites: sites },
        )
    }

    priv fn _leave(self) {
        var top = self._frames.size() - 1
        self._report(self._frames[top])
        self._frames.truncate(top)
    }

    // --- blocks that leave the loop ------------------------------------------

    fn visit_break_stmt(self, n: *BreakStmt) -> bool {
        ++self._breaks
        return true
    }

    fn visit_continue_stmt(self, n: *ContinueStmt) -> bool {
        ++self._continues
        return true
    }

    /// A `continue` goes round the loop ahead of the block's end, so a block
    /// that has one can run again.
    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        var breaks    = self._breaks
        var continues = self._continues
        var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_compound_stmt(
            self,
            n,
        )

        if !self._in_loop() || self._continues != continues || n->body.size() == 0 {
            return out
        }

        var *end = *n->body.get(n->body.size() - 1)
        if isa<ReturnStmt>(end) && self._breaks == breaks {
            for var i = self._floor; i < self._frames.size(); ++i {
                self._frames[i].sites.truncate(self._before(i, n->range))
            }
        } else if (isa<ReturnStmt>(end) || isa<BreakStmt>(end))
            && self._unframed != self._frames.size() {
            self._once(n->range)
        }

        return out
    }

    /// The number of sites the loop `at` holds ahead of `block`.
    priv fn _before(self, at: usize, block: SourceRange) -> usize {
        var k = self._frames[at].sites.size()
        while k > 0 && block.contains(self._frames[at].sites[k - 1].range.start) {
            --k
        }

        return k
    }

    /// The sites of `block` run once in the innermost loop: the loop around
    /// it repeats them, if one does.
    priv fn _once(self, block: SourceRange) {
        var top  = self._frames.size() - 1
        var from = self._before(top, block)
        if top > self._floor {
            for var i = from; i < self._frames[top].sites.size(); ++i {
                var *s = &self._frames[top].sites[i]
                if s->kind != QuadKind::Nested {
                    self._outside(
                        top - 1,
                        s->kind,
                        s->range,
                        s->path,
                        s->is_string,
                    )
                }
            }
        }

        self._frames[top].sites.truncate(from)
    }

    fn traverse_while_loop_stmt(self, n: *WhileLoopStmt) -> *WhileLoopStmt {
        var over = QuadPath{}
        var at   = n->range
        if !is_null_addr(n->cond) && self._bounded(n->cond, &over) {
            at = n->cond->range
        } else {
            over.root = null
        }

        self._enter(n->range, at, over)
        var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_while_loop_stmt(
            self,
            n,
        )

        self._leave()
        return out
    }

    fn traverse_loop_stmt(self, n: *LoopStmt) -> *LoopStmt {
        self._enter(n->range, n->range, QuadPath{})
        var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_loop_stmt(
            self,
            n,
        )

        self._leave()
        return out
    }

    /// The bounds of a range that are both written as numbers.
    priv fn _literal_range(self, r: *RangeExpr) -> bool {
        return dyn_cast_if_present<IntegerLiteralExpr>(strip_parens(r->begin)) != &null
            && dyn_cast_if_present<IntegerLiteralExpr>(strip_parens(r->end)) != &null
    }

    fn traverse_ranged_for_stmt(self, n: *RangedForStmt) -> *RangedForStmt {
        var *it? = strip_parens(n->iterable)
        var *r?  = dyn_cast_if_present<RangeExpr>(it)
        if n->is_eval || it == &null || self._fixed(it) || r != &null && self._literal_range(r) {
            var unframed = self._unframed
            self._unframed = self._frames.size()
            var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_ranged_for_stmt(
                self,
                n,
            )

            self._unframed = unframed
            return out
        }

        var over        = QuadPath{}
        var named: bool
        if r != &null {
            named = self._called_on(r->end, "size", &over)
        } else {
            named = n->iter_kind != IterKind::RangeValue && self._path(it, &over)
        }

        if !named {
            over.root = null
        }

        // The iterable is evaluated once, before the first iteration.
        self.dispatch_expr(n->iterable)
        self._enter(n->range, unwrap!(it)->range, over)
        self.traverse_block(n->body)
        self._leave()
        return n
    }

    /// `var i = 0; i < 8; ...`: a number to a number.
    priv fn _literal_count(self, n: *IndexedForStmt) -> bool {
        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(strip_parens(n->cond))
        if b == &null
            || b->op_token.kind != TokenKind::OpLess && b->op_token.kind != TokenKind::OpLessEqual
            || dyn_cast_if_present<IntegerLiteralExpr>(strip_parens(b->rhs)) == &null {
            return false
        }

        var *v? = self._counter(b->lhs)
        return v != &null
            && dyn_cast_if_present<IntegerLiteralExpr>(strip_parens(v->init)) != &null
            && n->range.contains(v->range.start)
    }

    priv fn _counter(self, e: *Expr?) -> *VariableDecl? {
        var *ni? = dyn_cast_if_present<NamedIdentExpr>(strip_parens(e))
        if ni == &null {
            return null
        }

        return dyn_cast_if_present<VariableDecl>(ni->resolved_decl)
    }

    fn traverse_indexed_for_stmt(self, n: *IndexedForStmt) -> *IndexedForStmt {
        if n->is_eval || self._literal_count(n) {
            var unframed = self._unframed
            self._unframed = self._frames.size()
            var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_indexed_for_stmt(
                self,
                n,
            )

            self._unframed = unframed
            return out
        }

        self.dispatch_stmt(n->init)

        var over = QuadPath{}
        var at   = n->range
        if !is_null_addr(n->cond) && self._bounded(n->cond, &over) {
            at = n->cond->range
        } else {
            over.root = null
        }

        self._enter(n->range, at, over)
        self.dispatch_expr(n->cond)
        self.dispatch_expr(n->update)
        self.traverse_block(n->body)
        self._leave()
        return n
    }

    // A function body is a context of its own: the loops around it do not
    // run it once for each of their iterations.

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        var floor = self._floor
        self._floor = self._frames.size()
        var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_closure_expr(
            self,
            n,
        )

        self._floor = floor
        return out
    }

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        var floor = self._floor
        self._floor = self._frames.size()
        var *out = RecursiveASTVisitor<QuadraticLoopLint>::traverse_function_decl(
            self,
            n,
        )

        self._floor = floor
        return out
    }

    // --- the report ----------------------------------------------------------

    priv fn _report(self, const f: QuadFrame) {
        for var i: usize = 0; i < f.sites.size(); ++i {
            var moved = false
            for p in f.sites[i].path.prefixes {
                moved = moved || self._assigned.get_or(p, 0) > f.since
            }

            if !moved {
                self._warn(f.sites[i], f.range)
            }
        }
    }

    priv fn _warn(self, const s: QuadSite, loop_range: SourceRange) {
        var nm            = s.path.text.copy()
        var msg:   string
        var label: string
        var note:  string
        match s.kind {
            case QuadKind::Search {
                msg   = f"'{nm}' is searched from the start in every iteration of this loop"
                label = f"linear in the size of '{nm}'"
                note = if (s.is_string) => (f"search '{nm}' once before the loop, or go on from the last position found")
                       else => (f"keep a set of the elements, or a map from an element to its index, beside '{nm}'")
            } case QuadKind::Insert, QuadKind::Remove {
                msg = if (s.is_string) => (f"every iteration moves the bytes of '{nm}' behind this position")
                      else => (f"every iteration moves the elements of '{nm}' behind this position")
                label = f"linear in the size of '{nm}'"
                note = if (s.is_string) => ("build the text in order with 'push' or '+='")
                       else => ("append and reverse once, build a new list, or swap with the last element where the order does not matter")
            } case QuadKind::Prepend {
                msg   = f"every iteration copies all of '{nm}' behind the new text"
                label = f"copies all of '{nm}'"
                note  = "build the text in order with 'push' or '+='"
            } case QuadKind::Append {
                msg   = f"every iteration copies all of '{nm}' into a new string"
                label = f"copies all of '{nm}'"
                note  = f"'+=' appends to '{nm}' in place"
            } case QuadKind::Nested {
                msg   = f"this loop runs over '{nm}' inside a loop over '{nm}'"
                label = f"quadratic in the size of '{nm}'"
                note  = "compare through a map from the key, or sort once and walk the two together"
            } default {
                return
            }
        }

        var b = self.sc->diag->report(DiagID::OPT006W, s.range.start, msg)
        b.first(s.range, label)
        b.note(DiagCode(DiagID::OPT006N), loop_range.start, note)
        b.emit()
    }
}
