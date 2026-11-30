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
///     N  a node: kind, name, parameter mode, flags, written type. The
///        flags: `ptr` (reaches the vector through a pointer), `view` (its
///        element is an LLVM view), `fixed` (its element cannot be moved),
///        `dep` (generic), `triv` (its element is trivially copied and
///        destroyed) or `own` (it is not), `unres`;
///     S  a place the type is spelled (a written type, or a construction
///        `cxx::std::vector<T>()`), as byte offsets, for its node;
///     E  two nodes whose values flow into each other (initialisation,
///        assignment, argument to parameter, return, element store); an
///        argument's row ends with its call (one more than the call's
///        offset), which two arguments of one call share;
///     P  a pin on a node: `keep` (C++ takes or gives the value), `llvm`
///        (an LLVM view of it is taken), `manual` (a use the walk does not
///        model);
///     M  a member call on a node's value: method, receiver, name and
///        argument offsets;
///     X  a subscript whose index is not `usize` (and whether it is `u32`);
///     XS a subscript whose index is a `usize` that is no literal; RF  a
///        `for` over a node's vector;
///     B  a `for *x in v` binder, and whether `v` is const there;
///     Y  a place read by value where C++ copies the vector today, and
///        whether it is the last read of a local (a move does what the
///        copy did);
///     DP the address of an element, `&v[i]`, with the index's range;
///     MV a by-value read of a place whose type moves and that is not a
///        local of its function (a field of `self`, a global, an `@inout`
///        parameter, a pointer's target), with its text: the transfer
///        empties an object other code still reads;
///     A  a local that borrows an element (`var *e = &v[i]`), where the
///        block it lives in ends, and the local's own node when the
///        element is a vector: a growth of the vector before that end
///        leaves the local dangling;
///     V  a `cxx::std::move` or `std::move` of a node's value, as byte offsets, and why
///        the source is not known to be dead after it ("" when it is);
///     T  the byte range of a node's written type;
///     R  a node that names another's vector: a local bound by `var *v`,
///        a `*x` loop binder;
///     C  a place of a copyable Kairo record read by value (its last
///        column is 1 when that is the last read of a plain local, where a
///        move does what the copy did); O, H  which
///        record owns a node and which holds another by value or derives
///        it (`element`: as the element of a vector field, on the heap):
///        a record that gains a `[T]` field stops being copyable;
///     Q  a function or a name the walk cannot tie to its uses: a member
///        reached through a receiver the front end resolves per instance,
///        a function used as a value, an operator, a virtual method; every
///        node of that function, or of that name, is pinned `manual`;
///     G  the function a parameter node belongs to;
///     U  a vector-typed expression, spelling or construction no node
///        accounts for;
///     W  a call of one of the library's deprecated std-named forwarders on
///        a Kairo vector (`push_back` on a `[T]`): what a conversion left
///        behind;
///     F  a file walked, with where an `ffi` import can be added;
///     I  an element of a node's vector written in place (`v[i] = x`,
///        `++v[i]`, `&v[i]` of storage that is not const, a member that
///        is not `const self` called on an element);
///     J  a node read inside a closure or a nested function it is declared
///        outside of;
///     K  a construction with arguments (`cxx::std::vector<T>(n, x)`), as
///        byte offsets, for its node;
///     L  a loop: its range, its kind and where its header ends;
///     Z  a function or a closure: its range, name and kind, and the
///        record it is a method of;
///     D  a Kairo record built in an arena (`plain`: no destructor ever
///        runs; `cleanup`: the arena runs it when it is torn down), in
///        memory its builder got elsewhere (`placed`: construct_at), or by
///        value; AO  a record that holds an ArenaAllocator by value;
///     NL a pointer node compared with, or given, `&null`;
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
    cast_present,
    dyn_cast,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    AbiKind,
    ClassDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    ImportDecl,
    ParamDecl,
    StructDecl,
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
    CompoundStmt,
    ExpressionStmt,
    IndexedForStmt,
    LoopStmt,
    RangedForStmt,
    ReturnStmt,
    WhileLoopStmt,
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
    LifecycleTri,
    cannot_copy,
    lifecycle_of,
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
fn index_class(e: *Expr?) -> string {
    if e == &null {
        return "o"
    }

    var *x? = strip_parens(e)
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

fn off(ctx: *ASTContext, loc: SourceLocation) -> usize {
    return ctx->sm->get_offset(loc)
}

/// `<file>\t<byte offset>\t<line>\t<column>` of `loc`.
fn loc_row(ctx: *ASTContext, loc: SourceLocation) -> string {
    var f  = ctx->sm->get_filename(loc)
    var lc = ctx->sm->get_line_col(loc)
    return f"{f}\t{ctx->sm->get_offset(loc)}\t{lc.line}\t{lc.column}"
}

/// True when `d` is C++'s: imported from a header, or a declaration the
/// front end made for one (an instance of a C++ template), whose range is
/// in a file that is not Kairo source.
fn is_foreign(ctx: *ASTContext, d: unsafe *Decl) -> bool {
    if d == &null {
        return false
    }

    if decl_is_imported(d) {
        return true
    }

    return d->range.is_valid() && !ctx->sm->get_filename(d->range.start).ends_with(".k")
}

/// True when `d` is the library's `move` (`std::move(v)`: `v` itself,
/// handed on), told from a function of that name in the walked tree by
/// the file that declares it.
fn is_builtin_move(ctx: *ASTContext, d: unsafe *Decl) -> bool {
    if d == &null || !d->range.is_valid() || decl_name(d) != "move" {
        return false
    }

    return ctx->sm->get_filename(d->range.start).ends_with(
        "/builtin/base/copy.k",
    )
}

/// The key a declaration is known by in every run: its file and the byte
/// offset it starts at. "" for a declaration with no source range.
fn key_of(ctx: *ASTContext, d: unsafe *Decl) -> string {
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

fn id_of(e: *Expr) -> u64 {
    return e as usize as u64
}

/// # Origins

const O_NONE:    u8 = 0 ///< not a vector value.
const O_NODE:    u8 = 1 ///< read from a node; `key` names it.
const O_FRESH:   u8 = 2 ///< a construction `cxx::std::vector<T>(..)`; `call` is it.
const O_CXX:     u8 = 3 ///< a C++ function or object gave it; `key` is its name.
const O_UNKNOWN: u8 = 4 ///< nothing the walk can name.

class Origin {
    pub var kind: u8         = 0
    pub var key:  string     = ""
    pub var call: *CallExpr? = &null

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
fn strip_wrap(e: *Expr?) -> *Expr? {
    var *x?   = e
    var guard = 0
    while x != &null && guard < 64 {
        ++guard
        x = strip_parens(x)
        if x == &null {
            return x
        }

        var *u? = dyn_cast<UnsafeExpr>(x)
        if u != &null {
            x = u->operand
            continue
        }

        var *bc? = dyn_cast<ImplicitBoundaryCastExpr>(x)
        if bc != &null {
            x = bc->original
            continue
        }

        var *na? = dyn_cast<NamedArgExpr>(x)
        if na != &null {
            x = na->value
            continue
        }

        var *un? = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null && un->is_mode_marker {
            x = un->operand
            continue
        }

        return x
    }

    return x
}

/// strip_wrap, and through `&` and `*` as well: the object itself.
fn strip_place(e: *Expr?) -> *Expr? {
    var *x?   = e
    var guard = 0
    while x != &null && guard < 64 {
        ++guard
        x = strip_wrap(x)
        if x == &null {
            return x
        }

        var *un? = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null
            && (un->op_token.kind == TokenKind::OpAmp || un->op_token.kind == TokenKind::OpStar) {
            x = un->operand
            continue
        }

        return x
    }

    return x
}

fn is_null_literal(e: *Expr?) -> bool {
    var *x? = strip_place(e)
    return x != &null && isa<NullLiteralExpr>(x)
}

/// `Base::m(self, a)`: a method called with its receiver written as the
/// first argument (an explicit base call), so argument i is parameter i,
/// and `self` goes by reference, not by value.
fn explicit_self(c: *CallExpr, fd: unsafe *FunctionDecl) -> bool {
    if c->args.size() == 0
        || c->args.size() != fd->params.size()
        || !(*fd->params.get(0))->is_self {
        return false
    }

    var *x? = strip_wrap(*c->args.get(0))
    if x == &null {
        return false
    }

    var *ni? = dyn_cast<NamedIdentExpr>(x)
    if ni == &null || ni->resolved_decl == &null {
        return false
    }

    var unsafe *pd = dyn_cast<ParamDecl>(ni->resolved_decl)
    return pd != &null && pd->is_self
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

/// A byte range of the file being walked.
class Span {
    pub var start: usize = 0
    pub var end:   usize = 0

    fn Span(self) = default
}

/// A read of a local or a parameter: the declaration, where, and the
/// field read through it ("" for the whole value). `key` is the
/// declaration's node and `decl_off` where it starts, for a declaration
/// that is a node of this file.
class Ref {
    pub var decl:     u64    = 0
    pub var at:       usize  = 0
    pub var line:     u32    = 0
    pub var field:    string = ""
    pub var key:      string = ""
    pub var decl_off: usize  = 0

    fn Ref(self) = default
}

/// A `cxx::std::move(src)` whose value is a node's. `root` is the local
/// or parameter `src` names or reads a field of; `why` is set when the
/// shape of `src` already rules a rewrite out.
class MoveSite {
    pub var key:      string     = ""
    pub var call:     *CallExpr? = &null
    pub var arg:      *Expr?     = &null
    pub var root:     u64        = 0
    pub var root_off: usize      = 0
    pub var field:    string     = ""
    pub var why:      string     = ""

    fn MoveSite(self) = default
}

/// A by-value read of a node's vector that names a plain local: its `Y`
/// row without the last column, where the read ends, and the local, so
/// finish() can say whether the local is read again.
class CopySite {
    pub var row:      string = ""
    pub var end:      usize  = 0
    pub var root:     u64    = 0
    pub var root_off: usize  = 0

    fn CopySite(self) = default
}

/// The return values of a function body, without those of the closures
/// and functions nested in it.
class ReturnScan derives RecursiveASTVisitor<ReturnScan> {
    pub var values: [*Expr]

    fn ReturnScan(self) = default

    pub fn scan(self, s: *Stmt?) {
        if s != &null {
            self.dyn()->dispatch_stmt(s)
        }
    }

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        var *v? = n->value
        if v != &null {
            self.values.push(v)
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
    pub var sc:   *SemaContext
    pub var wctx: *ASTContext
    pub var file: string       = ""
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
    /// The compound statements, loops and functions (closures included)
    /// entered so far. The walk enters a parent before its children, so
    /// the last span that holds an offset is the innermost.
    var blocks: [Span]
    var loops:  [Span]
    var fns:    [Span]
    /// Every read of a local or a parameter, the identifiers already
    /// recorded as the base of a path, and the moves finish() judges.
    var refs:  [Ref]
    var based: {u64}
    var moves: [MoveSite]
    /// The by-value reads of a plain local's vector, which finish() judges
    /// as it does the moves.
    var copies: [CopySite]
    /// One more than the offset of the call whose arguments are being
    /// read: what edge() writes on a "passed to" row, so that two
    /// arguments of one call can be told from two calls on one line.
    var call_at: usize = 0
    /// The `*x` binders and `var *p` locals that point into const
    /// storage. C++ hands such a pointer out as if it were to mutable
    /// storage; a Kairo vector makes it a pointer to const.
    var const_refs: {u64}
    /// The records a `D` row already says are built by value.
    var made: {string}

    fn FileWalk(self, sc: *SemaContext) {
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
    pub fn scan_imports(self, tu: *TranslationUnit) {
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

    priv fn account(self, e: *Expr?) {
        if e != &null {
            self.seen.insert(id_of(e))
        }
    }

    /// `r` as byte offsets; an empty span when it is not this file's text.
    priv fn span_of(self, r: SourceRange) -> Span {
        var s = Span()
        if r.is_valid() && self.here(r.start) {
            s.start = off(self.wctx, r.start)
            s.end   = off(self.wctx, r.end)
        }

        return s
    }

    /// The innermost of `spans` that holds `at`; an empty span when none
    /// does.
    priv fn innermost(self, const spans: [Span], at: usize) -> Span {
        var s = Span()
        var i = spans.size()
        while i > 0 {
            --i
            if spans[i].start <= at && at < spans[i].end {
                s.start = spans[i].start
                s.end   = spans[i].end
                return s
            }
        }

        return s
    }

    /// True when `e` names const storage: its root is const, or it is
    /// reached by value through a pointer recorded in const_refs (`*row`,
    /// `row->cells`, `(*row)[i]`).
    priv fn const_place(self, e: *Expr?) -> bool {
        var *x? = strip_wrap(e)
        if x != &null && place_has_const_root(x) {
            return true
        }

        x = strip_place(e)
        var guard = 0
        while x != &null && guard < 32 {
            ++guard
            var *ni? = dyn_cast<NamedIdentExpr>(x)
            if ni != &null {
                return ni->resolved_decl != &null
                    && (ni->resolved_decl as usize as u64) in self.const_refs
            }

            var *sub? = dyn_cast<SubscriptExpr>(x)
            if sub != &null {
                x = strip_place(sub->base)
                continue
            }

            var *ch? = dyn_cast<ChainExpr>(x)
            if ch == &null || ch->base == &null {
                return false
            }

            // Past the first step a pointer leads out of the const object.
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var unsafe *st = ch->steps.get(i)
                if st->resolved_decl == &null
                    || !isa<FieldDecl>(st->resolved_decl)
                    || (i > 0 && st->access_kind != ChainExpr::AccessKind::Dot) {
                    return false
                }
            }

            x = strip_place(ch->base)
        }

        return false
    }

    /// A read of the local or parameter `d` at `at`, through `field`.
    priv fn note_read(self, d: unsafe *Decl, at: SourceLocation, const field: string) {
        if !self.here(at) {
            return
        }

        var r = Ref()
        r.decl  = d as usize as u64
        r.at    = off(self.wctx, at)
        r.field = field.copy()
        var o = self.decl_origin(d)
        if o.kind == O_NODE && d->range.is_valid() && self.here(d->range.start) {
            r.key      = o.key.copy()
            r.decl_off = off(self.wctx, d->range.start)
        }

        self.refs.push(r)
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

        var call: usize = 0
        if why.starts_with("passed to") {
            call = self.call_at
        }

        self.rows.push(
            f"E\t{a}\t{b}\t{loc_row(self.wctx, at.start)}\t{why}\t{off(self.wctx, at.start)}\t{off(self.wctx, at.end)}\t{call}",
        )
    }

    /// Every node named `name`, or of the function `key`, is pinned: the
    /// walk cannot tie it to all of its uses. Each place the name is asked
    /// for gets a row: build.py reads the text at every one of them.
    priv fn ask_name(self, const name: string, at: SourceLocation, const why: string) {
        if name.size() == 0 {
            return
        }

        var row = f"Q\tname\t{name}\t{loc_row(self.wctx, at)}\t{why}"
        if row in self.asked {
            return
        }

        self.asked.insert(row.copy())
        self.rows.push(row)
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
    priv fn element_address(self, e: *Expr?) -> Origin {
        var *x? = strip_wrap(e)
        if x == &null {
            return origin(O_NONE, "")
        }

        var *un? = dyn_cast<UnaryOperatorExpr>(x)
        if un == &null || un->op_token.kind != TokenKind::OpAmp {
            return origin(O_NONE, "")
        }

        var *el? = strip_wrap(un->operand)
        if el == &null {
            return origin(O_NONE, "")
        }

        var *sub? = dyn_cast<SubscriptExpr>(el)
        if sub != &null && sub->base != &null && vector_of(sub->base->type_, false) != &null {
            return self.origin_of(sub->base)
        }

        var *c? = dyn_cast<CallExpr>(el)
        if c != &null && self.is_place(el) {
            return self.call_origin(c)
        }

        return origin(O_NONE, "")
    }

    /// The node whose element `e` names: `v[i]`, `v.back()`, or what is
    /// reached by value through one (`v[i].f`, `v[i].cells[j]`). A step
    /// through a pointer (`v[i]->f`) leaves the element, and names no node.
    priv fn element_owner(self, e: *Expr?) -> Origin {
        var *x?   = strip_wrap(e)
        var guard = 0
        while x != &null && guard < 32 {
            ++guard
            var *sub? = dyn_cast<SubscriptExpr>(x)
            if sub != &null {
                if sub->base == &null {
                    return origin(O_NONE, "")
                }

                if vector_of(sub->base->type_, false) != &null {
                    return self.origin_of(sub->base)
                }

                x = strip_wrap(sub->base)
                continue
            }

            var *c? = dyn_cast<CallExpr>(x)
            if c != &null {
                if self.is_place(x) {
                    return self.call_origin(c)
                }

                return origin(O_NONE, "")
            }

            var *ch? = dyn_cast<ChainExpr>(x)
            if ch == &null || ch->base == &null {
                return origin(O_NONE, "")
            }

            for var i: usize = 0; i < ch->steps.size(); ++i {
                var unsafe *st = ch->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::Dot
                    || st->resolved_decl == &null
                    || !isa<FieldDecl>(st->resolved_decl) {
                    return origin(O_NONE, "")
                }
            }

            x = strip_wrap(ch->base)
        }

        return origin(O_NONE, "")
    }

    /// An element of a node's vector is written in place by `e` (`how`:
    /// assigned, stepped, address, called).
    priv fn writes(self, e: *Expr?, const how: string) {
        if e == &null {
            return
        }

        var o = self.element_owner(e)
        if o.kind == O_NODE {
            self.rows.push(
                f"I\t{o.key}\t{loc_row(self.wctx, e->range.start)}\t{how}",
            )
        }
    }

    /// A Kairo record is built in an arena (`family`: plain, cleanup), in
    /// place (`placed`) or by value (`value`).
    priv fn made_row(self, rt: unsafe *RecordType, const family: string, at: SourceLocation) {
        if rt == &null || rt->decl == &null || decl_is_imported(rt->decl) {
            return
        }

        var rk = key_of(self.wctx, rt->decl)
        if rk.size() == 0 {
            return
        }

        // Every place a record is built in an arena is a row; the places it
        // is built by value are many, and one of them says it all.
        if family == "value" {
            if rk in self.made {
                return
            }

            self.made.insert(rk.copy())
        }

        self.rows.push(f"D\t{rk}\t{family}\t{loc_row(self.wctx, at)}")
    }

    /// True when the record `elem` is declared inside a class that also
    /// holds the declaration `field`, directly or through a nested record.
    priv fn nested_beside(self, elem: unsafe *Decl, field: unsafe *Decl) -> bool {
        var        around: {u64}
        var unsafe *x            = field
        var        guard         = 0
        while x != &null && guard < 16 {
            var *dc? = x->lexical_dc
            if dc == &null {
                break
            }

            ++guard
            x = dc->owner_decl()
            if x != &null {
                around.insert(x as usize as u64)
            }
        }

        x     = elem
        guard = 0
        while x != &null && guard < 16 {
            var *dc? = x->lexical_dc
            if dc == &null {
                break
            }

            ++guard
            x = dc->owner_decl()
            if x != &null
                && (isa<ClassDecl>(x) || isa<StructDecl>(x))
                && (x as usize as u64) in around {
                return true
            }
        }

        return false
    }

    /// A loop: its range, and where its header ends (the start of its body).
    priv fn loop_row(self, r: SourceRange, const kind: string, body: *CompoundStmt?) {
        var s = self.span_of(r)
        self.loops.push(self.span_of(r))
        if s.end == 0 {
            return
        }

        var hdr: usize = 0
        if body != &null && body->range.is_valid() && self.here(body->range.start) {
            hdr = off(self.wctx, body->range.start)
        }

        self.rows.push(f"L\t{self.file}\t{s.start}\t{s.end}\t{kind}\t{hdr}")
    }

    /// `e` is kept past the statement that takes it (`how`: stored,
    /// returned): where the address of an element ends up, and whether
    /// its vector grows before it is last read, is not followed.
    priv fn keeps(self, e: *Expr?, const how: string) {
        if e == &null {
            return
        }

        var o = self.element_address(e)
        if o.kind == O_NODE {
            self.pin(
                o.key,
                "manual",
                e->range.start,
                f"the address of an element is {how} (a growth of the vector invalidates it)",
            )
        }
    }

    /// The local `n` is initialised with the address of an element. The
    /// same growth invalidates it on either vector type, so the borrow
    /// alone holds nothing back: the fact carries where the local's block
    /// ends, and a growth of the vector before that end is what does.
    priv fn borrows(self, n: *VariableDecl) {
        var *init? = n->init
        if init == &null {
            return
        }

        var o = self.element_address(init)
        if o.kind != O_NODE {
            return
        }

        var b = self.innermost(self.blocks, off(self.wctx, init->range.start))

        if n->is_static() || b.end == 0 || !self.here(init->range.start) {
            self.pin(
                o.key,
                "manual",
                init->range.start,
                "the address of an element is stored (a growth of the vector invalidates it)",
            )

            return
        }

        // A local that borrows a vector held in a vector is a node itself:
        // what grows through it is the element, not the vector it is in.
        var own: string = ""
        if n->type_ != &null && mentions(n->type_, 0) {
            own = key_of(self.wctx, unsafe (n as unsafe *Decl))
        }

        self.rows.push(
            f"A\t{o.key}\t{loc_row(self.wctx, init->range.start)}\t{b.end}\t{own}",
        )
    }

    /// Why a move out of `x`, a path rooted at the declaration `root`,
    /// cannot become a plain transfer; "" when its shape allows one. A
    /// Kairo vector moves out of a local, a by-value parameter and their
    /// fields; a move out of `self` or through a pointer leaves an object
    /// other code still reads moved-from.
    priv fn unmovable(self, root: unsafe *Decl, x: *Expr?) -> string {
        if x == &null || !self.here(x->range.start) {
            return "a move inside a macro expansion"
        }

        if vector_of(x->type_, false) == &null {
            return "the moved value is not the vector itself"
        }

        var *xc? = dyn_cast<ChainExpr>(x)
        if xc != &null {
            for var i: usize = 0; i < xc->steps.size(); ++i {
                if xc->steps.get(i)->access_kind == ChainExpr::AccessKind::Arrow {
                    return "it moves out of an object reached through a pointer: C++ leaves the member empty and usable for the object's other readers, a Kairo vector stays moved-from until it is assigned again"
                }
            }
        }

        if root == &null {
            return "the moved value is not a local, a by-value parameter or a field of one"
        }

        if place_has_const_root(x) {
            return "the moved value is const"
        }

        var unsafe *pd = dyn_cast<ParamDecl>(root)
        if pd != &null {
            if pd->is_self {
                return "it moves out of a member of self: C++ leaves the member empty and usable, a Kairo vector stays moved-from until it is assigned again"
            }

            if pd->mode == ParamMode::Inout
                || pd->is_const
                || peel(pd->type_, false) != peel(pd->type_, true) {
                return "the moved value is reached through an @inout or const parameter, or a pointer"
            }

            return ""
        }

        var unsafe *vd = dyn_cast<VariableDecl>(root)
        if vd != &null {
            if vd->is_static() || vd->pointer_depth > 0 || vd->is_const() {
                return "the moved value is a global, const, or reached through a pointer"
            }

            return ""
        }

        return "the moved value is not a local, a by-value parameter or a field of one"
    }

    /// A `cxx::std::move(a)` of the node `key`'s value. On a Kairo vector
    /// a plain transfer already moves, so the call can go when its source
    /// is dead afterwards; finish() decides that.
    priv fn move_site(self, c: *CallExpr, a: *Expr, const key: string) {
        var m = MoveSite()
        m.key  = key.copy()
        m.call = c
        m.arg  = a
        var *x?                = strip_wrap(a)
        var root: unsafe *Decl = &null
        if x != &null {
            var *ni? = dyn_cast<NamedIdentExpr>(x)
            if ni != &null {
                root = ni->resolved_decl
            }

            var *ch? = dyn_cast<ChainExpr>(x)
            if ch != &null && ch->base != &null && ch->steps.size() == 1 {
                var unsafe *st  = ch->steps.get(0)
                var        *sn? = st->name
                var        *bx? = strip_parens(ch->base)
                if bx != &null
                    && isa<NamedIdentExpr>(bx)
                    && sn != &null
                    && st->access_kind == ChainExpr::AccessKind::Dot
                    && st->resolved_decl != &null
                    && isa<FieldDecl>(st->resolved_decl) {
                    root    = cast<NamedIdentExpr>(bx)->resolved_decl
                    m.field = sn->ctx->get_spelling(sn->name)
                }
            }
        }

        m.why = self.unmovable(root, x)
        if root != &null {
            m.root = root as usize as u64
            if root->range.is_valid() {
                m.root_off = off(self.wctx, root->range.start)
            }
        }

        self.moves.push(m)
    }

    /// Judges the moves once the whole file is walked. A source read again
    /// after its move, or moved again by the next round of a loop, is not
    /// dead: C++ leaves a moved-from vector empty and usable, a Kairo
    /// vector is unusable until it is assigned again.
    pub fn finish(self) {
        // A node read inside a closure or a nested function that does not
        // hold its declaration: the closure keeps the value past the call
        // that made it.
        var captured: {string}
        for *r in self.refs {
            if r->key.size() == 0 || r->key in captured {
                continue
            }

            var f = self.innermost(self.fns, r->at)
            if f.end != 0 && (r->decl_off < f.start || r->decl_off >= f.end) {
                captured.insert(r->key.copy())
                self.rows.push(f"J\t{r->key}\t{self.file}\t{r->at}")
            }
        }

        for *m in self.moves {
            var *call       = unwrap!(m->call)
            var *arg        = unwrap!(m->arg)
            var cs          = off(self.wctx, call->range.start)
            var ce          = off(self.wctx, call->range.end)
            var why         = m->why.copy()
            var used: usize = 0
            if why.size() == 0 {
                var f = self.innermost(self.fns, cs)
                var l = self.innermost(self.loops, cs)
                if f.end == 0 {
                    why = "a move outside a function"
                } else if m->root_off < f.start || m->root_off >= f.end {
                    why = "the moved value is captured by the closure that moves it"
                } else if l.end != 0
                    && l.start >= f.start
                    && (m->root_off < l.start || m->root_off >= l.end) {
                    why = "its source is moved inside a loop it outlives"
                } else {
                    for *r in self.refs {
                        if r->decl == m->root
                            && r->at >= ce
                            && r->at < f.end
                            && (m->field.size() == 0
                                || r->field.size() == 0
                                || r->field == m->field) {
                            why = "its source is read again after the move: C++ leaves a moved-from vector empty and usable, a Kairo vector stays moved-from until it is assigned again"
                            used = r->at
                            break
                        }
                    }
                }
            }

            self.rows.push(
                f"V\t{m->key}\t{loc_row(self.wctx, call->range.start)}\t{cs}\t{off(self.wctx, arg->range.start)}\t{off(self.wctx, arg->range.end)}\t{ce}\t{used}\t{why}",
            )
        }

        // A copy of a local that nothing reads afterwards is the local's
        // last use: the last column of its row says so. Judged as a move
        // is: by position, a later read on any path counts, and so does
        // the next round of a loop the local outlives.
        for *c in self.copies {
            var f    = self.innermost(self.fns, c->end)
            var l    = self.innermost(self.loops, c->end)
            var last = f.end != 0 && c->root_off >= f.start && c->root_off < f.end
            if last
                && l.end != 0
                && l.start >= f.start
                && (c->root_off < l.start || c->root_off >= l.end) {
                last = false
            }

            if last {
                for *r in self.refs {
                    if r->decl == c->root && r->at >= c->end && r->at < f.end {
                        last = false
                        break
                    }
                }
            }

            var mark = 0
            if last {
                mark = 1
            }

            self.rows.push(f"{c->row}\t{mark}")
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
    priv fn chain_origin(self, ch: *ChainExpr, n: usize) -> Origin {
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
    priv fn is_vector_ctor(self, c: *CallExpr) -> bool {
        if vector_of(c->type_, false) == &null {
            return false
        }

        var *callee? = strip_parens(c->callee)
        if callee == &null {
            return false
        }

        var *ch? = dyn_cast<ChainExpr>(callee)
        if ch == &null || ch->steps.size() == 0 {
            return false
        }

        var unsafe *last = ch->steps.get(ch->steps.size() - 1)
        var        *ln?  = last->name
        return ln != &null
            && last->access_kind == ChainExpr::AccessKind::ColonColon
            && ln->ctx->get_spelling(ln->name) == "vector"
    }

    /// The receiver type of a member call `a.f(..)` / `a->f(..)`, or null
    /// when `ch` is not one.
    priv fn receiver_type(self, ch: *ChainExpr) -> unsafe *Type {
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
            var *base? = ch->base
            if base == &null {
                return &null
            }

            return base->type_
        }

        return ch->steps.get(n - 2)->resolved_type
    }

    priv fn call_origin(self, c: *CallExpr) -> Origin {
        if self.is_vector_ctor(c) {
            var o = origin(O_FRESH, "")
            o.call = c
            return o
        }

        var *callee? = strip_parens(c->callee)
        if callee == &null {
            return origin(O_UNKNOWN, "")
        }

        // receiver_type answers only for a last step that has a name.
        var *ch? = dyn_cast<ChainExpr>(callee)
        if ch != &null && vector_of(self.receiver_type(ch), true) != &null {
            var        n   = ch->steps.size()
            var unsafe *l  = ch->steps.get(n - 1)
            var        *ln = unwrap!(l->name)
            if is_element_read(ln->ctx->get_spelling(ln->name)) {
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

        // So is Kairo's own `std::move(v)`.
        if is_builtin_move(self.wctx, d) && c->args.size() == 1 {
            return self.origin_of(*c->args.get(0))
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
    priv fn callee_of(self, c: *CallExpr) -> unsafe *Decl {
        if c->ctor_decl != &null {
            return c->ctor_decl
        }

        if c->functor_op != &null {
            return c->functor_op
        }

        var *callee? = strip_parens(c->callee)
        if callee == &null {
            return &null
        }

        var *ni? = dyn_cast<NamedIdentExpr>(callee)
        if ni != &null {
            return ni->resolved_decl
        }

        var *ch? = dyn_cast<ChainExpr>(callee)
        if ch != &null && ch->steps.size() > 0 {
            return ch->steps.get(ch->steps.size() - 1)->resolved_decl
        }

        return &null
    }

    priv fn origin_of(self, e: *Expr?) -> Origin {
        var *x? = strip_place(e)
        if x == &null {
            return origin(O_NONE, "")
        }

        var *ni? = dyn_cast<NamedIdentExpr>(x)
        if ni != &null {
            return self.decl_origin(ni->resolved_decl)
        }

        var *ch? = dyn_cast<ChainExpr>(x)
        if ch != &null {
            return self.chain_origin(ch, ch->steps.size())
        }

        var *sub? = dyn_cast<SubscriptExpr>(x)
        if sub != &null {
            return self.origin_of(sub->base)
        }

        var *c? = dyn_cast<CallExpr>(x)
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
        } else if rt != &null && rt->args.size() > 0 {
            // What an arena container needs of an element: FrozenList
            // copies bytes, and nothing destroys what a plain arena holds.
            var lf = lifecycle_of(self.sc)->facts_of_type(*rt->args.get(0))
            if lf.trivially_copyable == LifecycleTri::Yes && lf.trivial_dtor == LifecycleTri::Yes {
                flags += "triv,"
            } else if lf.trivially_copyable == LifecycleTri::No
                || lf.trivial_dtor == LifecycleTri::No {
                flags += "own,"
            }
        }

        var w = 0
        if written {
            w = 1
        }

        self.rows.push(
            f"N\t{key}\t{kind}\t{name}\t{loc_row(self.wctx, at)}\t{mode}\t{w}\t{flags}\t{text}",
        )

        if written {
            self.rows.push(
                f"T\t{key}\t{self.wctx->sm->get_filename(t->range.start)}\t{off(self.wctx, t->range.start)}\t{off(self.wctx, t->range.end)}",
            )

            self.scan_type(t, key, "")
        }
    }

    /// True when `t`, as written, names `std::vector`, resolved or not
    /// (`mentions` reads resolved types only).
    priv fn spells_vector(self, t: unsafe *Type, depth: u32) -> bool {
        if t == &null || depth > 16 {
            return false
        }

        var unsafe *ct = dyn_cast<ChainType>(t)
        if ct != &null {
            var n = ct->segments.size()
            if n >= 2 {
                var *a? = ct->segments.get(n - 2)->name
                var *b? = ct->segments.get(n - 1)->name
                if a != &null
                    && b != &null
                    && a->ctx->get_spelling(a->name) == "std"
                    && b->ctx->get_spelling(b->name) == "vector" {
                    return true
                }
            }

            for var i: usize = 0; i < n; ++i {
                var unsafe *seg = ct->segments.get(i)
                for var j: usize = 0; j < seg->generic_args.size(); ++j {
                    if self.spells_vector(
                        seg->generic_args.get(j)->ty,
                        depth + 1,
                    ) {
                        return true
                    }
                }
            }

            return false
        }

        var unsafe *pt = dyn_cast<PointerType>(t)
        if pt != &null {
            return self.spells_vector(pt->pointee, depth + 1)
        }

        var unsafe *nt = dyn_cast<NullableType>(t)
        if nt != &null {
            return self.spells_vector(nt->inner, depth + 1)
        }

        var unsafe *vt = dyn_cast<VectorType>(t)
        if vt != &null {
            return self.spells_vector(vt->element, depth + 1)
        }

        var unsafe *fa = dyn_cast<FixedArrayType>(t)
        if fa != &null {
            return self.spells_vector(fa->element, depth + 1)
        }

        var unsafe *lr = dyn_cast<CXXLValueRefType>(t)
        if lr != &null {
            return self.spells_vector(lr->referee, depth + 1)
        }

        return false
    }

    /// A declaration whose written type names the vector and is not
    /// resolved when its file is walked: a pointer to an instance nothing
    /// in the file completes, or the signature of a generic class's member
    /// nothing calls. Its node is reported and never converted: neither
    /// its element nor its uses can be read.
    priv fn unresolved(self,
                       const key:  string,
                       const kind: string,
                       const name: string,
                       at:         SourceLocation,
                       t:          unsafe *Type) {
        if key.size() == 0
            || t == &null
            || !t->range.is_valid()
            || !self.here(t->range.start)
            || !self.spells_vector(t, 0) {
            return
        }

        self.rows.push(
            f"N\t{key}\t{kind}\t{name}\t{loc_row(self.wctx, at)}\t-\t1\tunres,\t{one_line(self.wctx->sm->get_text(t->range))}",
        )

        self.rows.push(
            f"T\t{key}\t{self.wctx->sm->get_filename(t->range.start)}\t{off(self.wctx, t->range.start)}\t{off(self.wctx, t->range.end)}",
        )
    }

    /// The construction `c`, spelled for the node `key`. `name_end` is the
    /// end of the declared name when `c` is the whole initialiser of a
    /// variable with no written type (`var v = cxx::std::vector<T>()`), 0
    /// otherwise.
    priv fn ctor_site(self, const key: string, c: *CallExpr, name_end: usize) {
        var        *ch   = cast_present<ChainExpr>(strip_parens(c->callee))
        var unsafe *last = ch->steps.get(ch->steps.size() - 1)
        if c->args.size() != 0
            && self.here(c->range.start)
            && last->generic_args.size() == 1
            && last->generic_args.get(0)->ty != &null
            && last->generic_args.get(0)->ty->range.is_valid() {
            var unsafe *et = last->generic_args.get(0)->ty
            var row = f"K\t{key}\t{loc_row(self.wctx, c->range.start)}\t{off(self.wctx, ch->range.start)}\t{off(self.wctx, et->range.start)}\t{off(self.wctx, et->range.end)}\t{off(self.wctx, c->range.end)}\t{name_end}\t{c->args.size()}"
            for var i: usize = 0; i < c->args.size(); ++i {
                var *a = *c->args.get(i)
                row += f"\t{off(self.wctx, a->range.start)}\t{off(self.wctx, a->range.end)}\t{index_class(a)}"
            }

            self.rows.push(row)
        }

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
    priv fn is_place(self, x: *Expr?) -> bool {
        if x == &null {
            return false
        }

        if isa<NamedIdentExpr>(x) || isa<SubscriptExpr>(x) {
            return true
        }

        var *un? = dyn_cast<UnaryOperatorExpr>(x)
        if un != &null {
            return un->op_token.kind == TokenKind::OpStar
        }

        var *ch? = dyn_cast<ChainExpr>(x)
        if ch != &null {
            if ch->steps.size() == 0 {
                return false
            }

            var unsafe *d = ch->steps.get(ch->steps.size() - 1)->resolved_decl
            return d != &null && (isa<FieldDecl>(d) || isa<VariableDecl>(d))
        }

        var *c? = dyn_cast<CallExpr>(x)
        if c != &null {
            var *callee? = strip_parens(c->callee)
            if callee == &null {
                return false
            }

            // receiver_type answers only for a last step that has a name.
            var *cc? = dyn_cast<ChainExpr>(callee)
            if cc != &null && vector_of(self.receiver_type(cc), true) != &null {
                var unsafe *l  = cc->steps.get(cc->steps.size() - 1)
                var        *ln = unwrap!(l->name)
                return is_element_read(ln->ctx->get_spelling(ln->name))
            }
        }

        return false
    }

    /// True when `x` is a local or a by-value parameter that is not
    /// const: returning it moves it, whatever its type. A const value is
    /// never moved from, so returning one copies it.
    priv fn is_local(self, x: *Expr) -> bool {
        var *ni? = dyn_cast<NamedIdentExpr>(x)
        if ni == &null || ni->resolved_decl == &null {
            return false
        }

        var unsafe *pd = dyn_cast<ParamDecl>(ni->resolved_decl)
        if pd != &null {
            return pd->mode != ParamMode::Inout && !pd->is_const
        }

        var unsafe *vd = dyn_cast<VariableDecl>(ni->resolved_decl)
        return vd != &null && !vd->is_static() && vd->pointer_depth == 0 && !vd->is_const()
    }

    /// Where the place `x` is rooted when that is not a local of its
    /// function or a by-value parameter: "" for those and for a field of
    /// one, whose moves the compiler follows to the end of the function.
    priv fn place_root(self, x: *Expr) -> string {
        if isa<UnaryOperatorExpr>(x) {
            return "pointer"
        }

        if isa<SubscriptExpr>(x) || isa<CallExpr>(x) {
            return "element"
        }

        var root: unsafe *Decl = &null
        var *ni?               = dyn_cast<NamedIdentExpr>(x)
        if ni != &null {
            root = ni->resolved_decl
        }

        var *ch? = dyn_cast<ChainExpr>(x)
        if ch != &null {
            for var i: usize = 0; i < ch->steps.size(); ++i {
                if ch->steps.get(i)->access_kind == ChainExpr::AccessKind::Arrow {
                    return "pointer"
                }
            }

            var *bx? = strip_parens(ch->base)
            if bx == &null || !isa<NamedIdentExpr>(bx) {
                return "other"
            }

            root = cast<NamedIdentExpr>(bx)->resolved_decl
        }

        if root == &null {
            return "other"
        }

        var unsafe *pd = dyn_cast<ParamDecl>(root)
        if pd != &null {
            if pd->is_self {
                return "self"
            }

            if pd->mode == ParamMode::Inout {
                return "inout"
            }

            if pd->is_const {
                return "const"
            }

            if peel(pd->type_, false) != peel(pd->type_, true) {
                return "pointer"
            }

            return ""
        }

        var unsafe *vd = dyn_cast<VariableDecl>(root)
        if vd != &null {
            if vd->is_static() {
                return "global"
            }

            if vd->pointer_depth > 0 {
                return "pointer"
            }

            if vd->is_const() {
                return "const"
            }

            return ""
        }

        return "other"
    }

    /// A by-value read of a place whose type moves, rooted outside its
    /// function's own locals: the transfer leaves an object other code
    /// still reads without its value. A row each; build.py compares those
    /// of a rewritten tree with those of the tree it was written from.
    priv fn moved_out(self, x: *Expr) {
        if !x->range.is_valid() || !self.here(x->range.start) {
            return
        }

        var how = self.place_root(x)
        if how.size() == 0 {
            return
        }

        self.rows.push(
            f"MV\t{loc_row(self.wctx, x->range.start)}\t{off(self.wctx, x->range.end)}\t{how}\t{one_line(self.wctx->sm->get_text(x->range))}",
        )
    }

    /// A read of `e` by value. Where C++ copies a vector today (`Y`), a
    /// Kairo vector needs `.copy()`; where a copyable Kairo record is
    /// copied (`C`), the record must stay copyable.
    priv fn by_value(self, const key: string, e: *Expr?) {
        var *x? = strip_wrap(e)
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
            self.moved_out(x)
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

            var row = f"Y\t{key}\t{loc_row(self.wctx, x->range.start)}\t{off(self.wctx, x->range.start)}\t{off(self.wctx, x->range.end)}\t{paren}"
            var *ni? = dyn_cast<NamedIdentExpr>(x)
            if ni != &null && self.is_local(x) && ni->resolved_decl->range.is_valid() {
                // A plain local: finish() says whether this is its last
                // read, where a move does what the copy did.
                var c = CopySite()
                c.row      = row.copy()
                c.end      = off(self.wctx, x->range.end)
                c.root     = ni->resolved_decl as usize as u64
                c.root_off = off(self.wctx, ni->resolved_decl->range.start)
                self.copies.push(c)
            } else {
                self.rows.push(row + "\t0")
            }
        }

        // The record copied, or the record a copied vector holds.
        var unsafe *r = rt
        if is_std_vector(rt) && rt->args.size() > 0 {
            r = record_of(*rt->args.get(0), false)
        }

        if r != &null && r->decl != &null && !decl_is_imported(r->decl) {
            var rk = key_of(self.wctx, r->decl)
            if rk.size() > 0 {
                var crow = f"C\t{rk}\t{loc_row(self.wctx, x->range.start)}"
                var *ri? = dyn_cast<NamedIdentExpr>(x)
                if ri != &null && self.is_local(x) && ri->resolved_decl->range.is_valid() {
                    // A plain local: finish() says whether this is its
                    // last read, where a record that cannot be copied is
                    // moved.
                    var c = CopySite()
                    c.row      = crow.copy()
                    c.end      = off(self.wctx, x->range.end)
                    c.root     = ri->resolved_decl as usize as u64
                    c.root_off = off(self.wctx, ri->resolved_decl->range.start)
                    self.copies.push(c)
                } else {
                    self.rows.push(crow + "\t0")
                }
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
                 e:          *Expr?,
                 by_value:   bool,
                 const what: string,
                 name_end:   usize) {
        if e == &null {
            return
        }

        self.account(e)
        var *x? = strip_wrap(e)
        if x == &null {
            return
        }

        self.account(x)

        // `&null` gives a pointer to no vector: nothing flows.
        if is_null_literal(x) {
            if dst.size() > 0 {
                self.rows.push(
                    f"NL\t{dst}\t{loc_row(self.wctx, x->range.start)}\t{what}",
                )
            }

            return
        }

        var *ie? = dyn_cast<IfExpr>(x)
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
            self.loose(o)
            return
        }

        if o.kind == O_FRESH {
            self.ctor_site(dst, unwrap!(o.call), name_end)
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

    /// A construction `cxx::std::vector<T>(..)` handed to something that
    /// is no node (a C++ function, a generic parameter): no declaration
    /// holds it, so no class converts it.
    priv fn loose(self, const o: Origin) {
        var *call? = o.call
        if o.kind == O_FRESH && call != &null {
            self.rows.push(
                f"U\t{loc_row(self.wctx, call->range.start)}\tconstruction",
            )
        }
    }

    /// ## The hooks

    /// Every expression: one whose type mentions the vector and that no
    /// modelled parent accounted for is a use the walk does not understand.
    fn visit_expr(self, n: *Expr) -> bool {
        if n->type_ == &null
            || !mentions(n->type_, 0)
            || id_of(n) in self.seen
            || isa<NullLiteralExpr>(n) {
            return true
        }

        var o = self.origin_of(n)
        if o.kind == O_NODE {
            self.pin(
                o.key,
                "manual",
                n->range.start,
                "a use the walk does not model",
            )
        } else if o.kind != O_NONE && vector_of(n->type_, true) != &null {
            self.rows.push(
                f"U\t{loc_row(self.wctx, n->range.start)}\texpression",
            )
        }

        return true
    }

    /// A member read through a receiver the front end resolves per
    /// instance (`self.dyn()->sc->same_types`) names no declaration here,
    /// and a function named without being called can be called from
    /// anywhere.
    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        var *bx? = strip_parens(n->base)
        if bx != &null && isa<NamedIdentExpr>(bx) {
            var unsafe *bd = cast<NamedIdentExpr>(bx)->resolved_decl
            if bd != &null && (isa<VariableDecl>(bd) || isa<ParamDecl>(bd)) {
                var field: string = ""
                if n->steps.size() > 0 {
                    var *fname? = n->steps.get(0)->name
                    if fname != &null {
                        field = fname->ctx->get_spelling(fname->name)
                    }
                }

                self.based.insert(id_of(bx))
                self.note_read(bd, bx->range.start, field)
            }
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var unsafe *st  = n->steps.get(i)
            var        *sn? = st->name
            if sn == &null
                || (st->access_kind != ChainExpr::AccessKind::Dot
                    && st->access_kind != ChainExpr::AccessKind::Arrow) {
                continue
            }

            if st->resolved_decl == &null {
                self.ask_name(
                    sn->ctx->get_spelling(sn->name),
                    st->range.start,
                    "a member of this name is used through a receiver the front end resolves per instance",
                )
            }
        }

        if n->steps.size() > 0 && !(id_of(n) in self.callees) {
            var unsafe *d = n->steps.get(n->steps.size() - 1)->resolved_decl
            if d != &null && isa<FunctionDecl>(d) {
                self.ask_fn(
                    d,
                    n->range.start,
                    "the function is used as a value",
                )
            }
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if n->resolved_decl != &null
            && (isa<VariableDecl>(n->resolved_decl) || isa<ParamDecl>(n->resolved_decl))
            && !(id_of(n) in self.based) {
            self.note_read(n->resolved_decl, n->range.start, "")
        }

        if n->resolved_decl != &null
            && isa<FunctionDecl>(n->resolved_decl)
            && !(id_of(n) in self.callees) {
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
        self.fns.push(self.span_of(n->range))
        var cs = self.span_of(n->range)
        if cs.end != 0 {
            self.rows.push(
                f"Z\t{self.file}:{cs.start}\t{self.file}\t{cs.start}\t{cs.end}\tclosure\t",
            )
        }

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

        if n->op_token.kind == TokenKind::OpPlusPlus
            || n->op_token.kind == TokenKind::OpMinusMinus {
            self.writes(n->operand, "stepped")
        }

        // The address of an element of storage that is not const can be
        // written through, wherever it ends up; so can an element handed
        // to an `@inout` parameter.
        if n->op_token.kind == TokenKind::OpAmp
            && n->operand != &null
            && !self.const_place(n->operand) {
            self.writes(n->operand, "address")
        }

        if n->op_token.kind == TokenKind::OpAmp {
            self.element_address_of(n->operand)
        }

        return true
    }

    /// `&v[i]`: a row with the index's range. `&v[0]` and `&v[v.size()]`
    /// are the data pointer and the end of a std::vector that may hold
    /// nothing; a Kairo vector's subscript traps there, and build.py reads
    /// the index to tell.
    priv fn element_address_of(self, e: *Expr?) {
        var *x? = strip_wrap(e)
        if x == &null {
            return
        }

        var *s? = dyn_cast<SubscriptExpr>(x)
        if s == &null
            || s->base == &null
            || s->index == &null
            || vector_of(s->base->type_, false) == &null
            || !self.here(s->index->range.start) {
            return
        }

        var o = self.origin_of(s->base)
        if o.kind != O_NODE {
            return
        }

        self.rows.push(
            f"DP\t{o.key}\t{loc_row(self.wctx, s->index->range.start)}\t{off(self.wctx, s->index->range.start)}\t{off(self.wctx, s->index->range.end)}",
        )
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
            var *other? = n->lhs
            if is_null_literal(n->lhs) {
                other = n->rhs
            }

            if other != &null && other->type_ != &null && mentions(other->type_, 0) {
                var o = self.origin_of(other)
                if o.kind == O_NODE {
                    self.rows.push(
                        f"NL\t{o.key}\t{loc_row(self.wctx, other->range.start)}\tcompared",
                    )
                }
            }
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
        self.writes(n->lhs, "assigned")
        if n->op_token.kind != TokenKind::OpEqual || n->lhs == &null || n->rhs == &null {
            return true
        }

        self.keeps(n->rhs, "stored")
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
            var simple = 0
            var *ix?   = strip_parens(n->index)
            if ix != &null && (isa<NamedIdentExpr>(ix) || isa<ChainExpr>(ix) || isa<CallExpr>(ix)) {
                simple = 1
            }

            // A `u32` index is what a C++ `operator[](uint32_t)` takes as it is.
            var        narrow = 0
            var unsafe *it    = peel(n->index->type_, false)
            if it != &null
                && isa<BuiltinType>(it)
                && cast<BuiltinType>(it)->builtin == BuiltinKind::U32 {
                narrow = 1
            }

            self.rows.push(
                f"X\t{o.key}\t{loc_row(self.wctx, n->index->range.start)}\t{off(self.wctx, n->index->range.start)}\t{off(self.wctx, n->index->range.end)}\t{simple}\t{index_class(n->index)}\t{narrow}",
            )
        } else if o.kind == O_NODE && n->index != &null {
            // A `usize` index that is no literal: right for a Kairo vector,
            // a narrowing for a container indexed by `u32`.
            var *ux? = strip_parens(n->index)
            if ux != &null && !isa<IntegerLiteralExpr>(ux) {
                var simple = 0
                if isa<NamedIdentExpr>(ux) || isa<ChainExpr>(ux) || isa<CallExpr>(ux) {
                    simple = 1
                }

                self.rows.push(
                    f"XS\t{o.key}\t{loc_row(self.wctx, n->index->range.start)}\t{off(self.wctx, n->index->range.start)}\t{off(self.wctx, n->index->range.end)}\t{simple}",
                )
            }
        }

        return true
    }

    fn visit_compound_stmt(self, n: *CompoundStmt) -> bool {
        self.blocks.push(self.span_of(n->range))
        return true
    }

    fn visit_while_loop_stmt(self, n: *WhileLoopStmt) -> bool {
        self.loop_row(n->range, "while", n->body)
        return true
    }

    fn visit_loop_stmt(self, n: *LoopStmt) -> bool {
        self.loop_row(n->range, "loop", n->body)
        return true
    }

    fn visit_indexed_for_stmt(self, n: *IndexedForStmt) -> bool {
        self.loop_row(n->range, "indexed", n->body)
        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        self.loop_row(n->range, "ranged", n->body)
        var *iter? = n->iterable
        if iter == &null || !mentions(iter->type_, 0) {
            return true
        }

        self.account(iter)
        var o = self.origin_of(iter)
        if o.kind == O_NODE && vector_of(iter->type_, false) != &null {
            self.rows.push(
                f"RF\t{o.key}\t{loc_row(self.wctx, iter->range.start)}",
            )
        }

        // A `*x` binder over a const vector: C++ hands out a pointer to
        // const without a word, a Kairo vector wants `const *x`.
        if o.kind == O_NODE && vector_of(iter->type_, false) != &null {
            var is_const = 0
            if self.const_place(iter) {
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
                        iter->range.start,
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

            // A binder that is neither `*x` nor const copies its row each
            // round, and the body may change the copy. A Kairo vector
            // cannot be copied, so its binder borrows the row read-only.
            var unsafe *bn = n->bindings.get(i)
            if bn->shorthand.has(BindingShorthand::Pointer) {
                self.rows.push(f"R\t{k}")
                if self.const_place(iter) {
                    self.const_refs.insert(vd as usize as u64)
                }
            }

            if !bn->shorthand.has(BindingShorthand::Pointer) && !(bn->is_explicit && bn->is_const) {
                self.pin(
                    k,
                    "manual",
                    vd->range.start,
                    "a by-value loop binder copies each vector it visits, and a Kairo vector's binder borrows it read-only",
                )
            }

            if o.kind == O_NODE {
                self.edge(k, o.key, iter->range, "loop binder")
            } else {
                self.pin(
                    k,
                    "manual",
                    iter->range.start,
                    "a binder over a value the walk cannot follow",
                )
            }
        }

        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        var unsafe *d = unsafe (n as unsafe *Decl)
        self.borrows(n)
        if n->pointer_depth > 0 && n->init != &null && self.const_place(n->init) {
            self.const_refs.insert(d as usize as u64)
        }

        var kind: string = "local"
        if n->is_static() {
            kind = "global"
        }

        // A `var` no function or closure holds is at file scope: it lives
        // as long as the program.
        if kind == "local"
            && n->name.range.is_valid()
            && self.here(n->name.range.start)
            && self.innermost(self.fns, off(self.wctx, n->name.range.start)).end == 0 {
            kind = "global"
        }

        if n->pointer_depth == 0 && n->type_ != &null {
            self.made_row(
                record_of(n->type_, false),
                "value",
                n->name.range.start,
            )
        }

        if n->type_ == &null || !mentions(n->type_, 0) {
            if n->init != &null && n->pointer_depth == 0 {
                self.by_value("", n->init)
            }

            self.unresolved(
                key_of(self.wctx, d),
                kind,
                decl_name(d, self.wctx),
                n->name.range.start,
                n->type_,
            )

            return true
        }

        var k = key_of(self.wctx, d)
        if k.size() == 0 {
            return true
        }

        self.node(
            k,
            kind,
            decl_name(d, self.wctx),
            "-",
            n->name.range.start,
            n->type_,
        )

        if n->pointer_depth > 0 {
            self.rows.push(f"R\t{k}")
        }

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

    /// A class holds each base it derives by value: one that cannot be
    /// copied makes the class uncopyable too.
    fn visit_class_decl(self, n: *ClassDecl) -> bool {
        var own = key_of(self.wctx, unsafe (n as unsafe *Decl))
        for var i: usize = 0; i < n->derives_list.size(); ++i {
            var unsafe *rt = record_of(n->derives_list.get(i)->base, false)
            if own.size() == 0 || rt == &null || rt->decl == &null || decl_is_imported(rt->decl) {
                continue
            }

            var rk = key_of(self.wctx, rt->decl)
            if rk.size() > 0 {
                self.rows.push(f"H\t{own}\t{rk}")
            }
        }

        return true
    }

    fn visit_field_decl(self, n: *FieldDecl) -> bool {
        var unsafe *d           = unsafe (n as unsafe *Decl)
        var        own:  string = ""
        var        *lex?        = n->lexical_dc
        if lex != &null {
            own = key_of(self.wctx, lex->owner_decl())
        }

        // What the owner holds by value: a record, or a vector of one.
        var unsafe *rt = record_of(n->type_, false)
        if rt != &null
            && own.size() > 0
            && rt->decl != &null
            && !decl_is_imported(rt->decl)
            && decl_name(rt->decl) == "ArenaAllocator" {
            self.rows.push(f"AO\t{own}")
        }

        if rt != &null && own.size() > 0 {
            var unsafe *r          = rt
            var        how: string = ""
            if is_std_vector(rt) && rt->args.size() > 0 {
                r   = record_of(*rt->args.get(0), false)
                how = "\telement"
            }

            if r != &null && r->decl != &null && !decl_is_imported(r->decl) {
                var rk = key_of(self.wctx, r->decl)
                if rk.size() > 0 {
                    self.rows.push(f"H\t{own}\t{rk}{how}")
                }
            }
        }

        if n->type_ == &null || !mentions(n->type_, 0) {
            self.unresolved(
                key_of(self.wctx, d),
                "field",
                decl_name(d),
                n->name.range.start,
                n->type_,
            )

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

        // A Kairo vector's members are instantiated where a field of it is
        // declared. They need the class that encloses the element to be
        // complete, and a class that holds the field is still being
        // declared there. A std::vector's members wait for a use.
        var unsafe *vr = vector_of(n->type_, true)
        if vr != &null && vr->args.size() > 0 {
            var unsafe *er = record_of(*vr->args.get(0), true)
            if er != &null
                && er->decl != &null
                && !decl_is_imported(er->decl)
                && self.nested_beside(er->decl, d) {
                self.pin(
                    k,
                    "manual",
                    n->name.range.start,
                    "its element is a type nested in a class that also holds the field: a Kairo vector there needs that class complete where the field is declared",
                )
            }
        }

        if n->init != &null {
            self.sink(k, n->init, true, "initialised", 0)
        }

        return true
    }

    fn visit_param_decl(self, n: *ParamDecl) -> bool {
        var unsafe *d = unsafe (n as unsafe *Decl)
        if n->is_self || n->type_ == &null || !mentions(n->type_, 0) {
            if !n->is_self {
                self.unresolved(
                    key_of(self.wctx, d),
                    "param",
                    decl_name(d, self.wctx),
                    n->name.range.start,
                    n->type_,
                )
            }

            return true
        }

        var k = key_of(self.wctx, d)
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
        var unsafe *d = unsafe (n as unsafe *Decl)
        if n->aliased == &null || !mentions(n->aliased, 0) {
            self.unresolved(
                key_of(self.wctx, d),
                "alias",
                decl_name(d),
                n->name.range.start,
                n->aliased,
            )

            return true
        }

        var k = key_of(self.wctx, d)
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

        self.fns.push(self.span_of(n->range))
        var fs = self.span_of(n->range)
        if fs.end != 0 {
            var fkind: string = "fn"
            if decl_is_ctor(unsafe (n as unsafe *FunctionDecl), self.wctx) {
                fkind = "ctor"
            }

            // The record a method belongs to, by its declaration: an
            // `extend` in another file adds overloads to the same record.
            var own:  string = ""
            var *sem?        = n->semantic_dc
            if sem != &null {
                own = key_of(self.wctx, sem->owner_decl())
            }

            var *lex? = n->lexical_dc
            if own.size() == 0 && lex != &null {
                own = key_of(self.wctx, lex->owner_decl())
            }

            self.rows.push(
                f"Z\t{k}\t{self.file}\t{fs.start}\t{fs.end}\t{fkind}\t{decl_name(d)}\t{own}",
            )
        }

        var ret: string = ""
        if n->return_type != &null && !mentions(n->return_type, 0) {
            self.unresolved(
                f"{k}#ret",
                "return",
                decl_name(d),
                n->name.range.start,
                n->return_type,
            )
        }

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
            rs.scan(n->body_block)
        }

        var *be? = n->body_expr
        if be != &null {
            rs.values.push(be)
        }

        for var i: usize = 0; i < rs.values.size(); ++i {
            var *v  = rs.values[i]
            var *x? = strip_wrap(v)
            if x == &null || (v->type_ == &null && ret.size() == 0) {
                continue
            }

            self.keeps(v, "returned")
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
    priv fn param_of(self, c: *CallExpr, fd: unsafe *FunctionDecl, i: usize) -> unsafe *ParamDecl {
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
        if fd->params.size() > 0 && (*fd->params.get(0))->is_self && !explicit_self(c, fd) {
            skip = 1
        }

        if i + skip < fd->params.size() {
            return *fd->params.get(i + skip)
        }

        return &null
    }

    /// A member call on a vector, `recv.name(args)`: the `M` row of the
    /// node the receiver is read from, and the elements it stores.
    priv fn member_call(self, c: *CallExpr, ch: *ChainExpr) {
        // Called only where receiver_type answers: the last step has a name.
        var        n     = ch->steps.size()
        var unsafe *last = ch->steps.get(n - 1)
        var        *ln   = unwrap!(last->name)
        var        name  = ln->ctx->get_spelling(ln->name)
        self.account(ch->base)
        var o = self.chain_origin(ch, n - 1)
        if o.kind != O_NODE {
            return
        }

        if !self.here(c->range.start) || !self.here(ln->range.start) {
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
        var *base?       = ch->base
        if base != &null {
            rs = off(self.wctx, base->range.start)
            re = off(self.wctx, base->range.end)
            if !isa_and_present<NamedIdentExpr>(strip_parens(base)) {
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
        if id_of(c) in self.stmts {
            is_stmt = 1
        }

        var row = f"M\t{o.key}\t{name}\t{loc_row(self.wctx, ln->range.start)}\t{sep}\t{rs}\t{re}\t{off(self.wctx, last->range.start)}\t{off(self.wctx, ln->range.start)}\t{off(self.wctx, ln->range.end)}\t{off(self.wctx, c->range.end)}\t{is_stmt}\t{simple}\t{c->args.size()}"
        for var i: usize = 0; i < c->args.size(); ++i {
            var *a = *c->args.get(i)
            row += f"\t{off(self.wctx, a->range.start)}\t{off(self.wctx, a->range.end)}\t{index_class(a)}"
        }

        self.rows.push(row)

        // What the vector holds is a vector: an element stored is a flow
        // into the node, whatever the walk can see of the argument.
        var unsafe *held = vector_of(self.receiver_type(ch), true)
        var nested = held != &null && held->args.size() > 0 && mentions(*held->args.get(0), 0)
        if is_element_store(name) {
            for var i: usize = 0; i < c->args.size(); ++i {
                var *a = *c->args.get(i)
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
        self.account(n->callee)
        var *callee? = strip_parens(n->callee)
        if callee == &null {
            return true
        }

        self.callees.insert(id_of(n->callee))
        self.callees.insert(id_of(callee))

        var *ch? = dyn_cast<ChainExpr>(callee)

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
                    f"W\t{loc_row(self.wctx, n->range.start)}\t{decl_name(fw)}",
                )
            }
        }

        if ch != &null && vector_of(self.receiver_type(ch), true) != &null {
            self.member_call(n, ch)
            return true
        }

        if n->ctor_decl != &null {
            self.made_row(record_of(n->type_, false), "value", n->range.start)
        }

        // `kairo::construct_at<T>(mem)` builds a T in memory the caller got
        // elsewhere, in this tree from an arena: nothing runs its destructor
        // unless the caller does.
        if ch != &null && ch->steps.size() > 0 {
            var unsafe *ps  = ch->steps.get(ch->steps.size() - 1)
            var        *pn? = ps->name
            if pn != &null
                && ps->generic_args.size() > 0
                && ps->generic_args.get(0)->ty != &null
                && pn->ctx->get_spelling(pn->name) == "construct_at" {
                self.made_row(
                    record_of(ps->generic_args.get(0)->ty, false),
                    "placed",
                    n->range.start,
                )
            }
        }

        if ch != &null && ch->steps.size() > 0 {
            var unsafe *ls   = ch->steps.get(ch->steps.size() - 1)
            var        *lsn? = ls->name
            var unsafe *on   = record_of(self.receiver_type(ch), true)

            // `ctx->alloc<T>()`, `arena.alloc_init<T>(..)`: a T that lives
            // in the arena. The `_cleanup` forms register its destructor;
            // the others never run it.
            if lsn != &null
                && ls->generic_args.size() > 0
                && ls->generic_args.get(0)->ty != &null
                && on != &null
                && on->decl != &null
                && !decl_is_imported(on->decl) {
                var an    = lsn->ctx->get_spelling(lsn->name)
                var owner = decl_name(on->decl)
                if an.starts_with("alloc") && (owner == "ASTContext" || owner == "ArenaAllocator") {
                    var family: string = "plain"
                    if an.ends_with("_cleanup") {
                        family = "cleanup"
                    }

                    self.made_row(
                        record_of(ls->generic_args.get(0)->ty, false),
                        family,
                        n->range.start,
                    )
                }
            }

            // A member called on an element reached by value, unless it is
            // `const self`: it may write the element.
            if ls->name != &null
                && ls->access_kind == ChainExpr::AccessKind::Dot
                && ch->base != &null {
                var plain = true
                for var i: usize = 0; i + 1 < ch->steps.size(); ++i {
                    var unsafe *st = ch->steps.get(i)
                    if st->access_kind != ChainExpr::AccessKind::Dot
                        || st->resolved_decl == &null
                        || !isa<FieldDecl>(st->resolved_decl) {
                        plain = false
                    }
                }

                var        reads = false
                var unsafe *md   = ls->resolved_decl
                if md != &null && isa<FunctionDecl>(md) {
                    var unsafe *mf = cast<FunctionDecl>(md)
                    reads = mf->params.size() > 0
                        && (*mf->params.get(0))->is_self
                        && (*mf->params.get(0))->is_const
                }

                if plain && !reads {
                    self.writes(ch->base, "called")
                }
            }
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
                        n->range.start,
                        "a member of a container that holds the vector is called",
                    )
                }
            }

            // `xs.copy()` on a Kairo container copies each element: the
            // element's record must stay copyable. receiver_type answered,
            // so the last step has a name.
            var unsafe *ls = ch->steps.get(ch->steps.size() - 1)
            var        *ln = unwrap!(ls->name)
            if n->args.size() == 0 && ln->ctx->get_spelling(ln->name) == "copy" {
                self.copied_records(rt, n->range.start, 0)
            }
        }

        if self.is_vector_ctor(n) {
            return true
        }

        var unsafe *d                       = self.callee_of(n)
        var        fd: unsafe *FunctionDecl = &null
        if d != &null {
            fd = dyn_cast<FunctionDecl>(d)
        }

        var cname: string = "a call the front end resolves per instance"
        if d != &null {
            cname = decl_name(d)
        }

        // A callee that is no function: a closure or a function held in a
        // variable.
        var through = cname.copy()
        if d != &null && fd == &null {
            through = f"'{decl_name(d, self.wctx)}', a value that is called"
        }

        if d == &null {
            var *cni?          = dyn_cast<NamedIdentExpr>(callee)
            var called: string = ""
            if cni != &null {
                called = cni->ctx->get_spelling(cni->name)
            } else if ch != &null && ch->steps.size() > 0 {
                var *ln? = ch->steps.get(ch->steps.size() - 1)->name
                if ln != &null {
                    called = ln->ctx->get_spelling(ln->name)
                }
            }

            self.ask_name(
                called,
                n->range.start,
                "a function of this name is called through a receiver the front end resolves per instance",
            )
        }

        var foreign = is_foreign(self.wctx, d)
        var is_move = n->args.size() == 1
            && ((foreign && cname == "move") || is_builtin_move(self.wctx, d))

        // What a C++ record construction gives: `llvm::ArrayRef<T>(v)`
        // views `v`.
        var        views = false
        var unsafe *made = record_of(n->type_, false)
        if made != &null && made->decl != &null && decl_is_imported(made->decl) {
            views = is_range_name(decl_name(made->decl))
        }

        self.call_at = off(self.wctx, n->range.start) + 1
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a? = *n->args.get(i)
            if a == &null {
                continue
            }

            var pd: unsafe *ParamDecl = &null
            if fd != &null {
                pd = self.param_of(n, fd, i)
            }

            // The receiver of an explicit base call is passed by reference.
            if pd != &null && pd->is_self {
                continue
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
                    self.move_site(n, a, o.key)
                }

                continue
            }

            if foreign || fd == &null {
                if o.kind != O_NODE {
                    self.loose(o)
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
                        f"passed to {through}, which the walk cannot follow",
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

                self.loose(o)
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
            for var i: usize = 0; i < n->args.size(); ++i {
                var *a? = strip_wrap(*n->args.get(i))
                if a == &null {
                    continue
                }

                var *ac? = dyn_cast<CallExpr>(a)
                if ac == &null {
                    continue
                }

                var *acc? = strip_parens(ac->callee)
                if acc == &null {
                    continue
                }

                var *ach? = dyn_cast<ChainExpr>(acc)
                if ach == &null || vector_of(self.receiver_type(ach), true) == &null {
                    continue
                }

                // receiver_type answered, so the last step has a name.
                var unsafe *al  = ach->steps.get(ach->steps.size() - 1)
                var        *aln = unwrap!(al->name)
                if !is_storage_read(aln->ctx->get_spelling(aln->name)) {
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
        if !t->range.is_valid() || (t as usize as u64) in self.claimed {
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

    override fn on_checked(self, sc: *SemaContext) {
        var f = sc->ctx->sm->get_filename(sc->ctx->fid)
        if !self.wanted(f) {
            return
        }

        var *tu? = sc->tu
        if (sc->phase as u8) < (SemaPhase::Checked as u8) || tu == &null {
            var lock = kairo::std::LockGuard(self.out->mu)
            self.out->unchecked.push(f"{f} (phase {(sc->phase as u8) as u32})")
            return
        }

        var w = FileWalk(sc)
        w.scan_imports(tu)
        w.run(tu)
        w.finish()

        var lock = kairo::std::LockGuard(self.out->mu)
        self.out->rows.push(f"F\t{f}\t{w.ffi_end}\t{w.ffi_headers}")
        for *r in w.rows {
            self.out->rows.push(r->copy())
        }
    }
}

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    kairo::Logger::init(kairo::Logger::Level::Warn)
    var unsafe *llvm_init = init_runtime(&argc, &argv)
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
