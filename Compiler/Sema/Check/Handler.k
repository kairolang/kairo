/// --- The Kairo Project ------------------------- Sema/Check/Handler.k --- ///
///
/// What a program handler may do, and which handlers a program with no
/// operating system under it needs.
///
///   \detail
///     A handler is a free function bound by `@handler(oom)`,
///     `@handler(crash)` or `@handler(signal)` (AttributeCheck holds its
///     signature). It runs when the heap is exhausted or the program has
///     proved itself wrong, so its body, and every body it reaches, keeps
///     two rules (SC391E):
///
///       no recursion    no call path comes back to a function already on
///                       it, the handler included. A crash inside a
///                       `@handler(crash)` (a `crash!`, `unwrap!`, `assert`,
///                       or a call that reaches one) runs the handler
///                       again and counts; so does raising a signal inside
///                       a `@handler(signal)`.
///       no allocation   no call of an allocator's `alloc`, `alloc_zeroed`,
///                       `resize` or `realloc` (a static function of that
///                       name and parameter count, on any type: an
///                       allocator is one by its members), of the program
///                       allocator's C symbols, or of the out-of-memory
///                       path; no
///                       f-string, no list, set or map built, no
///                       `@cxx::new`. Freeing is allowed: an out-of-memory
///                       handler that asks for another try frees first.
///
///     A handler cannot panic or unwind either; that is its signature's
///     rule (AttributeCheck, SC389E).
///
///     ReachWalk does the following: one body, then the body of every
///     function a call in it selected, depth first, each body once. It
///     follows a call, a user operator and a `for` loop's `op in`; a
///     closure written in a body is part of that body. A callee with no
///     Kairo body to read (a C or C++ function, a function value, an
///     interface requirement, and a virtual function, whose override may
///     run instead) is reported as SC391W when the call is in the user's
///     code: the user vouches for it. The same call inside the builtin or
///     standard library is the library's to vouch for and says nothing.
///     Implicit calls no node shows (a destructor at scope exit, an
///     implicit conversion's operator, a by-value copy) are not followed.
///     AlwaysInlineCheck walks with it too, reading only the Cycle hits
///     that come back to its root (ReachHit::callee).
///
///   \par Which handlers a program needs (SC392E, SC392W)
///     On a target with no operating system a failing program is ended by
///     the runtime the link takes for it, when it takes one, and otherwise
///     only by the handlers the program defines. The same walk, from the
///     entry point, says what the program can reach: the out-of-memory path
///     (an allocation that does not report failure), a crash, a raised
///     signal. A `@handler(oom)` in this file that may return (`-> bool`)
///     makes the out-of-memory path a crash too: false goes on to the
///     default, which crashes. For each one it reaches with no handler of
///     that kind in the program (SemaOptions::handlers_set, and this file's
///     own, which a run that scanned no other file still has):
///
///       no runtime linked   SC392E at the entry point, with a note at what
///                           reaches it and a fix-it that inserts a stub.
///       a runtime linked    SC392W: the runtime's default is used.
///
///     With no runtime linked a `@handler(crash)` is required even when no
///     crash is reachable (SC392E, no note): nothing else ends the program
///     on a fault or a crash the walk does not see.
///
///     The os layer of UEFI and of x86, aarch64 and riscv64 with no OS is
///     such a runtime, under --freestanding too: its crash family writes the
///     message to the console or the serial port. Every other target with
///     no OS (32-bit Arm or RISC-V with no OS, any target under --no-oslib,
///     a hosted triple under --freestanding) has none.
///
///     A hosted target is not checked, nor is a run that builds an object
///     for a later link (-c): what the whole program defines is not known
///     there. A program whose entry point is not a Kairo function in the
///     file compiled (a script, a C++ `main`) is not checked.
///
///   Phase: CHECK (past the Typed barrier: every body the walk can reach
///   has its calls bound)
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

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_is_free_fn,
    decl_is_imported,
    decl_is_requirement,
    decl_pattern,
    tu_of,
}
import AST::ExprFacts::callee_decl
import AST::LangItems::{
    AllocNames,
    CrashNames,
    GlobalAllocFn,
    HandlerKind,
    LangAttrs,
    LowerTargets,
    entry_point_name,
    uefi_entry_name,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AbiKind,
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FieldDecl,
    FunctionDecl,
    InterfaceDecl,
    ParamDecl,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CxxNewExpr,
    ListLiteralExpr,
    MapLiteralExpr,
    SetLiteralExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
    UnwrapExpr,
}
import AST::Node::PrimaryExpressions::StringLiteralExpr
import AST::Node::Statements::{
    RangedForStmt,
    RuntimeAssertStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
}
import AST::VisibilityFacts::is_library_tu
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::EffectPropagation::{
    panic_callee_fn,
    panic_home,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

/// What a walk reached.
pub enum ReachKind derives u8 {
    Cycle = 0, ///< a function already on the call path.
    Alloc,     ///< an allocator, or a form that allocates.
    Oom,       ///< the out-of-memory path: an allocation that does not report failure.
    Crash,     ///< a crash entry, an `assert`, an `unwrap!`.
    Signal,    ///< the signal entry.
    Opaque,    ///< a callee with no body to read, called from the user's code.
}

/// One thing a function's body reaches.
pub class ReachHit {
    pub var kind: ReachKind = ReachKind::Opaque
    /// Where the function's own body leads to it: the call or expression
    /// itself, or the call whose callee reaches it.
    pub var at: SourceRange = SourceRange::invalid()
    /// The call or expression itself, in whichever body it is.
    pub var leaf: SourceRange = SourceRange::invalid()
    /// What it is, as a message says it after "it": "calls 'f'", "builds
    /// an f-string". "" for one of the builtin library's own entries (the
    /// out-of-memory path, a crash, a signal): the kind says it, and the
    /// entry's name is not the user's to know.
    pub var what: string
    /// The function called, as a message quotes it; "" for a form.
    pub var name: string
    /// A Cycle's function: the one on the path that the call comes back to.
    pub var callee: *FunctionDecl? = null
    fn ReachHit(self) { }
}

/// Everything one function's body reaches: its own, and its callees'.
class ReachSum {
    pub var hits: [ReachHit]
    fn ReachSum(self) { }
}

/// The walk over one function's body and every body it reaches (the file
/// header has the rules). Each function is walked once and summed: a later
/// call of it adds its sum at that call. `hits()` is the root's sum, one
/// entry per place in the root's body, kind and wording.
///
/// A function finished while one of its callers further up was still being
/// walked has a sum without what a call back to that caller adds. The
/// caller's own sum has it, so the path being walked loses nothing; a later
/// path that enters the finished function from elsewhere does.
pub class ReachWalk derives RecursiveASTVisitor<ReachWalk> {
    pub var sc: *SemaContext
    pub var tu: TypeUtil

    /// The call path, the root first, and the sum of each function on it
    /// (an index into `_sums`).
    priv var _stack: [*FunctionDecl]
    priv var _cur:   [usize]
    priv var _sums:  [ReachSum]
    /// The sum of every function whose body was walked to its end.
    priv var _slot: llvm::DenseMap<u64, u32>

    fn ReachWalk(self, sc: *SemaContext) {
        self.sc = sc
        self.tu = TypeUtil(sc)
    }

    /// Walks `root`; `hits()` is then what it reaches.
    fn walk(self, root: *FunctionDecl) {
        self._enter(root)
    }

    /// The sum of the root walked first.
    fn hits(self) -> *[ReachHit] {
        return &self._sums[0].hits
    }

    /// Walks `f`'s body into a sum of its own; the sum's index.
    priv fn _enter(self, f: *FunctionDecl) -> usize {
        var slot = self._sums.size()
        self._sums.push(ReachSum())
        self._stack.push(f)
        self._cur.push(slot)
        if f->body_block != &null {
            self.dyn()->dispatch_stmt(f->body_block)
        }

        if f->body_expr != &null {
            self.dyn()->dispatch_expr(f->body_expr)
        }

        self._cur.pop()
        self._stack.pop()
        self._slot[(f as usize) as u64] = (slot as u32)
        return slot
    }

    /// Adds one entry to the sum of the function being walked. The root
    /// keeps one per place; any other function one per kind and wording,
    /// which is all its callers read.
    priv fn _add(self,
                 kind:       ReachKind,
                 at:         SourceRange,
                 leaf:       SourceRange,
                 const what: string,
                 const name: string,
                 callee:     *FunctionDecl? = null) {
        if self._cur.size() == 0 {
            return
        }

        var root = self._cur.size() == 1
        var *sum = &self._sums[self._cur[self._cur.size() - 1]]
        for *h in sum->hits {
            if h->kind == kind && h->what == what && h->callee == callee && (!root || h->at == at) {
                return
            }
        }

        var nh = ReachHit()
        nh.kind   = kind
        nh.at     = at
        nh.leaf   = leaf
        nh.what   = what.copy()
        nh.name   = name.copy()
        nh.callee = callee
        sum->hits.push(nh)
    }

    priv fn _hit(self, kind: ReachKind, at: SourceRange, const what: string, const name: string) {
        self._add(kind, at, at, what, name)
    }

    /// The call at `at` reaches everything sum `slot` holds.
    priv fn _merge(self, slot: usize, at: SourceRange) {
        var n = self._sums[slot].hits.size()
        for var i: usize = 0; i < n; ++i {
            var *h = &self._sums[slot].hits[i]
            self._add(h->kind, at, h->leaf, h->what, h->name, h->callee)
        }
    }

    /// A callee nothing can be read of. Said only of a call the user wrote:
    /// the library's own foreign calls are the library's to answer for.
    priv fn _opaque(self, at: SourceRange, const what: string) {
        if self._stack.size() == 0 {
            return
        }

        var *top = self._stack[self._stack.size() - 1]
        if is_library_tu(tu_of(top->semantic_dc)) {
            return
        }

        self._hit(ReachKind::Opaque, at, what, "")
    }

    /// `t`'s canonical type with its top-level qualifiers off.
    priv fn _canon(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        return canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )
    }

    /// `f` is declared in the builtin library.
    priv fn _builtin(self, f: *FunctionDecl) -> bool {
        return !is_null_addr(self.sc->g) && self.sc->g->is_builtin_fid(self.tu.fid_of(f))
    }

    /// A call of `f`, named `nm`, asks an allocator for memory: one of the
    /// Allocator members that hand out or grow a block, on any type (a
    /// static function, or the interface's own requirement), or one of the
    /// program allocator's C symbols. `free` gives memory back and is none.
    /// A member is one by its name and parameter count, as an allocator is
    /// one by its members (`@create(in: A)` and `@global_allocator(A)`
    /// ask for no interface), so a static `resize(n)` of some other type
    /// is not taken for one.
    priv fn _allocates(self, f: *FunctionDecl, const nm: string) -> bool {
        var member = false
        var symbol = false
        for var i: u8 = 0; i < (GlobalAllocFn::COUNT as u8); ++i {
            var k = i as GlobalAllocFn
            if k == GlobalAllocFn::Free {
                continue
            }

            member = member
                || (nm == AllocNames::global_alloc_member(k)
                    && f->params.size() == AllocNames::global_alloc_arity(k))

            symbol = symbol || nm == LowerTargets::global_alloc_symbol(k)
        }

        if symbol {
            return true
        }

        if !member || f->is_method() || f->semantic_dc == &null {
            return false
        }

        var *owner? = unwrap!(f->semantic_dc)->owner_decl()
        return isa_and_present<ClassDecl>(owner)
            || isa_and_present<StructDecl>(owner)
            || isa_and_present<UnionDecl>(owner)
            || isa_and_present<InterfaceDecl>(owner)
            || isa_and_present<ExtensionDecl>(owner)
    }

    /// A call at `at` selected `f_in`: what it is by itself, else its body.
    priv fn _edge(self, f_in: *FunctionDecl, at: SourceRange) {
        // An instance is read through the function it was made from, and
        // a declaration through its definition.
        var src: *FunctionDecl = f_in
        var *pat? = dyn_cast_if_present<FunctionDecl>(decl_pattern(f_in))
        if pat != &null {
            src = unwrap!(pat)
        }

        var *home? = panic_home(src)
        if home == &null {
            return
        }

        var *h = unwrap!(home)
        if h->is_eval() {
            return
        }

        var nm   = self.tu.decl_name(h)
        var call = "calls '" + nm + "'"
        if self._allocates(h, nm) {
            self._hit(ReachKind::Alloc, at, call, nm)
            return
        }

        if self._builtin(h) {
            if nm == AllocNames::oom_retry() || nm == AllocNames::oom() {
                self._hit(ReachKind::Oom, at, "", nm)
                return
            }

            if nm == CrashNames::crash() || nm == CrashNames::crash_abort() {
                self._hit(ReachKind::Crash, at, "", nm)
                return
            }

            if nm == CrashNames::signal() {
                self._hit(ReachKind::Signal, at, "", nm)
                return
            }
        }

        for var i: usize = 0; i < self._stack.size(); ++i {
            if self._stack[i] == h {
                self._add(ReachKind::Cycle, at, at, call, nm, h)
                return
            }
        }

        var done = self._slot.find((h as usize) as u64)
        if done != self._slot.end() {
            self._merge(done->second as usize, at)
            return
        }

        var body = h->has_body()
            && (h->body_block != &null || h->body_expr != &null)
            && !decl_is_imported(h)
        if !body {
            if decl_is_requirement(h) {
                self._opaque(at, "calls the interface requirement '" + nm + "'")
            } else {
                self._opaque(at, call)
            }

            return
        }

        // The body read is the one named; an override may be what runs.
        if h->abi == AbiKind::Virtual || h->abi == AbiKind::Override {
            self._opaque(at, "calls the virtual function '" + nm + "'")
        }

        self._merge(self._enter(h), at)
    }

    priv fn _op(self, d: *Decl?, at: SourceRange) {
        if isa_and_present<FunctionDecl>(d) {
            self._edge(cast<FunctionDecl>(unwrap!(d)), at)
        }
    }

    /// ## nested declarations are their own bodies

    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        return n
    }

    fn traverse_class_decl(self, n: *ClassDecl) -> *ClassDecl {
        return n
    }

    fn traverse_struct_decl(self, n: *StructDecl) -> *StructDecl {
        return n
    }

    fn traverse_enum_decl(self, n: *EnumDecl) -> *EnumDecl {
        return n
    }

    fn traverse_union_decl(self, n: *UnionDecl) -> *UnionDecl {
        return n
    }

    fn traverse_interface_decl(self, n: *InterfaceDecl) -> *InterfaceDecl {
        return n
    }

    fn traverse_extension_decl(self, n: *ExtensionDecl) -> *ExtensionDecl {
        return n
    }

    /// ## calls

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        if n->is_poisoned() {
            return true
        }

        var *f? = panic_callee_fn(n)
        if f != &null {
            self._edge(f, n->range)
            return true
        }

        // Through a value: a binding of function type, or an expression of
        // one. Anything else calls nothing (a record built with no
        // constructor of its own).
        var *d? = callee_decl(n)
        if d != &null {
            if isa<ParamDecl>(d) || isa<VariableDecl>(d) || isa<FieldDecl>(d) {
                self._opaque(n->range, "calls a function value")
            }

            return true
        }

        var *ce? = self.tu.strip_parens(n->callee)
        if ce != &null && isa_and_present<FunctionPointerType>(self._canon(ce->type_)) {
            self._opaque(n->range, "calls a function value")
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        self._op(n->resolved_op, n->range)
        return true
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        self._op(n->resolved_op, n->range)
        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        self._op(n->resolved_op, n->range)
        return true
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        self._op(n->resolved_op, n->range)
        return true
    }

    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        self._op(n->resolved_op, n->range)
        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        var at = if (n->iterable != &null) => (unwrap!(n->iterable)->range) else => n->range
        self._op(n->iter_op, at)
        return true
    }

    /// ## forms that allocate or crash without a call to show for it

    fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        if n->is_format() {
            self._hit(ReachKind::Alloc, n->range, "builds an f-string", "")
        }

        return true
    }

    /// A list literal that fills a fixed array is storage in place; any
    /// other is a vector, which allocates.
    fn visit_list_literal_expr(self, n: *ListLiteralExpr) -> bool {
        if n->type_ != &null && !isa_and_present<FixedArrayType>(self._canon(n->type_)) {
            self._hit(ReachKind::Alloc, n->range, "builds a list", "")
        }

        return true
    }

    fn visit_set_literal_expr(self, n: *SetLiteralExpr) -> bool {
        self._hit(ReachKind::Alloc, n->range, "builds a set", "")
        return true
    }

    fn visit_map_literal_expr(self, n: *MapLiteralExpr) -> bool {
        self._hit(ReachKind::Alloc, n->range, "builds a map", "")
        return true
    }

    fn visit_cxx_new_expr(self, n: *CxxNewExpr) -> bool {
        self._hit(
            ReachKind::Alloc,
            n->range,
            "uses '" + LangAttrs::cxx_new_form() + "'",
            "",
        )

        return true
    }

    fn visit_unwrap_expr(self, n: *UnwrapExpr) -> bool {
        self._hit(ReachKind::Crash, n->range, "uses 'unwrap!'", "")
        return true
    }

    fn visit_runtime_assert_stmt(self, n: *RuntimeAssertStmt) -> bool {
        self._hit(ReachKind::Crash, n->range, "has an 'assert'", "")
        return true
    }
}

pub class HandlerCheck derives RecursiveASTVisitor<HandlerCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    /// The file's handlers, and its entry point when it defines one.
    priv var _handlers:        [*FunctionDecl]
    priv var _entry:           *FunctionDecl?  = null
    priv var _entry_rank_seen: i32             = 0

    fn HandlerCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Typed)
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null || self.sc->in_library() {
            return
        }

        self.run(tu)
        for var i: usize = 0; i < self._handlers.size(); ++i {
            self._check_handler(self._handlers[i])
        }

        var *o = &self.sc->opts
        if self._entry != &null && o->no_os && o->whole_program {
            self._check_entry(unwrap!(self._entry))
        }

        if o->own_entry && o->whole_program {
            for var i: usize = 0; i < self._handlers.size(); ++i {
                if AttrFacts::handler_of(self._handlers[i]) == HandlerKind::Signal {
                    self._never_runs(self._handlers[i])
                }
            }
        }
    }

    /// How far a free function `nm` is the program's entry: 3 the --entry of
    /// an image with its own (SemaOptions::entry), 2 main, 1 efi_main on UEFI,
    /// 0 neither. The highest one in the file is the entry that is checked.
    priv fn _entry_rank(self, nm: string) -> i32 {
        var *o = &self.sc->opts
        if o->own_entry && nm == o->entry {
            return 3
        }

        if nm == entry_point_name() {
            return 2
        }

        if o->uefi && nm == uefi_entry_name() {
            return 1
        }

        return 0
    }

    /// Fault vectors come from the os layer's start code, which an --entry
    /// of the program's own skips. A program that installs them itself
    /// silences this with `@no_warn(SC001W)`.
    priv fn _never_runs(self, f: *FunctionDecl) {
        var b = self.sc->diag->report(
            DiagID::SC001W,
            f->name.range.start,
            "this " + LangAttrs::quoted(
                LangAttrs::handler_spelling(HandlerKind::Signal),
            ) + " never runs: the image enters at its own --entry, which installs no fault vectors",
        )

        b.first(f->name.range)
        b.emit()
    }

    /// Collects; a body is walked from its handler or the entry point.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) || n->is_poisoned() || !n->has_body() {
            return false
        }

        if AttrFacts::handler_of(n) != HandlerKind::COUNT {
            self._handlers.push(n)
        } else if decl_is_free_fn(n) {
            var rank = self._entry_rank(self._tu.decl_name(n))
            if rank > self._entry_rank_seen {
                self._entry_rank_seen = rank
                self._entry           = n
            }
        }

        return false
    }

    /// " (it <what>)" for a hit that has wording of its own, else "".
    priv fn _how(self, h: *ReachHit) -> string {
        if h->what.is_empty() {
            return ""
        }

        return " (it " + h->what + ")"
    }

    /// SC391E for `h`, which handler `f` of kind `k` reached.
    priv fn _broken(self, f: *FunctionDecl, k: HandlerKind, h: *ReachHit, const msg: string) {
        var b = self.sc->diag->report(DiagID::SC391E, h->at.start, msg.copy())
        b.first(h->at)
        if h->leaf == h->at || h->what.is_empty() {
            b.note(
                DiagCode(DiagID::SC391N),
                f->name.range.start,
                "the " + LangAttrs::quoted(
                    LangAttrs::handler_spelling(k),
                ) + " function is declared here",
            )->child_first(f->name.range)
        } else {
            b.note(
                DiagCode(DiagID::SC391N),
                h->leaf.start,
                "the call above reaches a function that " + h->what + " here",
            )->child_first(h->leaf)
        }

        b.emit()
    }

    priv fn _check_handler(self, f: *FunctionDecl) {
        var k   = AttrFacts::handler_of(f)
        var an  = LangAttrs::quoted(LangAttrs::handler_spelling(k))
        var nm  = self._tu.decl_name(f)
        var who = "'" + nm + "' is the program's " + an + " and "
        var w   = ReachWalk(self.sc)
        w.walk(f)
        // One report per place and rule: a call that reaches three
        // allocations allocates. 1 recursion, 2 allocation, 3 not readable.
        var said_at:   [SourceRange]
        var said_rule: [u8]
        for *h in *w.hits() {
            var rule: u8 = 0
            var msg      = ""
            if h->kind == ReachKind::Cycle {
                var whom = if (h->name == nm) => ("calls itself")
                           else => ("reaches '" + h->name + "', which calls itself")
                rule = 1
                msg  = who.copy() + whom + ": a handler must not recurse"
            } else if h->kind == ReachKind::Alloc || h->kind == ReachKind::Oom {
                rule = 2
                msg = who.copy() + "allocates" + self._how(h) + ": a handler must not allocate"
            } else if h->kind == ReachKind::Crash && k == HandlerKind::Crash {
                // A failure of the handler's own kind runs it again.
                rule = 1
                msg = who.copy() + "can crash" + self._how(
                    h,
                ) + ", which runs it again: a handler must not recurse"
            } else if h->kind == ReachKind::Signal && k == HandlerKind::Signal {
                rule = 1
                msg = who.copy() + "raises a signal" + self._how(
                    h,
                ) + ", which runs it again: a handler must not recurse"
            } else if h->kind == ReachKind::Opaque {
                rule = 3
                msg = who.copy() + h->what + ", which the compiler cannot see into: it must neither allocate nor come back to the handler"
            }

            var said = rule == 0
            for var i: usize = 0; i < said_at.size(); ++i {
                said = said || said_rule[i] == rule && said_at[i] == h->at
            }

            if said {
                continue
            }

            said_at.push(h->at)
            said_rule.push(rule)
            if rule != 3 {
                self._broken(f, k, h, msg)
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC391W,
                h->at.start,
                msg.copy(),
            )

            b.first(h->at)
            if !(h->leaf == h->at) {
                b.note(h->leaf.start, "the call is here")->child_first(h->leaf)
            }

            b.emit()
        }
    }

    /// Where a stub goes: in front of `f`, attributes included.
    priv fn _before(self, f: *FunctionDecl) -> SourceLocation {
        var at = f->range.start
        for var i: usize = 0; i < f->annotations.size(); ++i {
            var *e = f->annotations.get(i)
            if !is_null_addr(e) && e->range.is_valid() && !(at <= e->range.start) {
                at = e->range.start
            }
        }

        return at
    }

    /// What the program reaches from its entry point `f`, against the
    /// handlers it defines. Called only for a target with no operating
    /// system, in a run that sees the whole program.
    priv fn _check_entry(self, f: *FunctionDecl) {
        var *o = &self.sc->opts
        var w  = ReachWalk(self.sc)
        w.walk(f)
        // The handlers the driver found in the program, and this file's
        // own: a run that scanned no file (a language server, a part built
        // without the macro) still has those.
        var have        = o->handlers_set
        var oom_returns = false
        for var i: usize = 0; i < self._handlers.size(); ++i {
            var hk = AttrFacts::handler_of(self._handlers[i])
            have |= (1 as u8) << (hk as u8)
            oom_returns = oom_returns || (hk == HandlerKind::Oom && !self._handlers[i]->is_noreturn)
        }

        for var i: u8 = 0; i < (HandlerKind::COUNT as u8); ++i {
            if (have & ((1 as u8) << i)) != 0 {
                continue
            }

            var k    = i as HandlerKind
            var want = ReachKind::Oom
            var can  = "run out of memory"
            var does = "runs out of memory"
            if k == HandlerKind::Crash {
                want = ReachKind::Crash
                can  = "crash"
                does = "crashes"
            } else if k == HandlerKind::Signal {
                want = ReachKind::Signal
                can  = "end itself by a signal"
                does = "ends itself by a signal"
            }

            // An out-of-memory handler that returns false goes on to the
            // default, which crashes: the allocation is a crash too. Only
            // for a handler read here; one in another file is not known to
            // return.
            var hit: *ReachHit? = null
            for *h in *w.hits() {
                var fits = h->kind == want
                    || (k == HandlerKind::Crash && oom_returns && h->kind == ReachKind::Oom)

                if fits && hit == &null {
                    hit = h
                }
            }

            // With nothing else to end the program a crash handler is
            // required whether or not a crash is reachable: the walk does not
            // see every crash (a fault, a callee with no body to read).
            var always = k == HandlerKind::Crash && !o->runtime_ends
            if hit == &null && !always {
                continue
            }

            var an = LangAttrs::quoted(LangAttrs::handler_spelling(k))
            if hit == &null {
                var b = self.sc->diag->report(
                    DiagID::SC392E,
                    f->name.range.start,
                    "a program on this target must define a function marked " + an + ": nothing else ends it when it crashes",
                )

                b.first(f->name.range)
                b.insert(
                    self._before(f),
                    LangAttrs::handler_stub(k),
                    "add a function marked " + an,
                )

                b.emit()
                continue
            }

            var from = "the program can " + can + " from here"
            if hit->kind != want {
                from += ": an allocation fails, " + LangAttrs::quoted(
                    LangAttrs::handler_spelling(HandlerKind::Oom),
                ) + " returns false, and the default out-of-memory path crashes"
            } else if !hit->what.is_empty() {
                from += ": it " + hit->what
            }

            if o->runtime_ends {
                var b = self.sc->diag->report(
                    DiagID::SC392W,
                    f->name.range.start,
                    "the program defines no " + an + ": when it " + does + ", the target's default handler runs",
                )

                b.first(f->name.range)
                b.note(DiagCode(DiagID::SC392N), hit->at.start, from.copy())->child_first(
                    hit->at,
                )

                b.emit()
                continue
            }

            var b = self.sc->diag->report(
                DiagID::SC392E,
                f->name.range.start,
                "the program can " + can + ", and this target has nothing to handle it: define a function marked " + an,
            )

            b.first(f->name.range)
            b.note(DiagCode(DiagID::SC392N), hit->at.start, from.copy())->child_first(
                hit->at,
            )

            b.insert(
                self._before(f),
                LangAttrs::handler_stub(k),
                "add a function marked " + an,
            )

            b.emit()
        }
    }
}
