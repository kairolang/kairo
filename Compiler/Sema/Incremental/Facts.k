/// --- The Kairo Project ------------------- Sema/Incremental/Facts.k --- ///
///
/// Incremental Sema, phase 1: a declaration's identity (DeclId), a
/// file's interface hashes at SemaPhase::Checked, and its
/// dependency rows. Compiler/Spec/IncrementalSema.md is the design
/// and defines every term used here.
///
///   Nothing here feeds back into Sema: this file reads the checked tree and
///   the TU's DepLog and produces strings for --dump-interface / --dump-deps.
///   No reuse happens yet (that is phase 2).
///
///   Three rules every function below keeps:
///     - nothing process-dependent reaches a string: no address, fid or imm
///       index, and a path only relative to the dump's root;
///     - a declaration is spelled through ITS OWN file's context;
///     - the interface is read at Checked, before a lowering rewrites the
///       nodes it describes.
///
///   Phase: after the late checks (FrontendAction::_sema_finish, where
///   --print-sema dumps); the dependency rows are resolved at the end of the
///   frontend, while every tree is alive.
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
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/STLExtras.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::DepLog::DepLog
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::ImportOverlay::ImportOverlay
import AST::Context::SymbolTable::{
    DeclName,
    DeclNameKind,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_bases,
    decl_fields,
    decl_generic_params,
    decl_implements,
    decl_in_generic_owner,
    decl_is_instance,
    decl_methods,
    decl_pattern,
    decl_requires_clause,
    decl_spec_args,
}
import AST::Kind::TypeKind::TypeKind
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    AssocType,
    QualifiedType,
    RecordType,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    SubscriptExpr,
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::RangedForStmt
import AST::Node::Types
import AST::OperatorFacts::op_decl_name
import AST::VisibilityFacts::{
    default_visibility_of,
    pinned_key,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Lexer::Immediate::Immediate
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Native::ObjCache::objcache_hash128
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::SemaDump::{
    sema_dump_decl_name,
    sema_dump_kind_str,
    sema_dump_phase_str,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::Ascii::{
    copy_strings,
    has_at,
    string_less,
}
import Support::Escape::json_string
import Support::NullAddr::is_null_addr

/// # Strings

/// A JSON string literal: Support::Escape::json_string, the escaper every
/// dump and module record spells its strings with.
pub fn incr_json(const s: string) -> string {
    return json_string(s)
}

/// Source text with every run of whitespace as one space and none at the
/// ends: re-indenting a declaration must not move its hash.
pub fn incr_norm(const s: string) -> string {
    var o:    string = ""
    var space        = false
    var i:    usize  = 0
    var n            = s.size()
    while i < n {
        if incr_is_space(s.data()[i]) {
            space = true
            i += 1
            continue
        }

        // Runs between whitespace are copied whole: the cuts are at ASCII
        // bytes and never split a character.
        var start = i
        while i < n && !incr_is_space(s.data()[i]) {
            i += 1
        }

        if space && o.size() > 0 {
            o += " "
        }

        space = false
        o += s[start..i]
    }

    return o
}

fn incr_is_space(c: u8) -> bool {
    return c == (' ' as u8) || c == (9 as u8) || c == (10 as u8) || c == (13 as u8)
}

/// xxh3-128 as 32 hex digits: the hash the object cache and the AST
/// serializer use.
pub fn incr_hash(const s: string) -> string {
    return objcache_hash128(kairo::sref(s))
}

/// The text of [a, b) in `ctx`'s sources, or "" when the bounds are not an
/// ordered pair in one buffer (a synthesized node, an imported C++ one).
pub fn incr_text(ctx: *ASTContext?, a: SourceLocation, b: SourceLocation) -> string {
    if ctx == &null || (!a.is_valid()) || (!b.is_valid()) {
        return ""
    }

    if b.raw() <= a.raw() || (b.raw() - a.raw()) > (1 << 22) {
        return ""
    }

    return ctx->get_spelling(SourceRange(a, b))
}

pub fn incr_range_text(ctx: *ASTContext, r: SourceRange) -> string {
    return incr_norm(incr_text(ctx, r.start, r.end))
}

/// # Identity

/// A file's module path, spelled: `Sema::Resolve::NameLookup`. The segments
/// are preprocessor SymbolIDs, which mean nothing outside this process, so
/// they are resolved to text here and never stored. A file outside every
/// root has no path; it is named by its stem behind `~`, which no module
/// path can start with.
pub fn incr_module(ctx: *ASTContext?, psym: *PreprocessorSymbolTable?) -> string {
    var out: string = ""
    if ctx == &null {
        return out
    }

    if psym != null {
        for var i: usize = 0; i < ctx->module_base.segments.size(); ++i {
            var unsafe *seg = psym->resolve(ctx->module_base.segments[i].name)
            if i > 0 {
                out += "::"
            }

            if seg != &null {
                out += *seg
            }
        }
    }

    if out.size() > 0 {
        return out + pinned_key(ctx->tu)
    }

    if is_null_addr(ctx->sm) {
        return out
    }

    var path       = ctx->sm->get_filename(ctx->fid)
    var lo:  usize = 0
    var hi         = path.size()
    for var i: usize = 0; i < path.size(); ++i {
        if path.data()[i] == ('/' as u8) || path.data()[i] == ('\\' as u8) {
            lo = i + 1
        }
    }

    for var i: usize = lo; i < path.size(); ++i {
        if path.data()[i] == ('.' as u8) {
            hi = i
        }
    }

    out = "~"
    out += path[lo..hi]

    return out
}

/// A lookup key as a name: the identifier, `op#<kinds>` for an operator (a
/// key packs token kinds, which are fixed by the compiler and not reversible
/// to a spelling), `<ctor>`, `<dtor>`. The interface's name sets and the
/// dependency rows both use this, so a row finds its declarations by string
/// equality.
pub fn incr_key_name(ctx: *ASTContext?, name: DeclName) -> string {
    match name.kind {
        case DeclNameKind::Identifier {
            if ctx == &null {
                return "?"
            }

            var *tbl? = ctx->get_imm_table()
            if tbl == &null {
                return "?"
            }

            return tbl->get_ident(name.payload)
        } case DeclNameKind::Operator {
            return f"op#{name.payload}"
        } case DeclNameKind::Constructor {
            return "<ctor>"
        } case DeclNameKind::Destructor {
            return "<dtor>"
        }
    }

    return "?"
}

/// The key name a declaration is found under, from the declaration: for the
/// ones no table holds (an out-of-line definition) and for an overlay hit,
/// whose key may be an import alias and not the declared name. An operator's
/// is its table key (op_decl_name), without the `l` / `r` fixity marker:
/// `op l++` and `op r++` are found under the name `op ++` is.
pub fn incr_decl_key_name(ctx: *ASTContext, d: *Decl) -> string {
    var *f? = dyn_cast<Declarations::FunctionDecl>(d)
    if f != &null && f->is_operator {
        return incr_key_name(ctx, op_decl_name(f))
    }

    return sema_dump_decl_name(ctx, d)
}

/// One scope of a DeclId: `<kind>:<name>`, with what tells same-named
/// declarations apart: the number of generic parameters, the specialization
/// arguments as written, and for a function its parameter types AS WRITTEN
/// (`self` for the receiver). As written, not as resolved, so the id exists
/// before Sema and survives an edit elsewhere; two spellings of one type are
/// then two ids, which costs a re-check and nothing else.
priv fn _incr_seg(ctx: *ASTContext, d: *Decl) -> string {
    if isa<Declarations::ExtensionDecl>(d) {
        var *e = cast<Declarations::ExtensionDecl>(d)
        var t = if (e->target != &null) => (incr_range_text(ctx, unwrap!(e->target)->range)) else => ""
        // `final` changes what other files may extend, so it is part of the id
        return (if (e->is_final) => ("final-ext:") else => ("ext:")) + t
    }

    var s  = sema_dump_kind_str(d->kind) + ":" + sema_dump_decl_name(ctx, d)
    var gp = decl_generic_params(d)
    if gp.size() > 0 {
        s += f"<{gp.size()}>"
    }

    var sa = decl_spec_args(d)
    if sa.size() > 0 {
        s += "<"
        for var i: usize = 0; i < sa.size(); ++i {
            if i > 0 {
                s += ","
            }

            if !is_null_addr(sa[i]) {
                s += incr_range_text(ctx, sa[i]->range)
            }
        }

        s += ">"
    }

    var *f? = dyn_cast<Declarations::FunctionDecl>(d)
    if f == &null {
        return s
    }

    s += "("
    for var i: usize = 0; i < f->params.size(); ++i {
        var *p = f->params[i]
        if i > 0 {
            s += ","
        }

        if is_null_addr(p) {
            continue
        }

        if p->is_self {
            s += "self"
        } else if p->type_ == &null {
            s += "_"
        } else {
            var t = incr_range_text(ctx, unwrap!(p->type_)->range)
            // A pointer type's range starts at its `*`: the `unsafe` before
            // it is the one written token the text misses, and `f(p: *T)`
            // and `f(p: unsafe *T)` are two overloads.
            if isa_and_present<Types::PointerType>(p->type_)
                && cast<Types::PointerType>(unwrap!(p->type_))->is_unsafe_ptr
                && !has_at(t, 0, "unsafe") {
                t = "unsafe " + t
            }

            s += if (t.size() > 0) => (t) else => "_"
        }

        if p->is_pack {
            s += "..."
        }
    }

    s += ")"
    // A conversion operator is overloaded on its RESULT: `op as` to i32 and
    // to string take the same parameters.
    if f->is_operator && f->return_type != &null && sema_dump_decl_name(ctx, d) == "op as" {
        s += "->" + incr_range_text(ctx, unwrap!(f->return_type)->range)
    }

    return s
}

/// A declaration's DeclId: `<module>#<scope>/.../<decl>`.
///
/// The module is the path of the file the declaration's scope chain ends in,
/// so a member defined out of line in another file has its class's id. An
/// implicit instance is named as its pattern: instances are not identities,
/// (pattern, arguments) is. A C++ declaration has no DeclId (it has a USR);
/// `c++:<name>` only keeps a type string readable.
pub fn incr_decl_id(d_in: *Decl?, psym: *PreprocessorSymbolTable?) -> string {
    var *d? = d_in
    if d == &null {
        return "?"
    }

    if decl_is_instance(d) {
        var *p? = decl_pattern(d)
        if p != &null {
            d = p
        }
    }

    var *ctx? = NameLookup::ctx_of(d)
    if ctx == &null || ctx->tu == &null {
        return "?"
    }

    if unwrap!(ctx->tu)->is_foreign {
        return "c++:" + sema_dump_decl_name(ctx, d)
    }

    var chain                   = _incr_seg(ctx, d)
    var self_mod: *Decl?        = unwrap!(ctx->tu)->module_self
    var dc:       *DeclContext? = d->semantic_dc
    if dc == &null {
        dc = d->lexical_dc
    }

    var depth: usize = 0
    while dc != &null && dc->dc_kind != DeclContextKind::TranslationUnit && depth < 64 {
        var *o? = dc->dc_owner
        // The file's implicit module is the file scope by another handle.
        if o != &null && o != self_mod && o != d {
            chain = _incr_seg(ctx, o) + "/" + chain
        }

        dc = dc->dc_parent
        depth += 1
    }

    return incr_module(ctx, psym) + "#" + chain
}

/// The scope id of `dc` as rows and name sets spell it: "" for a file
/// scope, else its owner's DeclId.
pub fn incr_scope_id(dc: *DeclContext?, psym: *PreprocessorSymbolTable?) -> string {
    if dc == &null || dc->dc_kind == DeclContextKind::TranslationUnit {
        return ""
    }

    var *o? = dc->dc_owner
    if o == &null {
        return ""
    }

    var *tu? = NameLookup::tu_of(dc)
    if tu != &null && tu->module_self != null && (unwrap!(o) as usize) == (unwrap!(tu->module_self) as usize) {
        return ""
    }

    return incr_decl_id(o, psym)
}

/// Every record declaration the canonical type `c_in` mentions, depth
/// first, in the order they appear: a record, then its arguments, then the
/// type it is nested in. A type's structural string, a layout row and a
/// retraction all read records in this order.
pub fn incr_type_records(c_in: *Type?, depth: u32, out: *[*Decl]) {
    if c_in == &null || depth > 24 {
        return
    }

    var *c? = c_in
    if c->canonical != &null {
        c = c->canonical
    }

    match unwrap!(c)->kind {
        case TypeKind::RecordType {
            var *r = cast<RecordType>(unwrap!(c))
            if r->decl != &null {
                out->push(unwrap!(r->decl))
            }

            for var i: usize = 0; i < r->args.size(); ++i {
                incr_type_records(r->args[i], depth + 1, out)
            }

            incr_type_records(r->outer, depth + 1, out)
        } case TypeKind::QualifiedType {
            incr_type_records(cast<QualifiedType>(unwrap!(c))->inner, depth + 1, out)
        } case TypeKind::PointerType {
            incr_type_records(
                cast<Types::PointerType>(unwrap!(c))->pointee,
                depth + 1,
                out,
            )
        } case TypeKind::NullableType {
            incr_type_records(
                cast<Types::NullableType>(unwrap!(c))->inner,
                depth + 1,
                out,
            )
        } case TypeKind::FixedArrayType {
            incr_type_records(
                cast<Types::FixedArrayType>(unwrap!(c))->element,
                depth + 1,
                out,
            )
        } case TypeKind::VectorType {
            incr_type_records(
                cast<Types::VectorType>(unwrap!(c))->element,
                depth + 1,
                out,
            )
        } case TypeKind::SetType {
            incr_type_records(cast<Types::SetType>(unwrap!(c))->element, depth + 1, out)
        } case TypeKind::MapType {
            var *m = cast<Types::MapType>(unwrap!(c))
            incr_type_records(m->key, depth + 1, out)
            incr_type_records(m->value, depth + 1, out)
        } case TypeKind::CXXLValueRefType {
            incr_type_records(
                cast<Types::CXXLValueRefType>(unwrap!(c))->referee,
                depth + 1,
                out,
            )
        } case TypeKind::CXXRValueRefType {
            incr_type_records(
                cast<Types::CXXRValueRefType>(unwrap!(c))->referee,
                depth + 1,
                out,
            )
        } case TypeKind::FunctionPointerType {
            var *f = cast<Types::FunctionPointerType>(unwrap!(c))
            for var i: usize = 0; i < f->params.size(); ++i {
                incr_type_records(f->params[i], depth + 1, out)
            }

            incr_type_records(f->return_type, depth + 1, out)
        } case TypeKind::AssocType {
            var *a = cast<AssocType>(unwrap!(c))
            incr_type_records(a->base, depth + 1, out)
            for var i: usize = 0; i < a->args.size(); ++i {
                incr_type_records(a->args[i], depth + 1, out)
            }
        } default {
            return
        }
    }
}

/// # A file's facts

/// What phase 1 knows about one file, as the strings the dumps print.
pub class FileFacts {
    pub var fid:      u32    = 0
    pub var mod_path: string = ""
    pub var path:     string = "" ///< absolute; the dump writes it relative to its root.
    pub var phase:    string = ""
    pub var hash:     string = "" ///< I(m).
    /// Hash of the file's macro definitions, or "". A macro is expanded in
    /// the importer before it is parsed, so no declaration row can stand for
    /// it: a change here re-checks every file the macros reach.
    pub var macros: string = ""
    /// One JSON object per exported declaration, sorted (each starts with
    /// its id, so the order is the id's).
    pub var decls: [string]
    /// One JSON object per scope with its names, sorted.
    pub var scopes: [string]
    /// Declaration rows of the dependency log found by reading the checked
    /// tree: `<part>\t<DeclId>`, sorted, unique.
    pub var rows: [string]
    /// `decls` and `scopes` again, as the tab-separated lines a plan record
    /// stores and the invalidation rules read (Sema/Incremental/Plan.k):
    /// `id, scope, name, I, body, ext, refs` and `scope, ext, names`, sorted.
    pub var plain_decls:  [string]
    pub var plain_scopes: [string]
    /// The TU's own diagnostics as the run rendered them, in delivery
    /// order, and the files they name a position in besides this one. The
    /// driver fills both when it drains the TU's sink.
    pub var diag:       string   = ""
    pub var diag_files: [string]

    /// A copy of every field; the strings and string vectors are not
    /// copyable by assignment.
    pub fn copy(const self) -> FileFacts {
        var o = FileFacts()
        o.fid          = self.fid
        o.mod_path     = self.mod_path.copy()
        o.path         = self.path.copy()
        o.phase        = self.phase.copy()
        o.hash         = self.hash.copy()
        o.macros       = self.macros.copy()
        o.decls        = copy_strings(self.decls)
        o.scopes       = copy_strings(self.scopes)
        o.rows         = copy_strings(self.rows)
        o.plain_decls  = copy_strings(self.plain_decls)
        o.plain_scopes = copy_strings(self.plain_scopes)
        o.diag         = self.diag.copy()
        o.diag_files   = copy_strings(self.diag_files)
        return o
    }
}

/// Builds one TU's FileFacts at Checked.
///
/// The interface is every declaration a scope's symbol table names
/// (so the name sets and the declarations cannot disagree), every
/// extension's members, and the out-of-line definitions. Visibility
/// does not filter: an importer's lookup finds a `priv` name and
/// reports it, and overload resolution ranks a `priv` candidate
/// before access is checked, so both are facts an importer reads.
pub class IncrFacts derives RecursiveASTVisitor<IncrFacts> {
    pub var  sc:   *SemaContext
    pub var  psym: *PreprocessorSymbolTable?
    priv var _tu:  TypeUtil
    priv var _out: *FileFacts?               = null
    priv var _ids: llvm::DenseMap<u64, u32>
    priv var _idv: [string]
    /// DeclIds of the records the type strings of the entry being built
    /// name: its `refs`, which is what closes a layout row over the layouts
    /// it contains by value.
    priv var _refs:  [string]
    priv var _rows:  llvm::StringMap<u8>
    priv var _lines: [string]            ///< `id\tI\tbody`, what I(m) hashes.
    /// This file's macro expansion records as `invocation start << 32 |
    /// record`, sorted, so one invocation's records are adjacent and in the
    /// order they were emitted. Built on first use: a file that expands no
    /// macro pays one count.
    priv var _exp_keys:  [u64]
    priv var _exp_built: bool                     = false
    priv var _exp_at:    llvm::DenseMap<u64, u32>         ///< invocation start -> _exp_hash slot
    priv var _exp_hash:  [string]

    pub fn IncrFacts(self, sc: *SemaContext, psym: *PreprocessorSymbolTable?) {
        self.sc   = sc
        self.ctx  = sc->ctx
        self.psym = psym
        self._tu  = TypeUtil(sc)
    }

    pub fn run(self, out: *FileFacts?) {
        var *tu? = self.sc->tu
        if tu == &null || out == &null {
            return
        }

        self._out     = out
        out->fid      = self.ctx->fid
        out->mod_path = incr_module(self.ctx, self.psym)
        out->phase    = sema_dump_phase_str(self.sc->phase)
        if !is_null_addr(self.ctx->sm) {
            out->path = self.ctx->sm->get_filename(self.ctx->fid)
        }

        var root: *DeclContext = tu
        self._scope(root, "", "")
        self._extensions(root)
        for var i: usize = 0; i < tu->out_of_line.size(); ++i {
            var *d = *tu->out_of_line.get(i)
            if !is_null_addr(d) {
                self._entry(
                    d,
                    incr_scope_id(d->semantic_dc, self.psym),
                    incr_decl_key_name(self.ctx, d),
                    "",
                )
            }
        }

        out->decls.sort()
        out->scopes.sort()
        out->plain_decls.sort()

        out->plain_scopes.sort()

        self._lines.sort()
        var mac: string = ""
        for var i: usize = 0; i < tu->macros.size(); ++i {
            var *md = *tu->macros.get(i)
            if is_null_addr(md) {
                continue
            }

            // The body is a raw token span of its own, outside the range.
            mac += incr_range_text(self.ctx, md->range)
            var *mm? = dyn_cast<Declarations::MacroDecl>(md)
            if mm != &null {
                mac += "|" + incr_range_text(self.ctx, mm->body_span)
            }

            // range starts at `macro`, so the keyword is not in its text;
            // who may import the macro is (an importer's expansion can change)
            mac += "|" + self._vis(md, tu)
            mac += "\n"
        }

        if mac.size() > 0 {
            out->macros = incr_hash(mac)
        }

        var all: string = out->mod_path.copy() + "\n" + out->macros + "\n"
        for var i: usize = 0; i < self._lines.size(); ++i {
            all += self._lines[i]
            all += "\n"
        }

        for var i: usize = 0; i < out->scopes.size(); ++i {
            all += out->scopes[i]
            all += "\n"
        }

        out->hash = incr_hash(all)

        // The declaration rows: only when this TU is being logged, and only
        // over a tree whose types exist.
        if tu->dep_log != &null && tu->program != &null {
            RecursiveASTVisitor<IncrFacts>::run(self, tu)
            out->rows.sort()
        }
    }

    /// # Identity, cached

    priv fn _id(self, d: *Decl?) -> string {
        var it = self._ids.find((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64)
        if it != self._ids.end() {
            return self._idv[it->second as usize].copy()
        }

        var s = incr_decl_id(d, self.psym)
        self._ids[(if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64] = (self._idv.size() as u32)
        self._idv.push(s.copy())
        return s
    }

    /// # Types, structurally

    /// A type's structural string: the canonical type as Kairo writes it,
    /// then the DeclId of every record in it, in the order they appear. The
    /// printed half gives the shape and the arguments; the ids are what make
    /// two records of one name in two modules two strings. Canonical, so an
    /// alias is its target and a change of the target moves every hash that
    /// reads the alias.
    priv fn _tstr(self, t: *Type?) -> string {
        if t == &null {
            return "<none>"
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        var decls: [*Decl]
        incr_type_records(c, 0, &decls)
        var s = self._tu.str_plain(c) + "@"
        for var i: usize = 0; i < decls.size(); ++i {
            if i > 0 {
                s += ","
            }

            var id = self._id(decls[i])
            s += id
            self._refs.push(id)
        }

        return s
    }

    priv fn _canon(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        if t->canonical != &null {
            return t->canonical
        }

        return t
    }

    /// # The interface

    priv fn _vis(self, d: *Decl, home: *TranslationUnit? = null) -> string {
        var v = d->visibility
        if v == VisibilityKind::None {
            v = default_visibility_of(d, home)
        }

        return f"v{v as u8}"
    }

    /// Every name `dc` declares, each declaration under it, and the scopes
    /// those own. `ext` is the extended type when `dc` is an extension's.
    priv fn _scope(self, dc: *DeclContext?, const scope: string, const ext: string) {
        if dc == &null || dc->dc_symbols == &null {
            return
        }

        var entries: [SymbolTable::Entry]
        unwrap!(dc->dc_symbols)->collect_entries(&entries)
        var names: [string]
        for var i: usize = 0; i < entries.size(); ++i {
            var nm = incr_key_name(self.ctx, entries[i].name)
            names.push(nm.copy())
            var *cell = entries[i].cell
            if is_null_addr(cell) {
                continue
            }

            for var j: usize = 0; j < cell->size(); ++j {
                var *d? = cell->get(j)
                // A table can name a declaration of another file (a C++
                // binding); that file's interface lists it.
                if d == &null || NameLookup::ctx_of(d) != self.ctx {
                    continue
                }

                self._entry(d, scope, nm, ext)
                var *sub? = NameLookup::context_of(d)
                // The implicit module shares the file's table: same scope.
                if sub != &null
                    && sub != dc
                    && sub->dc_symbols != dc->dc_symbols
                    && !isa<Declarations::ExtensionDecl>(d) {
                    self._scope(sub, self._id(d), "")
                }
            }
        }

        names.sort()
        var s = "{\"scope\": " + incr_json(scope) + ", \"ext\": " + incr_json(
            ext,
        ) + ", \"names\": ["
        for var i: usize = 0; i < names.size(); ++i {
            if i > 0 {
                s += ", "
            }

            s += incr_json(names[i])
        }

        s += "]}"
        unwrap!(self._out)->scopes.push(s)
        var pn = ""
        for var i: usize = 0; i < names.size(); ++i {
            if i > 0 {
                pn += "\x1f"
            }

            pn += names[i]
        }

        unwrap!(self._out)->plain_scopes.push(scope.copy() + "\t" + ext + "\t" + pn)
    }

    /// Extensions are in no table (an `extend` has no name), so they are
    /// found the way MemberLookup indexes them: in declaration order, through
    /// modules, visibility groups and eval blocks.
    priv fn _extensions(self, dc: *DeclContext?) {
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *d = *dc->dc_decls.get(i)
            if !is_null_addr(d) {
                self._extension_in(d)
            }
        }
    }

    priv fn _extension_in(self, d: *Decl) {
        if isa<Declarations::ExtensionDecl>(d) {
            var *e  = cast<Declarations::ExtensionDecl>(d)
            var ext = "type:?"
            var *c? = self._canon(e->target)
            if c != &null {
                if isa<QualifiedType>(c) {
                    c = self._canon(cast<QualifiedType>(c)->inner)
                }

                // A record is extended by DECLARATION (`extend <T> Vec<T>`
                // adds to every Vec<X>), anything else by its exact type.
                if c != &null && isa<RecordType>(c) && cast<RecordType>(c)->decl != &null {
                    ext = self._id(cast<RecordType>(c)->decl)
                } else if c != &null {
                    ext = "type:" + self._tu.str_plain(c)
                }
            }

            self._scope(e, self._id(d), ext)

            return
        }

        if isa<Declarations::ModuleDecl>(d) {
            self._extensions(cast<Declarations::ModuleDecl>(d))

            return
        }

        if isa<Declarations::VisibilityGroupDecl>(d) {
            var *g = cast<Declarations::VisibilityGroupDecl>(d)
            for var i: usize = 0; i < g->members.size(); ++i {
                if !is_null_addr(g->members[i]) {
                    self._extension_in(g->members[i])
                }
            }

            return
        }

        if isa<Declarations::EvalBlockDecl>(d) {
            var *b = cast<Declarations::EvalBlockDecl>(d)
            for var i: usize = 0; i < b->body.size(); ++i {
                if !is_null_addr(b->body[i]) {
                    self._extension_in(b->body[i])
                }
            }
        }
    }

    /// # Text a fact hashes

    /// [a, b) as written, whitespace-normalized, then what every macro
    /// invocation in it expanded to. Every token an expansion emits reads at
    /// its invocation, so the written text alone is `mk!()` whatever the
    /// macro's body says, and an edit of an imported macro would leave the
    /// facts of the declarations it makes unchanged. Identity (DeclIds) keeps
    /// the written text: incr_range_text.
    priv fn _text(self, a: SourceLocation, b: SourceLocation) -> string {
        return incr_norm(incr_text(self.ctx, a, b)) + self._expansions(a, b)
    }

    priv fn _range_text(self, r: SourceRange) -> string {
        return self._text(r.start, r.end)
    }

    /// `|x:<hash>` per macro invocation starting in [a, b), in source order.
    /// A range that collapsed (b at or before a) is a node a macro made: all
    /// its tokens sit at the invocation, so it takes the invocation starting
    /// at a and every invocation inside its text. A header [start, body) of
    /// a function a macro made is one.
    priv fn _expansions(self, a: SourceLocation, b: SourceLocation) -> string {
        var out: string = ""
        if !a.is_valid() {
            return out
        }

        self._index_expansions()
        var n = self._exp_keys.size()
        if n == 0 {
            return out
        }

        var lo        = a.raw() as u64
        var hi        = lo + 1
        var collapsed = true
        if b.is_valid() && b.raw() > a.raw() {
            hi        = b.raw()
            collapsed = false
        }

        // lower bound of lo << 32
        var i: usize = 0
        var j        = n
        while i < j {
            var mid = i + (j - i) / 2
            if (self._exp_keys[mid] >> 32) < lo {
                i = mid + 1
            } else {
                j = mid
            }
        }

        // collapsed: the whole invocation, so an argument that is itself an
        // invocation (`mk!(DEF!)`, expanded first and kept at its own place)
        // comes along
        if collapsed && i < n && (self._exp_keys[i] >> 32) == lo {
            var unsafe *info = self._exp_record(i)
            if info != &null
                && info->invoke_range.end.is_valid()
                && (info->invoke_range.end.raw() as u64) > lo {
                hi = info->invoke_range.end.raw()
            }
        }

        while i < n && (self._exp_keys[i] >> 32) < hi {
            var at  = self._exp_keys[i] >> 32
            var end = i
            while end < n && (self._exp_keys[end] >> 32) == at {
                end += 1
            }

            out += "|x:" + self._expansion_hash(i, end)
            i = end
        }

        return out
    }

    priv fn _index_expansions(self) {
        if self._exp_built {
            return
        }

        self._exp_built = true
        var *tbl? = self.ctx->get_imm_table()
        if tbl == &null {
            return
        }

        var n = tbl->expansion_count()
        for var i: u32 = 0; i < n; ++i {
            var unsafe *info = tbl->get<Immediate::MacroExpansionInfo>(i)
            if info != &null && info->invoke_range.start.is_valid() {
                self._exp_keys.push(
                    ((info->invoke_range.start.raw() as u64) << 32) | (i as u64),
                )
            }
        }

        self._exp_keys.sort_unstable()
    }

    /// The record behind key k of _exp_keys.
    priv fn _exp_record(self, k: usize) -> unsafe *Immediate::MacroExpansionInfo {
        var *tbl? = self.ctx->get_imm_table()
        if tbl == &null {
            return &null
        }

        return tbl->get<Immediate::MacroExpansionInfo>(
            (self._exp_keys[k] & 0xFFFFFFFF) as u32,
        )
    }

    /// The hash of what one invocation emitted, keys [i, end) of
    /// _exp_keys: each token's own text (a body token's in the macro's file,
    /// an argument's in this one), in emission order. Once per invocation: a
    /// macro that makes many declarations is asked for once per node.
    priv fn _expansion_hash(self, i: usize, end: usize) -> string {
        var at = self._exp_keys[i] >> 32
        var it = self._exp_at.find(at)
        if it != self._exp_at.end() {
            return self._exp_hash[it->second as usize].copy()
        }

        var t: string = ""
        for var k: usize = i; k < end; ++k {
            var unsafe *info = self._exp_record(k)
            if info != &null {
                t += incr_text(
                    self.ctx,
                    info->def_range.start,
                    info->def_range.end,
                )

                t += " "
            }
        }

        var h = incr_hash(incr_norm(t))
        self._exp_at[at] = self._exp_hash.size() as u32
        self._exp_hash.push(h.copy())
        return h
    }

    /// Where a function's body starts, or its end when it has none.
    priv fn _body_start(self, f: *Declarations::FunctionDecl) -> SourceLocation {
        if f->body_kind == Declarations::FnBodyKind::Block && f->body_block != &null {
            return unwrap!(f->body_block)->range.start
        }

        if f->body_kind == Declarations::FnBodyKind::Expr && f->body_expr != &null {
            return unwrap!(f->body_expr)->range.start
        }

        return f->range.end
    }

    /// A function's signature: its header as written (generic parameters and
    /// bounds, parameter names, modes and defaults, `requires`, the declared
    /// panic set), then what Sema resolved or inferred of it: each
    /// parameter's and the return's canonical type, the solved panic set,
    /// the modifiers and the generator bits.
    priv fn _fn_sig(self, f: *Declarations::FunctionDecl) -> string {
        var s = self._text(f->range.start, self._body_start(f))

        s += f"|m{f->modifiers as u16}|k{f->body_kind as u8}|t{f->transfer as u8}|c{f->call_conv}"
        s += f"|g{f->is_generator as u8}{f->has_yield as u8}{f->is_noreturn as u8}{f->is_variadic as u8}{f->no_unwind as u8}"
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            s += f"|p{p->mode as u8}{p->is_const as u8}:" + self._tstr(p->type_)
        }

        s += "|->" + self._tstr(f->return_type)
        s += f"|panic{f->panic_state as u8}"
        for var i: usize = 0; i < f->panic_set.size(); ++i {
            s += "," + self._tstr(f->panic_set[i])
        }

        s += "/"
        for var i: usize = 0; i < f->panic_eff.size(); ++i {
            s += "," + self._tstr(f->panic_eff[i])
        }

        return s
    }

    priv fn _fn_body(self, f: *Declarations::FunctionDecl) -> string {
        var at = self._body_start(f)
        var t  = self._text(at, f->range.end)
        if t.size() == 0 {
            return ""
        }

        return incr_hash(t)
    }

    priv fn _field(self, fd: *Declarations::FieldDecl) -> string {
        return sema_dump_decl_name(self.ctx, fd) + "|" + self._vis(
            fd,
        ) + f"|s{fd->storage as u8}|" + self._range_text(fd->range) + "|" + self._tstr(
            fd->type_,
        )
    }

    priv fn _edges(self,
                   const tag:   string,
                   const edges: FrozenList<Declarations::InheritEdge>) -> string {
        var s: string = ""
        for var i: usize = 0; i < edges.size(); ++i {
            var e = edges[i]
            s += "|" + tag + f"{e.visibility}{e.is_virtual as u8}:" + self._tstr(
                e.base,
            )
        }

        return s
    }

    /// A type's layout: everything an importer reads of it WITHOUT a name
    /// lookup in its scope. Generic parameters and bounds, bases and
    /// implemented interfaces, fields in order, variants with their folded
    /// values and payloads, and the members found by role and not by name
    /// (constructors, the destructor, operators, and methods that are pure
    /// virtual, defaulted or deleted). A method found by name is a name
    /// row's business and is not here: adding one must not invalidate every
    /// file that holds a value of the type.
    priv fn _layout(self, d: *Decl) -> string {
        var s: string = ""
        var gp        = decl_generic_params(d)
        for var i: usize = 0; i < gp.size(); ++i {
            if !is_null_addr(gp[i]) {
                s += "|g:" + self._range_text(gp[i]->range)
            }
        }

        var *rq? = decl_requires_clause(d)
        if rq != &null {
            s += "|rq:" + self._range_text(rq->range)
        }

        var bases = decl_bases(d)
        s += self._edges("b", bases)
        var fields  = decl_fields(d)
        var methods = decl_methods(d)
        if isa<Declarations::ClassDecl>(d) {
            var *c = cast<Declarations::ClassDecl>(d)
            s += self._edges("i", c->implements)
            s += f"|cf{c->is_final as u8}{c->is_abstract as u8}"
        } else if isa<Declarations::StructDecl>(d) || isa<Declarations::UnionDecl>(d) {
            var impls = decl_implements(d)
            s += self._edges("i", impls)
        } else if isa<Declarations::InterfaceDecl>(d) {
            // A requirement is read by every conformer, whether or not it
            // names it: all of them are layout.
            var *c = cast<Declarations::InterfaceDecl>(d)
            for var i: usize = 0; i < c->methods.size(); ++i {
                if !is_null_addr(c->methods[i]) {
                    s += "|r:" + self._fn_sig(c->methods[i])
                }
            }
        } else if isa<Declarations::EnumDecl>(d) {
            var *en = cast<Declarations::EnumDecl>(d)
            s += "|u:" + self._tstr(en->underlying) + f"|ef{en->is_adt as u8}{en->is_open as u8}"
            for var i: usize = 0; i < en->variants.size(); ++i {
                var *v = en->variants[i]
                if is_null_addr(v) {
                    continue
                }

                s += "|v:" + self._variant(v)
            }
        }

        for var i: usize = 0; i < fields.size(); ++i {
            if !is_null_addr(fields[i]) {
                s += "|f:" + self._field(fields[i])
            }
        }

        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) {
                continue
            }

            var by_role = m->is_operator
                || m->body_kind == Declarations::FnBodyKind::Virtual
                || m->body_kind == Declarations::FnBodyKind::Default
                || m->body_kind == Declarations::FnBodyKind::Delete
                || sema_dump_decl_name(self.ctx, m) == sema_dump_decl_name(
                    self.ctx,
                    d,
                )

            if by_role {
                s += "|m:" + self._fn_sig(m)
            }
        }

        return s
    }

    priv fn _variant(self, v: *Declarations::EnumVariantDecl) -> string {
        var s = self._range_text(
            v->range,
        ) + f"|{v->value.ok as u8}{v->value.neg as u8}:{v->value.mag}"
        for var i: usize = 0; i < v->payload.size(); ++i {
            if !is_null_addr(v->payload[i]) {
                s += "," + self._tstr(v->payload[i]->type_)
            }
        }

        return s
    }

    /// One exported declaration: its row in the interface.
    priv fn _entry(self, d: *Decl, const scope: string, const name: string, const ext: string) {
        self._refs.clear()
        var kind         = sema_dump_kind_str(d->kind)
        var facts        = kind.copy() + "|" + name + "|" + self._vis(d)
        var body: string = ""
        if isa<Declarations::FunctionDecl>(d) {
            var *f = cast<Declarations::FunctionDecl>(d)
            facts += "|" + self._fn_sig(f)
            body = self._fn_body(f)
            // `inline` asks every importer to compile the body: it is
            // interface, whoever calls it.
            if ((f->modifiers as u16) & (Declarations::FnModifier::IsInline as u16)) != 0 {
                facts += "|inline:" + body
            }
        } else if isa<Declarations::VariableDecl>(d) {
            // The initializer is in the text: an importer folds a constant
            // through it.
            var *v = cast<Declarations::VariableDecl>(d)
            facts += f"|s{v->storage as u8}{v->const_binding as u8}|" + self._range_text(
                v->range,
            ) + "|" + self._tstr(v->type_)
        } else if isa<Declarations::FieldDecl>(d) {
            facts += "|" + self._field(cast<Declarations::FieldDecl>(d))
        } else if isa<Declarations::EnumVariantDecl>(d) {
            facts += "|" + self._variant(cast<Declarations::EnumVariantDecl>(d))
        } else if isa<Declarations::TypeAliasDecl>(d) {
            var *a = cast<Declarations::TypeAliasDecl>(d)
            facts += "|" + self._range_text(a->range) + "|" + self._tstr(
                a->aliased,
            )
        } else if !isa<Declarations::ModuleDecl>(d) {
            facts += self._layout(d)
        }

        var id = self._id(d)
        var ih = incr_hash(facts)
        var row = "{\"id\": " + incr_json(id) + ", \"scope\": " + incr_json(
            scope,
        ) + ", \"name\": " + incr_json(name) + ", \"kind\": " + incr_json(
            kind,
        ) + ", \"I\": " + incr_json(ih) + ", \"body\": " + incr_json(body)
        if ext.size() > 0 {
            row += ", \"ext\": " + incr_json(ext)
        }

        self._refs.sort()
        row += ", \"refs\": ["
        var last:  string = ""
        var first         = true
        var prefs: string = ""
        for var i: usize = 0; i < self._refs.size(); ++i {
            if self._refs[i] == last || self._refs[i] == id {
                continue
            }

            last = self._refs[i].copy()
            if !first {
                row += ", "
                prefs += "\x1f"
            }

            first = false
            row += incr_json(last)
            prefs += last
        }

        unwrap!(self._out)->decls.push(row.copy() + "]}")
        unwrap!(self._out)->plain_decls.push(
            id.copy() + "\t" + scope + "\t" + name + "\t" + ih + "\t" + body + "\t" + ext + "\t" + prefs,
        )

        self._lines.push(id.copy() + "\t" + ih + "\t" + body)
    }

    /// # Declaration rows, from the checked tree

    priv fn _row(self, const part: string, d: *Decl?) {
        if d == &null {
            return
        }

        var *dctx? = NameLookup::ctx_of(d)
        if dctx == &null || dctx == self.ctx || dctx->tu == &null || unwrap!(dctx->tu)->is_foreign {
            return
        }

        var k = part.copy() + "\t" + self._id(d)
        if self._rows.count(kairo::sref(k)) > 0 {
            return
        }

        self._rows.try_emplace(kairo::sref(k), (1 as u8))
        unwrap!(self._out)->rows.push(k)
    }

    /// A value of a type is a read of the type's layout: its size, whether
    /// it copies, what initializes it, which variants a match must cover.
    priv fn _note_type(self, t: *Type?) {
        if t == &null {
            return
        }

        var decls: [*Decl]
        incr_type_records(t, 0, &decls)
        for var i: usize = 0; i < decls.size(); ++i {
            self._row("layout", decls[i])
        }
    }

    /// A resolved reference reads the declaration's signature, and its body
    /// when an importer compiles the body: a generic, a member of a generic
    /// type, an `inline` or `eval` function.
    priv fn _note_decl(self, d: *Decl?) {
        if d == &null {
            return
        }

        self._row("sig", d)
        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        if f == &null {
            return
        }

        var m = f->modifiers as u16
        var reads = (Declarations::FnModifier::IsInline as u16) | (Declarations::FnModifier::IsEval as u16) | (Declarations::FnModifier::IsConstexpr as u16)
        if (m & reads) != 0
            || decl_generic_params(d).size() > 0
            || decl_in_generic_owner(d)
            || decl_is_instance(d) {
            self._row("body", d)
        }
    }

    fn visit_type(self, n: *Type) -> bool {
        self._note_type(n)
        return true
    }

    fn visit_expr(self, n: *Expr) -> bool {
        if is_null_addr(n) {
            return true
        }

        self._note_type(n->type_)
        self._note_decl(self.sc->implicit_conv_of(n))

        return true
    }

    fn visit_decl(self, n: *Decl) -> bool {
        if is_null_addr(n) {
            return true
        }

        // The inferred slots hold canonical nodes no type walk reaches.
        if isa<Declarations::VariableDecl>(n) {
            self._note_type(cast<Declarations::VariableDecl>(n)->type_)
        } else if isa<Declarations::FunctionDecl>(n) {
            self._note_type(cast<Declarations::FunctionDecl>(n)->return_type)
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if !is_null_addr(n) {
            self._note_decl(n->resolved_decl)
            self._note_decl(n->variant_decl)
        }

        return true
    }

    /// operators, `op ()` and a `for` over `op in` call a fn no name node is
    /// bound to (same for an `@implicit op as`, in visit_expr, and a chain
    /// hop's conversion), and each call reads the callee's signature. the
    /// operator nodes and the `for` read its solved panic set too
    /// (EffectPropagation), which lives on the definition. needs its own sig
    /// row: the lookup's name row only reads the entries the scope's own
    /// file lists, and a definition out of line in another file is listed
    /// under that file, so without this row a change to its panic set
    /// re-checks no caller. constructions need none: a ctor never panics,
    /// and the rest of its signature is the in-class one, which the `<ctor>`
    /// name row reads.
    fn visit_unary_operator_expr(self, n: *UnaryOperatorExpr) -> bool {
        self._note_decl(n->resolved_op)
        return true
    }

    fn visit_binary_operator_expr(self, n: *BinaryOperatorExpr) -> bool {
        self._note_decl(n->resolved_op)
        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        self._note_decl(n->resolved_op)
        return true
    }

    fn visit_subscript_expr(self, n: *SubscriptExpr) -> bool {
        self._note_decl(n->resolved_op)
        return true
    }

    fn visit_type_cast_expr(self, n: *TypeCastExpr) -> bool {
        self._note_decl(n->resolved_op)
        return true
    }

    fn visit_call_expr(self, n: *CallExpr) -> bool {
        self._note_decl(n->functor_op)
        return true
    }

    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        self._note_decl(n->iter_op)
        return true
    }

    fn traverse_chain_expr(self, n: *ChainExpr) -> *ChainExpr {
        if is_null_addr(n) {
            return n
        }

        var *out = RecursiveASTVisitor<IncrFacts>::traverse_chain_expr(self, n)

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if is_null_addr(st) {
                continue
            }

            self._note_decl(st->resolved_decl)
            self._note_decl(st->hop_conv)
            self._note_type(st->resolved_type)
        }

        return out
    }
}

/// # A file's dependency rows

/// One file's resolved dependency log, as the strings --dump-deps
/// prints. Everything is sorted and unique.
pub class FileDeps {
    /// `{"module", "scope", "name"}` objects: a lookup that consulted that
    /// scope of that file, found or not.
    pub var names: [string]
    /// `names` again as `<module>\t<scope>\t<name>`, for a plan record.
    pub var plain_names: [string]
    /// Overlay probes: `<module of the overlay's file>\t<name>`. The overlay
    /// of a file stands for the file scope of every file in its `surface`.
    pub var overlay: [string]
    /// `<part>\t<DeclId>` rows the hooks logged (bodies).
    pub var rows: [string]
    /// The modules whose file scopes this file's overlay folds: its imports,
    /// and what they re-export, transitively.
    pub var surface: [string]
}

priv fn _incr_unique(@inout v: [string]) {
    v.sort()
    var out: [string]
    for var i: usize = 0; i < v.size(); ++i {
        if i == 0 || v[i] != v[i - 1] {
            out.push(v[i].copy())
        }
    }

    v = out
}

priv fn _incr_name_row(const mod_name: string, const scope: string, const name: string) -> string {
    return "{\"module\": " + incr_json(mod_name) + ", \"scope\": " + incr_json(
        scope,
    ) + ", \"name\": " + incr_json(name) + "}"
}

/// The files whose file scope `tu`'s overlay can hold names of: everything
/// it imports, and from there on only what is re-exported. A header is
/// listed only as the header of a `pub` / `prot` ffi import, `ffi:<module>`,
/// and never walked: header content is keyed whole, but whether a file
/// re-exports it is the file's surface, so flipping the `pub` re-checks the
/// readers of that file's overlay (R2).
priv fn _incr_surface(tu:   *TranslationUnit?,
                      g:    *GlobalDisambigTable,
                      psym: *PreprocessorSymbolTable?,
                      out:  *[string]) {
    var seen                     = llvm::DenseSet<u64>()
    var work: [*TranslationUnit]
    var first                    = true
    work.push(unwrap!(tu))
    seen.insert(tu as usize as u64)
    while work.size() > 0 {
        var *cur        = work.remove(work.size() - 1)
        var fids: [u32]
        // parallel to fids: reached through a re-exporting import. An
        // ffi import's closure edges carry it as well, so only the
        // import's own header (resolved_fid) is marked.
        var reexp: [bool]
        for var i: usize = 0; i < cur->import_edges.size(); ++i {
            var *e = cur->import_edges.get(i)
            if first || e->decl == &null || unwrap!(e->decl)->is_public() || unwrap!(e->decl)->is_protected() {
                fids.push(e->target_fid)
                reexp.push(false)
            }
        }

        for var i: usize = 0; i < cur->imports.size(); ++i {
            var *imp? = dyn_cast<Declarations::ImportDecl>(*cur->imports.get(i))

            if imp == &null || imp->resolved_fid == 0 || imp->untaken {
                continue
            }

            var re = imp->is_public() || imp->is_protected()
            if first || re || imp->is_prelude {
                fids.push(imp->resolved_fid)
                reexp.push(re)
            }
        }

        first = false
        for var i: usize = 0; i < fids.size(); ++i {
            var *c? = g->get_context(fids[i])
            if c == &null || c->tu == &null {
                continue
            }

            if unwrap!(c->tu)->is_foreign {
                if reexp[i] {
                    out->push("ffi:" + incr_module(c, psym))
                }

                continue
            }

            if seen.contains(unwrap!(c->tu) as usize as u64) {
                continue
            }

            seen.insert(unwrap!(c->tu) as usize as u64)
            work.push(unwrap!(c->tu))
            out->push(incr_module(c, psym))
        }
    }

    _incr_unique(&*out)
}

/// Turns `tu`'s raw DepLog into rows. `overlays` maps an overlay's address
/// to the TU it belongs to (the log holds the address only).
pub fn incr_resolve_deps(tu:       *TranslationUnit?,
                         g:        *GlobalDisambigTable,
                         psym:     *PreprocessorSymbolTable?,
                         overlays: *llvm::DenseMap<u64, *TranslationUnit>,
                         out:      *FileDeps?) {
    if tu == &null || out == &null {
        return
    }

    _incr_surface(tu, g, psym, &out->surface)
    var unsafe *log = tu->dep_log
    if log == &null {
        return
    }

    for var i: usize = 0; i < log->tables.size(); ++i {
        var *tbl  = unsafe ((log->tables[i] as usize as unsafe *SymbolTable) as *SymbolTable)
        var *dc   = unsafe ((tbl->dep_scope as unsafe *DeclContext) as *DeclContext)
        var *src? = NameLookup::tu_of(dc)
        // A C++ header's scope: a header is keyed by its own hash, whole.
        if src == &null || src == tu || src->is_foreign {
            continue
        }

        var key  = log->table_keys[i]
        var name = DeclName::ident(0)
        name.kind    = (((key >> 32 & 0xFF) as u8) as DeclNameKind)
        name.payload = ((key & 0xFFFFFFFF) as u32)
        out->names.push(
            _incr_name_row(
                incr_module(src->ctx, psym),
                incr_scope_id(dc, psym),
                incr_key_name(src->ctx, name),
            ),
        )

        out->plain_names.push(
            incr_module(src->ctx, psym) + "\t" + incr_scope_id(dc, psym) + "\t" + incr_key_name(
                src->ctx,
                name,
            ),
        )
    }

    for var i: usize = 0; i < log->spelled_tables.size(); ++i {
        var *tbl = unsafe ((log->spelled_tables[i] as usize as unsafe *SymbolTable) as *SymbolTable)
        var *dc   = unsafe ((tbl->dep_scope as unsafe *DeclContext) as *DeclContext)
        var *src? = NameLookup::tu_of(dc)
        if src == &null || src == tu || src->is_foreign {
            continue
        }

        out->names.push(
            _incr_name_row(
                incr_module(src->ctx, psym),
                incr_scope_id(dc, psym),
                log->spelled_names[i],
            ),
        )

        out->plain_names.push(
            incr_module(src->ctx, psym) + "\t" + incr_scope_id(
                dc,
                psym,
            ) + "\t" + log->spelled_names[i],
        )
    }

    for var i: usize = 0; i < log->overlays.size(); ++i {
        var it = overlays->find(log->overlays[i])
        if it == overlays->end() {
            continue
        }

        var *home = it->second
        if is_null_addr(home) || is_null_addr(home->ctx) || home->import_overlay == &null {
            continue
        }

        var *imms? = home->ctx->get_imm_table()
        var key    = (log->overlay_keys[i] & 0xFFFFFFFF) as u32
        if imms == &null || key == u32::MAX {
            continue
        }

        out->overlay.push(
            incr_module(home->ctx, psym) + "\t" + imms->get_ident(key),
        )

        // A hit also reads what it found, under the DECLARED name: the key
        // may be an import alias, which the sources' name sets do not hold.
        var *cell? = unwrap!(home->import_overlay)->lookup_ident(key)
        if cell == &null {
            continue
        }

        for var j: usize = 0; j < cell->size(); ++j {
            var *d?    = cell->get(j)
            var *dctx? = NameLookup::ctx_of(d)
            if d == &null
                || dctx == &null
                || dctx->tu == &null
                || dctx->tu == tu
                || unwrap!(dctx->tu)->is_foreign {
                continue
            }

            var *sdc? = d->semantic_dc
            if sdc == &null {
                sdc = d->lexical_dc
            }

            out->names.push(
                _incr_name_row(
                    incr_module(dctx, psym),
                    incr_scope_id(sdc, psym),
                    incr_decl_key_name(dctx, d),
                ),
            )

            out->plain_names.push(
                incr_module(dctx, psym) + "\t" + incr_scope_id(
                    sdc,
                    psym,
                ) + "\t" + incr_decl_key_name(dctx, d),
            )
        }
    }

    for var i: usize = 0; i < log->bodies.size(); ++i {
        var *d     = unsafe ((log->bodies[i] as usize as unsafe *Decl) as *Decl)
        var *dctx? = NameLookup::ctx_of(d)
        if dctx == &null || dctx->tu == &null || dctx->tu == tu || unwrap!(dctx->tu)->is_foreign {
            continue
        }

        out->rows.push("body\t" + incr_decl_id(d, psym))
    }

    _incr_unique(&out->names)
    _incr_unique(&out->plain_names)
    _incr_unique(&out->overlay)
    _incr_unique(&out->rows)
}
