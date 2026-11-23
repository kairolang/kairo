/// --- The Kairo Project ---- Scripts/VectorMigrate/vector_migrate.k --- ///
///
///   Collects what a conversion of the toolchain's `cxx::std::vector` uses
///   to Kairo vectors (`[T]`) or LLVM vectors needs to know.
///
///   The walker is a separate program over the compiler's own modules, not
///   a compiler pass. It runs the compiler's front end to Sema on one entry
///   file with the flags a build passes (`kairo <entry.k> <flags>`), walks
///   every checked file under the roots it is given, and prints one fact
///   per line, tab-separated. It decides nothing: build.py beside this file
///   merges the facts of every tool's run, groups the declarations into
///   flow classes, picks each class's target and writes the edits.
///
///   A declaration whose type mentions `cxx::std::vector` is a NODE, keyed
///   by `<file>:<byte offset>` of its declaration (`#ret` appended for a
///   function's return). Every value of such a type has an ORIGIN: the node
///   it is read from, a fresh construction, a C++ function, or nothing the
///   walk can name. The facts:
///
///     N  a node: kind, name, parameter mode, written type;
///     S  a place the type is spelled (a written type, or a construction
///        `cxx::std::vector<T>()`), as byte offsets, for its node;
///     E  two nodes whose values flow into each other (initialisation,
///        assignment, argument to parameter, return, element store);
///     P  a pin on a node: `keep` (C++ takes or gives the value), `llvm`
///        (an LLVM view of it is taken), `manual` (a use the walk does not
///        model);
///     M  a member call on a node's value: method, receiver, name and
///        argument offsets;
///     X  a subscript whose index is not `usize`;
///     B  a `for *x in v` binder, and whether `v` is const there;
///     Y  a place read by value where C++ copies the vector today;
///     C  a place of a copyable Kairo record read by value; O, H  which
///        record owns a node and which holds another by value: a record
///        that gains a `[T]` field stops being copyable;
///     Q  a function or a name the walk cannot tie to its uses: a member
///        reached through a receiver the front end resolves per instance,
///        a function used as a value, an operator, a virtual method; every
///        node of that function, or of that name, is pinned `manual`;
///     G  the function a parameter node belongs to;
///     U  a vector-typed expression or spelling no node accounts for;
///     W  a call of one of the library's deprecated std-named forwarders on
///        a Kairo vector (`push_back` on a `[T]`): what a conversion left
///        behind;
///     F  a file walked, with where an `ffi` import can be added;
///     UNCHECKED  a file whose Sema stopped before its checks (no walk);
///     DIAG  an error the front end reported.
///
///   The walk is default-deny: an expression whose type mentions the vector
///   and that no modelled parent accounts for pins its node `manual`.
///
///   usage: vector_migrate <entry.k> <kairo flags...>
///     VECTOR_MIGRATE_ROOTS  ':'-separated path prefixes of the files to
///                           walk (default: every file of the graph).
///   Exit 2 when the front end did not run.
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
ffi "c++" import "Native/Log.hh"
ffi "c++" import "llvm/Support/TargetSelect.h"
ffi "c++" import "cstdlib"
ffi "c++" import "cstring"

import AST::Context::ASTContext::ASTContext
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_is_ctor,
    decl_is_imported,
    decl_is_requirement,
    decl_name,
    place_has_const_root,
}
import AST::ExprFacts::strip_parens
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    QualifiedType,
    RecordType,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations::{
    AbiKind,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    ImportDecl,
    ParamDecl,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    IfExpr,
    ImplicitBoundaryCastExpr,
    NamedArgExpr,
    ParenExpr,
    SubscriptExpr,
    UnaryOperatorExpr,
    UnsafeExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
}
import AST::Node::Statements::{
    BindingShorthand,
    ExpressionStmt,
    RangedForStmt,
    ReturnStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    FixedArrayType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TupleType,
    VectorType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Driver::CompilerInstance::CompilerInstance
import Driver::Runtime::init_runtime
import Driver::TUStage::TUStage
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::ClassLifecycle::{
    cannot_copy,
    moves_on_pass,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Support::FileIO::Path::Path
import Token::TokenKind::TokenKind
import Tooling::ParseAPI::{
    ParseOptions,
    parse_file,
}
import Tooling::SemaObserver::SemaObserver
import std::c_char
import std::io

/// # Types

/// The canonical node of `t`: its own, or the one its last segment
/// resolved to; `t` when it has neither.
fn canon(t: unsafe *Type) -> unsafe *Type {
    if t == &null {
        return t
    }

    if t->canonical != &null {
        return t->canonical
    }

    var unsafe *ct = dyn_cast<ChainType>(t)
    if ct != &null && ct->segments.size() > 0 {
        var unsafe *r = ct->segments.get(ct->segments.size() - 1)->resolved_type
        if r != &null && r->canonical != &null {
            return r->canonical
        }

        if r != &null {
            return r
        }
    }

    return t
}

/// `t` through qualifiers and C++ references, and through pointers when
/// `ptrs`.
fn peel(t: unsafe *Type, ptrs: bool) -> unsafe *Type {
    var unsafe *x    = canon(t)
    var        guard = 0
    while x != &null && guard < 32 {
        ++guard
        var unsafe *qt = dyn_cast<QualifiedType>(x)
        if qt != &null {
            x = canon(qt->inner)
            continue
        }

        var unsafe *lr = dyn_cast<CXXLValueRefType>(x)
        if lr != &null {
            x = canon(lr->referee)
            continue
        }

        var unsafe *rr = dyn_cast<CXXRValueRefType>(x)
        if rr != &null {
            x = canon(rr->referee)
            continue
        }

        if ptrs {
            var unsafe *pt = dyn_cast<PointerType>(x)
            if pt != &null {
                x = canon(pt->pointee)
                continue
            }
        }

        return x
    }

    return x
}

/// The record `t` is, or null.
fn record_of(t: unsafe *Type, ptrs: bool) -> unsafe *RecordType {
    var unsafe *x = peel(t, ptrs)
    if x == &null {
        return &null
    }

    return dyn_cast<RecordType>(x)
}

fn is_std_vector(rt: unsafe *RecordType) -> bool {
    return rt != &null
        && rt->decl != &null
        && decl_is_imported(rt->decl)
        && decl_name(rt->decl) == "vector"
}

/// The `std::vector` `t` is, by value or (with `ptrs`) behind pointers;
/// null for any other type.
fn vector_of(t: unsafe *Type, ptrs: bool) -> unsafe *RecordType {
    var unsafe *rt = record_of(t, ptrs)
    if is_std_vector(rt) {
        return rt
    }

    return &null
}

/// True when `t` holds a `std::vector` by value, behind a pointer, or as
/// an argument of another type.
fn mentions(t: unsafe *Type, depth: u32) -> bool {
    if t == &null || depth > 16 {
        return false
    }

    var unsafe *x = peel(t, true)
    if x == &null {
        return false
    }

    var unsafe *rt = dyn_cast<RecordType>(x)
    if rt != &null {
        if is_std_vector(rt) {
            return true
        }

        for var i: usize = 0; i < rt->args.size(); ++i {
            if mentions(*rt->args.get(i), depth + 1) {
                return true
            }
        }

        return false
    }

    var unsafe *nt = dyn_cast<NullableType>(x)
    if nt != &null {
        return mentions(nt->inner, depth + 1)
    }

    var unsafe *tt = dyn_cast<TupleType>(x)
    if tt != &null {
        for var i: usize = 0; i < tt->elements.size(); ++i {
            if mentions(*tt->elements.get(i), depth + 1) {
                return true
            }
        }

        return false
    }

    var unsafe *fa = dyn_cast<FixedArrayType>(x)
    if fa != &null {
        return mentions(fa->element, depth + 1)
    }

    var unsafe *vt = dyn_cast<VectorType>(x)
    if vt != &null {
        return mentions(vt->element, depth + 1)
    }

    var unsafe *st = dyn_cast<SetType>(x)
    if st != &null {
        return mentions(st->element, depth + 1)
    }

    var unsafe *mt = dyn_cast<MapType>(x)
    if mt != &null {
        return mentions(mt->key, depth + 1) || mentions(mt->value, depth + 1)
    }

    return false
}

/// The LLVM types that view storage they do not own. A vector of one, or
/// of a pair or optional holding one, is only valid under the LLVM API it
/// is built for.
fn is_view_name(const n: string) -> bool {
    return n == "StringRef"
        || n == "ArrayRef"
        || n == "MutableArrayRef"
        || n == "Twine"
        || n == "StringLiteral"
}

/// The parameter types through which an LLVM API reads a vector.
fn is_range_name(const n: string) -> bool {
    return n == "ArrayRef"
        || n == "MutableArrayRef"
        || n == "SmallVectorImpl"
        || n == "iterator_range"
}

fn holds_view(t: unsafe *Type, depth: u32) -> bool {
    if t == &null || depth > 16 {
        return false
    }

    var unsafe *rt = record_of(t, false)
    if rt == &null || rt->decl == &null {
        return false
    }

    if decl_is_imported(rt->decl) && is_view_name(decl_name(rt->decl)) {
        return true
    }

    for var i: usize = 0; i < rt->args.size(); ++i {
        if holds_view(*rt->args.get(i), depth + 1) {
            return true
        }
    }

    return false
}

/// `u` for a `usize` value or an integer literal (which takes the type
/// its context asks for), `i` for any other builtin, `o` otherwise.
fn index_class(e: unsafe *Expr) -> string {
    if e == &null {
        return "o"
    }

    var unsafe *x = strip_parens(e)
    if x != &null && isa<IntegerLiteralExpr>(x) {
        return "u"
    }

    var unsafe *t = peel(e->type_, false)
    if t == &null {
        return "o"
    }

    var unsafe *bt = dyn_cast<BuiltinType>(t)
    if bt == &null {
        return "o"
    }

    if bt->builtin == BuiltinKind::USize {
        return "u"
    }

    return "i"
}

/// # Locations

fn off(ctx: unsafe *ASTContext, loc: SourceLocation) -> usize {
    return ctx->sm->get_offset(loc)
}

/// `<file>\t<byte offset>\t<line>\t<column>` of `loc`.
fn loc_row(ctx: unsafe *ASTContext, loc: SourceLocation) -> string {
    var f  = ctx->sm->get_filename(loc)
    var lc = ctx->sm->get_line_col(loc)
    return f"{f}\t{ctx->sm->get_offset(loc)}\t{lc.line}\t{lc.column}"
}

/// True when `d` is C++'s: imported from a header, or a declaration the
/// front end made for one (an instance of a C++ template), whose range is
/// in a file that is not Kairo source.
fn is_foreign(ctx: unsafe *ASTContext, d: unsafe *Decl) -> bool {
    if d == &null {
        return false
    }

    if decl_is_imported(d) {
        return true
    }

    return d->range.is_valid() && !ctx->sm->get_filename(d->range.start).ends_with(".k")
}

/// The key a declaration is known by in every run: its file and the byte
/// offset it starts at. "" for a declaration with no source range.
fn key_of(ctx: unsafe *ASTContext, d: unsafe *Decl) -> string {
    if d == &null || !d->range.is_valid() {
        return ""
    }

    return f"{ctx->sm->get_filename(d->range.start)}:{ctx->sm->get_offset(d->range.start)}"
}

/// `s` on one line: a fact is a line, and its fields are split on tabs.
fn one_line(const s: string) -> string {
    var out: string = ""
    for var i: usize = 0; i < s.size(); ++i {
        var c = s.data()[i]
        if c == ('\t' as u8) || c == ('\n' as u8) || c == ('\r' as u8) {
            out.push(' ' as u8)
        } else {
            out.push(c)
        }
    }

    return out
}

fn id_of(e: unsafe *Expr) -> u64 {
    return e as usize as u64
}

/// # Origins

const O_NONE:    u8 = 0 ///< not a vector value.
const O_NODE:    u8 = 1 ///< read from a node; `key` names it.
const O_FRESH:   u8 = 2 ///< a construction `cxx::std::vector<T>(..)`; `call` is it.
const O_CXX:     u8 = 3 ///< a C++ function or object gave it; `key` is its name.
const O_UNKNOWN: u8 = 4 ///< nothing the walk can name.

class Origin {
    pub var kind: u8               = 0
    pub var key:  string           = ""
    pub var call: unsafe *CallExpr = &null

    fn Origin(self) = default
}

fn origin(kind: u8, const key: string) -> Origin {
    var o = Origin()
    o.kind = kind
    o.key  = key.copy()
    return o
}

/// `e` without the wrappers that do not change which object it names:
/// parentheses, `unsafe`, a named argument's label, a boundary cast, a
/// mode marker. `&` and `*` stay: they decide whether a read is by value.
fn strip_wrap(e: unsafe *Expr) -> unsafe *Expr {
    var unsafe *x    = e
    var        guard = 0
    while x != &null && guard < 64 {
        ++guard
        x = strip_parens(x)
        if x == &null {
            return x
        }

        var unsafe *u = dyn_cast<UnsafeExpr>(x)
        if u != &null {
            x = u->operand
            continue
        }

        var unsafe *bc = dyn_cast<ImplicitBoundaryCastExpr>(x)
        if bc != &null {
            x = bc->original
            continue
        }

        var unsafe *na = dyn_cast<NamedArgExpr>(x)
        if na != &null {
            x = na->value
            continue
        }

        var unsafe *un = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null && un->is_mode_marker {
            x = un->operand
            continue
        }

        return x
    }

    return x
}

/// strip_wrap, and through `&` and `*` as well: the object itself.
fn strip_place(e: unsafe *Expr) -> unsafe *Expr {
    var unsafe *x    = e
    var        guard = 0
    while x != &null && guard < 64 {
        ++guard
        x = strip_wrap(x)
        if x == &null {
            return x
        }

        var unsafe *un = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null
            && (un->op_token.kind == TokenKind::OpAmp || un->op_token.kind == TokenKind::OpStar) {
            x = un->operand
            continue
        }

        return x
    }

    return x
}

fn is_null_literal(e: unsafe *Expr) -> bool {
    var unsafe *x = strip_place(e)
    return x != &null && isa<NullLiteralExpr>(x)
}

/// The members of `std::vector` that give a reference to an element.
fn is_element_read(const n: string) -> bool {
    return n == "back" || n == "front" || n == "at"
}

/// The members of `std::vector` that give an iterator or the storage.
fn is_storage_read(const n: string) -> bool {
    return n == "begin"
        || n == "end"
        || n == "cbegin"
        || n == "cend"
        || n == "rbegin"
        || n == "rend"
        || n == "data"
}

/// The members of `std::vector` that store their argument as an element.
fn is_element_store(const n: string) -> bool {
    return n == "push_back"
        || n == "emplace_back"
        || n == "insert"
        || n == "assign"
        || n == "resize"
}

/// The return values of a function body, without those of the closures
/// and functions nested in it.
class ReturnScan derives RecursiveASTVisitor<ReturnScan> {
    pub var values: [unsafe *Expr]

    fn ReturnScan(self) = default

    pub fn scan(self, s: unsafe *Stmt) {
        if s != &null {
            self.dyn()->dispatch_stmt(s)
        }
    }

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if n->value != &null {
            self.values.push(n->value)
        }

        return true
    }

    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        return false
    }

    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        return false
    }
}

/// # The per-file walk

class FileWalk derives RecursiveASTVisitor<FileWalk> {
    pub var sc:   unsafe *SemaContext = &null
    pub var wctx: unsafe *ASTContext  = &null
    pub var file: string              = ""
    pub var rows: [string]
    /// Where an `ffi` import can be added (the end of the last one), and
    /// the headers the file imports.
    pub var ffi_end:     usize  = 0
    pub var ffi_headers: string = ""
    /// The expressions a modelled parent has accounted for, the ones that
    /// are a statement of their own, and the written vector types a node
    /// has claimed (each as its address).
    var seen:    {u64}
    var stmts:   {u64}
    var claimed: {u64}
    /// The expressions that are a call's callee, and the names already
    /// reported unresolved.
    var callees: {u64}
    var asked:   {string}

    fn FileWalk(self, sc: unsafe *SemaContext) {
        self.sc   = sc
        self.wctx = sc->ctx
        self.file = sc->ctx->sm->get_filename(sc->ctx->fid)
    }

    /// True when `loc` is in the file being walked. A node of a macro's
    /// expansion carries the macro's locations: its offsets are not this
    /// file's text, so nothing is rewritten there.
    priv fn here(self, loc: SourceLocation) -> bool {
        return self.wctx->sm->get_filename(loc) == self.file
    }

    /// The file's `ffi` imports: where one can be added, and their headers.
    pub fn scan_imports(self, tu: unsafe *TranslationUnit) {
        for var i: usize = 0; i < tu->imports.size(); ++i {
            var unsafe *d = *tu->imports.at(i)
            if d == &null || !isa<ImportDecl>(d) {
                continue
            }

            var unsafe *im = cast<ImportDecl>(d)
            if !im->header.range.is_valid()
                || !im->range.is_valid()
                || !self.here(im->range.start) {
                continue
            }

            var end = off(self.wctx, im->range.end)
            if end > self.ffi_end {
                self.ffi_end = end
            }

            self.ffi_headers += one_line(
                self.wctx->sm->get_text(im->header.range),
            ) + ","
        }
    }

    priv fn account(self, e: unsafe *Expr) {
        if e != &null {
            self.seen.insert(id_of(e))
        }
    }

    priv fn pin(self,
                const key:  string,
                const kind: string,
                at:         SourceLocation,
                const why:  string) {
        if key.size() == 0 {
            return
        }

        self.rows.push(
            f"P\t{key}\t{kind}\t{loc_row(self.wctx, at)}\t{one_line(why)}",
        )
    }

    /// `a` and `b` flow into each other; `at` is the expression that says so.
    priv fn edge(self, const a: string, const b: string, at: SourceRange, const why: string) {
        if a.size() == 0 || b.size() == 0 || a == b {
            return
        }

        self.rows.push(
            f"E\t{a}\t{b}\t{loc_row(self.wctx, at.start)}\t{why}\t{off(self.wctx, at.start)}\t{off(self.wctx, at.end)}",
        )
    }

    /// Every node named `name`, or of the function `key`, is pinned: the
    /// walk cannot tie it to all of its uses.
    priv fn ask_name(self, const name: string, at: SourceLocation, const why: string) {
        if name.size() == 0 || self.asked.contains(name) {
            return
        }

        self.asked.insert(name.copy())
        self.rows.push(f"Q\tname\t{name}\t{loc_row(self.wctx, at)}\t{why}")
    }

    priv fn ask_fn(self, d: unsafe *Decl, at: SourceLocation, const why: string) {
        var k = key_of(self.wctx, d)
        if k.size() == 0 || is_foreign(self.wctx, d) {
            return
        }

        self.rows.push(f"Q\tfn\t{k}\t{loc_row(self.wctx, at)}\t{why}")
    }

    /// The node an element's address is taken of by `e` (`&v[i]`,
    /// `&v.back()`), or no node.
    priv fn element_address(self, e: unsafe *Expr) -> Origin {
        var unsafe *x = strip_wrap(e)
        if x == &null {
            return origin(O_NONE, "")
        }

        var unsafe *un = dyn_cast<UnaryOperatorExpr>(x)
        if un == &null || un->op_token.kind != TokenKind::OpAmp {
            return origin(O_NONE, "")
        }

        var unsafe *el = strip_wrap(un->operand)
        if el == &null {
            return origin(O_NONE, "")
        }

        var unsafe *sub = dyn_cast<SubscriptExpr>(el)
        if sub != &null && sub->base != &null && vector_of(sub->base->type_, false) != &null {
            return self.origin_of(sub->base)
        }

        var unsafe *c = dyn_cast<CallExpr>(el)
        if c != &null && self.is_place(el) {
            return self.call_origin(c)
        }

        return origin(O_NONE, "")
    }

    /// `e` is kept (bound, assigned or returned): the address of an
    /// element kept past a growth of its vector is dangling.
    priv fn keeps(self, e: unsafe *Expr) {
        if e == &null {
            return
        }

        var o = self.element_address(e)
        if o.kind == O_NODE {
            self.pin(
                o.key,
                "manual",
                e->range.start,
                "the address of an element is kept (a growth of the vector invalidates it)",
            )
        }
    }

    /// ## Origins

    priv fn decl_origin(self, d: unsafe *Decl) -> Origin {
        if d == &null {
            return origin(O_UNKNOWN, "")
        }

        var        t:  unsafe *Type = &null
        var unsafe *vd              = dyn_cast<VariableDecl>(d)
        if vd != &null {
            t = vd->type_
        }

        var unsafe *pd = dyn_cast<ParamDecl>(d)
        if pd != &null {
            t = pd->type_
        }

        var unsafe *fd = dyn_cast<FieldDecl>(d)
        if fd != &null {
            t = fd->type_
        }

        if vd == &null && pd == &null && fd == &null {
            return origin(O_NONE, "")
        }

        if !mentions(t, 0) {
            return origin(O_NONE, "")
        }

        if is_foreign(self.wctx, d) {
            return origin(O_CXX, decl_name(d))
        }

        var k = key_of(self.wctx, d)
        if k.size() == 0 {
            return origin(O_UNKNOWN, "")
        }

        return origin(O_NODE, k)
    }

    /// The origin of `ch`'s base and its first `n` steps: the last field
    /// or variable on the path whose type mentions the vector.
    priv fn chain_origin(self, ch: unsafe *ChainExpr, n: usize) -> Origin {
        var o = origin(O_NONE, "")
        if ch->base != &null {
            o = self.origin_of(ch->base)
        }

        for var i: usize = 0; i < n; ++i {
            var unsafe *st = ch->steps.get(i)
            if !mentions(st->resolved_type, 0) {
                o = origin(O_NONE, "")
                continue
            }

            var unsafe *d = st->resolved_decl
            if d == &null {
                // A tuple element or an operator step: still inside the
                // value the path has reached.
                continue
            }

            if isa<FieldDecl>(d) || isa<VariableDecl>(d) {
                // A member of a C++ aggregate held in a node (`p.first`)
                // is part of that node's value.
                if is_foreign(self.wctx, d) && o.kind == O_NODE {
                    continue
                }

                o = self.decl_origin(d)
            }
        }

        return o
    }

    /// True when `c` constructs a `std::vector`: `cxx::std::vector<T>(..)`.
    priv fn is_vector_ctor(self, c: unsafe *CallExpr) -> bool {
        if vector_of(c->type_, false) == &null {
            return false
        }

        var unsafe *callee = strip_parens(c->callee)
        if callee == &null {
            return false
        }

        var unsafe *ch = dyn_cast<ChainExpr>(callee)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var unsafe *last = ch->steps.get(ch->steps.size() - 1)
        return last->name != &null
            && last->access_kind == ChainExpr::AccessKind::ColonColon
            && last->name->ctx->get_spelling(last->name->name) == "vector"
    }

    /// The receiver type of a member call `a.f(..)` / `a->f(..)`, or null
    /// when `ch` is not one.
    priv fn receiver_type(self, ch: unsafe *ChainExpr) -> unsafe *Type {
        var n = ch->steps.size()
        if n == 0 {
            return &null
        }

        var unsafe *last = ch->steps.get(n - 1)
        if last->name == &null
            || (last->access_kind != ChainExpr::AccessKind::Dot
                && last->access_kind != ChainExpr::AccessKind::Arrow) {
            return &null
        }

        if n == 1 {
            if ch->base == &null {
                return &null
            }

            return ch->base->type_
        }

        return ch->steps.get(n - 2)->resolved_type
    }

    priv fn call_origin(self, c: unsafe *CallExpr) -> Origin {
        if self.is_vector_ctor(c) {
            var o = origin(O_FRESH, "")
            o.call = c
            return o
        }

        var unsafe *callee = strip_parens(c->callee)
        if callee == &null {
            return origin(O_UNKNOWN, "")
        }

        var unsafe *ch = dyn_cast<ChainExpr>(callee)
        if ch != &null && vector_of(self.receiver_type(ch), true) != &null {
            var        n  = ch->steps.size()
            var unsafe *l = ch->steps.get(n - 1)
            if is_element_read(l->name->ctx->get_spelling(l->name->name)) {
                return self.chain_origin(ch, n - 1)
            }

            return origin(O_UNKNOWN, "")
        }

        var unsafe *d = self.callee_of(c)
        if d == &null {
            return origin(O_UNKNOWN, "")
        }

        var unsafe *fd = dyn_cast<FunctionDecl>(d)
        if fd == &null {
            return origin(O_UNKNOWN, "")
        }

        if is_foreign(self.wctx, d) {
            // `cxx::std::move(v)` is `v` itself, handed on.
            if decl_name(d) == "move" && c->args.size() == 1 {
                return self.origin_of(*c->args.get(0))
            }

            return origin(O_CXX, decl_name(d))
        }

        if fd->return_type != &null && mentions(fd->return_type, 0) {
            var k = key_of(self.wctx, d)
            if k.size() > 0 {
                return origin(O_NODE, k + "#ret")
            }
        }

        return origin(O_UNKNOWN, "")
    }

    /// The declaration `c` calls: a construction's constructor, or what
    /// its callee names.
    priv fn callee_of(self, c: unsafe *CallExpr) -> unsafe *Decl {
        if c->ctor_decl != &null {
            return c->ctor_decl
        }

        if c->functor_op != &null {
            return c->functor_op
        }

        var unsafe *callee = strip_parens(c->callee)
        if callee == &null {
            return &null
        }

        var unsafe *ni = dyn_cast<NamedIdentExpr>(callee)
        if ni != &null {
            return ni->resolved_decl
        }

        var unsafe *ch = dyn_cast<ChainExpr>(callee)
        if ch != &null && ch->steps.size() > 0 {
            return ch->steps.get(ch->steps.size() - 1)->resolved_decl
        }

        return &null
    }

    priv fn origin_of(self, e: unsafe *Expr) -> Origin {
        var unsafe *x = strip_place(e)
        if x == &null {
            return origin(O_NONE, "")
        }

        var unsafe *ni = dyn_cast<NamedIdentExpr>(x)
        if ni != &null {
            return self.decl_origin(ni->resolved_decl)
        }

        var unsafe *ch = dyn_cast<ChainExpr>(x)
        if ch != &null {
            return self.chain_origin(ch, ch->steps.size())
        }

        var unsafe *sub = dyn_cast<SubscriptExpr>(x)
        if sub != &null {
            return self.origin_of(sub->base)
        }

        var unsafe *c = dyn_cast<CallExpr>(x)
        if c != &null {
            return self.call_origin(c)
        }

        return origin(O_UNKNOWN, "")
    }

    /// ## Spellings

    /// Records each place `t`, a written type, spells the vector, for the
    /// node `key`. `inside` names the generic type the spelling is an
    /// argument of, when it is one: a vector there is not converted.
    priv fn scan_type(self, t: unsafe *Type, const key: string, const inside: string) {
        if t == &null || !t->range.is_valid() {
            return
        }

        var unsafe *ct = dyn_cast<ChainType>(t)
        if ct != &null {
            var n = ct->segments.size()
            if n == 0 {
                return
            }

            var unsafe *last        = ct->segments.get(n - 1)
            var        name: string = ""
            if last->name != &null {
                name = last->name->ctx->get_spelling(last->name->name)
            }

            if name == "vector" && vector_of(t, false) != &null && last->generic_args.size() == 1 {
                var unsafe *arg = last->generic_args.get(0)
                self.claimed.insert(t as usize as u64)
                if arg->ty == &null || !arg->ty->range.is_valid() {
                    self.pin(
                        key,
                        "manual",
                        t->range.start,
                        "a vector type whose element has no source range",
                    )

                    return
                }

                if inside.size() > 0 {
                    self.pin(
                        key,
                        "manual",
                        t->range.start,
                        f"the vector is an argument of {inside}",
                    )
                }

                self.rows.push(
                    f"S\t{key}\ttype\t{self.wctx->sm->get_filename(t->range.start)}\t{off(self.wctx, t->range.start)}\t{off(self.wctx, arg->ty->range.start)}\t{off(self.wctx, arg->ty->range.end)}\t{off(self.wctx, t->range.end)}\t0",
                )

                self.scan_type(arg->ty, key, "")
                return
            }

            if !mentions(t, 0) {
                return
            }

            // An alias of a vector type converts with the alias.
            var found = false
            if last->resolved_decl != &null && isa<TypeAliasDecl>(last->resolved_decl) {
                found = true
                if is_foreign(self.wctx, last->resolved_decl) {
                    self.pin(
                        key,
                        "keep",
                        t->range.start,
                        f"the type is the C++ alias {name}",
                    )
                } else {
                    self.edge(
                        key,
                        key_of(self.wctx, last->resolved_decl),
                        t->range,
                        "alias",
                    )
                }
            }

            for var i: usize = 0; i < n; ++i {
                var unsafe *seg = ct->segments.get(i)
                for var j: usize = 0; j < seg->generic_args.size(); ++j {
                    var unsafe *ga = seg->generic_args.get(j)
                    if ga->ty != &null && mentions(ga->ty, 0) {
                        found = true
                        self.scan_type(ga->ty, key, name)
                    }
                }
            }

            if !found {
                self.pin(
                    key,
                    "manual",
                    t->range.start,
                    f"the vector is reached through the type {name}",
                )
            }

            return
        }

        var unsafe *pt = dyn_cast<PointerType>(t)
        if pt != &null {
            self.scan_type(pt->pointee, key, inside)
            return
        }

        var unsafe *nt = dyn_cast<NullableType>(t)
        if nt != &null {
            self.scan_type(nt->inner, key, inside)
            return
        }

        var unsafe *vt = dyn_cast<VectorType>(t)
        if vt != &null {
            self.scan_type(vt->element, key, inside)
            return
        }

        var unsafe *st = dyn_cast<SetType>(t)
        if st != &null {
            self.scan_type(st->element, key, inside)
            return
        }

        var unsafe *mt = dyn_cast<MapType>(t)
        if mt != &null {
            self.scan_type(mt->key, key, inside)
            self.scan_type(mt->value, key, inside)
            return
        }

        var unsafe *tt = dyn_cast<TupleType>(t)
        if tt != &null {
            for var i: usize = 0; i < tt->elements.size(); ++i {
                self.scan_type(*tt->elements.get(i), key, inside)
            }

            return
        }

        var unsafe *fa = dyn_cast<FixedArrayType>(t)
        if fa != &null {
            self.scan_type(fa->element, key, inside)
            return
        }

        var unsafe *lr = dyn_cast<CXXLValueRefType>(t)
        if lr != &null {
            self.scan_type(lr->referee, key, inside)
            return
        }

        var unsafe *rr = dyn_cast<CXXRValueRefType>(t)
        if rr != &null {
            self.scan_type(rr->referee, key, inside)
            return
        }

        if mentions(t, 0) {
            self.pin(
                key,
                "manual",
                t->range.start,
                "the vector is written inside a type the walk does not model",
            )
        }
    }

    /// True when a value of `t` can be neither copied nor moved: an
    /// atomic, a mutex, a record whose transfer constructors are deleted,
    /// or a C++ type that holds one by value. A Kairo vector moves its
    /// elements when it grows; a `std::vector` of such an element is sized
    /// once and never grows.
    priv fn fixed_element(self, t: unsafe *Type, depth: u32) -> bool {
        var unsafe *rt = record_of(t, false)
        if rt == &null || rt->decl == &null || depth > 8 {
            return false
        }

        if rt->is_dependent() || rt->is_instantiation_dependent() {
            return false
        }

        if cannot_copy(self.sc, t) && !moves_on_pass(self.sc, t) {
            return true
        }

        if !decl_is_imported(rt->decl) {
            return false
        }

        var n = decl_name(rt->decl)
        if n == "atomic" || n == "atomic_flag" || n == "mutex" || n == "shared_mutex" {
            return true
        }

        for var i: usize = 0; i < rt->args.size(); ++i {
            if self.fixed_element(*rt->args.get(i), depth + 1) {
                return true
            }
        }

        return false
    }

    /// A node: `d`'s row, and the spellings of its written type `t`.
    priv fn node(self,
                 const key:  string,
                 const kind: string,
                 const name: string,
                 const mode: string,
                 at:         SourceLocation,
                 t:          unsafe *Type) {
        var written        = t != &null && t->range.is_valid()
        var text:   string = ""
        if written {
            text = one_line(self.wctx->sm->get_text(t->range))
        }

        var flags: string = ""
        if vector_of(t, false) == &null && vector_of(t, true) != &null {
            flags += "ptr,"
        }

        var unsafe *rt = vector_of(t, true)
        if rt != &null && rt->args.size() > 0 && holds_view(*rt->args.get(0), 0) {
            flags += "view,"
        }

        if rt != &null && rt->args.size() > 0 && self.fixed_element(*rt->args.get(0), 0) {
            flags += "fixed,"
        }

        var unsafe *p = peel(t, true)
        if p != &null && (p->is_dependent() || p->is_instantiation_dependent()) {
            flags += "dep,"
        }

        var w = 0
        if written {
            w = 1
        }

        self.rows.push(
            f"N\t{key}\t{kind}\t{name}\t{loc_row(self.wctx, at)}\t{mode}\t{w}\t{flags}\t{text}",
        )

        if written {
            self.scan_type(t, key, "")
        }
    }

    /// The construction `c`, spelled for the node `key`. `name_end` is the
    /// end of the declared name when `c` is the whole initialiser of a
    /// variable with no written type (`var v = cxx::std::vector<T>()`), 0
    /// otherwise.
    priv fn ctor_site(self, const key: string, c: unsafe *CallExpr, name_end: usize) {
        var unsafe *ch   = cast<ChainExpr>(strip_parens(c->callee))
        var unsafe *last = ch->steps.get(ch->steps.size() - 1)
        if c->args.size() != 0 {
            self.pin(
                key,
                "manual",
                c->range.start,
                "a vector constructed with arguments",
            )

            return
        }

        if last->generic_args.size() != 1
            || last->generic_args.get(0)->ty == &null
            || !last->generic_args.get(0)->ty->range.is_valid() {
            self.pin(
                key,
                "manual",
                c->range.start,
                "a vector constructed without a written element type",
            )

            return
        }

        if !self.here(c->range.start) {
            self.pin(
                key,
                "manual",
                c->range.start,
                "a vector constructed inside a macro expansion",
            )

            return
        }

        var unsafe *arg = last->generic_args.get(0)->ty
        self.rows.push(
            f"S\t{key}\tctor\t{self.wctx->sm->get_filename(c->range.start)}\t{off(self.wctx, ch->range.start)}\t{off(self.wctx, arg->range.start)}\t{off(self.wctx, arg->range.end)}\t{off(self.wctx, c->range.end)}\t{name_end}",
        )

        self.scan_type(arg, key, "")
    }

    /// ## Reads by value

    /// True when `x` (already through strip_wrap) names storage: a read of
    /// it by value copies.
    priv fn is_place(self, x: unsafe *Expr) -> bool {
        if x == &null {
            return false
        }

        if isa<NamedIdentExpr>(x) || isa<SubscriptExpr>(x) {
            return true
        }

        var unsafe *un = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null {
            return un->op_token.kind == TokenKind::OpStar
        }

        var unsafe *ch = dyn_cast<ChainExpr>(x)
        if ch != &null {
            if ch->steps.size() == 0 {
                return false
            }

            var unsafe *d = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            return d != &null && (isa<FieldDecl>(d) || isa<VariableDecl>(d))
        }

        var unsafe *c = dyn_cast<CallExpr>(x)
        if c != &null {
            var unsafe *callee = strip_parens(c->callee)
            if callee == &null {
                return false
            }

            var unsafe *cc = dyn_cast<ChainExpr>(callee)
            if cc != &null && vector_of(self.receiver_type(cc), true) != &null {
                var unsafe *l = cc->steps.get(cc->steps.size() - 1)
                return is_element_read(
                    l->name->ctx->get_spelling(l->name->name),
                )
            }
        }

        return false
    }

    /// True when `x` is a local or a by-value parameter: returning it moves
    /// it, whatever its type.
    priv fn is_local(self, x: unsafe *Expr) -> bool {
        var unsafe *ni = dyn_cast<NamedIdentExpr>(x)
        if ni == &null || ni->resolved_decl == &null {
            return false
        }

        var unsafe *pd = dyn_cast<ParamDecl>(ni->resolved_decl)
        if pd != &null {
            return pd->mode != ParamMode::Inout
        }

        var unsafe *vd = dyn_cast<VariableDecl>(ni->resolved_decl)
        return vd != &null && !vd->is_static() && vd->pointer_depth == 0
    }

    /// A read of `e` by value. Where C++ copies a vector today (`Y`), a
    /// Kairo vector needs `.copy()`; where a copyable Kairo record is
    /// copied (`C`), the record must stay copyable.
    priv fn by_value(self, const key: string, e: unsafe *Expr) {
        var unsafe *x = strip_wrap(e)
        if x == &null || x->type_ == &null || !self.is_place(x) {
            return
        }

        var unsafe *t = peel(x->type_, false)
        if t == &null {
            return
        }

        var unsafe *rt = dyn_cast<RecordType>(t)
        if rt == &null || rt->decl == &null {
            return
        }

        if t->is_dependent() || t->is_instantiation_dependent() {
            if is_std_vector(rt) {
                self.pin(
                    key,
                    "manual",
                    x->range.start,
                    "a vector of a generic element read by value",
                )
            }

            return
        }

        if moves_on_pass(self.sc, t) {
            return
        }

        if is_std_vector(rt) && key.size() > 0 && !self.here(x->range.start) {
            self.pin(
                key,
                "manual",
                x->range.start,
                "a vector read by value inside a macro expansion",
            )
        } else if is_std_vector(rt) && key.size() > 0 {
            var paren = 0
            if isa<UnaryOperatorExpr>(x) {
                paren = 1
            }

            self.rows.push(
                f"Y\t{key}\t{loc_row(self.wctx, x->range.start)}\t{off(self.wctx, x->range.start)}\t{off(self.wctx, x->range.end)}\t{paren}",
            )
        }

        // The record copied, or the record a copied vector holds.
        var unsafe *r = rt
        if is_std_vector(rt) && rt->args.size() > 0 {
            r = record_of(*rt->args.get(0), false)
        }

        if r != &null && r->decl != &null && !decl_is_imported(r->decl) {
            var rk = key_of(self.wctx, r->decl)
            if rk.size() > 0 {
                self.rows.push(f"C\t{rk}\t{loc_row(self.wctx, x->range.start)}")
            }
        }
    }

    /// A `C` row for each Kairo record `t` holds by value as an argument
    /// (the `Row` of a `[Row]`, of a `{u32: [Row]}`).
    priv fn copied_records(self, t: unsafe *Type, at: SourceLocation, depth: u32) {
        var unsafe *rt = record_of(t, depth == 0)
        if rt == &null || rt->decl == &null || depth > 8 {
            return
        }

        for var i: usize = 0; i < rt->args.size(); ++i {
            var unsafe *a = record_of(*rt->args.get(i), false)
            if a == &null || a->decl == &null {
                continue
            }

            if a->args.size() > 0 {
                self.copied_records(*rt->args.get(i), at, depth + 1)
            } else if !decl_is_imported(a->decl) {
                var rk = key_of(self.wctx, a->decl)
                if rk.size() > 0 {
                    self.rows.push(f"C\t{rk}\t{loc_row(self.wctx, at)}")
                }
            }
        }
    }

    /// ## Flows

    /// `e` flows into the node `dst` ("" when what takes it is no node).
    /// `by_value`: the destination takes the value, not a borrow of it.
    /// `name_end`: see ctor_site.
    priv fn sink(self,
                 const dst:  string,
                 e:          unsafe *Expr,
                 by_value:   bool,
                 const what: string,
                 name_end:   usize) {
        if e == &null {
            return
        }

        self.account(e)
        var unsafe *x = strip_wrap(e)
        if x == &null {
            return
        }

        self.account(x)

        // `&null` gives a pointer to no vector: nothing flows.
        if is_null_literal(x) {
            return
        }

        var unsafe *ie = dyn_cast<IfExpr>(x)
        if ie != &null {
            self.sink(dst, ie->then_expr, by_value, what, 0)
            for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                self.sink(dst, ie->else_ifs.get(i)->body, by_value, what, 0)
            }

            self.sink(dst, ie->else_expr, by_value, what, 0)
            return
        }

        var o = self.origin_of(x)
        if o.kind == O_NODE {
            if dst.size() == 0 {
                self.pin(
                    o.key,
                    "manual",
                    x->range.start,
                    f"the value is {what}, which the walk cannot follow",
                )

                return
            }

            self.edge(dst, o.key, x->range, what)
            if by_value {
                self.by_value(o.key, x)
            }

            return
        }

        if dst.size() == 0 {
            return
        }

        if o.kind == O_FRESH {
            self.ctor_site(dst, o.call, name_end)
        } else if o.kind == O_NONE {
            self.pin(
                dst,
                "manual",
                x->range.start,
                f"takes a value that is no vector the walk can see ({what})",
            )
        } else if o.kind == O_CXX {
            self.pin(
                dst,
                "keep",
                x->range.start,
                f"takes the value of C++ '{o.key}' ({what})",
            )
        } else if o.kind == O_UNKNOWN {
            self.pin(
                dst,
                "manual",
                x->range.start,
                f"takes a value the walk cannot follow ({what})",
            )
        }
    }

    /// ## The hooks

    /// Every expression: one whose type mentions the vector and that no
    /// modelled parent accounted for is a use the walk does not understand.
    fn visit_expr(self, n: *Expr) -> bool {
        var unsafe *e = unsafe (n as unsafe *Expr)
        if e->type_ == &null
            || !mentions(e->type_, 0)
            || self.seen.contains(id_of(e))
            || isa<NullLiteralExpr>(e) {
            return true
        }

        var o = self.origin_of(e)
        if o.kind == O_NODE {
            self.pin(
                o.key,
                "manual",
                e->range.start,
                "a use the walk does not model",
            )
        } else if o.kind != O_NONE && vector_of(e->type_, true) != &null {
            self.rows.push(
                f"U\t{loc_row(self.wctx, e->range.start)}\texpression",
            )
        }

        return true
    }

    /// A member read through a receiver the front end resolves per
    /// instance (`self.dyn()->sc->same_types`) names no declaration here,
    /// and a function named without being called can be called from
    /// anywhere.
    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var unsafe *ch = unsafe (n as unsafe *ChainExpr)
        for var i: usize = 0; i < ch->steps.size(); ++i {
            var unsafe *st = ch->steps.get(i)
            if st->name == &null
                || (st->access_kind != ChainExpr::AccessKind::Dot
                    && st->access_kind != ChainExpr::AccessKind::Arrow) {
                continue
            }

            if st->resolved_decl == &null {
                self.ask_name(
                    st->name->ctx->get_spelling(st->name->name),
                    st->range.start,
                    "a member of this name is used through a receiver the front end resolves per instance",
                )
            }
        }

        if ch->steps.size() > 0 && !self.callees.contains(id_of(unsafe (ch as unsafe *Expr))) {
            var unsafe *d = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            if d != &null && isa<FunctionDecl>(d) {
                self.ask_fn(
                    d,
                    ch->range.start,
                    "the function is used as a value",
                )
            }
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        var unsafe *e = unsafe (n as unsafe *Expr)
        if n->resolved_decl != &null
            && isa<FunctionDecl>(n->resolved_decl)
            && !self.callees.contains(id_of(e)) {
            self.ask_fn(
                n->resolved_decl,
                n->range.start,
                "the function is used as a value",
            )
        }

        return true
    }

    /// A closure is called through a value: its parameters are tied to no
    /// argument.
    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        for var i: usize = 0; i < n->params.size(); ++i {
            var unsafe *p = *n->params.get(i)
            if p->type_ != &null && mentions(p->type_, 0) {
                self.pin(
                    key_of(self.wctx, unsafe (p as unsafe *Decl)),
                    "manual",
                    p->range.start,
                    "a closure's parameter: the calls of a closure are not followed",
                )
            }
        }

        return true
    }

    fn visit_paren_expr(self, n: *ParenExpr) -> bool {
        self.account(n->inner)
        return true
    }

    fn visit_unsafe_expr(self, n: *UnsafeExpr) -> bool {
        self.account(n->operand)
        return true
    }

    fn visit_named_arg_expr(self, n: *NamedArgExpr) -> bool {
        self.account(n->value)
        return true
    }

    fn visit_implicit_boundary_cast_expr(self, n: *ImplicitBoundaryCastExpr) -> bool {
        self.account(n->original)
        return true
    }

    /// `&v` and `*p` name the object their operand names: whoever takes
    /// the result accounts for it.
    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        if n->is_mode_marker
            || n->op_token.kind == TokenKind::OpAmp
            || n->op_token.kind == TokenKind::OpStar {
            self.account(n->operand)
        }

        return true
    }

    /// `p == &null` reads the pointer, not the vector.
    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        if n->op_token.kind != TokenKind::OpEqualEqual
            && n->op_token.kind != TokenKind::OpExclaimEqual {
            return true
        }

        if is_null_literal(n->lhs) || is_null_literal(n->rhs) {
            self.account(n->lhs)
            self.account(n->rhs)
        }

        return true
    }

    fn visit_expression_stmt(self, n: *ExpressionStmt) -> bool {
        if n->expr != &null {
            self.account(n->expr)
            self.stmts.insert(id_of(n->expr))
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n->op_token.kind != TokenKind::OpEqual || n->lhs == &null || n->rhs == &null {
            return true
        }

        self.keeps(n->rhs)
        if !mentions(n->lhs->type_, 0) {
            self.by_value("", n->rhs)
            return true
        }

        self.account(n->lhs)
        var o = self.origin_of(n->lhs)
        if o.kind == O_NODE {
            self.sink(o.key, n->rhs, true, "assigned", 0)
        } else {
            self.sink(
                "",
                n->rhs,
                true,
                "assigned to storage that is no node",
                0,
            )
        }

        return true
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        if n->base == &null || vector_of(n->base->type_, false) == &null {
            return true
        }

        self.account(n->base)
        var o = self.origin_of(n->base)
        if o.kind == O_NODE && n->index != &null && !self.here(n->index->range.start) {
            self.pin(
                o.key,
                "manual",
                n->base->range.start,
                "a subscript inside a macro expansion",
            )
        } else if o.kind == O_NODE && n->index != &null && index_class(n->index) != "u" {
            var        simple = 0
            var unsafe *ix    = strip_parens(n->index)
            if ix != &null && (isa<NamedIdentExpr>(ix) || isa<ChainExpr>(ix) || isa<CallExpr>(ix)) {
                simple = 1
            }

            self.rows.push(
                f"X\t{o.key}\t{loc_row(self.wctx, n->index->range.start)}\t{off(self.wctx, n->index->range.start)}\t{off(self.wctx, n->index->range.end)}\t{simple}\t{index_class(n->index)}",
            )
        }

        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        if n->iterable == &null || !mentions(n->iterable->type_, 0) {
            return true
        }

        self.account(n->iterable)
        var o = self.origin_of(n->iterable)

        // A `*x` binder over a const vector: C++ hands out a pointer to
        // const without a word, a Kairo vector wants `const *x`.
        if o.kind == O_NODE && vector_of(n->iterable->type_, false) != &null {
            var is_const = 0
            if place_has_const_root(strip_wrap(n->iterable)) {
                is_const = 1
            }

            for var i: usize = 0; i < n->bindings.size(); ++i {
                var unsafe *b = n->bindings.get(i)
                if !b->shorthand.has(BindingShorthand::Pointer) || (b->is_explicit && b->is_const) {
                    continue
                }

                if !self.here(b->range.start) {
                    self.pin(
                        o.key,
                        "manual",
                        n->iterable->range.start,
                        "a loop inside a macro expansion",
                    )

                    continue
                }

                self.rows.push(
                    f"B\t{o.key}\t{loc_row(self.wctx, b->range.start)}\t{off(self.wctx, b->range.start)}\t{is_const}",
                )
            }
        }

        // A binder over a vector of vectors is a node of its own, in the
        // iterable's class.
        for var i: usize = 0; i < n->bindings.size(); ++i {
            var unsafe *vd = n->bindings.get(i)->decl
            if vd == &null || !mentions(vd->type_, 0) {
                continue
            }

            var k = key_of(self.wctx, unsafe (vd as unsafe *Decl))
            if k.size() == 0 {
                continue
            }

            self.node(
                k,
                "local",
                decl_name(unsafe (vd as unsafe *Decl), self.wctx),
                "-",
                vd->range.start,
                vd->type_,
            )

            if o.kind == O_NODE {
                self.edge(k, o.key, n->iterable->range, "loop binder")
            } else {
                self.pin(
                    k,
                    "manual",
                    n->iterable->range.start,
                    "a binder over a value the walk cannot follow",
                )
            }
        }

        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        var unsafe *d = unsafe (n as unsafe *Decl)
        self.keeps(n->init)
        if n->type_ == &null || !mentions(n->type_, 0) {
            if n->init != &null && n->pointer_depth == 0 {
                self.by_value("", n->init)
            }

            return true
        }

        var k = key_of(self.wctx, d)
        if k.size() == 0 {
            return true
        }

        var kind: string = "local"
        if n->is_static() {
            kind = "global"
        }

        self.node(
            k,
            kind,
            decl_name(d, self.wctx),
            "-",
            n->name.range.start,
            n->type_,
        )

        if n->init != &null {
            var name_end: usize = 0
            if !n->type_->range.is_valid() && n->pointer_depth == 0 && n->name.range.is_valid() {
                name_end = off(self.wctx, n->name.range.end)
            }

            self.sink(
                k,
                n->init,
                n->pointer_depth == 0,
                "initialised",
                name_end,
            )
        }

        return true
    }

    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        var unsafe *d          = unsafe (n as unsafe *Decl)
        var        own: string = ""
        if n->lexical_dc != &null {
            own = key_of(self.wctx, n->lexical_dc->owner_decl())
        }

        // What the owner holds by value: a record, or a vector of one.
        var unsafe *rt = record_of(n->type_, false)
        if rt != &null && own.size() > 0 {
            var unsafe *r = rt
            if is_std_vector(rt) && rt->args.size() > 0 {
                r = record_of(*rt->args.get(0), false)
            }

            if r != &null && r->decl != &null && !decl_is_imported(r->decl) {
                var rk = key_of(self.wctx, r->decl)
                if rk.size() > 0 {
                    self.rows.push(f"H\t{own}\t{rk}")
                }
            }
        }

        if n->type_ == &null || !mentions(n->type_, 0) {
            return true
        }

        var k = key_of(self.wctx, d)
        if k.size() == 0 {
            return true
        }

        self.node(k, "field", decl_name(d), "-", n->name.range.start, n->type_)
        if own.size() > 0 {
            self.rows.push(f"O\t{k}\t{own}")
        }

        if n->init != &null {
            self.sink(k, n->init, true, "initialised", 0)
        }

        return true
    }

    fn visit_param_decl(self, n: *ParamDecl) -> bool {
        if n->is_self || n->type_ == &null || !mentions(n->type_, 0) {
            return true
        }

        var unsafe *d = unsafe (n as unsafe *Decl)
        var        k  = key_of(self.wctx, d)
        if k.size() == 0 {
            return true
        }

        var mode: string = "value"
        if n->mode == ParamMode::Inout {
            mode = "inout"
        } else if n->mode == ParamMode::Move {
            mode = "move"
        } else if n->is_const {
            mode = "const"
        }

        self.node(
            k,
            "param",
            decl_name(d, self.wctx),
            mode,
            n->name.range.start,
            n->type_,
        )

        if n->default_val != &null {
            self.sink(k, n->default_val, true, "defaulted", 0)
        }

        return true
    }

    fn visit_type_alias_decl(self, n: *TypeAliasDecl) -> bool {
        if n->aliased == &null || !mentions(n->aliased, 0) {
            return true
        }

        var unsafe *d = unsafe (n as unsafe *Decl)
        var        k  = key_of(self.wctx, d)
        if k.size() > 0 {
            self.node(
                k,
                "alias",
                decl_name(d),
                "-",
                n->name.range.start,
                n->aliased,
            )
        }

        return true
    }

    /// A function: its return node, and what each `return` gives it.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        var unsafe *d = unsafe (n as unsafe *Decl)
        var        k  = key_of(self.wctx, d)
        if k.size() == 0 || n->is_implicit {
            return true
        }

        var ret: string = ""
        if n->return_type != &null && mentions(n->return_type, 0) {
            ret = f"{k}#ret"
            self.node(
                ret,
                "return",
                decl_name(d),
                "-",
                n->name.range.start,
                n->return_type,
            )
        }

        var vectors = ret.size() > 0
        for var i: usize = 0; i < n->params.size(); ++i {
            var unsafe *p = *n->params.get(i)
            if p->is_self || p->type_ == &null || !mentions(p->type_, 0) {
                continue
            }

            vectors = true
            self.rows.push(
                f"G\t{key_of(self.wctx, unsafe (p as unsafe *Decl))}\t{k}\t{decl_name(d)}",
            )
        }

        // A call of an operator, or one dispatched at run time, does not
        // name the function it reaches.
        if vectors && n->is_operator {
            self.ask_fn(d, n->range.start, "the function is an operator")
        }

        // `@create T(args)` and every other forwarding construction reach
        // a constructor through a generic function's parameters.
        if vectors && decl_is_ctor(unsafe (n as unsafe *FunctionDecl), self.wctx) {
            self.ask_fn(
                d,
                n->range.start,
                "a constructor is also reached through @create and other forwarding, which the walk does not follow",
            )
        }

        if vectors
            && (n->abi == AbiKind::Virtual
                || n->abi == AbiKind::Override
                || n->overrides_virtual
                || n->overrides_cxx
                || n->body_kind == FnBodyKind::Virtual
                || decl_is_requirement(d)) {
            self.ask_name(
                decl_name(d),
                n->range.start,
                "a function of this name is virtual or an interface's requirement",
            )
        }

        var rs = ReturnScan()
        if n->body_block != &null {
            rs.scan(unsafe (n->body_block as unsafe *Stmt))
        }

        if n->body_expr != &null {
            rs.values.push(n->body_expr)
        }

        for var i: usize = 0; i < rs.values.size(); ++i {
            var unsafe *v = rs.values[i]
            var unsafe *x = strip_wrap(v)
            if x == &null || (v->type_ == &null && ret.size() == 0) {
                continue
            }

            self.keeps(v)
            if !mentions(v->type_, 0) && ret.size() == 0 {
                if !self.is_local(x) {
                    self.by_value("", v)
                }

                continue
            }

            self.sink(ret, v, !self.is_local(x), "returned", 0)
        }

        return true
    }

    /// The parameter of `fd` the `i`-th argument of `c` is bound to.
    priv fn param_of(self,
                     c:  unsafe *CallExpr,
                     fd: unsafe *FunctionDecl,
                     i:  usize) -> unsafe *ParamDecl {
        if c->arg_map.size() == fd->params.size() {
            for var p: usize = 0; p < c->arg_map.size(); ++p {
                var a = *c->arg_map.get(p)
                if a < 0 {
                    continue
                }

                var unsafe *pd = *fd->params.get(p)
                if (a as usize) == i {
                    return pd
                }

                if pd->is_pack && i > (a as usize) && i < (a as usize) + (c->pack_len as usize) {
                    return pd
                }
            }

            return &null
        }

        var skip: usize = 0
        if fd->params.size() > 0 && (*fd->params.get(0))->is_self {
            skip = 1
        }

        if i + skip < fd->params.size() {
            return *fd->params.get(i + skip)
        }

        return &null
    }

    /// A member call on a vector, `recv.name(args)`: the `M` row of the
    /// node the receiver is read from, and the elements it stores.
    priv fn member_call(self, c: unsafe *CallExpr, ch: unsafe *ChainExpr) {
        var        n     = ch->steps.size()
        var unsafe *last = ch->steps.get(n - 1)
        var        name  = last->name->ctx->get_spelling(last->name->name)
        self.account(ch->base)
        var o = self.chain_origin(ch, n - 1)
        if o.kind != O_NODE {
            return
        }

        if !self.here(c->range.start) || !self.here(last->name->range.start) {
            self.pin(
                o.key,
                "manual",
                c->range.start,
                "a member call inside a macro expansion",
            )

            return
        }

        var sep: string = "."
        if last->access_kind == ChainExpr::AccessKind::Arrow {
            sep = "->"
        }

        // The receiver's text is repeated by a rewrite (`v.back()` to
        // `v[v.size() - 1]`), so it must be a path: a name and fields.
        var simple       = 1
        var rs:    usize = off(self.wctx, ch->range.start)
        var re:    usize = 0
        if ch->base != &null {
            rs = off(self.wctx, ch->base->range.start)
            re = off(self.wctx, ch->base->range.end)
            if !isa<NamedIdentExpr>(strip_parens(ch->base)) {
                simple = 0
            }
        } else {
            simple = 0
        }

        for var i: usize = 0; i + 1 < n; ++i {
            var unsafe *st = ch->steps.get(i)
            re = off(self.wctx, st->range.end)
            if st->name == &null || st->generic_args.size() > 0 {
                simple = 0
            }
        }

        var is_stmt = 0
        if self.stmts.contains(id_of(unsafe (c as unsafe *Expr))) {
            is_stmt = 1
        }

        var row = f"M\t{o.key}\t{name}\t{loc_row(self.wctx, last->name->range.start)}\t{sep}\t{rs}\t{re}\t{off(self.wctx, last->range.start)}\t{off(self.wctx, last->name->range.start)}\t{off(self.wctx, last->name->range.end)}\t{off(self.wctx, c->range.end)}\t{is_stmt}\t{simple}\t{c->args.size()}"
        for var i: usize = 0; i < c->args.size(); ++i {
            var unsafe *a = *c->args.get(i)
            row += f"\t{off(self.wctx, a->range.start)}\t{off(self.wctx, a->range.end)}\t{index_class(a)}"
        }

        self.rows.push(row)

        // What the vector holds is a vector: an element stored is a flow
        // into the node, whatever the walk can see of the argument.
        var unsafe *held = vector_of(self.receiver_type(ch), true)
        var nested = held != &null && held->args.size() > 0 && mentions(*held->args.get(0), 0)
        if is_element_store(name) {
            for var i: usize = 0; i < c->args.size(); ++i {
                var unsafe *a = *c->args.get(i)
                if a->type_ != &null && mentions(a->type_, 0) {
                    self.sink(o.key, a, true, "stored as an element", 0)
                } else if nested && index_class(a) == "o" {
                    self.sink(o.key, a, true, "stored as an element", 0)
                } else {
                    self.by_value("", a)
                }
            }
        }
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        var unsafe *c = unsafe (n as unsafe *CallExpr)
        self.account(c->callee)
        var unsafe *callee = strip_parens(c->callee)
        if callee == &null {
            return true
        }

        self.callees.insert(id_of(c->callee))
        self.callees.insert(id_of(callee))

        var unsafe *ch = dyn_cast<ChainExpr>(callee)

        // A std name on a Kairo vector (`v.push_back(x)` on a `[T]`) still
        // compiles, through the library's deprecated forwarders: a member
        // a conversion missed shows up here.
        if ch != &null && ch->steps.size() > 0 {
            var unsafe *fw = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            var unsafe *on = record_of(self.receiver_type(ch), true)
            if fw != &null
                && fw->range.is_valid()
                && on != &null
                && on->decl != &null
                && !decl_is_imported(on->decl)
                && decl_name(on->decl) == "Vector"
                && self.wctx->sm->get_filename(fw->range.start).ends_with(
                    "builtin/compat.k",
                ) {
                self.rows.push(
                    f"W\t{loc_row(self.wctx, c->range.start)}\t{decl_name(fw)}",
                )
            }
        }

        if ch != &null && vector_of(self.receiver_type(ch), true) != &null {
            self.member_call(c, ch)
            return true
        }

        if ch != &null && self.receiver_type(ch) != &null {
            var unsafe *rt = self.receiver_type(ch)

            // A member of a Kairo container that holds the vector
            // (`rows.push(v)` on a `[cxx::std::vector<T>]`): what goes in
            // and comes out is not followed.
            if mentions(rt, 0) {
                var ro = self.chain_origin(ch, ch->steps.size() - 1)
                if ro.kind == O_NODE {
                    self.pin(
                        ro.key,
                        "manual",
                        c->range.start,
                        "a member of a container that holds the vector is called",
                    )
                }
            }

            // `xs.copy()` on a Kairo container copies each element: the
            // element's record must stay copyable.
            var unsafe *ls = ch->steps.get(ch->steps.size() - 1)
            if c->args.size() == 0 && ls->name->ctx->get_spelling(ls->name->name) == "copy" {
                self.copied_records(rt, c->range.start, 0)
            }
        }

        if self.is_vector_ctor(c) {
            return true
        }

        var unsafe *d                       = self.callee_of(c)
        var        fd: unsafe *FunctionDecl = &null
        if d != &null {
            fd = dyn_cast<FunctionDecl>(d)
        }

        var cname: string = "a call the front end resolves per instance"
        if d != &null {
            cname = decl_name(d)
        }

        if d == &null {
            var unsafe *cni           = dyn_cast<NamedIdentExpr>(callee)
            var        called: string = ""
            if cni != &null {
                called = cni->ctx->get_spelling(cni->name)
            } else if ch != &null
                && ch->steps.size() > 0
                && ch->steps.get(ch->steps.size() - 1)->name != &null {
                var unsafe *ln = ch->steps.get(ch->steps.size() - 1)->name
                called = ln->ctx->get_spelling(ln->name)
            }

            self.ask_name(
                called,
                c->range.start,
                "a function of this name is called through a receiver the front end resolves per instance",
            )
        }

        var foreign = is_foreign(self.wctx, d)
        var is_move = foreign && cname == "move" && c->args.size() == 1

        // What a C++ record construction gives: `llvm::ArrayRef<T>(v)`
        // views `v`.
        var        views = false
        var unsafe *made = record_of(c->type_, false)
        if made != &null && made->decl != &null && decl_is_imported(made->decl) {
            views = is_range_name(decl_name(made->decl))
        }

        for var i: usize = 0; i < c->args.size(); ++i {
            var unsafe *a = *c->args.get(i)
            if a == &null {
                continue
            }

            var pd: unsafe *ParamDecl = &null
            if fd != &null {
                pd = self.param_of(c, fd, i)
            }

            // A parameter that is a node takes its argument as a flow even
            // when the argument's type is one the walk cannot read.
            var takes = pd == &null || (pd->mode == ParamMode::Value && !pd->is_const)
            var node = !foreign && pd != &null && pd->type_ != &null && mentions(pd->type_, 0)
            if a->type_ == &null || !mentions(a->type_, 0) {
                if node {
                    self.sink(
                        key_of(self.wctx, unsafe (pd as unsafe *Decl)),
                        a,
                        takes,
                        f"passed to '{cname}'",
                        0,
                    )
                } else if takes && a->type_ != &null {
                    self.by_value("", a)
                }

                continue
            }

            self.account(a)
            var o = self.origin_of(a)
            if is_move {
                if o.kind == O_NODE {
                    self.pin(
                        o.key,
                        "manual",
                        a->range.start,
                        "cxx::std::move of the vector (Kairo: move(v))",
                    )
                }

                continue
            }

            if foreign || fd == &null {
                if o.kind != O_NODE {
                    continue
                }

                var ranged = views
                if pd != &null {
                    var unsafe *prt = record_of(pd->type_, true)
                    if prt != &null && prt->decl != &null && is_range_name(decl_name(prt->decl)) {
                        ranged = true
                    }
                }

                if ranged {
                    self.pin(
                        o.key,
                        "llvm",
                        a->range.start,
                        f"passed to '{cname}' as an LLVM range",
                    )
                } else if fd == &null {
                    self.pin(
                        o.key,
                        "manual",
                        a->range.start,
                        f"passed to {cname}, which the walk cannot follow",
                    )
                } else {
                    self.pin(
                        o.key,
                        "keep",
                        a->range.start,
                        f"passed to C++ '{cname}'",
                    )
                }

                continue
            }

            if pd == &null || !mentions(pd->type_, 0) {
                if o.kind == O_NODE {
                    self.pin(
                        o.key,
                        "manual",
                        a->range.start,
                        f"passed to '{cname}' through a parameter that does not name the vector",
                    )
                }

                continue
            }

            self.sink(
                key_of(self.wctx, unsafe (pd as unsafe *Decl)),
                a,
                takes,
                f"passed to '{cname}'",
                0,
            )
        }

        // Iterators of a node handed to C++: `llvm::sort(v.begin(), v.end())`.
        if foreign {
            for var i: usize = 0; i < c->args.size(); ++i {
                var unsafe *a = strip_wrap(*c->args.get(i))
                if a == &null {
                    continue
                }

                var unsafe *ac = dyn_cast<CallExpr>(a)
                if ac == &null {
                    continue
                }

                var unsafe *acc = strip_parens(ac->callee)
                if acc == &null {
                    continue
                }

                var unsafe *ach = dyn_cast<ChainExpr>(acc)
                if ach == &null || vector_of(self.receiver_type(ach), true) == &null {
                    continue
                }

                var unsafe *al = ach->steps.get(ach->steps.size() - 1)
                if !is_storage_read(al->name->ctx->get_spelling(al->name->name)) {
                    continue
                }

                var o = self.chain_origin(ach, ach->steps.size() - 1)
                if o.kind == O_NODE {
                    self.pin(
                        o.key,
                        "keep",
                        a->range.start,
                        f"its iterators or storage are handed to C++ '{cname}'",
                    )
                }
            }
        }

        return true
    }

    /// A written vector type no node claimed: a cast target, a generic
    /// argument of a call.
    fn visit_chain_type(self, n: *ChainType) -> bool {
        var unsafe *t = unsafe (n as unsafe *Type)
        if !t->range.is_valid() || self.claimed.contains(t as usize as u64) {
            return true
        }

        if vector_of(t, false) != &null {
            self.rows.push(f"U\t{loc_row(self.wctx, t->range.start)}\tspelling")
        }

        return true
    }
}

/// Every file's rows.
class Collected {
    pub var mu:        kairo::std::Mutex
    pub var rows:      [string]
    pub var unchecked: [string]

    fn Collected(self) = default
}

/// Holds its state by pointer: an observer stays copyable, as its base is.
class Observer derives SemaObserver {
    pub var roots: unsafe *[string]  = &null
    pub var out:   unsafe *Collected = &null

    fn Observer(self) = default

    priv fn wanted(self, const f: string) -> bool {
        if self.roots->size() == 0 {
            return true
        }

        for *r in *self.roots {
            if f.starts_with(r->copy()) {
                return true
            }
        }

        return false
    }

    override fn on_checked(self, sc: unsafe *SemaContext) {
        if sc == &null || sc->ctx == &null || sc->ctx->sm == &null {
            return
        }

        var f = sc->ctx->sm->get_filename(sc->ctx->fid)
        if !self.wanted(f) {
            return
        }

        if (sc->phase as u8) < (SemaPhase::Checked as u8) || sc->tu == &null {
            var lock = kairo::std::LockGuard(self.out->mu)
            self.out->unchecked.push(f"{f} (phase {(sc->phase as u8) as u32})")
            return
        }

        var w = FileWalk(sc)
        w.scan_imports(sc->tu)
        w.run(sc->tu)

        var lock = kairo::std::LockGuard(self.out->mu)
        self.out->rows.push(f"F\t{f}\t{w.ffi_end}\t{w.ffi_headers}")
        for *r in w.rows {
            self.out->rows.push(r->copy())
        }
    }
}

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    kairo::Logger::init(kairo::Logger::Level::Warn)
    var unsafe *llvm_init = init_runtime(argc, argv)
    finally {
        @cxx::delete llvm_init
    }

    if argc < 2 {
        io::println("usage: vector_migrate <entry.k> <kairo flags...>")
        return 2
    }

    var col             = Collected()
    var roots: [string]
    var obs             = Observer()
    obs.roots = unsafe &roots
    obs.out   = unsafe &col
    var unsafe *env_roots = cxx::std::getenv(r"VECTOR_MIGRATE_ROOTS")
    if env_roots != &null {
        var all = string(
            unsafe ((env_roots as unsafe *const u8) as *const u8),
            cxx::std::strlen(env_roots),
        )

        var cur: string = ""
        for var i: usize = 0; i < all.size(); ++i {
            var ch = all.data()[i]
            if ch == (':' as u8) {
                if cur.size() > 0 {
                    roots.push(cur.copy())
                }

                cur = ""
            } else {
                cur.push(ch)
            }
        }

        if cur.size() > 0 {
            roots.push(cur.copy())
        }
    }

    var unsafe *ci = unsafe (@create CompilerInstance(argc, argv) as unsafe *CompilerInstance)
    finally {
        @destroy unsafe (ci as *CompilerInstance)
    }

    if !ci->args_ok() || ci->invocation()->input_files.empty() {
        io::println(
            "vector_migrate: the command line was rejected or names no entry file",
        )

        return 2
    }

    ci->invocation()->frontend.sema_observer = unsafe ((&obs) as unsafe *void)
    ci->initialize(Path::cwd())

    var opts = ParseOptions{}
    opts.stop_at       = TUStage::Sema
    opts.capture_diags = true
    var unit = parse_file(
        ci,
        Path(ci->invocation()->input_files[0].copy()),
        opts,
    )

    for *r in col.rows {
        io::println(*r)
    }

    for *f in col.unchecked {
        io::println(f"UNCHECKED\t{*f}")
    }

    for var i: usize = 0; i < unit.diags.size(); ++i {
        var *d = &unit.diags[i]
        if d->code.ends_with("E") || d->code.ends_with("F") {
            io::println(
                f"DIAG\t{d->file}:{d->line}:{d->column}: [{d->code}] {one_line(d->message)}",
            )
        }
    }

    if !unit.ok {
        io::println(
            f"vector_migrate: the front end stopped (errors={unit.errors})",
        )

        return 2
    }

    return 0
}
