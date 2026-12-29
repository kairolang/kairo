/// --- The Kairo Project --------------------- Sema/Check/ParamEscape.k --- ///
///
/// What a function does with its arguments past the call.
///
///   \detail
///     A summary per function, read at its calls: for each parameter,
///     whether the function's result holds the argument's value (`return
///     s`, or a generator's frame, which keeps its plain parameters) or
///     borrows the argument object itself (`self`, or an `@inout`,
///     `@move` or by-reference `const` argument that a returned generator
///     keeps: param_borrows), and where the argument's value is
///     stored past the call: a static, or through the object or pointee of
///     another parameter (a constructor's `self` is its result instead).
///     GeneratorEscapeCheck follows a borrow through a call with it: `var t
///     = id([1, 2])` keeps a view of an array that dies with the statement,
///     and so does `keep([1, 2])` when `keep` stores its slice in a static.
///
///     Direct only, so every fact holds on every path that reaches it: a
///     `return` or a store of the parameter, of a local initialized or
///     assigned from it, or of a call whose own summary passes it on. A
///     store to a by-value parameter or a part of one replaces the callee's
///     own copy, which nothing reads after the call. Nothing else
///     carries a parameter: a call through a function value or a virtual
///     method, a body this compilation does not have, and a
///     callee whose summary is still being built (recursion) pass nothing
///     on. A value that lands in a slot of an owning type (a slice
///     returned as `[T]`, a string) is a copy, and the flow ends there.
///
///     A closure carries what it captures: the value of a parameter it
///     copies, and the object of `self` or of a borrowed parameter it
///     captures by pointer. A pointer to a borrowed parameter, a field of it
///     or an element of a vector, map or array it owns (`return &s.n`)
///     borrows that object; an `unsafe` pointer is the programmer's to keep.
///
///     A view of a vector or an array that a borrowed parameter owns
///     (`return self.items` as `[T;]`) borrows that object, as a
///     returned generator over it does. A builtin vector, map or set
///     method with a non-`const` `self` (`push`, `insert`) stores each
///     argument of an element type in the container: its body writes
///     through raw pointers the walk does not follow.
///
///     A string by value brings the view it may be along to where the
///     function stores it, unless the function writes to it first, which
///     gives it bytes of its own.
///
///     \par Text of its own
///     The summary also says whether a returned string holds bytes of its
///     own (own_text), which end with the call's result: at least one
///     `return` gives text built in the function (`a + b`, an f-string, a
///     copy, a local that holds only such text), and every other gives that
///     or a literal, whose bytes outlive everything. One `return` of a
///     parameter, a view, a field, a local whose address was taken or what
///     a call of an unknown function returned, and the function says
///     nothing.
///
///   Phase: CHECK (after ExprTyper: reads resolved callees, `arg_map`,
///          `is_generator` and expression types; before every lowering, so
///          it sees only what the user wrote)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"

import AST::DeclFacts::{
    decl_ctx,
    decl_is_ctor,
    decl_is_instance,
    decl_pattern,
    is_global_storage,
    param_is_type_pack,
}
import AST::ExprFacts::{
    CalleeOpt,
    arg_place,
    callee_decl,
    object_arg,
    past_expansion,
    strip_parens,
    strip_place,
    value_arms_of,
}
import AST::LangItems::WellKnownType
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AbiKind,
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CaptureMode,
    ClosureExpr,
    NamedInitializerExpr,
    PackExpansionExpr,
    RangeExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::ReturnStmt
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    GenericParamType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types::ParamPass
import Sema::Check::ScopePlace::{
    PlaceHome,
    PlaceRoot,
    PlaceRules,
    address_operand,
    is_deref,
    place_home,
    pointee_home,
    points,
}
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::FlagSet::FlagSet
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// ParamFlow::sink: the argument's value is not stored past the call.
pub eval SINK_NONE: i32 = -1
/// ParamFlow::sink: stored to a static or `thread` variable.
pub eval SINK_STATIC: i32 = -2

/// A summary's kind, at its first row in ParamEscapes::_kind: its walk
/// is still running (recursion), it is the same from every TU, or it reads
/// a function whose tree may still change or a summary still being built.
eval SUM_BUSY:  u8 = 0
eval SUM_PURE:  u8 = 1
eval SUM_LOCAL: u8 = 2

/// Whose bytes a string holds, the higher the less is known: a literal's or
/// none, its own, or perhaps another's.
eval TEXT_STATIC:  u8 = 0
eval TEXT_OWN:     u8 = 1
eval TEXT_UNKNOWN: u8 = 2

/// The most parameters a summary shared on its FunctionDecl has: a byte
/// each in FunctionDecl::escape_rows.
eval SHARED_ROWS: usize = 8

/// Past this many walks inside walks (a chain of calls), the rest of a chain
/// is walked from a list instead of the stack.
eval WALK_DEPTH: usize = 128

/// What a function does with one parameter's argument.
pub struct ParamFlow {
    /// Where the argument's value is stored past the call: SINK_NONE,
    /// SINK_STATIC, or the index of the parameter through whose object
    /// (`sink_via`: whose pointee) it is stored.
    pub var sink: i32 = SINK_NONE
    /// The result holds the argument's value: a copy of it, or a frame
    /// that keeps one.
    pub var held_val: bool = false
    /// The result borrows the argument object (param_borrows).
    pub var held_obj: bool = false
    pub var sink_via: bool = false
    /// A borrow of the argument object (param_borrows) is stored to a static
    /// or `thread` variable past the call (`keep = &self`).
    pub var obj_static: bool = false
    /// The returned string holds bytes of its own. Said by the row after
    /// the last parameter's, which says nothing else.
    pub var own_text: bool = false
}

/// Where a store lands, as ParamFlow::sink / sink_via read it.
struct Sink {
    pub var at:  i32  = SINK_NONE
    pub var via: bool = false
}

/// The parameters of the summarized function an expression carries: bit
/// i of `vals` for parameter i's value, of `objs` for a borrow of
/// parameter i's object. Parameters past the 64th are not followed.
struct Carried {
    pub var vals: u64 = 0
    pub var objs: u64 = 0
}

/// A local of the summarized function initialized or assigned from what
/// carries a parameter.
struct CarryLocal {
    pub var decl: *Decl?  = null
    pub var held: Carried = Carried {}
}

/// A string local of the summarized function: the least known of the texts
/// it is given anywhere (TEXT_*).
struct TextLocal {
    pub var decl: *Decl? = null
    pub var text: u8     = TEXT_STATIC
}

/// One ParamFlow as a byte of FunctionDecl::escape_rows: bits 0-3 the
/// sink (0 none, 1 static, 2 + the parameter's index, below SHARED_ROWS),
/// then obj_static, held_val, held_obj, sink_via.
fn _pack(const fl: ParamFlow) -> u64 {
    var b: u64 = 0
    if fl.sink == SINK_STATIC {
        b = 1
    } else if fl.sink >= 0 {
        b = (fl.sink + 2) as u64
    }

    if fl.obj_static {
        b = b | 16
    }

    if fl.held_val {
        b = b | 32
    }

    if fl.held_obj {
        b = b | 64
    }

    if fl.sink_via {
        b = b | 128
    }

    return b
}

fn _unpack(b: u64) -> ParamFlow {
    var fl  = ParamFlow {}
    var snk = b & 15
    if snk == 1 {
        fl.sink = SINK_STATIC
    } else if snk >= 2 {
        fl.sink = (snk - 2) as i32
    }

    fl.obj_static = (b & 16) != 0
    fl.held_val   = (b & 32) != 0
    fl.held_obj   = (b & 64) != 0
    fl.sink_via   = (b & 128) != 0
    return fl
}

/// The function a call runs, its constructor for a construction; null for
/// a call through a value.
pub fn called_fn(c: *CallExpr?) -> *FunctionDecl? {
    return dyn_cast_if_present<FunctionDecl>(
        callee_decl(c, FlagSet<CalleeOpt, u8>(CalleeOpt::CtorDecl)),
    )
}

/// The argument call `c` binds to parameter `i` of `f`, the value of a
/// named one. For a method's `self`, which no argument names, the callee
/// chain of `x.m()` with `*receiver` set: its base is the receiver. In a call
/// that expands a pack, _beside_expansion answers. Null for a defaulted
/// parameter and a pack.
pub fn call_param_arg(c: *CallExpr, f: *FunctionDecl, i: usize, receiver: *bool) -> *Expr? {
    *receiver = false
    if i >= f->params.size() {
        return &null
    }

    var *p? = f->params[i]
    if p == &null || p->is_pack {
        return &null
    }

    var ai: i32 = -1
    if i < c->arg_map.size() {
        ai = c->arg_map[i]
    }

    if ai >= 0 && (ai as usize) < c->args.size() {
        var *arg? = c->args[ai as usize]
        var *nv?  = named_call_arg_value(arg)
        if nv != &null {
            return nv
        }

        return arg
    }

    var passed = object_arg(c, f) != &null
    if p->is_self && !passed {
        *receiver = true
        return c->callee
    }

    return _beside_expansion(c, f, i, passed)
}

/// The argument parameter `i` of `f` gets from call `c`, whose arguments hold
/// an expansion `xs...`: the one arg_place puts there. A parameter that gets an
/// element is named by `xs` where that is a `const` type pack: its elements are
/// the function's own copies. A plain pack refers to the caller's objects. Null
/// for one of those, and where a named argument, a default, a pack of `f` or a
/// second expansion leaves the parameter to the instance. `self` takes an
/// argument as well when the object is `passed` as one (`Type::m(obj, xs...)`)
fn _beside_expansion(c: *CallExpr, f: *FunctionDecl, i: usize, passed: bool) -> *Expr? {
    if !past_expansion(c->args, c->args.size()) {
        return &null
    }

    var view: [*ParamDecl]
    var nth                = usize::MAX
    var open               = false
    for var k: usize = 0; k < f->params.size(); ++k {
        var *p? = f->params[k]
        if p == &null {
            return &null
        }

        if !p->is_self || passed {
            if k == i {
                nth = view.size()
            }

            open = open || p->is_pack || p->has_default || p->default_val != &null
            view.push(unwrap!(p))
        }
    }

    var at = usize::MAX
    for var k: usize = 0; k < c->args.size(); ++k {
        var *a? = c->args[k]
        if a == &null {
            return &null
        }

        if named_call_arg_value(a) != &null {
            open = true
        } else if isa_and_present<PackExpansionExpr>(strip_parens(a)) {
            open = open || at != usize::MAX
            at   = k
        } else if nth != usize::MAX && arg_place(c->args, k, f, view) == nth {
            return a
        }
    }

    if open || at == usize::MAX || nth == usize::MAX {
        return &null
    }

    var *xs? = strip_parens(
        cast<PackExpansionExpr>(unwrap!(strip_parens(c->args[at])))->operand,
    )

    var *id? = dyn_cast_if_present<NamedIdentExpr>(xs)
    var *pk? = dyn_cast_if_present<ParamDecl>(
        if (id != &null) => (id->resolved_decl) else => &null,
    )

    if pk == &null || !pk->is_const || !param_is_type_pack(pk) {
        return &null
    }

    return xs
}

/// The index of `f`'s `self` parameter; 64 when it has none (or it is
/// past the 64th).
pub fn self_index(f: *FunctionDecl) -> usize {
    for var i: usize = 0; i < f->params.size() && i < 64; ++i {
        var *p? = f->params[i]
        if p != &null && p->is_self {
            return i
        }
    }

    return 64
}

/// The `v` of a range `v[i..j]`; null for any other expression.
pub fn range_base(e: *Expr?) -> *Expr? {
    var *sub? = dyn_cast_if_present<SubscriptExpr>(e)
    if sub == &null
        || is_null_addr(sub->index)
        || !isa_and_present<RangeExpr>(strip_parens(sub->index)) {
        return &null
    }

    return strip_parens(sub->base)
}

/// The less known of two texts (TEXT_*).
fn _less_known(a: u8, b: u8) -> u8 {
    return if (a > b) => (a) else => b
}

/// A parameter the callee may store to, where the store reaches the
/// argument: `self`, `@inout`.
pub fn param_by_ref(p: *ParamDecl?) -> bool {
    return p != &null && (p->is_self || p->is_inout())
}

/// Parameter `i` of `f` refers to the argument object, so a generator's
/// frame keeps a reference to it and not a copy: `self`, `@inout`, and a
/// `const` or `@move` one the backend passes by reference. A `const` scalar
/// is a copy. An instance's parameter is passed as its pattern's is, so a
/// `const x: T` refers to its argument whatever `T` is.
pub fn param_borrows(f: *FunctionDecl, i: usize) -> bool {
    var *p? = f->params[i]
    if param_by_ref(p) {
        return true
    }

    if p == &null || p->is_pack || (!p->is_const && p->mode != ParamMode::Move) {
        return false
    }

    var *of   = f
    var *pat? = dyn_cast_if_present<FunctionDecl>(decl_pattern(f))
    if pat != &null && i < pat->params.size() {
        of = unwrap!(pat)
    }

    var *q = of->params[i]
    if q->type_ == &null || unwrap!(q->type_)->canonical == &null {
        return false
    }

    var pass = Speller::decl_param_pass(q, of)
    return pass == ParamPass::ConstRef || pass == ParamPass::TypeParamRef || pass == ParamPass::RRef
}

pub class ParamEscapes derives RecursiveASTVisitor<ParamEscapes> {
    priv var _tu: TypeUtil

    /// FunctionDecl -> the index of its first ParamFlow in _flows, plus
    /// one. Set before the walk, so a recursive call reads empty flows.
    priv var _at:    llvm::DenseMap<u64, u64>
    priv var _flows: [ParamFlow]
    /// Parallel to _flows; an entry's SUM_* sits at its first row.
    priv var _kind: [u8]
    /// The walk in progress read a summary that is not SUM_PURE.
    priv var _local_dep: bool = false

    /// The walk in progress: the function, its flows, and the locals that
    /// carry its parameters.
    priv var _f:      *FunctionDecl? = null
    priv var _cur:    [ParamFlow]
    priv var _locals: [CarryLocal]
    /// Its string locals, the ones it returns, and what else it returns; and
    /// the parameters it writes to, a bit each.
    priv var _texts:    [TextLocal]
    priv var _returns:  [*Decl?]
    priv var _ret_text: u8          = TEXT_STATIC
    priv var _written:  u64         = 0

    /// The walks running inside each other, and whether the innermost is one
    /// of a list (_walk_listed): it is given up where it meets a function
    /// with no summary yet, `_want` (shareable: `_want_shared`).
    priv var _depth:       usize          = 0
    priv var _listed:      bool           = false
    priv var _want:        *FunctionDecl? = null
    priv var _want_shared: bool           = false

    fn ParamEscapes(self) { }

    pub fn bind(self, sc: *SemaContext) {
        self._tu = TypeUtil(sc)
    }

    /// What `f` does with parameter `i`'s argument; nothing for a function
    /// not followed.
    pub fn flow(self, f: *FunctionDecl?, i: usize) -> ParamFlow {
        if f == &null || i >= unwrap!(f)->params.size() {
            return ParamFlow {}
        }

        var at = self._summary(unwrap!(f))
        return if (at == 0) => (ParamFlow {}) else => self._flows[(at - 1) as usize + i]
    }

    /// The string `f` returns holds bytes of its own, which end with it.
    /// False when that is not known.
    pub fn own_text(self, f: *FunctionDecl?) -> bool {
        if f == &null || !self._returns_text(f) {
            return false
        }

        var at = self._summary(f)
        return at != 0 && self._flows[(at - 1) as usize + f->params.size()].own_text
    }

    /// `e_in` makes a string that holds bytes of its own: `a + b`, an
    /// f-string with a hole, `s.copy()`, a call that is known to. A name
    /// is not followed, and neither are the arms of a branch (text_arms).
    pub fn makes_text(self, e_in: *Expr?) -> bool {
        return self._text(e_in) == TEXT_OWN
    }

    /// The expressions `e` is one of: the arms of an `if`, `match` or
    /// `try`, both sides of `??`, or what an unwrap opens. False, with none,
    /// for any other expression.
    pub fn text_arms(self, e: *Expr, arms: *[*Expr?]) -> bool {
        if isa<UnwrapExpr>(e) {
            arms->push(cast<UnwrapExpr>(e)->operand)
            return true
        }

        var *bin? = dyn_cast_if_present<BinaryOperatorExpr>(e)
        if bin != &null && bin->op_token.kind == TokenKind::OpQuestionQuestion {
            arms->push(bin->lhs)
            arms->push(bin->rhs)
            return true
        }

        return value_arms_of(e, arms)
    }

    /// `f` is a method of the builtin string.
    pub fn text_method(self, f: *FunctionDecl?) -> bool {
        return self._tu.is_lang_decl(
            self._tu.method_record(f),
            WellKnownType::String,
        )
    }

    /// The string whose bytes the result of call `e` views: the receiver of
    /// `view`, `trim` and the other string methods that return a part of
    /// it. No declaration says so, so they are named here. Null for any other
    /// expression.
    pub fn viewed_text(self, e: *Expr?) -> *Expr? {
        var *c? = dyn_cast_if_present<CallExpr>(e)
        var *f? = called_fn(c)
        if c == &null || f == &null || !self.text_method(f) {
            return &null
        }

        var fd: *Decl = f
        var nm        = self._tu.decl_name(fd)
        var views = nm == "view"
            || nm == "trim"
            || nm == "trim_start"
            || nm == "trim_end"
            || nm == "trim_matches"
            || nm == "strip_prefix"
            || nm == "strip_suffix"
        var *ch? = dyn_cast_if_present<ChainExpr>(c->callee)
        if !views || ch == &null || ch->steps.size() != 1 {
            return &null
        }

        return ch->base
    }

    /// The string call `n` writes to through a method of its own, which
    /// gives a view or a literal bytes of its own first; null for any other.
    pub fn written_text(self, n: *CallExpr) -> *Expr? {
        var *f? = called_fn(n)
        if f == &null || !self.text_method(f) {
            return &null
        }

        var *ch? = dyn_cast_if_present<ChainExpr>(n->callee)
        var k    = self_index(f)
        if ch == &null || ch->steps.size() != 1 || k >= f->params.size() || f->params[k]->is_const {
            return &null
        }

        return ch->base
    }

    /// A slot of type `t` can hold a borrow: anything but a scalar and an
    /// owning container, which copy what lands in them. With `elements`, a
    /// vector holds what its elements borrow (`[[T;]]` keeps each view).
    pub fn may_borrow(self, t_in: *Type?, elements: bool = false) -> bool {
        var *t? = self._canon(self._tu.strip_nullable(self._canon(t_in)))
        if t == &null || isa<BuiltinType>(t) {
            return false
        }

        if elements && self._tu.is_vector_like(t) {
            return self.may_borrow(self._tu.container_elem(t), true)
        }

        return !self._tu.is_vector_like(t)
            && !self._tu.is_string(t)
            && !self._tu.is_map_like(t)
            && !self._tu.is_set_like(t)
    }

    /// # the walk

    /// One past the first row of `f`'s summary, made when there is none; 0
    /// in a walk that was given up, whose answers nothing reads.
    priv fn _summary(self, f: *FunctionDecl) -> u64 {
        var key = (f as usize) as u64
        var it  = self._at.find(key)
        if it != self._at.end() {
            var found = it->second
            if self._kind[(found - 1) as usize] != SUM_PURE {
                self._local_dep = true
            }

            return found
        }

        if self._want != &null {
            return 0
        }

        var n  = f->params.size()
        var at = (self._flows.size() + 1) as u64
        for var i: usize = 0; i <= n; ++i {
            self._flows.push(ParamFlow {})
            self._kind.push(SUM_BUSY)
        }

        self._at[key] = at
        var shared = self._shareable(f)
        if shared && !self._own_tu(f) && self._load(f, at) {
            return at
        }

        if !self._says_more(f) || f->is_poisoned() || !ParamEscapes::followed(f) {
            // With no body there is only the signature to read, the same from
            // every TU: a member of a C++ template's instance, which
            // _shareable refuses, makes no caller SUM_LOCAL
            var bare = f->body_block == &null && f->body_expr == &null
            self._container_stores(f, at)
            self._settle(f, at, shared || bare)
            return at
        }

        if self._listed {
            self._want        = f
            self._want_shared = shared
            self.stop         = true
            return 0
        }

        var *s_f?    = self._f
        var s_cur    = move(self._cur)
        var s_locals = move(self._locals)
        var s_texts  = move(self._texts)
        var s_rets   = move(self._returns)
        var s_ret    = self._ret_text
        var s_wrote  = self._written
        var s_dep    = self._local_dep
        self._cur     = []
        self._locals  = []
        self._texts   = []
        self._returns = []
        self._depth += 1
        if self._depth < WALK_DEPTH {
            self._walk(f)
        } else {
            self._walk_listed(f)
        }

        self._depth -= 1
        self._record(f, at)
        var pure = shared && !self._local_dep
        self._f         = s_f
        self._cur       = s_cur
        self._locals    = s_locals
        self._texts     = s_texts
        self._returns   = s_rets
        self._ret_text  = s_ret
        self._written   = s_wrote
        self._local_dep = s_dep
        self._settle(f, at, pure)
        return at
    }

    /// Walks `f`, and first every function its walk needs that has no
    /// summary, each in the order and with the summaries the nested walks
    /// would have: a walk given up at a function starts again once that
    /// one is done.
    priv fn _walk_listed(self, f: *FunctionDecl) {
        var list:   [*FunctionDecl]
        var shared: [bool]
        list.push(f)
        shared.push(false)
        self._listed = true
        while true {
            var k  = list.size() - 1
            var *g = list[k]
            self._walk(g)
            if self._want != &null {
                list.push(unwrap!(self._want))
                shared.push(self._want_shared)
                self._want = &null
                self.stop  = false
                continue
            }

            if k == 0 {
                break
            }

            var at = self._at.find((g as usize) as u64)->second
            self._record(g, at)
            self._settle(g, at, shared[k] && !self._local_dep)
            list.pop()
            shared.pop()
        }

        self._listed = false
    }

    /// Walks the body of `f` into _cur.
    priv fn _walk(self, f: *FunctionDecl) {
        var n = f->params.size()
        self._f         = f
        self._cur       = []
        self._locals    = []
        self._texts     = []
        self._returns   = []
        self._ret_text  = TEXT_STATIC
        self._written   = 0
        self._local_dep = false
        for var i: usize = 0; i < n; ++i {
            var fl = ParamFlow {}
            if f->is_generator {
                fl.held_obj = param_borrows(f, i)
                fl.held_val = !fl.held_obj
            }

            self._cur.push(fl)
        }

        if f->body_block != &null {
            self.dyn()->traverse_block(unwrap!(f->body_block))
        } else if f->body_expr != &null {
            // `= e` is `return e`.
            self.dyn()->dispatch_expr(f->body_expr)
            self._returned(f->body_expr)
        }
    }

    /// The rows at `at` get what the finished walk of `f` found.
    priv fn _record(self, f: *FunctionDecl, at: u64) {
        var n = f->params.size()
        for var i: usize = 0; i < n && i < 64; ++i {
            if (self._written & ((1 as u64) << (i as u64))) != 0
                && self._is_text(f->params[i]->type_) {
                self._cur[i].held_val = false
                self._cur[i].sink     = SINK_NONE
            }
        }

        // A constructor's `self` is the object it builds: what it stores
        // there, the call's result holds.
        if decl_is_ctor(f, self._tu.sc->ctx) {
            for var i: usize = 0; i < n; ++i {
                var k = self._cur[i].sink
                if k >= 0 && !self._cur[i].sink_via && f->params[k as usize]->is_self {
                    self._cur[i].held_val = true
                    self._cur[i].sink     = SINK_NONE
                }
            }
        }

        for var i: usize = 0; i < n; ++i {
            self._flows[(at - 1) as usize + i] = self._cur[i]
        }

        for var i: usize = 0; i < self._returns.size(); ++i {
            self._ret_text = _less_known(
                self._ret_text,
                self._local_text(self._returns[i]),
            )
        }

        self._flows[(at - 1) as usize + n].own_text = self._ret_text == TEXT_OWN

        self._container_stores(f, at)
    }

    /// # sharing across TUs
    ///
    /// A summary reads only its function's own tree, the summaries of what
    /// it calls, and build-wide tables (lang items, canonical types), so it
    /// is the same from every TU, except where it took an empty summary for
    /// a call back into a walk still running: that one depends on which
    /// function the walk started from, and so does everything that reads it
    /// (SUM_LOCAL).

    /// Summarizes `f`, a function of the TU being checked, for the TUs that
    /// call it. They are checked once `f` is lowered, and a lowered body hides
    /// what a store carries behind the calls and casts that move it.
    /// shortcut: a SUM_LOCAL one is not published and its caller still walks
    /// the lowered body, publish what a group of recursive functions agrees on
    /// when that hides a store
    pub fn publish(self, f: *FunctionDecl) {
        if self._shareable(f) {
            self._summary(f)
        }
    }

    /// `f` is written in the TU being checked, which no lowering has run on.
    priv fn _own_tu(self, f: *FunctionDecl) -> bool {
        var *c? = decl_ctx(f)
        return c != &null && c->tu != &null && c->tu == self._tu.sc->tu
    }

    /// `f`'s tree is the one to summarize: its TU is the one being checked,
    /// ran Sema to Complete, or is C or C++ (no Kairo body). Not an instance,
    /// nor a function inside one, whose body the TU that minted it fills
    /// after its home TU finished.
    priv fn _shareable(self, f: *FunctionDecl) -> bool {
        var *c? = decl_ctx(f)
        if c == &null || unwrap!(c)->tu == &null {
            return false
        }

        var *tu = unwrap!(unwrap!(c)->tu)
        if !tu->is_foreign
            && !self._own_tu(f)
            && __builtin_atomic_load(&tu->sema_complete, MemoryOrder::Acquire) == 0 {
            return false
        }

        var d: *Decl? = f
        while d != &null {
            if decl_is_instance(d) {
                return false
            }

            var *dc? = unwrap!(d)->semantic_dc
            if dc == &null {
                break
            }

            d = unwrap!(dc)->dc_owner
        }

        return true
    }

    /// The finished summary at `at` is SUM_PURE or SUM_LOCAL; a local one
    /// makes the walk that asked for it local too. A pure one is published
    /// on `f` for every other TU.
    priv fn _settle(self, f: *FunctionDecl, at: u64, pure: bool) {
        var n = f->params.size()
        if !self._says_more(f) {
            self._kind[(at - 1) as usize] = SUM_PURE
            return
        }

        self._kind[(at - 1) as usize] = if (pure) => (SUM_PURE) else => (SUM_LOCAL)
        if !pure {
            self._local_dep = true
            return
        }

        // A file checked again replaces what its last check published.
        if self._own_tu(f) {
            __builtin_atomic_store(
                &f->escape_state,
                0 as u8,
                MemoryOrder::Relaxed,
            )
        }

        // shortcut: more than 8 parameters is never shared, rare enough
        var expected: u8 = 0
        if n > SHARED_ROWS
            || !__builtin_atomic_cas(
                &f->escape_state,
                &expected,
                1 as u8,
                false,
                MemoryOrder::Acquire,
                MemoryOrder::Relaxed,
            ) {
            return
        }

        var rows: u64 = 0
        for var i: usize = 0; i < n; ++i {
            rows = rows | (_pack(self._flows[(at - 1) as usize + i]) << ((8 * i) as u64))
        }

        var own: u8 = if (self._flows[(at - 1) as usize + n].own_text) => 3 else => 2
        f->escape_rows = rows
        __builtin_atomic_store(&f->escape_state, own, MemoryOrder::Release)
    }

    /// Fill the rows at `at` from what another TU published on `f`; false
    /// when nothing is published yet.
    priv fn _load(self, f: *FunctionDecl, at: u64) -> bool {
        var n = f->params.size()
        if n > SHARED_ROWS {
            return false
        }

        var state = __builtin_atomic_load(
            &f->escape_state,
            MemoryOrder::Acquire,
        )

        if state < 2 {
            return false
        }

        self._flows[(at - 1) as usize + n].own_text = state == 3

        var rows = f->escape_rows
        for var i: usize = 0; i < n; ++i {
            self._flows[(at - 1) as usize + i] = _unpack(
                (rows >> ((8 * i) as u64)) & 255,
            )
        }

        self._kind[(at - 1) as usize] = SUM_PURE
        return true
    }

    /// A builtin vector, map or set method with a non-`const` `self` keeps
    /// each argument of an element type (`push(v: T)`, `insert(k: K, v:
    /// V)`) in the container, `self`'s object: the summary at `at` says so.
    priv fn _container_stores(self, f: *FunctionDecl, at: u64) {
        var *rd? = self._tu.method_record(f)
        if rd == &null
            || !(self._tu.is_lang_decl(rd, WellKnownType::Vector)
                || self._tu.is_lang_decl(rd, WellKnownType::HashMap)
                || self._tu.is_lang_decl(rd, WellKnownType::HashSet)) {
            return
        }

        var si = self_index(f)
        if si >= f->params.size() || f->params[si]->is_const {
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p? = f->params[i]
            var k   = (at - 1) as usize + i
            if i == si
                || p == &null
                || p->is_pack
                || p->type_ == &null
                || self._flows[k].sink != SINK_NONE {
                continue
            }

            if isa_and_present<GenericParamType>(self._canon(p->type_)) {
                self._flows[k].sink = si as i32
            }
        }
    }

    /// A body this compilation has, run by a direct call: not a virtual
    /// method, whose override may run instead.
    pub static fn followed(f: *FunctionDecl) -> bool {
        if f->body_block == &null && f->body_expr == &null {
            return false
        }

        return f->abi != AbiKind::Virtual && f->abi != AbiKind::Override && !f->overrides_virtual
    }

    /// A nested function is summarized on its own; what a closure's body does
    /// with a parameter is not followed.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        return false
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        // What a closure does to a string it holds is not known either.
        if !is_null_addr(n) && n->caps_resolved {
            for var i: usize = 0; i < n->held.size(); ++i {
                self._gives(n->held[i].decl, TEXT_UNKNOWN)
            }
        } else {
            self._ret_text = TEXT_UNKNOWN
        }

        return false
    }

    /// The address of a string is taken: what is stored through it is not
    /// followed.
    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if !is_null_addr(n) {
            self._gives(self._named(address_operand(n)), TEXT_UNKNOWN)
        }

        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if is_null_addr(n) {
            return true
        }

        var *vt? = if (n->type_ != &null || n->init == &null) => (n->type_) else => unwrap!(n->init)->type_
        if self._is_text(vt)
            && !is_global_storage(n)
            && n->storage != StorageClass::Static
            && !n->is_thread {
            var text = if (n->init == &null) => (TEXT_STATIC) else => self._text(n->init)
            var sd: *Decl = n
            self._texts.push(TextLocal { decl: sd, text: text })
        }

        if n->init == &null {
            return true
        }

        var held = self._carried(n->init)
        var *to? = if (n->type_ != &null) => (n->type_) else => unwrap!(n->init)->type_
        if (held.vals | held.objs) == 0 || !self.may_borrow(to) {
            return true
        }

        if is_global_storage(n) || n->storage == StorageClass::Static || n->is_thread {
            self._stored(held, Sink { at: SINK_STATIC })
            return true
        }

        var d: *Decl = n
        self._locals.push(CarryLocal { decl: d, held: held })
        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if is_null_addr(n) {
            return true
        }

        var plain = n->op_token.kind == TokenKind::OpEqual
        if self._is_text(n->lhs->type_) {
            self._gives(
                self._named(n->lhs),
                if (plain) => (self._text(n->rhs)) else => TEXT_OWN,
            )
        }

        if !plain {
            return true
        }

        var held = self._landed(n->rhs, n->lhs->type_)
        if (held.vals | held.objs) == 0 {
            return true
        }

        var sk = self._place_sink(n->lhs)
        if sk.at != SINK_NONE {
            self._stored(held, sk)
            return true
        }

        // A string local may be written to before it is stored.
        if !self.may_borrow(n->lhs->type_) {
            return true
        }

        // A local assigned what carries a parameter carries it from here on.
        var *lhs? = self._tu.strip_parens(n->lhs)
        if lhs != &null && isa<NamedIdentExpr>(lhs) {
            var *d? = cast<NamedIdentExpr>(lhs)->resolved_decl
            var *v? = dyn_cast_if_present<VariableDecl>(d)
            var i   = self._local(d)
            if i < self._locals.size() {
                self._locals[i].held.vals = self._locals[i].held.vals | held.vals
                self._locals[i].held.objs = self._locals[i].held.objs | held.objs
            } else if v != &null && !is_global_storage(v) {
                self._locals.push(CarryLocal { decl: d, held: held })
            }
        }

        return true
    }

    /// A call that stores its argument past the call stores what the
    /// argument carries: to the same static, or through the place the
    /// argument it stores through stands for here.
    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var *g? = called_fn(n)
        if g == &null {
            return true
        }

        self._gives(self._named(self.written_text(n)), TEXT_OWN)
        for var j: usize = 0; j < g->params.size(); ++j {
            var fl = self.flow(g, j)
            // The object handed to a parameter whose object g keeps in a
            // static: one of ours is kept there too.
            if fl.obj_static {
                var orecv  = false
                var *oarg? = self._arg(n, g, j, &orecv)
                var q      = self._object_param(oarg, orecv)
                if q < self._cur.size() {
                    self._cur[q].obj_static = true
                }
            }

            if fl.sink == SINK_NONE {
                continue
            }

            var recv  = false
            var *arg? = self._arg(n, g, j, &recv)
            if arg == &null || recv {
                continue
            }

            // A string leaves a `const` parameter only as a copy: the key a map
            // looks up is not one it keeps.
            if g->params[j]->is_const && self._is_text(arg->type_) {
                continue
            }

            var *v? = address_operand(arg)
            var h = self._landed(
                if (v != &null) => (v) else => arg,
                g->params[j]->type_,
            )

            // `&x` for a parameter that is not `@inout` is x's address: a
            // borrow of x's object.
            if v != &null && !param_by_ref(g->params[j]) && self.may_borrow(g->params[j]->type_) {
                h.objs = h.objs | self._carried(arg).objs
            }

            if (h.vals | h.objs) == 0 {
                continue
            }

            if fl.sink == SINK_STATIC {
                self._stored(h, Sink { at: SINK_STATIC })
                continue
            }

            var trecv = false
            var *tgt? = self._arg(n, g, fl.sink as usize, &trecv)
            var sk    = Sink {}
            if trecv {
                if !fl.sink_via {
                    sk = self._receiver_sink(tgt)
                }
            } else if tgt != &null {
                var *marked? = address_operand(tgt)
                if marked != &null {
                    sk = self._place_sink(marked)
                } else if fl.sink_via {
                    var none: [*Decl?] = []
                    sk = self._root_sink(
                        pointee_home(&self._tu, tgt, none, PlaceRules {}),
                    )
                } else {
                    sk = self._place_sink(tgt)
                }
            }

            if sk.at != SINK_NONE {
                self._stored(h, sk)
            }
        }

        return true
    }

    /// The values of parameters `held.vals` are stored at `sk`, a static
    /// outliving every other sink and winning; at a static, a borrow of the
    /// objects `held.objs` is kept there too.
    priv fn _stored(self, const held: Carried, const sk: Sink) {
        for var i: usize = 0; i < self._cur.size() && i < 64; ++i {
            var bit = (1 as u64) << (i as u64)
            if (held.objs & bit) != 0 && sk.at == SINK_STATIC {
                self._cur[i].obj_static = true
            }

            if (held.vals & bit) == 0 {
                continue
            }

            if self._cur[i].sink == SINK_NONE || sk.at == SINK_STATIC {
                self._cur[i].sink     = sk.at
                self._cur[i].sink_via = sk.via
            }
        }
    }

    /// Where a store to place `target` lands past the call.
    priv fn _place_sink(self, target: *Expr?) -> Sink {
        var none: [*Decl?] = []
        return self._root_sink(
            place_home(&self._tu, target, none, PlaceRules {}),
        )
    }

    /// call_param_arg, with nothing for the `self` of a construction: that is
    /// the object the call builds, not the walked function's own.
    priv fn _arg(self, c: *CallExpr, g: *FunctionDecl, i: usize, receiver: *bool) -> *Expr? {
        var *arg? = call_param_arg(c, g, i, receiver)
        if *receiver && c->ctor_decl != &null {
            *receiver = false
            return &null
        }

        return arg
    }

    /// The object of the receiver `chain` (the callee chain of `x.m()`):
    /// the walked function's own `self` for a call with no chain; nothing
    /// for a receiver converted to a temporary.
    priv fn _receiver_sink(self, chain: *Expr?) -> Sink {
        var *ch? = dyn_cast_if_present<ChainExpr>(chain)
        if ch == &null || ch->steps.size() == 0 {
            var si = self._self_index()
            if si < 64 {
                return Sink { at: si as i32 }
            }

            return Sink {}
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        if last->access_kind == ChainExpr::AccessKind::ColonColon || last->hop_type != &null {
            return Sink {}
        }

        return self._place_sink(chain)
    }

    /// A store rooted at `r` outlives the call when the root is a static,
    /// `self` or an `@inout` parameter, or a parameter's pointee.
    priv fn _root_sink(self, const r: PlaceRoot) -> Sink {
        if r.home == PlaceHome::Static {
            return Sink { at: SINK_STATIC }
        }

        if r.home != PlaceHome::Param {
            return Sink {}
        }

        var q = self._param_index(r.decl)
        if q >= unwrap!(self._f)->params.size() {
            return Sink {}
        }

        if r.via_pointer {
            return Sink { at: q as i32, via: true }
        }

        if param_by_ref(dyn_cast_if_present<ParamDecl>(r.decl)) {
            return Sink { at: q as i32 }
        }

        return Sink {}
    }

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if !is_null_addr(n) {
            self._returned(n->value)
        }

        return true
    }

    priv fn _returned(self, e: *Expr?) {
        if e == &null {
            return
        }

        var *f = unwrap!(self._f)
        if self._returns_text(f) {
            self._returned_text(e)
            return
        }

        var *to? = if (f->return_type != &null) => (f->return_type) else => unwrap!(e)->type_
        if !self.may_borrow(to)
            || self._tu.is_unsafe_ptr(self._tu.strip_nullable(self._canon(to))) {
            return
        }

        var held = self._carried(e)
        for var i: usize = 0; i < self._cur.size() && i < 64; ++i {
            var bit = (1 as u64) << (i as u64)
            if (held.vals & bit) != 0 {
                self._cur[i].held_val = true
            }

            if (held.objs & bit) != 0 {
                self._cur[i].held_obj = true
            }
        }
    }

    /// A returned string is one of its arms. What a local holds is known at
    /// the end of the walk.
    priv fn _returned_text(self, e_in: *Expr?) {
        var *e?            = self._tu.strip_parens(e_in)
        var arms: [*Expr?] = []
        if e != &null && self.text_arms(e, &arms) {
            for var i: usize = 0; i < arms.size(); ++i {
                self._returned_text(arms[i])
            }

            return
        }

        var *d? = self._named(e)
        if d != &null {
            self._returns.push(d)
        } else {
            self._ret_text = _less_known(self._ret_text, self._text(e))
        }
    }

    /// # queries

    /// `t` is a string, or a nullable one.
    priv fn _is_text(self, t: *Type?) -> bool {
        return self._tu.is_string(
            self._canon(self._tu.strip_nullable(self._canon(t))),
        )
    }

    priv fn _returns_text(self, f: *FunctionDecl) -> bool {
        return !f->is_generator && self._is_text(f->return_type)
    }

    /// There is something to say about `f`: it has a parameter, or returns a
    /// string.
    priv fn _says_more(self, f: *FunctionDecl) -> bool {
        return f->params.size() > 0 || self._returns_text(f)
    }

    /// Whose bytes string `e_in` holds (TEXT_*), a name aside.
    priv fn _text(self, e_in: *Expr?) -> u8 {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return TEXT_UNKNOWN
        }

        if isa<NullLiteralExpr>(e) {
            return TEXT_STATIC
        }

        if !self._is_text(e->type_) {
            return TEXT_UNKNOWN
        }

        if isa<StringLiteralExpr>(e) {
            var *lit = cast<StringLiteralExpr>(e)
            return if (lit->is_format() && lit->parts.size() > 0) => (TEXT_OWN) else => TEXT_STATIC
        }

        if isa<BinaryOperatorExpr>(e) {
            var plus = cast<BinaryOperatorExpr>(e)->op_token.kind == TokenKind::OpPlus
            return if (plus) => (TEXT_OWN) else => TEXT_UNKNOWN
        }

        if isa<TypeCastExpr>(e) {
            var *conv? = dyn_cast_if_present<FunctionDecl>(
                cast<TypeCastExpr>(e)->resolved_op,
            )

            var own = !self.text_method(conv) && self.own_text(conv)
            return if (own) => (TEXT_OWN) else => TEXT_UNKNOWN
        }

        var *c? = dyn_cast_if_present<CallExpr>(e)
        var *f? = called_fn(c)
        if c == &null || f == &null {
            return TEXT_UNKNOWN
        }

        // The string's own methods stand in its file, not in an `extend` of
        // another.
        if !self.text_method(f) || decl_ctx(f) != decl_ctx(self._tu.method_record(f)) {
            return if (self.own_text(f)) => (TEXT_OWN) else => TEXT_UNKNOWN
        }

        // `string()` is empty, and every other construction but a move
        // copies what it is given.
        if decl_is_ctor(f, self._tu.sc->ctx) {
            if c->args.size() == 0 {
                return TEXT_STATIC
            }

            return if (self._is_text(c->args[0]->type_)) => (TEXT_UNKNOWN) else => TEXT_OWN
        }

        // The copy of a literal is that literal still. A method that returns
        // no view builds its result.
        var fd:  *Decl = f
        var *ch?       = dyn_cast_if_present<ChainExpr>(c->callee)
        if self._tu.decl_name(fd) == "copy" && ch != &null && self._text(ch->base) == TEXT_STATIC {
            return TEXT_STATIC
        }

        return if (self.viewed_text(e) == &null) => (TEXT_OWN) else => TEXT_UNKNOWN
    }

    /// The local or parameter `e_in` names whole; null when none.
    priv fn _named(self, e_in: *Expr?) -> *Decl? {
        var *id? = dyn_cast_if_present<NamedIdentExpr>(
            self._tu.strip_parens(e_in),
        )

        return if (id != &null) => (id->resolved_decl) else => &null
    }

    /// String `d` of the walk is given `text`: noted for a local, and a
    /// parameter is written to.
    priv fn _gives(self, d: *Decl?, text: u8) {
        if d == &null {
            return
        }

        var pi = self._param_index(d)
        if pi < unwrap!(self._f)->params.size() && pi < 64 {
            self._written = self._written | ((1 as u64) << (pi as u64))
        }

        for var i: usize = 0; i < self._texts.size(); ++i {
            if self._texts[i].decl == d {
                self._texts[i].text = _less_known(self._texts[i].text, text)
            }
        }
    }

    priv fn _local_text(self, d: *Decl?) -> u8 {
        for var i: usize = 0; i < self._texts.size(); ++i {
            if self._texts[i].decl == d {
                return self._texts[i].text
            }
        }

        return TEXT_UNKNOWN
    }

    /// What `e` carries into a slot of type `to`. A string lands as the view
    /// it may be, and only a parameter named whole is followed there; any
    /// other owning slot takes a copy.
    priv fn _landed(self, e: *Expr?, to: *Type?) -> Carried {
        if self.may_borrow(to) {
            return self._carried(e)
        }

        var *d? = self._named(e)
        var pi  = self._param_index(d)
        if !self._is_text(to)
            || pi >= unwrap!(self._f)->params.size()
            || pi >= 64
            || !self._is_text(unwrap!(self._f)->params[pi]->type_) {
            return Carried {}
        }

        return Carried { vals: (1 as u64) << (pi as u64) }
    }

    /// The parameters of the summarized function `e_in` carries.
    priv fn _carried(self, e_in: *Expr?) -> Carried {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return Carried {}
        }

        // A vector or an array a borrowed parameter owns, landing in a
        // borrowing slot (the caller checked), is viewed in place: the view
        // borrows that object.
        if self._tu.is_vector_like(e->type_) || self._tu.viewable_array(e->type_) != &null {
            var q = self._object_param(e, false)
            if q < 64 {
                return Carried { objs: (1 as u64) << (q as u64) }
            }
        }

        // So is a range of one (`self.items[1..]`).
        var *part? = range_base(e)
        if part != &null
            && (self._tu.is_vector_like(part->type_)
                || self._tu.viewable_array(part->type_) != &null) {
            var q = if (self.owned_part(part)) => (self._object_param(part, false)) else => 64
            return if (q < 64) => (Carried { objs: (1 as u64) << (q as u64) }) else => Carried {}
        }

        if isa<NamedIdentExpr>(e) {
            var *d? = cast<NamedIdentExpr>(e)->resolved_decl
            var pi  = self._param_index(d)
            var *p? = dyn_cast_if_present<ParamDecl>(d)
            if p != &null && pi < unwrap!(self._f)->params.size() && pi < 64 && !p->is_self {
                return Carried { vals: (1 as u64) << (pi as u64) }
            }

            var li = self._local(d)
            if li < self._locals.size() {
                return self._locals[li].held
            }

            return Carried {}
        }

        if isa<ClosureExpr>(e) {
            return self._captured(cast<ClosureExpr>(e))
        }

        // A closure in a record literal leaves with the record.
        if isa<NamedInitializerExpr>(e) {
            var out = Carried {}
            var *ni = cast<NamedInitializerExpr>(e)
            for var i: usize = 0; i < ni->fields.size(); ++i {
                var *fv? = self._tu.strip_parens(ni->fields.get(i)->value)
                if isa_and_present<ClosureExpr>(fv) {
                    var h = self._captured(cast<ClosureExpr>(unwrap!(fv)))
                    out.vals = out.vals | h.vals
                    out.objs = out.objs | h.objs
                }
            }

            return out
        }

        var *place? = address_operand(e)
        if place != &null {
            var q = if (self.owned_part(place)) => (self._object_param(place, false)) else => 64
            if q < 64 {
                return Carried { objs: (1 as u64) << (q as u64) }
            }

            return Carried {}
        }

        if !isa<CallExpr>(e) {
            return Carried {}
        }

        var *c  = cast<CallExpr>(e)
        var *g? = called_fn(c)
        if g == &null {
            return Carried {}
        }

        var out = Carried {}
        for var j: usize = 0; j < g->params.size(); ++j {
            var fl = self.flow(g, j)
            if !fl.held_val && !fl.held_obj {
                continue
            }

            var recv  = false
            var *arg? = self._arg(c, g, j, &recv)
            if fl.held_val && arg != &null && !recv {
                var *v? = address_operand(arg)
                var h = self._landed(
                    if (v != &null) => (v) else => arg,
                    g->params[j]->type_,
                )

                out.vals = out.vals | h.vals
                out.objs = out.objs | h.objs
            }

            if fl.held_obj {
                var q = self._object_param(arg, recv)
                if q < 64 {
                    out.objs = out.objs | ((1 as u64) << (q as u64))
                }
            }
        }

        return out
    }

    /// What closure `c` holds of the summarized function's parameters
    /// (ClosureCaptures). Nothing while its captures are undecided, which
    /// only a member of the same import cycle can see.
    priv fn _captured(self, c: *ClosureExpr) -> Carried {
        var out = Carried {}
        if !c->caps_resolved {
            return out
        }

        for var i: usize = 0; i < c->held.size(); ++i {
            var m   = c->held[i].mode
            var *d? = c->held[i].decl
            var pi  = self._param_index(d)
            var li  = self._local(d)
            if m == CaptureMode::Receiver {
                var si = self._self_index()
                if si < 64 {
                    out.objs = out.objs | ((1 as u64) << (si as u64))
                }
            } else if m == CaptureMode::Ptr || m == CaptureMode::ConstPtr {
                if !c->held[i].via_ptr
                    && pi < unwrap!(self._f)->params.size()
                    && pi < 64
                    && param_borrows(unwrap!(self._f), pi) {
                    out.objs = out.objs | ((1 as u64) << (pi as u64))
                }
            } else if pi < unwrap!(self._f)->params.size() && pi < 64 {
                if self.may_borrow(unwrap!(self._f)->params[pi]->type_) {
                    out.vals = out.vals | ((1 as u64) << (pi as u64))
                }
            } else if li < self._locals.size() {
                out.vals = out.vals | self._locals[li].held.vals
                out.objs = out.objs | self._locals[li].held.objs
            }
        }

        return out
    }

    /// Place `e` is storage of its root's own: each index on the way is into
    /// a vector, a map or an array, not through a slice or a pointer.
    /// `in_place`: the bytes are the root's frame storage, so no vector or
    /// map buffer (a move of the container keeps that alive) and no
    /// reference, whose referent lives elsewhere. `through`, with `in_place`:
    /// or what a pointer or a slice on the way refers to, as long as no
    /// operator of a class is on the way.
    pub fn owned_part(self,
                      e_in:     *Expr?,
                      in_place: bool   = false,
                      through:  bool   = false) -> bool {
        var *e? = strip_place(e_in)
        while e != &null {
            if isa<NamedIdentExpr>(e) {
                return !in_place || !self._refers(cast<NamedIdentExpr>(e)->resolved_decl)
            }

            if isa<ChainExpr>(e) {
                var *ch    = cast<ChainExpr>(e)
                var *b?    = ch->base
                var *from? = if (b != &null) => (b->type_) else => &null
                for var i: usize = 0; in_place && i < ch->steps.size(); ++i {
                    var *st = ch->steps.get(i)
                    var arrow = through
                        && st->access_kind == ChainExpr::AccessKind::Arrow
                        && points(&self._tu, from)
                    from = st->resolved_type
                    if !arrow && st->access_kind != ChainExpr::AccessKind::Dot
                        || st->hop_type != &null
                        || !isa_and_present<FieldDecl>(st->resolved_decl)
                        || self._refers(st->resolved_decl) {
                        return false
                    }
                }

                e = strip_place(ch->base)
                continue
            }

            if through && is_deref(unwrap!(e)) {
                e = strip_place(cast<UnaryOperatorExpr>(e)->operand)
                if e == &null || !points(&self._tu, e->type_) {
                    return false
                }

                continue
            }

            if !isa<SubscriptExpr>(e) {
                return false
            }

            var *b? = strip_place(cast<SubscriptExpr>(e)->base)
            if b == &null
                || !(!in_place && self._tu.is_vector_like(b->type_)
                    || !in_place && self._tu.is_map_like(b->type_)
                    || through && self._tu.is_slice(b->type_)
                    || through
                        && points(&self._tu, b->type_)
                        && cast<SubscriptExpr>(e)->resolved_op == &null
                    || self._tu.viewable_array(b->type_) != &null) {
                return false
            }

            e = b
        }

        return false
    }

    /// `d` is declared with a C++ reference type: its name is the referent.
    priv fn _refers(self, d: *Decl?) -> bool {
        var t:  *Type? = null
        var *p?        = dyn_cast_if_present<ParamDecl>(d)
        var *v?        = dyn_cast_if_present<VariableDecl>(d)
        var *f?        = dyn_cast_if_present<FieldDecl>(d)
        if p != &null {
            t = p->type_
        } else if v != &null {
            t = v->type_
            var *vi? = v->init
            if t == &null && vi != &null {
                t = vi->type_
            }
        } else if f != &null {
            t = f->type_
        }

        var *c? = self._canon(t)
        return isa_and_present<CXXLValueRefType>(c) || isa_and_present<CXXRValueRefType>(c)
    }

    /// The parameter of the summarized function that refers to its argument
    /// (param_borrows) and whose object (not a pointee) `arg` is, or a part
    /// of; 64 when none.
    /// `receiver`: `arg` is the callee chain of `x.m()`, and a call with no
    /// chain is on the walked function's own `self`.
    priv fn _object_param(self, arg_in: *Expr?, receiver: bool) -> usize {
        var *a? = arg_in
        if receiver {
            var *ch? = dyn_cast_if_present<ChainExpr>(a)
            if ch == &null || ch->steps.size() == 0 {
                return self._self_index()
            }

            var *last = ch->steps.get(ch->steps.size() - 1)
            if last->access_kind == ChainExpr::AccessKind::ColonColon || last->hop_type != &null {
                return 64
            }
        } else {
            var *marked? = address_operand(a)
            if marked != &null {
                a = marked
            }
        }

        var none: [*Decl?] = []
        var r              = place_home(&self._tu, a, none, PlaceRules {})
        if r.home != PlaceHome::Param || r.via_pointer {
            return 64
        }

        var *f = unwrap!(self._f)
        var q  = self._param_index(r.decl)
        if q >= f->params.size() || !param_borrows(f, q) {
            return 64
        }

        return q
    }

    priv fn _self_index(self) -> usize {
        return self_index(unwrap!(self._f))
    }

    /// The index of `d` among the summarized function's parameters, the
    /// count when it is none of them.
    priv fn _param_index(self, d: *Decl?) -> usize {
        var *f  = unwrap!(self._f)
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        if p == &null {
            return f->params.size()
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            if f->params[i] == p {
                return i
            }
        }

        return f->params.size()
    }

    priv fn _local(self, d: *Decl?) -> usize {
        for var i: usize = 0; i < self._locals.size(); ++i {
            if self._locals[i].decl == d {
                return i
            }
        }

        return self._locals.size()
    }

    priv fn _canon(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        if unwrap!(t)->canonical != &null {
            return canon_unqual(unwrap!(t)->canonical)
        }

        return canon_unqual(t)
    }
}
