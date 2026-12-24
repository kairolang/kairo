/// --- The Kairo Project ---------------- AST/Context/TranslationUnit.k --- ///
///
///   Root AST node for a single file. Wraps a Program (the item list) with
///   file-level metadata: attributes, imports, diagnostic stats, lazy body
///   tracking slots for future incremental work.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// -------------------------------------------------------------------------- ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::DepLog::DepLog
import AST::Context::DisambigTable::{
    DisambigEntry,
    DisambigTable,
}
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::ImportOverlay::ImportOverlay
import AST::Context::SymbolTable::OverloadCell
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::Declarations::{
    ExtensionDecl,
    ImportDecl,
    ModuleDecl,
}
import AST::Node::Program::Program
import Driver::TUStage::TUStage // standalone enum, no imports of its own; no cycle
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Macro::Sentinel::MacroSentinel
import Memory::ArenaList::ArenaList
import Resolution::ModulePath::ModulePath
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenText::sentinel_text

/// One panic site of a TU (TranslationUnit::panic_sites): its id, the
/// 64-bit hash of the `file:line:col` its record prints, which names the
/// record, and where it is, which EmitIR renders as file, line and column.
pub class PanicSiteRec {
    pub var id:  u32            = 0
    pub var key: u64            = 0
    pub var at:  SourceLocation
    pub fn PanicSiteRec(self) { }
}

pub enum ParentKind derives u8 {
    None,
    Expr,
    Stmt,
    Decl,
    Type,
    TranslationUnit,
    Hoisted,
}

/// Tagged pointer to the parent of an AST node.
/// Covers every node kind that can legally contain another node.
/// Sentinel: `ParentKind::None` with null pointer = no parent (root or orphan).
pub class ParentRef {
    pub var kind: ParentKind   = ParentKind::None
    pub var ptr:  unsafe *void

    fn ParentRef(self) {
        self.kind = ParentKind::None
        self.ptr  = &null
    }

    pub static fn none() -> ParentRef {
        var r = ParentRef()
        return r
    }

    static fn from_expr(e: *Expr) -> ParentRef {
        var r = ParentRef()
        r.kind = ParentKind::Expr
        r.ptr  = unsafe (e as unsafe *void)
        return r
    }

    static fn from_stmt(s: *Stmt) -> ParentRef {
        var r = ParentRef()
        r.kind = ParentKind::Stmt
        r.ptr  = unsafe (s as unsafe *void)
        return r
    }

    pub static fn from_decl(d: *Decl?) -> ParentRef {
        var r = ParentRef()
        r.kind = ParentKind::Decl
        r.ptr  = (if (d != null) => (unsafe (unwrap!(d) as unsafe *void)) else => &null)
        return r
    }

    static fn from_type(t: *Type) -> ParentRef {
        var r = ParentRef()
        r.kind = ParentKind::Type
        r.ptr  = unsafe (t as unsafe *void)
        return r
    }

    static fn from_tu(tu: *TranslationUnit) -> ParentRef {
        var r = ParentRef()
        r.kind = ParentKind::TranslationUnit
        r.ptr  = unsafe (tu as unsafe *void)
        return r
    }

    pub static fn from_hoisted(e: *DisambigEntry?) -> ParentRef {
        var r = ParentRef()
        r.kind = ParentKind::Hoisted
        r.ptr  = (if (e != null) => (unsafe (unwrap!(e) as unsafe *void)) else => &null)
        return r
    }

    fn is_none(self) -> bool {
        return self.kind == ParentKind::None
    }

    fn as_hoisted(self) -> *DisambigEntry {
        eval if !defined!(NDEBUG) {
            if !(self.kind == ParentKind::Hoisted) {
                kairo::std::ice_fail(
                    "assertion failed: self.kind == ParentKind::Hoisted",
                )
            }
        }

        return unsafe (self.ptr as unsafe *DisambigEntry as *DisambigEntry)
    }

    fn as_expr(self) -> *Expr {
        eval if !defined!(NDEBUG) {
            if !(self.kind == ParentKind::Expr) {
                kairo::std::ice_fail(
                    "assertion failed: self.kind == ParentKind::Expr",
                )
            }
        }

        return unsafe (self.ptr as unsafe *Expr as *Expr)
    }

    fn as_stmt(self) -> *Stmt {
        eval if !defined!(NDEBUG) {
            if !(self.kind == ParentKind::Stmt) {
                kairo::std::ice_fail(
                    "assertion failed: self.kind == ParentKind::Stmt",
                )
            }
        }

        return unsafe (self.ptr as unsafe *Stmt as *Stmt)
    }

    fn as_decl(self) -> *Decl {
        eval if !defined!(NDEBUG) {
            if !(self.kind == ParentKind::Decl) {
                kairo::std::ice_fail(
                    "assertion failed: self.kind == ParentKind::Decl",
                )
            }
        }

        return unsafe ((self.ptr as unsafe *Decl) as *Decl)
    }

    fn as_type(self) -> *Type {
        eval if !defined!(NDEBUG) {
            if !(self.kind == ParentKind::Type) {
                kairo::std::ice_fail(
                    "assertion failed: self.kind == ParentKind::Type",
                )
            }
        }

        return unsafe (self.ptr as unsafe *Type as *Type)
    }

    fn as_tu(self) -> *TranslationUnit {
        eval if !defined!(NDEBUG) {
            if !(self.kind == ParentKind::TranslationUnit) {
                kairo::std::ice_fail(
                    "assertion failed: self.kind == ParentKind::TranslationUnit",
                )
            }
        }

        return unsafe ((self.ptr as unsafe *TranslationUnit) as *TranslationUnit)
    }

    /// Returns the parent's source range regardless of concrete kind.
    /// Used by PositionQuery and hover/definition walkers.
    fn get_range(self) -> SourceRange {
        match self.kind {
            case ParentKind::Expr {
                return self.as_expr()->range
            } case ParentKind::Stmt {
                return self.as_stmt()->range
            } case ParentKind::Decl {
                return self.as_decl()->range
            } case ParentKind::Type {
                return self.as_type()->range
            } case ParentKind::TranslationUnit {
                return SourceRange::invalid()
            } case ParentKind::Hoisted {
                return self.as_hoisted()->decl.origin
            } default {
                return SourceRange::invalid()
            }
        }
    }
}

/// One resolved import edge for this TU, in declaration order. Written ONLY by
/// the PP walk (FileImportIndex), read by the parser disambig fallback (Full
/// mode) and by Sema/ImportResolution. `target_fid` mirrors `decl`'s
/// `resolved_fid`: the source-module file the edge points at (0 = ffi/unres);
/// an import of a module several files pin has one more edge, with the same
/// `decl`, to each of the other files.
/// alias / items / wildcard / visibility all live on the node, not here.
pub struct ImportEdge {
    pub var target_fid: u32          = 0
    pub var decl:       *ImportDecl? = null
}

/// A macro's diagnostic inside an `eval if` branch the preprocessor could
/// not decide: an invocation of a macro no table knows (R013E), or a
/// `compile_error!` / `compile_warn!` / `compile_note!`. Each is reported
/// only if the branch is kept, so the preprocessor leaves it to
/// EvalIfFolding.
pub struct DeferredMacroError {
    pub var site:    SourceRange ///< where the error is reported: the outermost invocation.
    pub var name:    SourceRange ///< the macro's name token.
    pub var written: SourceRange ///< the invocation as written; differs from `site` inside an expansion.
    pub var code:    u32 ///< the DiagID reported: R013E, or R010E / R010W / R010N.
    pub var message: string ///< a compile_* macro's message; "" for R013E, whose text names the macro.
    pub var value:   string ///< what `message`, a literal's spelling, stands for (TokenText::value).
    /// The `{` of each `eval if` branch around it, outermost first, where
    /// it is spelled (ConditionalStmt::then_brace): names the branch when
    /// `site` cannot, in a chain a macro made.
    pub var branches: [SourceRange]
}

/// What became of a C macro use. Pending until Sema's resolve stage; the
/// preprocessor writes Poisoned in a file with no ffi import, where the
/// name is an unknown macro (R013E) exactly as before C macros existed.
pub enum ForeignMacroState derives u8 {
    Pending = 0,
    Poisoned,
    Resolved,
    Failed, ///< not importable; reported once for the entry, not per copy
}

/// A bare `NAME!` no Kairo macro table knew, in a file with an ffi import:
/// a C macro use. The marker token (TkForeignMacro) carries this entry's
/// index, and so does every copy a Kairo macro's substitution makes of it,
/// so one written use is one entry however many literals it becomes.
pub struct ForeignMacroUse {
    pub var name:    string ///< NAME, without the `!`
    pub var site:    SourceRange ///< where it is reported: the outermost invocation this file wrote.
    pub var written: SourceRange ///< `NAME!` as written; differs from `site` inside an expansion.
    pub var state:   ForeignMacroState = ForeignMacroState::Pending
    /// Sema's, from the resolve stage, and never serialized (the tree is
    /// serialized before Sema; rewind clears them). What the use reports the
    /// first time anything reads its literal: the error of a Failed use, or
    /// a Resolved use's redefinition warnings. A literal only an untaken
    /// `eval if` branch holds is never read, so it never reports.
    pub var diags:    [ForeignMacroDiag]
    pub var reported: bool               = false
}

/// A note under a C macro use's diagnostic.
pub struct ForeignMacroNote {
    pub var at:   SourceRange ///< invalid: no place to point at (a predefined macro)
    pub var text: string
}

/// One diagnostic a C macro use reports at its site.
pub struct ForeignMacroDiag {
    pub var code:    u32                = 0 ///< the DiagID
    pub var message: string
    pub var notes:   [ForeignMacroNote]
}

/// An import written in a block (ImportDecl::block_scoped) and the overlay
/// phase I folded it into: its names answer a lookup at a location in
/// [from, to) of the file, and nowhere else.
pub struct BlockOverlay {
    pub var from:    u32             = 0 ///< the import (raw SourceLocation).
    pub var to:      u32             = u32::MAX ///< the `}` closing its block; MAX when it never closed.
    pub var overlay: *ImportOverlay? = null
}

/// One file-scope name of a C++ header, as a bare `ffi import` folds it.
pub struct HeaderName {
    pub var text: unsafe *const u8 = &null ///< the header's ImmediateTable owns the bytes, for the whole build.
    pub var len:  usize            = 0
    pub var hash: u32              = 0 ///< compute_hash of them, what every ImmediateTable keys on.
    pub var cell: *OverloadCell    = unset_ptr<OverloadCell>()
}

/// The size and alignment Sema read for record or plain enum `d` in a type
/// of one file (`[u8; sizeof P]`), where C++ gets the number alone.
pub struct SizePin {
    pub var d:     *Decl
    pub var size:  u64
    pub var align: u64
}

/// Root of a parsed file's AST. Derives DeclContext so it participates in
/// name lookup like any other scope.
pub class TranslationUnit derives DeclContext {
    pub var ctx:         *ASTContext
    pub var fid:         u32
    pub var module_path: ModulePath
    pub var program:     *Program?
    pub var imports:     ArenaList<*Decl>
    pub var macros:      ArenaList<*Decl>
    pub var error_count: u32              = 0
    pub var warn_count:  u32              = 0
    /// The file is one the command line names (a script included), not one
    /// only an import reached. Set by the driver before Sema, from the whole
    /// input list, so an input that an earlier input also imports is one
    /// too. Only such a file's `main` is the program's entry
    /// (Speller::is_main); any other `main` is the function `ns::main`.
    pub var root_input: bool = false
    /// A C++ header of the build may declare a function that C++ prefers to
    /// the one Sema resolved, for a call in this file or of a function of it:
    /// one opens the file's C++ namespace, or one overloads an operator that is
    /// built in for every class (HeaderSet::overloads_class_operator). Set by
    /// the driver before Sema, once every header set is parsed: false without
    /// -finfer-purity, where only the library is marked (Speller::may_mark),
    /// and true in a file it did not visit. FnPurity marks no function on such
    /// a call.
    pub var cxx_rivals: bool = true
    /// --check-past-syntax-errors only: each function whose block body had
    /// syntax errors the parser kept inside its braces (the body ends at the
    /// brace the text pairs with its opener), outermost bodies only, and how
    /// many errors those bodies held. When that is every error of the file,
    /// the file is checked without the bodies (Driver/CompilerRecovery.k).
    pub var recovered_bodies: ArenaList<*Decl>
    pub var recovered_errors: u32              = 0
    /// How many of the file's syntax errors were exact repairs: the parser
    /// built the tree the error's fix-it spells (ASTParse::emit_repaired).
    /// When that is every error of the file, Sema may still check it
    /// (Driver/CompilerRecovery.k, admit_repaired_syntax_errors).
    pub var repaired_errors: u32 = 0

    pub var global_scope:   *GlobalDisambigTable
    pub var out_of_line:    ArenaList<*Decl>
    pub var import_overlay: *ImportOverlay?      ///< built by phase I; null until then.
    /// The imports written in a block (ImportDecl::block_scoped), each in
    /// an overlay of its own, in source order. Built by phase I beside
    /// import_overlay; read through block_overlay_at.
    pub var block_overlays: [BlockOverlay]
    /// A header TU's names, in table order, as phase I folds them into every
    /// file that imports it. Written by HeaderIndex each time it freezes the
    /// table, before any Sema thread runs; empty on a Kairo TU.
    pub var header_names: [HeaderName]
    /// What this TU's Sema read of other files, or null: only under
    /// --dump-deps / --dump-interface (SemaContext allocates it).
    pub var dep_log: unsafe *DepLog = &null

    /// The synthetic `cxx` module, built by phase I for a TU with any ffi
    /// import, or null. It owns one binding: `std` -> every top-level `std`
    /// ModuleDecl in this TU's ffi closure, so `cxx::std` names C++'s `std`
    /// while bare `std` is Kairo's, once `import std` binds it (Compiler/Spec/Interop.md#ffi-imports).
    ///
    /// A TRANSPARENT alias: the decls reached through it keep their own paths
    /// and codegen spells them `::std::…`. Nothing downstream reads this
    /// field except the two diagnostics for `cxx` used alone, which compare
    /// against it by identity.
    pub var cxx_module: *Decl? = null

    /// Synthetic per-file module node: a real ModuleDecl whose dc_symbols is
    /// SHARED with this TU (A2 model), created at parse exit. Gives plain
    /// imports a genuine *Decl to bind (no TU->Decl reinterpret) and unifies
    /// file-modules with `module foo {}` blocks under one lookup path. Null
    /// for an anonymous root file.
    pub var module_self: *ModuleDecl? = null

    /// Resolved import edges, in declaration order. One writer: the PP walk
    /// (FileImportIndex). Readers: parser disambig fallback + ImportResolution.
    pub var import_edges: ArenaList<ImportEdge>
    /// Some Kairo import here has an edge to more than one file: it names a
    /// module several files pin. Where false, resolved_fid is all an import
    /// names and nothing walks the edges for it (import_fids).
    pub var shares_module: bool = false

    /// Unknown macros and compile_* diagnostics in undecided `eval if`
    /// branches, in source order. One writer: the PP walk. One reader:
    /// EvalIfFolding, which reports those outside every branch it discards.
    pub var deferred_macro_errors: ArenaList<DeferredMacroError>

    /// C macro uses (`NAME!` in a file with an ffi import), in the order
    /// the walk met them. One writer of the list: the PP walk; Sema's
    /// resolve stage writes each entry's state.
    pub var foreign_macro_uses: ArenaList<ForeignMacroUse>

    /// A C++ header imported through Sema/Foreign: decls come from clang,
    /// there is no Kairo token stream behind this fid. Set by
    /// HeaderIndex::_target. Never parsed, never run through sema; lives as
    /// long as the build (CompilerInstance::release refuses it).
    pub var is_foreign: bool = false

    /// The parser met an `eval if` or a DefinedExpr in this file (any
    /// position), so EvalIfFolding has something to fold. One writer: the
    /// parser.
    pub var has_eval_if: bool = false
    /// The parser met an `eval for` (InterfaceEmitter writes the eval
    /// helpers, Compiler/Spec/Eval.md#eval-for). One writer: the parser.
    pub var has_eval_for: bool = false
    /// The parser met `<primitive>::NAME` (`i32::MAX`), so
    /// PrimitiveLimitDesugar has something to mint. One writer: the parser.
    pub var has_prim_member: bool = false
    /// The parser met `@create` or `@destroy` in expression position, so
    /// AllocSugarDesugar has something to rewrite. One writer: the parser.
    pub var has_alloc_sugar: bool = false
    /// The parser met a written `T?`, which is lowered to the builtin root's
    /// `Null`: a builtin file has no prelude import of the root, so the driver
    /// adds an edge to it. Not serialized: ASTRoundTrip::replace carries it.
    /// One writer: the parser.
    pub var has_nullable_type: bool = false
    /// The driver proved this TU declares no extension and no
    /// specialization anywhere (FrontendAction::_sema_parallel), so
    /// MemberLookup's build-wide extension index and
    /// SemaContext::spec_named_unreached skip it without reading its
    /// declaration lists, which its own Sema may be rewriting on another
    /// thread.
    pub var no_extensions: bool = false
    /// StringLowering spelled a string literal C++ reads at compile time
    /// (Compiler/Spec/Eval.md#strings-at-compile-time), so InterfaceEmitter writes `__kairo_estr`. One writer:
    /// StringLowering.
    pub var has_eval_string: bool = false
    /// Sema ran this file to Complete: nothing writes its tree after that,
    /// so a fact read off one of its functions is the same from every TU
    /// (ParamEscapes shares its summaries from here). A release store by
    /// Sema, an acquire load by readers on other threads; a reparse and a
    /// release of Sema clear it.
    pub var sema_complete: u8 = 0
    /// Every `extend` block of this file, in the order MemberLookup's index
    /// walks them (extension_decls_in). Filled by Sema before the
    /// sema_complete release store, so a reader that acquired a set
    /// sema_complete reads it instead of walking the tree; cleared with it.
    pub var extension_decls: [*ExtensionDecl]

    /// The HeaderSet this file's ffi imports requested (PPWalker::_finalize),
    /// or null. Typed *void: TranslationUnit cannot name Interop. Owned by the
    /// CompilerInstance's HeaderSetCache, never by the TU.
    pub var header_set: unsafe *void = &null

    /// Codegen, pathless (entry) TU only (Speller::is_entry_tu): the
    /// priv/internal decls an inline or template body of this file names.
    /// Such a body is compiled wherever this file is included, so what it
    /// names keeps external linkage rather than go in the unnamed namespace
    /// (Speller::is_anon). Filled once per parse, by this
    /// TU's first EmitPlan (EmitPlan::_find_escaping), from the file alone,
    /// so every run spells them the same; rewind_to_preprocessed empties it.
    pub var cxx_escaping:      [*Decl]
    pub var cxx_escaping_done: bool    = false
    /// Every hoisted local declaration of this TU's program, in source
    /// order (Codegen's HoistedLocals). Filled once per parse, by
    /// EmitPlan::prepare_shared, before TUs are planned side by side: a
    /// record's friends read its file's list, once per record, in every TU
    /// that holds the record. rewind_to_preprocessed empties it.
    pub var hoisted_locals:      [*Decl]
    pub var hoisted_locals_done: bool    = false

    /// The records this TU's types read the size of: codegen asserts each
    /// number after the record. Written by ConstEval::value_node through
    /// pin_size; rewind_to_preprocessed empties it.
    pub var size_pins: [SizePin]

    /// Compiler/Spec/Panic.md#site-ids: this TU's panic sites, in registration order, ids
    /// unique within the TU. One writer, PanicSites::site_id (Sema); one
    /// reader, EmitIR, which writes them to the `__kairo_panic_sites` table.
    pub var panic_sites: [PanicSiteRec]

    /// Where the `unsafe` of a node is spelled, by the node's address, when
    /// the node cannot say: an expansion's tokens all carry the invocation's
    /// range, and a `for` binder keeps no range for its shorthand. For a call
    /// whose callee ends in no name (`make()(2)`), where its `(` is. Written
    /// by the parser (ASTParse::note_unsafe), read by --print-unsafe
    pub var unsafe_at: {u64: SourceRange}
    /// What an `eval if` branch the preprocessor dropped as text holds, for
    /// --print-unsafe: the parser never sees it. Each ffi import and each
    /// other import. Written by PPWalker
    pub var dropped_ffi:     [SourceRange]
    pub var dropped_imports: [SourceRange]

    /// The path of this file's bare `module a::b` declaration, one token per
    /// segment, or empty. Recorded by the parser in any file; checked by
    /// ModulePinCheck. In a module.k it pins the directory as library
    /// `a::b`; in any other file it is the file's module path. The resolver
    /// reads it from the file itself, before any parse
    /// (ImportProbe::read_module_pin). `pin_range` spans the declaration.
    pub var pin_segments: ArenaList<Token>
    pub var pin_range:    SourceRange      = SourceRange::invalid()
    /// A SECOND bare pin in the same file, if any (the first beyond
    /// pin_range): a file names at most one library, and the parser keeps
    /// only the first, so ModulePinCheck reports this one rather than let it
    /// vanish.
    pub var pin_extra_range: SourceRange = SourceRange::invalid()

    /// `@global_allocator(A)`: the private TypeAliasDecl the parser made
    /// of it (ASTParse::_parse_global_allocator), so A resolves as any
    /// written type does; null when the file sets none. EmitIR writes the
    /// strong `kairo_global_*` forwarders from it, and the driver rejects a
    /// second file of one link that sets one too. `global_alloc_at` spans
    /// the attribute.
    pub var global_alloc:    *Decl?      = null
    pub var global_alloc_at: SourceRange = SourceRange::invalid()
    /// `@set_file_target("avx2,fma")`: the string as written, "" when the
    /// file has none; `file_target_at` spans the line. Every function the
    /// file declares is built with the features, and the file's level
    /// includes them. Part of the file's interface: an importer
    /// reads it for the functions it calls.
    pub var file_target:    string
    pub var file_target_at: SourceRange = SourceRange::invalid()
    /// Visibility facts (AST/VisibilityFacts.k): the directory of the
    /// nearest module.k above the file ("" in no module), and whether the
    /// file is builtin or std. Written once per build by the driver before
    /// Sema, since parallel Sema reads them from any worker; unstamped,
    /// readers recompute instead.
    pub var vis_stamped: bool   = false
    pub var is_lib_tu:   bool   = false
    pub var module_dir:  string

    /// How far this tree has gone: Preprocessing (the PP built the TU),
    /// Parsing (a parse, or the AST reader, gave it its program), Sema (a
    /// Sema began writing on it). The serializer holds only a parsed tree
    /// (AST/Serialize/Serializer.k), and this says so in one place instead
    /// of the per-slot checks alone: a Sema field missing from those lists
    /// would otherwise be written as if the parser had set it.
    ///
    /// Per TU, not the driver's FrontendAction stage, which is one for a
    /// whole batch and is skipped by parse_one, the live check and the
    /// parse API. Forward only (advance), except the one rewind a reparse
    /// takes (rewind_to_preprocessed). The other progress facts on this
    /// class (vis_stamped, cxx_escaping_done, import_overlay) are separate
    /// one-shot facts, not stages of this.
    priv var _stage: TUStage = TUStage::Preprocessing

    fn TranslationUnit(self, ctx: *ASTContext, fid: u32, g_scope: *GlobalDisambigTable) {
        // the `*T` fields first: the object exists only once they are set
        self.ctx          = ctx
        self.fid          = fid
        self.global_scope = g_scope
        self.init_dc(DeclContextKind::TranslationUnit, ctx, &null, &null)
        // init_dc puts a scope's decl list in ast_alloc, which is right for
        // every scope but this one: the TU lives in pp_alloc and SURVIVES
        // release_from(Parsing), which resets ast_alloc.
        // The list's chunk table and slabs would dangle into the reset arena
        // and the reparse's first push would write into whatever the new AST
        // put there (GH #71). Its storage lives as long as the TU; its
        // CONTENTS are the parse's, dropped by rewind_to_preprocessed.
        self.dc_decls.set_allocator(&ctx->pp_alloc, 64)
        // EVERY ArenaList below must name an arena. The default ctor eagerly
        // builds a self-owned one, reclaimed only by ~ArenaList. `macros` was
        // missing this call and leaked a block per TU per parse.
        self.imports.set_allocator(&ctx->pp_alloc, 16)
        self.macros.set_allocator(&ctx->pp_alloc, 16)
        self.recovered_bodies.set_allocator(&ctx->pp_alloc, 4)
        self.out_of_line.set_allocator(&ctx->pp_alloc, 8)
        self.import_overlay = &null
        self.import_edges.set_allocator(&ctx->pp_alloc, 16)
        self.deferred_macro_errors.set_allocator(&ctx->pp_alloc, 4)
        self.foreign_macro_uses.set_allocator(&ctx->pp_alloc, 4)
        self.pin_segments.set_allocator(&ctx->pp_alloc, 4)
        self.global_alloc    = &null
        self.global_alloc_at = SourceRange::invalid()
        self.file_target     = ""
        self.file_target_at  = SourceRange::invalid()
    }

    /// The overlay of the import written in a block that binds `ident` at
    /// `at` (a raw SourceLocation): the innermost such import, which is the
    /// last in source order whose block holds `at`; null when none does.
    pub fn block_overlay_at(self, ident: u32, at: u32) -> *ImportOverlay? {
        var i = self.block_overlays.size()
        while i > 0 {
            i -= 1
            if !self.block_holds(i, at) {
                continue
            }

            var *ov? = self.block_overlays[i].overlay
            if unwrap!(ov)->lookup_ident(ident) != &null {
                return ov
            }
        }

        return &null
    }

    /// `at`, a raw SourceLocation, is inside the block of block_overlays[i],
    /// from its import on.
    pub fn block_holds(self, i: usize, at: u32) -> bool {
        var *b = &self.block_overlays[i]
        return at >= b->from && at < b->to && b->overlay != &null
    }

    pub fn stage(self) -> TUStage {
        return self._stage
    }

    /// The forward transitions: the parser's (and the AST reader's) to
    /// Parsing, Sema's to Sema. Repeating one is fine (a re-entrant Sema run,
    /// a second parse of a released tree); going back is a missing release:
    /// a parse over a tree Sema wrote on would keep Sema's slots.
    pub fn advance(self, to: TUStage) {
        eval if !defined!(NDEBUG) {
            if (to as u8) < (self._stage as u8) {
                kairo::std::ice_fail(
                    r"TranslationUnit: stage moved backward without a release",
                )
            }
        }

        if (to as u8) > (self._stage as u8) {
            self._stage = to
        }
    }

    /// The one backward transition: ASTContext::release_from(Parsing) (a
    /// reparse) dropped the tree, and this TU, which lives in pp_alloc,
    /// survives it with only the preprocessor's work.
    ///
    /// The one place a TU forgets its tree (GH #70): every slot the parser,
    /// Sema, the driver or codegen wrote goes back to its unparsed value,
    /// because a pointer among them names the reset ast_alloc and a fact
    /// among them describes a tree that is gone. The next parse reads some
    /// of them before writing: a non-null dc_symbols is reused as this
    /// file's table, a kept pin turns the file's first pin into a second.
    /// What the preprocessor wrote (imports, macros, import_edges,
    /// deferred_macro_errors) and the file's own facts (is_foreign,
    /// header_set, the visibility stamp) stay. A slot added to this class
    /// that a parse or a later stage writes is reset here too.
    /// How a dump spells C macro use `idx`: `NAME!`, or the poison
    /// sentinel's text when the preprocessor found the file has no ffi
    /// import and reported the name as an unknown macro.
    pub fn foreign_macro_text(self, idx: u32) -> string {
        if self.foreign_macro_poisoned(idx) {
            return sentinel_text(MacroSentinel::Poison as u32)
        }

        return f"{self.foreign_macro_uses.get(idx as usize)->name}!"
    }

    /// C macro use `idx` has no value: the preprocessor already reported it
    /// (an unknown macro in a file with no ffi import), so whatever stands in
    /// for it must stay silent
    pub fn foreign_macro_poisoned(self, idx: u32) -> bool {
        return (idx as usize) >= self.foreign_macro_uses.size()
            || self.foreign_macro_uses.get(idx as usize)->state == ForeignMacroState::Poisoned
    }

    /// Appends the edges of the Kairo import `id`: its file `target`, then
    /// `extras`, the other files of a module several files pin.
    pub fn add_import_edges(self, id: *ImportDecl, target: u32, const extras: [u32]) {
        var edge = ImportEdge{}
        edge.target_fid = target
        edge.decl       = id
        self.import_edges.push(edge)
        for const *more in extras {
            edge.target_fid = *more
            self.import_edges.push(edge)
            self.shares_module = true
        }
    }

    pub fn rewind_to_preprocessed(self) {
        self._stage = TUStage::Preprocessing

        // DeclContext: the lists' storage is the TU's (pp_alloc), their
        // contents and both tables are the parse's.
        self.dc_decls.clear()
        self.dc_scope   = &null
        self.dc_symbols = &null

        // the parser's
        self.program     = &null
        self.error_count = 0
        self.warn_count  = 0
        self.recovered_bodies.clear()
        self.recovered_errors = 0
        self.repaired_errors  = 0
        self.out_of_line.clear()
        self.module_self       = &null
        self.has_eval_if       = false
        self.has_eval_for      = false
        self.has_prim_member   = false
        self.has_alloc_sugar   = false
        self.has_nullable_type = false
        self.pin_segments.clear()
        self.pin_range       = SourceRange::invalid()
        self.pin_extra_range = SourceRange::invalid()
        self.global_alloc    = &null
        self.global_alloc_at = SourceRange::invalid()
        self.file_target     = ""
        self.file_target_at  = SourceRange::invalid()

        // Sema's and the driver's: the overlay and the dep log sit in
        // pp_alloc and die with it, but name decls of the dropped tree.
        self.import_overlay = &null
        self.block_overlays.clear()
        self.dep_log         = &null
        self.cxx_module      = &null
        self.no_extensions   = false
        self.has_eval_string = false
        self.sema_complete   = 0
        self.extension_decls.clear()
        self.panic_sites.clear()
        self.unsafe_at.clear()
        // the resolve stage's verdicts; the preprocessor's Poisoned stays
        for var i: usize = 0; i < self.foreign_macro_uses.size(); ++i {
            var *u = self.foreign_macro_uses.get(i)
            if u->state != ForeignMacroState::Poisoned {
                u->state = ForeignMacroState::Pending
            }

            u->diags.clear()
            u->reported = false
        }

        // codegen's: decls of the dropped tree, and the flag that stops the
        // next EmitPlan from finding the new tree's set
        self.cxx_escaping.clear()
        self.cxx_escaping_done = false
        self.hoisted_locals.clear()
        self.hoisted_locals_done = false
        self.size_pins.clear()
    }

    /// `d`'s pin, or null when no type of this TU read its size.
    pub fn size_pin(self, d: *Decl) -> unsafe *SizePin {
        for var i: usize = 0; i < self.size_pins.size(); ++i {
            if self.size_pins[i].d == d {
                return unsafe &self.size_pins[i]
            }
        }

        return &null
    }

    pub fn pin_size(self, d: *Decl, size: u64, align: u64) {
        if self.size_pin(d) == &null {
            self.size_pins.push(SizePin { d: d, size: size, align: align })
        }
    }
}
