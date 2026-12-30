/// --- The Kairo Project -------------------- Interop/Clang/HeaderSet.k --- ///
///
///   HeaderSet: one clang parse per ordered header set, for C++ imports.
///
///   Phase A of C++ header import: a live clang AST that Sema/Foreign walks and
///   M2 queries. Phase B (codegen) loads the merged CodegenPCH built from the
///   sets' text instead.
///
///   \par Lifecycle
///     request()  HeaderSetCache, any thread (PPWalker::_finalize runs on the
///                pool). Get-or-mint: one HeaderSet per distinct ordered list,
///                a view until the shared parse is chosen.
///     start_shared()
///                HeaderSetCache, driver thread, after preprocessing. Enqueues
///                build() on the pool (HEADER_BUILD_GROUP) for the union of
///                every list, or for each list alone when there is only one or
///                the union cannot be used. Returns at once; the build overlaps
///                parse + sema of the importer.
///     build()    pool thread. Clang parse (a TU prefix). The instance is kept
///                ALIVE (BeginSourceFile + Execute, no EndSourceFile): the
///                ASTContext and Sema are what HeaderIndex walks and what M2
///                asks for template members. A parse with an error keeps no
///                instance: nothing is imported from it.
///     index()    HeaderIndex::index, driver thread, from FrontendAction::_sema
///                after wait_group(HEADER_BUILD_GROUP). Mints one Kairo fid per
///                header IN THE ORDER CLANG TOUCHED THEM, then walks the AST.
///                Runs once per set.
///     release()  HeaderSetCache::release_all, driver thread, once the build is
///                done with the AST. EndSourceFile, instance destroyed, PCH
///                bytes and the include tree kept for phase B.
///
///   \par Locations
///     Header locs map to Kairo locs by FILE IDENTITY: `cfid_to_kfid` is built
///     at index() from the FileEntry behind each clang FileID we saw enter. It
///     is the ONE table where a clang FileID meets a Kairo fid. Everything
///     clang mints that is not a file (scratch buffers, <built-in>) has no row
///     and maps to an invalid loc. If that ever needs to change, this table is
///     the only thing to widen.
///
///   \par Threading
///     build() touches only its own CompilerInstance. Nothing here calls the
///     Kairo SourceManager / TCM / GlobalDisambigTable off the driver thread.
///     M2's on-demand instantiation goes through sema_lock().
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/StringSet.h"
ffi "c++" import "llvm/BinaryFormat/Magic.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "cstring"
ffi "c++" import "llvm/ADT/STLExtras.h"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/ClangScope.hh"
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/ASTConsumer.h"
ffi "c++" import "clang/AST/DeclFriend.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticOptions.h"
ffi "c++" import "clang/Basic/FileEntry.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/CompilerInvocation.h"
ffi "c++" import "clang/Frontend/FrontendAction.h"
ffi "c++" import "clang/Frontend/FrontendOptions.h"
ffi "c++" import "clang/Frontend/TextDiagnosticPrinter.h"
ffi "c++" import "clang/Lex/HeaderSearchOptions.h"
ffi "c++" import "clang/Lex/Lexer.h"
ffi "c++" import "clang/Lex/PPCallbacks.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "clang/Sema/Sema.h"
ffi "c++" import "clang/Serialization/ASTWriter.h"
ffi "c++" import "clang/Serialization/PCHContainerOperations.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/VirtualFileSystem.h"
ffi "c++" import "llvm/Support/raw_ostream.h"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "memory"
ffi "c++" import "vector"
ffi "c++" import "cstdlib"

import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::ClangDiagAdapter::ClangDiagAdapter
import Diagnostic::Code::DiagCode
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Interop::Clang::ClangBackend::ClangBackend
import Interop::Clang::ClangInstance::{
    add_feature_words,
    begin_and_execute,
    setup_diagnostics,
    setup_target,
    watch_time_macros,
}
import Interop::Clang::ClangLocMap::ClangLocMap
import Interop::Clang::HostInclude::{
    HostHeaderHit,
    HostIncludeCheck,
    IncludeSite,
}
import Interop::Clang::KairoInclude::KairoIncludeHook
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Native::Shims::{
    header_set_late_uses,
    header_set_revivals,
}
import Resolution::SearchRoot::{
    join_import_segments,
    read_module_pin_in,
}
import Support::FileIO::Path::Path
import Support::NullAddr::unset_ptr
import Support::TimeReport::TimeRegion
import std

/// ThreadPool group for phase-A builds. 9 is CLANG_STARTUP_GROUP.
pub
const HEADER_BUILD_GROUP: u8 = 10
/// The merged codegen PCH's early build (HeaderSetCache::prebuild_codegen_pch).
pub
const CODEGEN_PCH_GROUP: u8 = 12

/// Where a HeaderSet's phase-A clang instance stands: one byte, `_state`,
/// the only record of it. Changed only by the transitions below; every
/// other lifecycle question (`is_built`, `alive`, a late use, "may be
/// revived") is a predicate over it.
///
///   Minted    requested; no build has started. A view (`shared` set) stays
///             here for good: its headers were parsed in the shared set.
///   Building  the first build() is running, on a pool thread.
///   Built     that build returned; `ok` is its verdict. `_ci` is not yet
///             published: the first _ready() does that, under `_revive_mu`.
///   Live      `_ci` is a finished instance, published for the lock-free
///             path. `ok` is false here only when HeaderIndex cleared it (a
///             header changed on disk under the parse): that set keeps its
///             instance until release(), and callers gate on `ok`.
///   Unused    release_unused freed the instance; _revive may re-parse it.
///   Reviving  _revive is re-parsing it, holding `_revive_mu`.
///   Dead      no instance, and none to come: the first build failed (build()
///             frees what it made; `ok` is false and the macro snapshot
///             answers `defined!`), or a revive made none. Not a late use.
///   Final     release() ran (HeaderSetCache::release_all, or the set's own
///             end): never revived; any later use is a late use, counted.
///
/// Writers: build() (Minted -> Building -> Built, or Dead when the parse
/// failed), on the one pool thread that builds the set; every other
/// transition holds `_revive_mu`
/// (_revive, release_unused, release). Readers: any thread, one acquire
/// load, no lock; a reader that needs a transition (Built or Unused on the
/// way to Live) takes `_revive_mu` and asks again.
pub enum HeaderSetState derives u8 {
    Minted,
    Building,
    Built,
    Live,
    Unused,
    Reviving,
    Dead,
    Final,
}

/// One header clang ENTERED during the parse, in first-touch order. The
/// FileID is the phase-A instance's and is only meaningful while it lives.
pub struct HeaderFile {
    pub var path:      string ///< real path (FileEntry name), the key into the Kairo SM.
    pub var cfid_hash: u32 ///< clang::FileID::getHashValue() in the phase-A SM.
    pub var kfid:      u32    = 0 ///< Kairo fid, minted at index(); 0 until then.
    pub var is_system: bool   = false ///< clang counts it a system header (ObjectCache: -g header order).
    /// Bytes clang lexed: the file as it was when clang entered it. Every
    /// clang offset into the file is below this, so the Kairo fid for the
    /// path must hold exactly this many bytes (SourceManager::fid_of_size).
    pub var csize: usize = 0
}

/// One `#include` edge, for the transitive closure `ffi import "c2.h"` folds.
pub struct IncludeEdge {
    pub var from_path: string ///< "" for the injected main (a direct import).
    pub var to_path:   string
    pub var spelled:   string ///< a direct import's name as the include writes it, else "".
    pub var c_linkage: bool   = false ///< a direct import written `ffi "c"`: phase B re-wraps it in extern "C".
}

/// A header's conditional that was false because another header defined a
/// macro (`#ifndef X_DEFINED`, `!defined(X_DEFINED)`): the text it skipped is
/// what the other header already declared, so a closure that holds the first
/// holds the second too, as if the first included it.
pub struct MacroEdge {
    pub var from_path: string
    pub var def_path:  string
}

/// One `#include` of a Kairo source file that the set's first build met
/// (HeaderSet::record_kairo_include). Clang never reads the file (the
/// action's hook stands it down), and the set reports it at drain as R070,
/// where the driver knows which Kairo files the compilation holds.
pub struct KairoIncludeHit {
    pub var spelled: string ///< as written in the include: "buf.k".
    pub var path:    string ///< clang's name for the .k (FileEntry name).
    pub var real:    string ///< its real path, for identity checks.
    /// Where the include line is. `site.header` is "" when the import
    /// itself names the .k (the set's main buffer includes it): then there
    /// is no header line, and the error is at the import.
    pub var site: IncludeSite
}

/// Records what clang touched. Fires on the parse thread; writes only into
/// the owning set's vectors, which nothing reads until wait_group returns.
pub class HeaderSetPPCallbacks derives clang::PPCallbacks {
    pub var _set: *HeaderSet                   = unset_ptr<HeaderSet>()
    pub var csm:  unsafe *clang::SourceManager

    override fn FileChanged(self,
                            loc:    clang::SourceLocation,
                            reason: clang::PPCallbacks::FileChangeReason,
                            kind:   clang::SrcMgr::CharacteristicKind,
                            prev:   clang::FileID)

    override fn InclusionDirective(self,
                                   hash_loc:          clang::SourceLocation,
                                   const include_tok: clang::Token,
                                   file_name:         llvm::StringRef,
                                   is_angled:         bool,
                                   filename_range:    clang::CharSourceRange,
                                   file:              clang::OptionalFileEntryRef,
                                   search_path:       llvm::StringRef,
                                   relative_path:     llvm::StringRef,
                                   suggested_module:  unsafe *const clang::Module,
                                   module_imported:   bool,
                                   file_type:         clang::SrcMgr::CharacteristicKind)

    override fn Ifndef(self,
                       loc:        clang::SourceLocation,
                       const name: clang::Token,
                       const md:   clang::MacroDefinition)

    override fn Defined(self,
                        const name: clang::Token,
                        const md:   clang::MacroDefinition,
                        range:      clang::SourceRange)

    override fn If(self,
                   loc:   clang::SourceLocation,
                   range: clang::SourceRange,
                   value: clang::PPCallbacks::ConditionValueKind)

    override fn Elif(self,
                     loc:    clang::SourceLocation,
                     range:  clang::SourceRange,
                     value:  clang::PPCallbacks::ConditionValueKind,
                     if_loc: clang::SourceLocation)
}

/// The set's consumer: decides which function bodies the parse keeps
/// (FrontendOptions::SkipFunctionBodies is on). A body is kept when its
/// function is declared in a header a Kairo file imports by name
/// (HeaderSet::body_files): MoveCheck reads such bodies to learn whether a
/// call moves out of a `T&` / `T*` argument (Native/ClangMoveWalk.k). The
/// headers those include keep none, so a call into them is an unchecked
/// assumption. Whether clang counts the header a system one does not
/// matter: the driver passes every include directory as `-isystem`.
pub class HeaderSetConsumer derives clang::ASTConsumer {
    pub var _set: *HeaderSet                   = unset_ptr<HeaderSet>()
    pub var csm:  unsafe *clang::SourceManager

    override fn shouldSkipFunctionBody(self, d: unsafe *clang::Decl) -> bool
}

/// The action: a plain ASTConsumer (no PCH), TU_Prefix like GeneratePCHAction,
/// our callbacks installed before the parse. BeginSourceFile + Execute are
/// called by HeaderSet::build; EndSourceFile by HeaderSet::release.
pub class HeaderSetAction derives clang::ASTFrontendAction {
    pub var _set: *HeaderSet = unset_ptr<HeaderSet>()
    /// Stands down every .k a header includes (BeginSourceFileAction). Lives
    /// as long as the action, which outlives every lexer of the parse.
    pub var hook: KairoIncludeHook

    override fn CreateASTConsumer(self,
                                  @inout ci: clang::CompilerInstance,
                                  in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer>
    override fn getTranslationUnitKind(self) -> clang::TranslationUnitKind
    override fn BeginSourceFileAction(self, @inout ci: clang::CompilerInstance) -> bool
}

/// One distinct ordered header list -> one clang parse.
pub class HeaderSet {
    pub var key:     string   ///< headers joined by '\n', in source order, deduped.
    pub var headers: [string] ///< as spelled in the .k files.
    /// Parallel to `headers`: imported as `ffi "c"`. The set is parsed as C++,
    /// so a C header is included inside `extern "C" { }`; one that guards
    /// itself with `#ifdef __cplusplus` is unaffected, one that does not
    /// would otherwise get C++ linkage and never link against its C object.
    pub var c_linkage: [u8]
    /// Parallel to `headers`: the `#if` expression the header's `#include`
    /// sits under, "" for none. An ffi import inside an `eval if` branch
    /// decided by clang's macros is read only where the branch is taken.
    pub var guards:     [string]
    pub var import_dir: string ///< directory of the first importing file: `-I` for quoted includes.
    /// The feature words (`+avx2,+fma`) the importing files' `@set_file_target`
    /// line adds to the compile line, "" for none: the set is parsed at that
    /// level, so a guard on a feature macro and the headers' own macros see
    /// what the file's code is built with.
    pub var words: string
    /// For a list a `@set_file_target` file imports: the same list at the
    /// compile line's level (HeaderSetCache::request), which says what the
    /// rest of the program declares (line_only). Null otherwise.
    pub var base: unsafe *HeaderSet = &null
    /// Minted only as some list's `base`, and asked for by no file built at
    /// the compile line's level: parsed alone, and what it reports is
    /// dropped, since no file is built from it (a header may `#error` at a
    /// level the line file is not built at).
    pub var only_base: bool = false
    /// Parallel to `headers`: the first importer's header-string span.
    pub var header_locs: [SourceRange]
    pub var id:          u32           = 0 ///< cache-assigned, dense; names the PCH mount.

    // Filled by build() on the pool thread.
    pub var files: [HeaderFile] ///< every header entered, first-touch order.
    /// The files a __DATE__, __TIME__ or __TIMESTAMP__ expansion of the
    /// parse was spelled or sits in (TimeMacroWatch), repeats kept: the
    /// object cache stores no TU that reaches one.
    pub var time_files: [string]
    pub var includes:   [IncludeEdge]
    /// The first build's macro edges (record_macro_edge), each once; the
    /// closure follows them as it follows `includes`.
    pub var  macro_edges:      [MacroEdge]
    priv var _macro_edge_seen: llvm::StringSet<llvm::MallocAllocator>
    /// The current `#if` / `#elif`'s `defined` operands that were defined,
    /// as their definitions' files: HeaderSetPPCallbacks' If / Elif read
    /// them once its value is known. Build thread only.
    pub var cond_defined: [string]
    pub var pch:          cxx::std::shared_ptr<clang::PCHBuffer>
    /// The first build's verdict: clang parsed every header with no error.
    /// Written by build() before the store that ends Building (Built, or
    /// Dead when it is false); read after that (the build group joined, or
    /// an acquire of the state). A revive's re-parse never rewrites it.
    /// HeaderIndex::index clears it on the driver thread, before any Sema or
    /// codegen reads it, when a header changed on disk under the parse: the
    /// set failed like a bad header, but keeps its instance (see Live).
    pub var ok: bool = false

    // Filled by index() on the driver thread.
    pub var indexed: bool = false
    /// Phase B: the PCH bytes are in the backend's in-memory VFS at
    /// pch_path(). Once per set for the build; CodegenBackend::run sets it.
    pub var mounted: bool = false
    /// clang FileID hash -> Kairo fid. THE table.
    ///
    /// The key is the u32 hash WIDENED to u64. A FileID loaded from a PCH is
    /// negative (-2, -3, ...) and its hash is that int as unsigned, so u32
    /// keys reach 0xFFFFFFFE / 0xFFFFFFFF, which are DenseMap<u32>'s tombstone and
    /// empty keys. Zero-extended to u64 they can never be ~0 / ~0-1.
    pub var cfid_to_kfid: llvm::DenseMap<u64, u32>
    /// clang FileID hashes (widened, as `cfid_to_kfid`) of the headers whose
    /// function bodies the parse keeps (HeaderSetConsumer): each file whose
    /// path is, or ends in `/` and, one of `headers` as spelled. By path, not
    /// by who included it first: in the shared set a header the import names
    /// is often entered first from another header, and `#pragma once` keeps
    /// the main buffer's own include from entering it again. Written on the
    /// parse thread when the file is entered, before any of its bodies.
    pub var body_files: llvm::DenseSet<u64>

    // The live phase-A instance.
    priv var _ci:  unsafe *clang::CompilerInstance = &null
    priv var _act: unsafe *HeaderSetAction         = &null
    /// BeginSourceFile succeeded. EndSourceFile on an action that never began
    /// walks a half-built Preprocessor, so release() must not pair blindly.
    priv var _began:   bool                                 = false
    priv var _printer: unsafe *clang::TextDiagnosticPrinter = &null ///< fallback client only; see begin_diag.
    priv var _ksm:     *SourceManager?                      = null ///< the backend's; adapter spans.
    /// The TU scope made current once the parse ended (enter_tu_scope), null
    /// when the parse left one. Deleted by _teardown before the Sema goes.
    priv var _scope: unsafe *clang::Scope = &null

    /// build()'s clang diagnostics. build() runs on a pool thread before any
    /// importer exists, so they buffer here and the driver drains them into
    /// its engine once the build has joined (drain_diags).
    pub var  diag_buf:   BufferedDiagSink
    priv var _clients:   [unsafe *clang::DiagnosticConsumer] ///< begin_diag's saved clients, innermost last.
    priv var _diag_opts: clang::DiagnosticOptions
    priv var _main:      string ///< the injected buffer; must outlive the parse.
    /// <injected> line - 1 -> the .k import that line includes; invalid for
    /// the extern "C" brace lines. The adapter's only way back from the
    /// buffer to Kairo source: without it every bad include is <injected>:1:10.
    priv var _main_locs: [SourceRange]
    /// Parallel to `_main_locs`: the index in `headers` of the include that
    /// line belongs to (its `extern "C"` braces and its guard's `#if` /
    /// `#endif` too; a closing pragma line counts for the last include),
    /// u32::MAX for a pragma line before the first include.
    priv var _main_header: [u32]
    /// The first build's errors as clang placed them (ClangDiagAdapter's
    /// `err_files` / `err_lines`); blamed() reads them after a failed build.
    priv var _err_files: [string]
    priv var _err_lines: [usize]
    /// The Kairo files the headers include, in include order; reported and
    /// emptied by drain_diags. Written by the first build only (pool thread,
    /// before the build group joins), so it needs no lock.
    pub var kairo_includes: [KairoIncludeHit]
    /// The backend's host system dirs and named include roots, taken
    /// before the first build's parse, and the includes that build found
    /// only in a host dir (record_host_include); reported and emptied by
    /// drain_diags, written as kairo_includes is.
    priv var _host: HostIncludeCheck
    /// clang::Sema is single-threaded. Recursive because a foreign fill can
    /// nest: importing one instance's members resolves a type path into
    /// another instance of the same set, and the outer fill still holds this.
    priv var _sema_mu: kairo::std::RecursiveMutex
    /// Serializes _revive, release_unused and release, the writers of `_ci`,
    /// `_state` (after the first build), `files` and `includes` once Sema is
    /// parallel. A leaf: build() re-enters no accessor of this set and
    /// takes no Sema lock, so a revive cannot deadlock. Lock order: the
    /// cache's `_mu` (release_all), then this.
    priv var _revive_mu: kairo::std::RecursiveMutex
    /// A HeaderSetState: the set's lifecycle (see the enum). An atomic byte,
    /// because ast() / sema() / alive() read it on any Sema thread unlocked.
    priv var _state: kairo::std::Atomic<u8> = kairo::std::Atomic<u8>(0)

    /// closure_kfids / kfid_of_path indexes, built on their first call
    /// (driver thread, after index(): `files` and `includes` are final by
    /// then). A linear scan would cost O(files x edges) per ffi
    /// import: about 10 s of serial driver time over the self-host graph.
    priv var _idx_built: bool                 = false
    priv var _file_at:   llvm::StringMap<u32>         ///< path -> first index in `files`.
    /// The include graph by node number: a node per distinct path (the
    /// injected main is ""), its edges' target nodes in include order.
    priv var _node_of:      llvm::StringMap<u32>
    priv var _node_out:     [[u32]]
    priv var _node_macro:   [[u32]] ///< MacroEdge targets by node, beside `_node_out`.
    priv var _node_path:    [string]
    priv var _closure_memo: llvm::StringMap<[u32]> ///< spelled header -> closure_kfids' answer.
    priv var _macro_only:   llvm::StringMap<u32> ///< spelled header -> closure_macro_only's answer.

    fn HeaderSet(self) {
        self.pch = cxx::std::make_shared<clang::PCHBuffer>()
    }

    fn op finally (self) {
        self.release()
    }

    /// # State

    /// The set's lifecycle state: one acquire load, so a reader that sees
    /// Live (or Unused) also sees everything written before that store.
    pub fn state(self) -> HeaderSetState {
        return (self._state.load(kairo::std::MemoryOrder::acquire) as HeaderSetState)
    }

    /// A build has finished (HeaderIndex::index waits for this): Built or
    /// any state after it but Final, which no index asks about.
    pub fn is_built(self) -> bool {
        var s = self.state()
        return s != HeaderSetState::Minted
            && s != HeaderSetState::Building
            && s != HeaderSetState::Final
    }

    /// Index into `headers` of the import that names the file at `path`
    /// (the path is it, or ends in `/` and it), or headers.size() for a
    /// file only reached through another header.
    pub fn header_of(self, const path: string) -> usize {
        for var i: usize = 0; i < self.headers.size(); ++i {
            if path == self.headers[i] || path.ends_with("/" + self.headers[i]) {
                return i
            }
        }

        return self.headers.size()
    }

    /// The instance's life has ended at some point (release_unused, or a
    /// failed build), so `_macros` / `_macros_kept` are written: they are
    /// written before the Unused or Dead store, and every state reachable
    /// after it is one of these. Reading `_macros_kept` only behind this
    /// test orders the plain bool after that release store.
    priv static fn _past_release(s: HeaderSetState) -> bool {
        return s == HeaderSetState::Unused
            || s == HeaderSetState::Reviving
            || s == HeaderSetState::Dead
            || s == HeaderSetState::Final
    }

    /// The one writer of `_state` but release(): `from` -> `to`, or an
    /// ICE naming both. A CAS, so a transition from a state the set is not
    /// in is caught, not overwritten; the writers are serialised (see
    /// HeaderSetState), so it never loses a race it should have won. A
    /// release store: the transition publishes what its writer did first.
    priv fn _transition(self, from: HeaderSetState, to: HeaderSetState) {
        var expected = from as u8
        if !self._state.compare_exchange_strong(&expected, to as u8) {
            kairo::std::ice_fail(
                f"HeaderSet {self.id}: state {expected} cannot go {from as u8} -> {to as u8}",
            )
        }
    }

    /// # Accessors (valid between build() and release())

    pub fn ast(self) -> unsafe *clang::ASTContext {
        // Any use after indexing (a fill or a deduction retry through this
        // set, TypeExport stand-ins) may leave pointers into this AST: pin it.
        if self.indexed && (!self.contributed.load(kairo::std::MemoryOrder::relaxed)) {
            self.contributed.store(true, kairo::std::MemoryOrder::relaxed) // atomic: parallel Sema threads pin, the driver's release_unused reads.
        }

        if (!self._ready()) {
            HeaderSet::_note_late(self.state() == HeaderSetState::Final)
            return &null
        }

        if !self._ci->hasASTContext() {
            return &null
        }

        return unsafe &self._ci->getASTContext()
    }

    pub fn sema(self) -> unsafe *clang::Sema {
        // Any use after indexing (a fill or a deduction retry through this
        // set, TypeExport stand-ins) may leave pointers into this AST: pin it.
        if self.indexed && (!self.contributed.load(kairo::std::MemoryOrder::relaxed)) {
            self.contributed.store(true, kairo::std::MemoryOrder::relaxed) // atomic: parallel Sema threads pin, the driver's release_unused reads.
        }

        if (!self._ready()) {
            HeaderSet::_note_late(self.state() == HeaderSetState::Final)
            return &null
        }

        if !self._ci->hasSema() {
            return &null
        }

        return unsafe &self._ci->getSema()
    }

    pub fn csm(self) -> unsafe *clang::SourceManager {
        // Any use after indexing (a fill or a deduction retry through this
        // set, TypeExport stand-ins) may leave pointers into this AST: pin it.
        if self.indexed && (!self.contributed.load(kairo::std::MemoryOrder::relaxed)) {
            self.contributed.store(true, kairo::std::MemoryOrder::relaxed) // atomic: parallel Sema threads pin, the driver's release_unused reads.
        }

        if (!self._ready()) {
            HeaderSet::_note_late(self.state() == HeaderSetState::Final)
            return &null
        }

        return unsafe &self._ci->getSourceManager()
    }

    /// The backend the set was parsed with; null before its first parse.
    pub fn backend(self) -> *ClangBackend? {
        if self._be_saved == &null && self.shared != &null {
            return self.shared->backend()
        }

        return self._be_saved
    }

    pub fn alive(self) -> bool {
        return self._ready()
    }

    /// `_ci` is usable on this thread: Live (acquire) is stored only once a
    /// build has FINISHED, under `_revive_mu`, so a reader never sees the
    /// half-built instance a concurrent revive assigns to `_ci` mid-build.
    /// One atomic load once live; the lock only on the first ask.
    priv fn _ready(self) -> bool {
        if self.state() == HeaderSetState::Live {
            return true
        }

        return self._revive()
    }

    /// Set by HeaderIndex::index: this set minted a header TU or declared a
    /// decl, so imported decls point into its AST. One that did neither (85
    /// of the self-host graph's 115) is released right after indexing
    /// (release_unused) and only re-parsed if something asks for its AST.
    /// This set is a VIEW (one TU list) whose headers were parsed as
    /// part of the build's one shared set; null for a set parsed itself.
    pub var shared: unsafe *HeaderSet = &null
    pub var contributed: kairo::std::Atomic<bool> = kairo::std::Atomic<bool>(
        true,
    )

    priv var _be_saved:    *ClangBackend?        = null
    priv var _macros:      llvm::StringMap<bool> ///< release_unused's macro snapshot (names defined).
    priv var _macros_kept: bool                  = false

    /// macro_defined() can answer: a live instance, or a released one's
    /// snapshot. EvalIfFolding asks this instead of alive(), which revives.
    pub fn macros_known(self) -> bool {
        var s = self.state()
        if s == HeaderSetState::Live || (HeaderSet::_past_release(s) && self._macros_kept) {
            return true
        }

        // An instance not yet published, or one _revive may re-parse.
        var rlock = kairo::std::LockGuard(self._revive_mu)
        return self._ci != &null || self.state() == HeaderSetState::Unused
    }

    /// `_ci` is a finished instance no pool thread is writing: a build that
    /// is still running (or a revive) assigns and frees it under the reader.
    priv fn _measurable(self) -> bool {
        var s = self.state()
        return (s == HeaderSetState::Built || s == HeaderSetState::Live) && self._ci != &null
    }

    /// --print-stats: the live instance's ASTContext bytes (AST + side tables),
    /// 0 when released or still building. Never revives.
    pub fn ast_bytes(self) -> usize {
        if !self._measurable() || !self._ci->hasASTContext() {
            return 0
        }

        var *a = &self._ci->getASTContext()
        return a->getASTAllocatedMemory() + a->getSideTableAllocatedMemory()
    }

    /// --print-stats: the live instance's file buffers (heap-read and mmapped),
    /// SourceManager tables and Preprocessor, in bytes; zeros when released
    /// or still building.
    pub fn other_bytes(self, malloc_buf: *usize, mmap_buf: *usize, sm_tab: *usize, pp: *usize) {
        if !self._measurable() {
            return
        }

        if self._ci->hasSourceManager() {
            var *sm = &self._ci->getSourceManager()
            var mb  = sm->getMemoryBufferSizes()
            *malloc_buf += mb.malloc_bytes
            *mmap_buf += mb.mmap_bytes
            *sm_tab += sm->getDataStructureSizes()
        }

        if self._ci->hasPreprocessor() {
            *pp += self._ci->getPreprocessor().getTotalMemory()
        }
    }

    /// Frees this set's clang instance after HeaderIndex took nothing from
    /// it; the include graph, file list and fid map stay. Driver thread.
    /// Built or Live -> Unused. What makes this safe is ownership, not the
    /// lock: the driver calls it once the last TU owning the set finished
    /// its group, and only those TUs ask an unpinned set for its AST. A
    /// reader that loaded Live before the store still uses `_ci` after it.
    pub fn release_unused(self) {
        // Driver thread, while other groups' Sema runs: the same lock as
        // _revive, so a release and a revive of one set never interleave.
        var rlock = kairo::std::LockGuard(self._revive_mu)
        if self.contributed.load(kairo::std::MemoryOrder::relaxed) || self._ci == &null {
            return
        }

        self._keep_macros()

        // Unused BEFORE the teardown, and after the snapshot it publishes: a
        // reader that sees it takes `_revive_mu`, which this holds until the
        // instance is gone; one that sees it reads `_macros` whole.
        self._transition(self.state(), HeaderSetState::Unused)
        self._teardown()
    }

    /// `defined!` (EvalIfFolding) asks a TU's own set for its macros, and
    /// most sets are some TU's own: keep the names defined at the end of the
    /// parse, so that question never re-parses the set and a set with no
    /// instance still answers it. Before the store of the state that ends
    /// the instance's life (Unused, Dead), which publishes the snapshot.
    priv fn _keep_macros(self) {
        if self._ci == &null || !self._ci->hasPreprocessor() {
            return
        }

        var *pp = &self._ci->getPreprocessor()
        for *entry in pp->macros(true) {
            var unsafe *ii = entry->first
            if ii != &null && pp->isMacroDefined(ii) {
                self._macros.try_emplace(ii->getName(), true)
            }
        }

        self._macros_kept = true
    }

    /// Re-parse a release_unused() set on demand (a fill retry in the
    /// demanding TU's set, or `defined!` asking its macros): the same buffer,
    /// VFS and invocation, so the same AST. Its diagnostics were already
    /// reported, so the re-parse's are suppressed, and the recorded file
    /// list and include graph are kept as they were. Once per set.
    priv fn _revive(self) -> bool {
        // Parallel Sema threads reach here at once (alive() before a fill's
        // `_mu`, deduced_return, cxx_converts): one revives, the others wait
        // and find `_ci` set. A leaf lock: build() takes no sema_lock() nor
        // ForeignInstantiate's `_mu`, so taking it under either cannot
        // deadlock.
        var rlock = kairo::std::LockGuard(self._revive_mu)
        var st    = self.state()
        if st == HeaderSetState::Live {
            return true
        }

        if st == HeaderSetState::Built {
            // The first build ran before this set was shared (joined pool
            // task); publish it for the lock-free fast path. A build that
            // made no instance (the backend was not ready) never will.
            var made = self._ci != &null
            self._transition(
                HeaderSetState::Built,
                if (made) => (HeaderSetState::Live) else => (HeaderSetState::Dead),
            )

            return made
        }

        // Minted / Building: no build has finished, so nothing to publish
        // (an ask that early is a schedule bug: readers come after the
        // build group joined). Dead / Final: nothing to revive.
        if st != HeaderSetState::Unused || self._be_saved == &null {
            return false
        }

        self._transition(HeaderSetState::Unused, HeaderSetState::Reviving)
        var keep_files = std::move(self.files)
        var keep_inc   = std::move(self.includes)
        var keep_time  = std::move(self.time_files)
        self.files      = Vector<HeaderFile>()
        self.includes   = Vector<IncludeEdge>()
        self.time_files = Vector<string>()
        self.diag_buf.push_suppress()
        self._parse(unwrap!(self._be_saved)) // its verdict is the first build's (`ok`), not this one's.
        self.diag_buf.pop_suppress()
        self.files      = std::move(keep_files)
        self.includes   = std::move(keep_inc)
        self.time_files = std::move(keep_time)
        // Published only now, with the instance whole (see _ready).
        self._transition(
            HeaderSetState::Reviving,
            if (self._ci != &null) => (HeaderSetState::Live) else => (HeaderSetState::Dead),
        )

        header_set_revivals()->fetch_add(1)
        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"HeaderSet {self.id}: revived after release_unused",
        )

        return self._ci != &null
    }

    /// A set released early (HeaderSetCache::release_all before codegen)
    /// that something still asks for its AST: counted, and reported once
    /// after code generation (FrontendAction::run). A read through a kept
    /// clang_decl does not come here.
    priv static fn _note_late(released: bool) {
        if released {
            header_set_late_uses()->fetch_add(1)
        }
    }

    /// The live instance, for a read that keeps no pointer into its AST once
    /// it returns: ast() / sema() / csm() pin the set against
    /// release_unused, this does not. Revives a released set. Null when
    /// there is no instance. Every clang call through it holds sema_lock().
    pub fn unpinned_instance(self) -> unsafe *clang::CompilerInstance {
        if !self._ready() {
            return &null
        }

        return self._ci
    }

    /// Hold this around any clang::Sema call from sema (M2's RequireCompleteType).
    pub fn sema_lock(self) -> *kairo::std::RecursiveMutex {
        return &self._sema_mu
    }

    /// Is `name` a macro once the set's headers are read: a predefined one
    /// (`__linux__`) or one a header `#define`s. build() never ends the
    /// source file, so the preprocessor still holds every definition.
    /// Kairo's `defined!` (Compiler/Spec/Eval.md#defined).
    pub fn macro_defined(self, const name: string) -> bool {
        var s = self.state()
        if s != HeaderSetState::Live && HeaderSet::_past_release(s) && self._macros_kept {
            return self._macros.find(kairo::sref(name)) != self._macros.end()
        }

        if (!self._ready()) {
            return false
        }

        if !self._ci->hasPreprocessor() {
            return false
        }

        var slock = kairo::std::LockGuard(self._sema_mu)
        return self._ci->getPreprocessor().isMacroDefined(kairo::sref(name))
    }

    /// Is `::name` declared by these headers as anything but a namespace
    /// (`::malloc`, `::exit`; through `extern "C"` too, which lookup sees
    /// through)? A Kairo module whose top C++ namespace would be `name`
    /// cannot open `namespace name {` in a TU that loads them
    /// (Speller::decide_tops); a namespace is only reopened. Reads the live
    /// instance directly: ast() would pin the set (contributed), which
    /// release_unused must still be free to drop.
    pub fn declares_global(self, const name: string) -> bool {
        var known = false
        return self.lookup_global(name, &known)
    }

    /// declares_global, and `known` false when the set has no AST to ask:
    /// its parse failed.
    pub fn lookup_global(self, const name: string, @inout known: bool) -> bool {
        (known) = false
        if (!self._ready()) {
            return false
        }

        if !self._ci->hasASTContext() {
            return false
        }

        (known) = true

        var        slock = kairo::std::LockGuard(self._sema_mu)
        var        *a    = &self._ci->getASTContext()
        var unsafe *tu   = unsafe (a->getTranslationUnitDecl() as unsafe *clang::DeclContext)
        var res = tu->lookup(
            clang::DeclarationName(unsafe &a->Idents.get(kairo::sref(name))),
        )

        for r in res {
            if !llvm::isa<clang::NamespaceDecl>(r) {
                return true
            }
        }

        return false
    }

    /// Do these headers open the namespace `path`, outermost segment first?
    /// clang's lookup answers, so an inline namespace around it is seen
    /// through, as when `namespace m {` reopens `v::m`. What it holds is not
    /// asked. PRE: no stand-in is spelled yet: TypeExport opens the namespaces
    /// of Kairo's own modules in this AST. True when there is no AST to ask.
    pub fn opens_namespace(self, const path: [string]) -> bool {
        if !self._ready() || !self._ci->hasASTContext() {
            return true
        }

        var slock = kairo::std::LockGuard(self._sema_mu)
        return HeaderSet::_opens(
            unsafe (self._ci->getASTContext().getTranslationUnitDecl() as unsafe *clang::DeclContext),
            path,
            0,
        )
    }

    /// opens_namespace for the segments of `path` from `at` on, in `dc`.
    priv static fn _opens(dc: unsafe *clang::DeclContext, const path: [string], at: usize) -> bool {
        if at == path.size() {
            return true
        }

        var *a = &dc->getParentASTContext()
        var res = dc->lookup(
            clang::DeclarationName(unsafe &a->Idents.get(kairo::sref(path[at]))),
        )

        for r in res {
            var unsafe *ns = llvm::dyn_cast<clang::NamespaceDecl>(r)
            if ns != &null
                && HeaderSet::_opens(
                    unsafe (ns as unsafe *clang::DeclContext),
                    path,
                    at + 1,
                ) {
                return true
            }
        }

        return false
    }

    /// Do these headers declare, anywhere, a function that takes over an
    /// operator C++ defines for every class: a free unary `&` or a comma? One
    /// in a namespace and a friend only its class shows count: a using
    /// directive or a type the operand's is made of brings it in. True when
    /// there is no AST to ask.
    pub fn overloads_class_operator(self) -> bool {
        if !self._ready() || !self._ci->hasASTContext() {
            return true
        }

        var slock = kairo::std::LockGuard(self._sema_mu)
        return HeaderSet::_overloads(
            unsafe (self._ci->getASTContext().getTranslationUnitDecl() as unsafe *clang::DeclContext),
        )
    }

    /// overloads_class_operator for what `dc` declares.
    priv static fn _overloads(dc: unsafe *clang::DeclContext) -> bool {
        for d in dc->decls() {
            var kind = d->getKind()
            if kind == clang::Decl::Namespace
                || kind == clang::Decl::LinkageSpec
                || kind == clang::Decl::Export
                || llvm::isa<clang::RecordDecl>(d) {
                if HeaderSet::_overloads(llvm::cast<clang::DeclContext>(d)) {
                    return true
                }

                continue
            }

            if kind == clang::Decl::ClassTemplate {
                var unsafe *ct = llvm::cast<clang::ClassTemplateDecl>(d)
                if HeaderSet::_overloads(ct->getTemplatedDecl()) {
                    return true
                }

                continue
            }

            // the template's function too
            var unsafe *f = d->getAsFunction()
            if kind == clang::Decl::Friend {
                var unsafe *fr = llvm::cast<clang::FriendDecl>(d)->getFriendDecl()
                if fr == &null {
                    continue // a friend class
                }

                f = fr->getAsFunction()
            }

            if f == &null {
                continue
            }

            // a method's one parameter is the right side of a binary `&`
            var oo = f->getOverloadedOperator()
            if oo == clang::OO_Comma
                || oo == clang::OO_Amp
                    && f->getNumParams() == 1
                    && !llvm::isa<clang::CXXMethodDecl>(f) {
                return true
            }
        }

        return false
    }

    /// The header declaration `cd`, imported through this line-level list,
    /// is a global name the compile line's parse of the list (`base`) does
    /// not declare: only the line's level has it (SC471E). False without a
    /// `base`, for a name in a namespace or class (not compared), and when
    /// either parse cannot be asked.
    pub fn line_only(self, cd: unsafe *void) -> bool {
        if self.base == &null || cd == &null {
            return false
        }

        var unsafe *nd  = unsafe (cd as unsafe *clang::NamedDecl)
        var unsafe *rdc = nd->getDeclContext()->getRedeclContext()
        if !rdc->isTranslationUnit() || !nd->getDeclName().isIdentifier() {
            return false
        }

        var name  = kairo::std::from_std_string<string>(nd->getNameAsString())
        var known = false
        var has   = self.base->lookup_global(name, &known)
        return known && !has
    }

    pub fn pch_path(self) -> string {
        return f"{HeaderSet::vfs_root()}/pch/{self.id}.pch"
    }

    /// Phase B's textual include of this set: one in-memory header replaying
    /// the direct includes inside the header FP pragmas, the C ones inside
    /// extern "C". Preprocessor `Includes` cannot wrap a path themselves.
    pub fn wrap_path(self) -> string {
        return f"{HeaderSet::vfs_root()}/pch/{self.id}.h"
    }

    /// the text that enters again the header the direct import `e`
    /// named, inside extern "C" for a C one: for phase B, and for a C++
    /// TU that includes a .k (IncludeEmitter).
    ///
    /// By name, through the search path, unless phase A found it
    /// beside the importing .k (the quoted dir only phase A
    /// searches): then by that absolute path, which is the same
    /// lookup. Never a system header by absolute path: a header
    /// reached that way was found in no search dir, so its
    /// `#include_next` starts over from the first one and finds
    /// itself. libc++'s <math.h> is exactly that wrapper, and then
    /// the C library's math.h (FP_NAN and the rest) never arrives.
    pub fn replay_include(self, e: *const IncludeEdge) -> string {
        var dir = self.import_dir.copy()
        var local = dir.size() > 0
            && e->to_path.size() > dir.size() + 1
            && e->to_path.starts_with(dir)
        if local {
            var sep = e->to_path.data()[dir.size()]
            local = sep == ('/' as u8) || sep == ('\\' as u8)
        }

        var line = if (local) => ("#include \"" + e->to_path + "\"")
                   else => "#include <" + e->spelled + ">"
        if e->c_linkage {
            return "extern \"C\" {\n" + line + "\n}"
        }

        return line
    }

    /// Phase B's replay of this set's direct imports (replay_include), in the
    /// order phase A entered them. Without the FP pragmas: whoever wraps the
    /// text puts them around it once.
    pub fn replay_lines(self) -> string {
        var w = ""
        for *e in self.includes {
            if e->from_path.size() == 0 {
                w += self.replay_include(e)
                w += "\n"
            }
        }

        return w
    }

    fn has_c_linkage(self) -> bool {
        for var i: usize = 0; i < self.c_linkage.size(); ++i {
            if self.c_linkage[i] != 0 {
                return true
            }
        }

        return false
    }

    /// Whether some header is included under a guard.
    pub fn has_guard(self) -> bool {
        for *g in self.guards {
            if !g->is_empty() {
                return true
            }
        }

        return false
    }

    /// Whether header `i` is included under a guard.
    pub fn is_guarded(self, i: usize) -> bool {
        return i < self.guards.size() && !self.guards[i].is_empty()
    }

    /// The order the headers are `#include`d in: every unguarded header,
    /// then every guarded one, source order within each group. Sema's
    /// `defined!` reads the macros after the whole set, and a .k file's
    /// declarations have no order, so a guard must see every unguarded
    /// header's macros wherever that import sits in the file. A guard on
    /// a macro that another guarded header defines sees it only when that
    /// header comes first in source order.
    pub fn include_order(self) -> [usize] {
        var order: [usize]
        for var i: usize = 0; i < self.headers.size(); ++i {
            if !self.is_guarded(i) {
                order.push(i)
            }
        }

        for var i: usize = 0; i < self.headers.size(); ++i {
            if self.is_guarded(i) {
                order.push(i)
            }
        }

        return order
    }

    /// Whether the file at `path` is a program, an object or an archive, so
    /// no header whatever its name: `kairo m.k -o mutex` puts one where a
    /// later `ffi import "mutex"` in m.k looks first. A text stub library
    /// counts as text: any file that starts with a brace has its magic
    pub static fn holds_code(const path: string) -> bool {
        var magic = llvm::file_magic()
        if llvm::identify_magic(llvm::Twine(kairo::sref(path)), &magic).value() != 0 {
            return false
        }

        var kind = (magic as llvm::file_magic::Impl)
        return kind != llvm::file_magic::unknown && kind != llvm::file_magic::tapi_file
    }

    /// Whether `spelled` (as written in the .k, unquoted) was imported `ffi "c"`.
    fn is_c_header(self, const spelled: string) -> bool {
        for var i: usize = 0; i < self.headers.size(); ++i {
            if self.headers[i] == spelled && i < self.c_linkage.size() {
                return self.c_linkage[i] != 0
            }
        }

        return false
    }

    /// A header as written in the .k, minus the literal's quotes (and angle
    /// brackets, if someone wrote `"<vector>"`). The one spelling: the PP keys
    /// the set on it, build() wraps it in `#include "..."`, and the driver
    /// matches it in closure_kfids. Two spellings of one header would silently
    /// miss the closure and import nothing.
    pub static fn unquote(const lit: string) -> string {
        var s = lit.copy()
        if s.size() >= 2
            && s.data()[0] == ('\x22' as u8)
            && s.data()[s.size() - 1] == ('\x22' as u8) {
            s = s[1..s.size() - 1].copy()
        }

        if s.size() >= 2 && s.data()[0] == ('<' as u8) && s.data()[s.size() - 1] == ('>' as u8) {
            s = s[1..s.size() - 1].copy()
        }

        return s
    }

    /// Kairo fid for a clang FileID in THIS set's SM, or 0.
    pub fn kfid_for(self, cfid: clang::FileID) -> u32 {
        var it = self.cfid_to_kfid.find(cfid.getHashValue() as u64)
        if it == self.cfid_to_kfid.end() {
            return 0
        }

        return it->second
    }

    /// The header `loc` is in, as a Kairo fid: its expansion location's
    /// file, 0 when that file has none. A declaration's home is this of its
    /// getLocation(), both for where DeclImport places it and for which ffi
    /// closure sees it (a C macro body's enumerators and typedefs), so the
    /// two can never disagree.
    pub fn home_kfid(self, csm: unsafe *clang::SourceManager, loc: clang::SourceLocation) -> u32 {
        return self.kfid_for(csm->getDecomposedExpansionLoc(loc).first)
    }

    /// The Kairo range of clang's `b` .. `e`, `e` naming the start of the
    /// last token: the extent runs to that token's end. Invalid when `b`'s
    /// file has no Kairo fid (a header no declaration was imported from);
    /// one byte when `e` is in another file or before `b`.
    pub fn token_range(self,
                       csm: unsafe *clang::SourceManager,
                       ksm: *SourceManager,
                       lo:  unsafe *const clang::LangOptions,
                       b:   clang::SourceLocation,
                       e:   clang::SourceLocation) -> SourceRange {
        if !b.isValid() {
            return SourceRange::invalid()
        }

        var db = csm->getDecomposedExpansionLoc(b)
        var kb = self.kfid_for(db.first)
        if kb == 0 {
            return SourceRange::invalid()
        }

        var len: usize = 1
        if e.isValid() {
            var de = csm->getDecomposedExpansionLoc(e)
            if de.first == db.first && de.second >= db.second {
                var el = clang::Lexer::MeasureTokenLength(
                    csm->getExpansionLoc(e),
                    *csm,
                    *lo,
                )

                len = ((de.second - db.second) as usize) + (el as usize)
            }
        }

        var buf = csm->getBufferData(db.first)
        var off = db.second as usize
        if off >= buf.size() {
            return SourceRange::invalid()
        }

        if len == 0 || off + len > buf.size() {
            len = 1
        }

        return ksm->get_range(kb, off, len)
    }

    /// The Kairo range of `name` as written at `loc`, or invalid when its
    /// file has no Kairo fid (scratch buffers, <built-in>).
    pub fn name_range_at(self,
                         csm:        unsafe *clang::SourceManager,
                         ksm:        *SourceManager,
                         lo:         unsafe *const clang::LangOptions,
                         loc:        clang::SourceLocation,
                         const name: string) -> SourceRange {
        var b  = csm->getDecomposedExpansionLoc(loc)
        var kb = self.kfid_for(b.first)
        if kb == 0 {
            return SourceRange::invalid()
        }

        var len = name.size()
        // The printed name is not always what is spelled at the location.
        // `using BaseT::BaseT;` (DenseSet.h's last line) names the base's
        // CONSTRUCTOR, printed as the whole specialization: 212 bytes at an
        // offset 66 bytes from EOF, and get_range ICEd past the segment. When
        // the bytes there are not the name, the range is the one token clang
        // lexes there instead; either way it never leaves the file.
        var buf          = csm->getBufferData(b.first)
        var off          = (b.second as usize)
        var avail: usize = 0
        if off < buf.size() {
            avail = buf.size() - off
        }

        var spelled = len > 0 && len <= avail && buf.substr(off, len) == kairo::sref(name)
        if !spelled {
            var at = csm->getComposedLoc(b.first, b.second)
            len = (clang::Lexer::MeasureTokenLength(at, *csm, *lo) as usize)
        }

        if len > avail {
            len = avail
        }

        if len == 0 {
            len = 1
        }

        return ksm->get_range(kb, off, len)
    }

    priv fn _build_path_index(self) {
        if self._idx_built {
            return
        }

        self._idx_built = true
        for var i: usize = 0; i < self.files.size(); ++i {
            self._file_at.try_emplace(kairo::sref(self.files[i].path), i as u32)
        }

        for var i: usize = 0; i < self.includes.size(); ++i {
            var a = self._node(self.includes[i].from_path)
            var b = self._node(self.includes[i].to_path)
            self._node_out[a as usize].push(b)
        }

        for *e in self.macro_edges {
            var a = self._node(e->from_path)
            var b = self._node(e->def_path)
            self._node_macro[a as usize].push(b)
        }
    }

    /// records that a conditional in `from` was false because of a macro
    /// defined in `def` (MacroEdge). HeaderSetPPCallbacks, on the build's
    /// thread; only the first build records, a revive re-reads the same
    /// text.
    pub fn record_macro_edge(self, const from: string, const def: string) {
        if self.state() != HeaderSetState::Building {
            return
        }

        var key = from.copy() + "\n" + def
        if !self._macro_edge_seen.insert(kairo::sref(key)).second {
            return
        }

        var e = MacroEdge{}
        e.from_path = from.copy()
        e.def_path  = def.copy()
        self.macro_edges.push(e)
    }

    priv fn _node(self, const p: string) -> u32 {
        var it = self._node_of.find(kairo::sref(p))
        if it != self._node_of.end() {
            return it->second
        }

        var n = (self._node_path.size() as u32)
        self._node_of.try_emplace(kairo::sref(p), n)
        self._node_path.push(p.copy())
        self._node_out.push([])
        self._node_macro.push([])
        return n
    }

    /// The transitive include closure of one header spelling as graph nodes
    /// (`_node_path`), the header itself first; empty when the spelling never
    /// resolved. `macros` follows the MacroEdges too. Needs `files`,
    /// `includes` and `macro_edges` final (the build returned).
    priv fn _closure_nodes(self, const spelled: string, macros: bool) -> [u32] {
        // The root is the direct include (an edge from the injected main)
        // whose spelling matches. "time.h" also suffix-matches
        // ".../sys/time.h", so among the matches the shortest path wins: it
        // is the one with the fewest directories before the spelling. The
        // walk is LIFO with children pushed in include order.
        self._build_path_index()
        var ns:  [u32]
        var root       = u32::MAX
        var mit        = self._node_of.find(kairo::sref(""))
        if mit != self._node_of.end() {
            var *direct = &self._node_out[mit->second as usize]
            for var k: usize = 0; k < direct->size(); ++k {
                var cand  = (*direct)[k]
                var cpath = self._node_path[cand as usize].size()
                if !self._spelling_matches(
                    spelled,
                    self._node_path[cand as usize],
                ) {
                    continue
                }

                if root == u32::MAX {
                    root = cand
                } else if cpath < self._node_path[root as usize].size() {
                    root = cand
                }
            }
        }

        if root != u32::MAX {
            var seen: [u8]
            seen.resize(self._node_path.size(), 0)
            var work: [u32]
            work.push(root)
            while !work.is_empty() {
                var p = work.remove(work.size() - 1) as usize
                if seen[p] != 0 {
                    continue
                }

                seen[p] = 1
                ns.push(p as u32)
                for var j: usize = 0; j < self._node_out[p].size(); ++j {
                    work.push(self._node_out[p][j])
                }

                if macros {
                    for var j: usize = 0; j < self._node_macro[p].size(); ++j {
                        work.push(self._node_macro[p][j])
                    }
                }
            }
        }

        return ns
    }

    /// The transitive include closure of one header spelling, the header
    /// itself first, then the files only a MacroEdge reaches
    /// (closure_macro_only counts them), mapped through kfid_of_path with
    /// zeros dropped: what _attach_ffi_edges stamps on an ffi import. Empty
    /// when the spelling never resolved. Every TU sharing this set imports
    /// the same headers, so it is memoized per spelling (driver thread only,
    /// after index()).
    pub fn closure_kfids(self, const spelled: string) -> unsafe *[u32] {
        var it = self._closure_memo.find(kairo::sref(spelled))
        if it != self._closure_memo.end() {
            return unsafe &it->second
        }

        var ks:   [u32]
        var inc         = self._closure_nodes(spelled, false)
        var all         = self._closure_nodes(spelled, true)
        var seen: [u8]
        seen.resize(self._node_path.size(), 0)
        for var i: usize = 0; i < inc.size(); ++i {
            seen[inc[i] as usize] = 1
            var k = self.kfid_of_path(self._node_path[inc[i] as usize])
            if k != 0 {
                ks.push(k)
            }
        }

        var extra: u32 = 0
        for var i: usize = 0; i < all.size(); ++i {
            if seen[all[i] as usize] != 0 {
                continue
            }

            var k = self.kfid_of_path(self._node_path[all[i] as usize])
            if k != 0 {
                ks.push(k)
                extra += 1
            }
        }

        self._macro_only.try_emplace(kairo::sref(spelled), extra)
        var memo_key               = kairo::sref(spelled)
        var slot:    unsafe *[u32] = unsafe &self._closure_memo[memo_key]
        *slot = ks
        return slot
    }

    /// How many of closure_kfids(`spelled`)'s last fids only a MacroEdge
    /// reaches: their names are the import's, and their definitions are not
    /// (CodegenBackend::set_header_sets).
    pub fn closure_macro_only(self, const spelled: string) -> u32 {
        self.closure_kfids(spelled)
        var it = self._macro_only.find(kairo::sref(spelled))
        return if (it == self._macro_only.end()) => (0 as u32) else => it->second
    }

    /// After a failed build, one flag per `headers` entry: the parse put an
    /// error on that header's own include line (it was not found) or in a
    /// file it includes, itself too. The lists holding such a header are
    /// the ones HeaderSetCache parses on their own; the flags choose who
    /// shares a parse and never a verdict, so a header blamed for an error
    /// another one caused costs a parse and nothing else. All zero when
    /// clang gave no error a place. Build thread, once the build returned.
    pub fn blamed(self) -> [u8] {
        var out: [u8]
        out.resize(self.headers.size(), 0)
        for var i: usize = 0; i < self._err_lines.size(); ++i {
            var line = self._err_lines[i]
            if line == 0 || line > self._main_header.size() {
                continue
            }

            var h = self._main_header[line - 1]
            if h != u32::MAX {
                out[h as usize] = 1
            }
        }

        if self._err_files.is_empty() {
            return out
        }

        self._build_path_index()
        var bad: [u8]
        bad.resize(self._node_path.size(), 0)
        var any = false
        for var i: usize = 0; i < self._err_files.size(); ++i {
            var it = self._node_of.find(kairo::sref(self._err_files[i]))
            if it != self._node_of.end() {
                bad[it->second as usize] = 1
                any                      = true
            }
        }

        if !any {
            return out
        }

        for var h: usize = 0; h < self.headers.size(); ++h {
            if out[h] != 0 {
                continue
            }

            var ns = self._closure_nodes(self.headers[h], false)
            for var i: usize = 0; i < ns.size(); ++i {
                if bad[ns[i] as usize] != 0 {
                    out[h] = 1
                    break
                }
            }
        }

        return out
    }

    fn kfid_of_path(self, const p: string) -> u32 {
        self._build_path_index()
        var it = self._file_at.find(kairo::sref(p))
        if it == self._file_at.end() {
            return 0
        }

        return self.files[it->second as usize].kfid
    }

    priv fn _spelling_matches(self, const spelled: string, const path: string) -> bool {
        // `"c1.h"` vs `/abs/dir/c1.h`: suffix match on a path boundary.
        if path.size() < spelled.size() {
            return false
        }

        var off = path.size() - spelled.size()
        if kairo::std::to_std_string(path).compare(
            off,
            spelled.size(),
            kairo::std::to_std_string(spelled),
        ) != 0 {
            return false
        }

        if off == 0 {
            return true
        }

        var c = path.data()[off - 1]
        return c == ('/' as u8) || c == ('\\' as u8)
    }

    /// # build (pool thread)

    /// The set's first build: Minted -> Building -> Built, on the one pool
    /// thread HeaderSetCache gave it. Readers wait for the build group, so
    /// nothing reads `ok`, `files` or `includes` before the Built store.
    ///
    /// A failed parse ends Dead, its instance freed here: nothing is
    /// imported from a set clang rejected (HeaderIndex::index), so the AST
    /// is only weight, and a graph whose union fails parses list after list,
    /// each failure otherwise holding its own until the end of the build.
    /// The file list, include graph, diagnostics and macro names stay.
    fn build(self, be: *ClangBackend) {
        self._transition(HeaderSetState::Minted, HeaderSetState::Building)
        self.ok = self._parse(be)
        if !self.ok {
            {
                // no reader has `_ci` yet (Building), the lock is for macros_known
                var rlock = kairo::std::LockGuard(self._revive_mu)
                self._keep_macros()
                self._teardown()
            }

            self._transition(HeaderSetState::Building, HeaderSetState::Dead)
        } else {
            self._transition(HeaderSetState::Building, HeaderSetState::Built)
        }

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"HeaderSet: built key={self.headers.size()} header(s), level '{self.words}', {self.files.size()} file(s) entered, ok={self.ok}",
        )
    }

    /// Parse the set and keep the instance alive: true when clang parsed
    /// every header with no error. build() and _revive's re-parse; the
    /// caller owns the state. An early false can leave `_ci` set to an
    /// instance with no SourceManager / target / AST (_teardown frees it).
    priv fn _parse(self, be: *ClangBackend) -> bool {
        var _t = TimeRegion("HeaderSetBuild")
        self._be_saved = be
        be->startup() // idempotent, mutex-guarded.
        if !be->ready() {
            return false
        }

        if self.state() == HeaderSetState::Building {
            self._host.host_dirs   = be->host_after_dirs()
            self._host.named_roots = be->named_include_roots()
        }

        // Own invocation: a COPY of the backend's, so LangOpts/target/header
        // search are byte-identical (the PCH reader validates them) and this
        // instance's Inputs/OutputFile edits touch nothing shared.
        var inv = cxx::std::make_shared<clang::CompilerInvocation>(
            *be->invocation(),
        )

        add_feature_words(inv.get(), self.words)
        self._main = string()
        self._main_locs.clear()
        self._main_header.clear()
        // The headers keep C++'s FP semantics, not Kairo's (ClangBackend::
        // header_fp_pragmas). One _main_locs entry per line, as for every
        // other line here: the adapter maps clang's line numbers through it.
        var fp_open:  [string]
        var fp_close: [string]
        be->header_fp_pragmas(&fp_open, &fp_close)
        for *l in fp_open {
            self._main.push_string(*l)
            self._main.push_string("\n")
            self._main_locs.push(SourceRange::invalid())
            self._main_header.push(u32::MAX)
        }

        // A header that ends mid-declaration runs on into the closing
        // lines, and clang's error then lands there: the last include is
        // what ran out.
        var last_at = SourceRange::invalid()
        var last_i  = u32::MAX
        var order   = self.include_order()
        for var i: usize in order {
            var c  = i < self.c_linkage.size() && self.c_linkage[i] != 0
            var at = SourceRange::invalid()
            if i < self.header_locs.size() {
                at = self.header_locs[i]
            }

            last_at = at
            last_i  = i as u32
            var guarded = self.is_guarded(i)
            if guarded {
                self._main.push_string("#if ")
                self._main.push_string(self.guards[i])
                self._main.push_string("\n")
                self._main_locs.push(at)
                self._main_header.push(i as u32)
            }

            if c {
                self._main.push_string("extern \"C\" {\n")
                self._main_locs.push(SourceRange::invalid())
                self._main_header.push(i as u32)
            }

            // The quoted search starts in import_dir (below), the angled one
            // after it: clang reads what resolve_spelling names. Tested first,
            // as clang retries a failed angled include as a quoted one
            var *h              = &self.headers[i]
            var lines: [string] = [f"#include \"{*h}\""]
            if self.import_dir.size() > 0 && HeaderSet::holds_code(f"{self.import_dir}/{*h}") {
                lines = [
                    f"#if __has_include(<{*h}>)",
                    f"#include <{*h}>",
                    "#else",
                    f"#error '{*h}' file not found: the file of that name beside the import is a program, an object or an archive",
                    "#endif",
                ]
            }

            for *l in lines {
                self._main.push_string(*l)
                self._main.push_string("\n")
                self._main_locs.push(at)
                self._main_header.push(i as u32)
            }

            if c {
                self._main.push_string("}\n")
                self._main_locs.push(SourceRange::invalid())
                self._main_header.push(i as u32)
            }

            if guarded {
                self._main.push_string("#endif\n")
                self._main_locs.push(SourceRange::invalid())
                self._main_header.push(i as u32)
            }
        }

        for *l in fp_close {
            self._main.push_string(*l)
            self._main.push_string("\n")
            self._main_locs.push(last_at)
            self._main_header.push(last_i)
        }

        var buf = llvm::MemoryBuffer::getMemBuffer(
            kairo::sref(self._main),
            kairo::sref(r"<injected>"),
            false,
        )

        var *fe = &inv->getFrontendOpts()
        fe->Inputs.clear()
        fe->Inputs.push_back(
            clang::FrontendInputFile(
                buf->getMemBufferRef(),
                clang::InputKind(clang::Language::CXX),
            ),
        )

        fe->DisableFree = 1 // we own the AST's lifetime.
        // Kairo imports declarations; nothing reads a header function's body
        // (records' and enums' definitions are not bodies). Clang still
        // parses the bodies semantics needs (constexpr, deduced return
        // types), and codegen compiles against the merged PCH, which parses
        // every body. Bodies were most of each set's parse and AST.
        fe->SkipFunctionBodies = 1 // a 1-bit field: an integer, not a bool, for Stage 1.
        // A quoted include from a .k file resolves relative to that file's
        // directory, exactly as it would from a .cpp beside it. IgnoreSysRoot
        // (the last argument) MUST be true: the directory is a real absolute
        // path, and with `-isysroot` set clang would otherwise prefix it with
        // the sysroot and search /usr/<the .k's dir>: every local ffi header
        // "file not found" the moment a sysroot is passed.
        if self.import_dir.size() > 0 {
            var e = clang::HeaderSearchOptions::Entry(
                llvm::StringRef(kairo::std::to_std_string(self.import_dir)),
                clang::frontend::Quoted,
                false,
                true,
            )

            inv->getHeaderSearchOpts().UserEntries.insert(
                inv->getHeaderSearchOpts().UserEntries.cbegin(),
                e,
            )
        }

        inv->getPreprocessorOpts().Includes.clear() // the buffer IS the includes.

        self._printer = @cxx::new clang::TextDiagnosticPrinter(
            &llvm::errs(),
            &self._diag_opts,
        )

        self._ci = @cxx::new clang::CompilerInstance(inv)
        if !setup_diagnostics(self._ci, be->vfs(), self._printer, false) {
            return false
        }

        // Every clang diagnostic of this set goes through the Kairo engine,
        // not the printer. Here there is no importer yet and no header fid
        // (cfid_to_kfid fills at index()), so they buffer in diag_buf, each
        // keeping clang's own file:line:col in its text.
        self._ksm = be->ksm()
        var unsafe *bda = self.begin_diag(&self.diag_buf)
        finally {
            self.end_diag(bda)
        }

        // The first build's errors only: a revive parses the same text, and
        // its verdict is that build's.
        if self.state() == HeaderSetState::Building {
            bda->err_files = unsafe &self._err_files
            bda->err_lines = unsafe &self._err_lines
        }

        if !setup_target(self._ci) {
            return false
        }

        self._act       = kairo::std::create<HeaderSetAction>()
        self._act->_set = &self

        // A file that is no C++ gives an error per token, each formatted and
        // kept. Only the parse is capped: past the limit clang stops
        // instantiating, and Sema asks a live set for instances
        self._ci->getDiagnostics().setErrorLimit(be->error_limit())

        // BeginSourceFile + Execute, NOT ExecuteAction: EndSourceFile would
        // destroy the ASTContext, and the whole point is that it lives on.
        var ran = begin_and_execute(
            &*self._act,
            self._ci,
            fe->Inputs[0],
            &self._began,
        )

        self._ci->getDiagnostics().setErrorLimit(0)

        // The parser leaves no current scope, and a later instantiation of a
        // body (a range-for) reads it.
        if ran && self._ci->hasSema() {
            self._scope = kairo::clang_scope::enter_tu_scope(
                &self._ci->getSema(),
            )
        }

        return ran && self._ci->getDiagnostics().getNumErrors() == 0
    }

    /// # diagnostics

    /// Route this set's clang diagnostics into `sink` until end_diag(), then
    /// back to whichever client was active before. Nests: a fill that
    /// spells a nested instance argument can fill again, and must hand the
    /// outer fill's adapter back, not the printer. Caller holds sema_lock(),
    /// or is build(), which owns the instance outright.
    pub fn begin_diag(self, sink: *BufferedDiagSink) -> unsafe *ClangDiagAdapter {
        var unsafe *a = kairo::std::create<ClangDiagAdapter>()
        a->sink = sink
        a->ksm       = unwrap!(self._ksm)
        a->fidmap    = unsafe &self.cfid_to_kfid
        a->main_locs = unsafe &self._main_locs
        var *be? = self.backend()
        if be != null {
            a->lib_roots = be->library_dirs()
        }

        var *de = &self._ci->getDiagnostics()
        self._clients.push(de->getClient())
        de->setClient(a, false)
        a->BeginSourceFile(self._ci->getLangOpts(), &null)
        return a
    }

    /// Flush `a`, restore the client begin_diag replaced, free `a`. Null is
    /// a no-op, so a caller with no sink can pair the two unconditionally.
    pub fn end_diag(self, a: unsafe *ClangDiagAdapter) {
        if a == &null {
            return
        }

        a->EndSourceFile()
        a->finish()
        var prev: unsafe *clang::DiagnosticConsumer = self._printer
        if !self._clients.is_empty() {
            prev = self._clients[self._clients.size() - 1]
            self._clients.pop()
        }

        self._ci->getDiagnostics().setClient(prev, false)
        if a != &null {
            kairo::std::destroy(a)
        }
    }

    /// build()'s buffered diagnostics into the driver's engine. Driver
    /// thread, after the build joined. Idempotent: the buffer drains empty.
    pub fn drain_diags(self, engine: *DiagEngine, sm: *SourceManager) {
        if self.only_base {
            self.discard_diags()
            return
        }

        self._report_kairo_includes(engine, sm)
        self._host.report(engine, sm)
        self.diag_buf.drain_into(engine, sm)
    }

    /// Drops what the first build would have reported: a union set that
    /// failed hands its headers to the views, whose own builds report them.
    pub fn discard_diags(self) {
        self.diag_buf.discard()
        self.kairo_includes.clear()
        self._host.hits.clear()
    }

    /// records the `#include` of the Kairo file `file`, written at
    /// `hash_loc` as `file_name`: HeaderSetPPCallbacks, on the
    /// build's thread, before clang enters the file.
    ///
    /// Where it is, and which `ffi import` reached it, are clang
    /// facts that die with the instance, so they are taken now; the
    /// words are drain's (_report_kairo_includes). Only the first
    /// build records: a revive re-parses the same text, and its
    /// diagnostics were already reported.
    pub fn record_kairo_include(self,
                                csm:            unsafe *clang::SourceManager,
                                hash_loc:       clang::SourceLocation,
                                filename_range: clang::CharSourceRange,
                                file_name:      llvm::StringRef,
                                file:           clang::FileEntryRef) {
        if self.state() != HeaderSetState::Building {
            return
        }

        var hit = KairoIncludeHit{}
        hit.spelled = string(
            unsafe ((file_name.data() as unsafe *const u8) as *const u8),
            file_name.size(),
        )

        var name = file.getName()
        hit.path = string(
            unsafe ((name.data() as unsafe *const u8) as *const u8),
            name.size(),
        )

        hit.real = Path::real_path_of(hit.path.copy())

        hit.site = self._include_site(csm, hash_loc, filename_range)

        // One report per include line: a header with no guard, included
        // twice, meets the same line twice.
        for *k in self.kairo_includes {
            if k->site.header == hit.site.header
                && k->site.offset == hit.site.offset
                && k->spelled == hit.spelled {
                return
            }
        }

        self.kairo_includes.push(hit)
    }

    /// where the include at `hash_loc` sits: the header holding the
    /// line and the file name's span in it, and the `ffi import` it
    /// was reached from (_main_locs). Clang facts that die with the
    /// instance, so taken when the include is met.
    priv fn _include_site(self,
                          csm:            unsafe *clang::SourceManager,
                          hash_loc:       clang::SourceLocation,
                          filename_range: clang::CharSourceRange) -> IncludeSite {
        var site = IncludeSite{}
        // Up the include stack to the set's main buffer, whose line names
        // the import (_main_locs). Each step is one level out, so it ends.
        var main  = csm->getMainFileID()
        var from  = csm->getFileID(hash_loc)
        var cur   = from
        var at    = hash_loc
        var depth = 0
        while cur != main && cur.isValid() {
            at = csm->getIncludeLoc(cur)
            if at.isInvalid() {
                break
            }

            cur = csm->getFileID(at)
            ++depth
        }

        site.import_at = SourceRange::invalid()
        if cur == main {
            var dec  = csm->getDecomposedExpansionLoc(at)
            var line = (csm->getLineNumber(dec.first, dec.second) as usize)
            if line > 0 && line <= self._main_locs.size() {
                site.import_at = self._main_locs[line - 1]
            }
        }

        if from != main {
            var fe = csm->getFileEntryRefForID(from)
            if fe.has_value() {
                var hn = fe->getName()
                site.header = string(
                    unsafe ((hn.data() as unsafe *const u8) as *const u8),
                    hn.size(),
                )
            }

            site.nested = depth > 1
            var b = csm->getDecomposedExpansionLoc(filename_range.getBegin())
            var e = csm->getDecomposedExpansionLoc(filename_range.getEnd())
            site.offset = b.second
            if e.first == b.first && e.second > b.second {
                site.length = e.second - b.second
            }
        }

        return site
    }

    /// records an `#include` that clang resolved through one of the
    /// host's system directories where a named include root was meant to
    /// supply it (HostIncludeCheck::judge), with the `ffi import` that
    /// reached it. First build only, as record_kairo_include.
    pub fn record_host_include(self,
                               csm:            unsafe *clang::SourceManager,
                               hash_loc:       clang::SourceLocation,
                               filename_range: clang::CharSourceRange,
                               file_name:      llvm::StringRef,
                               search_path:    llvm::StringRef) {
        if self.state() != HeaderSetState::Building || !self._host.active() {
            return
        }

        var hit = HostHeaderHit{}
        var ok = self._host.judge(
            string(
                unsafe ((file_name.data() as unsafe *const u8) as *const u8),
                file_name.size(),
            ),
            string(
                unsafe ((search_path.data() as unsafe *const u8) as *const u8),
                search_path.size(),
            ),
            HostIncludeCheck::file_of(csm, hash_loc),
            &hit,
        )

        if !ok {
            return
        }

        hit.site = self._include_site(csm, hash_loc, filename_range)
        self._host.add(hit)
    }

    /// R070 for each kairo_includes entry, then the list emptied. Driver
    /// thread: the Kairo SourceManager now holds every file of the build, so
    /// "already part of this compilation" is the same answer on every run.
    priv fn _report_kairo_includes(self, engine: *DiagEngine, sm: *SourceManager) {
        var none: u32 = u32::MAX
        for *hit in self.kairo_includes {
            var imported = ""
            var importer = ""
            if hit->site.import_at.is_valid() {
                imported = HeaderSet::unquote(sm->get_text(hit->site.import_at))
                importer = Path::real_path_of(
                    sm->get_filename(hit->site.import_at),
                )
            }

            if hit->site.header.is_empty() {
                // The import names the .k itself. Quoted as the import
                // spells it: the set's buffer includes the resolved path.
                var named = if (imported.is_empty()) => (hit->spelled.copy())
                            else => imported.copy()
                var b = engine->report(
                    DiagCode(DiagID::R070E),
                    hit->site.import_at.start,
                    f"'{named}' is a Kairo source file, which `ffi import` cannot read as a C or C++ header",
                )

                if hit->site.import_at.is_valid() {
                    b.first(hit->site.import_at)
                }

                // `self::stem` is only right for a file beside the importer
                // that pins no path of its own.
                var how = "a Kairo file is imported with `import`, not `ffi import`"
                if Path::parent_of(named).is_empty() {
                    var pin = read_module_pin_in(sm, hit->real.copy())
                    var path = if (pin.is_empty()) => ("self::" + Path::stem_of(
                                   named,
                               ))
                               else => join_import_segments(pin)
                    how += f"; this one is `import {path}`"
                }

                b.note(DiagCode(DiagID::R070N), how)

                b.emit()
                continue
            }

            var why = ""
            if !importer.is_empty() && importer == hit->real {
                why = " (it is the file that imports this header)"
            } else if sm->find_fid(Path(hit->path)) != none
                || sm->find_fid(Path(hit->real)) != none {
                why = " (it is already part of this compilation)"
            }

            var at_line = HostIncludeCheck::site_range(sm, hit->site)

            var b = engine->report(
                DiagCode(DiagID::R070E),
                at_line.start,
                f"a C or C++ header imported from Kairo cannot include the Kairo source file '{hit->spelled}'{why}",
            )

            if at_line.is_valid() {
                b.first(
                    at_line,
                    "skipped: it would be read as C++; the rest of the header is still imported",
                )
            }

            if hit->site.import_at.is_valid() {
                var msg = f"'{imported}' is imported here"
                if hit->site.nested {
                    msg = f"'{imported}' is imported here, and its includes reach '{Path::filename_of(hit->site.header)}'"
                }

                b.note(hit->site.import_at.start, msg)
            }

            b.note(
                DiagCode(DiagID::R070N),
                "the header has to declare what it uses itself; C++ reaches Kairo declarations through kcc, where a C++ source file can #include a .k file",
            )

            b.emit()
        }

        self.kairo_includes.clear()
    }

    /// Root of the in-memory VFS mount. Must be absolute on the HOST: on
    /// Windows a path with no drive letter is drive-relative, and the overlay
    /// resolves it against the cwd, so registration and lookup never agree.
    /// The drive is fake; the overlay serves it and nothing touches disk.
    pub static fn vfs_root() -> string {
        eval if defined!(_WIN32) {
            return "C:/kairo"
        }

        return "/kairo"
    }

    /// # release (driver thread)

    /// Final, from any state, then the instance freed: HeaderSetCache::
    /// release_all (driver thread, Sema done) and the set's own end. No
    /// revival past this, and any later ask is a late use (_note_late). Under
    /// `_revive_mu`, so a release and a revive of one set never interleave.
    /// Not a _transition: every state may end here, and the end repeats it.
    fn release(self) {
        var rlock = kairo::std::LockGuard(self._revive_mu)
        self._state.store(
            HeaderSetState::Final as u8,
            kairo::std::MemoryOrder::release,
        )

        self._teardown()
    }

    /// Free the clang instance and everything build() made for it; the
    /// file list, include graph and fid map stay. Caller holds `_revive_mu`
    /// and has already moved the state off Live.
    priv fn _teardown(self) {
        if self._act != &null {
            // build() set DisableFree so the AST outlives the parse; left set,
            // EndSourceFile LEAKS Sema, ASTContext, Preprocessor and the
            // managers (BuryPointer) and a release frees nothing. ~200 MB a
            // set on the self-host graph.
            if self._ci != &null {
                self._ci->getFrontendOpts().DisableFree = 0
            }

            if self._scope != &null && self._ci != &null && self._ci->hasSema() {
                kairo::clang_scope::leave_tu_scope(
                    &self._ci->getSema(),
                    self._scope,
                )
            }

            self._scope = &null
            if self._ci != &null && self._began {
                self._act->EndSourceFile()
            }

            self._began = false
            kairo::std::destroy(self._act)
            self._act = &null
        }

        if self._ci != &null {
            @cxx::delete self._ci
            self._ci = &null
        }

        if self._printer != &null {
            @cxx::delete self._printer
            self._printer = &null
        }
    }
}

override fn HeaderSetPPCallbacks::FileChanged(self,
                                              loc:    clang::SourceLocation,
                                              reason: clang::PPCallbacks::FileChangeReason,
                                              kind:   clang::SrcMgr::CharacteristicKind,
                                              prev:   clang::FileID) {
    if reason != clang::PPCallbacks::EnterFile {
        return
    }

    var fid = self.csm->getFileID(loc)
    var fe  = self.csm->getFileEntryRefForID(fid)
    if !fe.has_value() { // <built-in>, scratch: not a file.
        return
    }

    var name = fe->getName()
    var p = string(
        unsafe ((name.data() as unsafe *const u8) as *const u8),
        name.size(),
    )

    // A .k the hook stood down: nothing of it is in the AST, and as a
    // "header" it would get a Kairo fid and a place in every closure.
    if p == "<injected>" || name.ends_with(kairo::sref(r".k")) {
        return
    }

    for var i: usize = 0; i < self._set->files.size(); ++i {
        if self._set->files[i].cfid_hash == fid.getHashValue() { // re-entered (guard miss); once.
            return
        }
    }

    var hf = HeaderFile{}
    hf.path      = p.copy()
    hf.cfid_hash = fid.getHashValue()
    hf.is_system = clang::SrcMgr::isSystem(kind)
    hf.csize     = ClangLocMap::lexed_size(*self.csm, fid)
    var hash = hf.cfid_hash
    self._set->files.push(hf)
    if self._set->header_of(p) < self._set->headers.size() {
        self._set->body_files.insert(hash as u64)
    }
}

override fn HeaderSetPPCallbacks::InclusionDirective(
    self,
    hash_loc:          clang::SourceLocation,
    const include_tok: clang::Token,
    file_name:         llvm::StringRef,
    is_angled:         bool,
    filename_range:    clang::CharSourceRange,
    file:              clang::OptionalFileEntryRef,
    search_path:       llvm::StringRef,
    relative_path:     llvm::StringRef,
    suggested_module:  unsafe *const clang::Module,
    module_imported:   bool,
    file_type:         clang::SrcMgr::CharacteristicKind,
) {
    if !file.has_value() {
        return
    }

    var to = file->getName()
    if to.ends_with(kairo::sref(r".k")) {
        self._set->record_kairo_include(
            self.csm,
            hash_loc,
            filename_range,
            file_name,
            *file,
        )

        return
    }

    self._set->record_host_include(
        self.csm,
        hash_loc,
        filename_range,
        file_name,
        search_path,
    )

    var e = IncludeEdge{}
    e.to_path = string(
        unsafe ((to.data() as unsafe *const u8) as *const u8),
        to.size(),
    )

    var from_fid = self.csm->getFileID(hash_loc)
    var from_fe  = self.csm->getFileEntryRefForID(from_fid)
    if from_fe.has_value() {
        var fn_ = from_fe->getName()
        e.from_path = string(
            unsafe ((fn_.data() as unsafe *const u8) as *const u8),
            fn_.size(),
        )

        if e.from_path == "<injected>" {
            e.from_path = ""
        }
    }

    if e.from_path.size() == 0 {
        e.spelled = string(
            unsafe ((file_name.data() as unsafe *const u8) as *const u8),
            file_name.size(),
        )

        e.c_linkage = self._set->is_c_header(e.spelled)
    }

    self._set->includes.push(e)
}

/// The file `loc` (its expansion) is in, "" for none (<built-in>, the
/// command line, scratch buffers, the injected main).
priv fn file_of_loc(csm: unsafe *clang::SourceManager, loc: clang::SourceLocation) -> string {
    if !loc.isValid() {
        return ""
    }

    var fe = csm->getFileEntryRefForID(
        csm->getFileID(csm->getExpansionLoc(loc)),
    )

    if !fe.has_value() {
        return ""
    }

    var name = fe->getName()
    var p = string(
        unsafe ((name.data() as unsafe *const u8) as *const u8),
        name.size(),
    )

    if p == "<injected>" {
        return ""
    }

    return p
}

/// The file `md`'s definition is in, "" for none or an undefined macro.
priv fn def_file_of(csm: unsafe *clang::SourceManager, const md: clang::MacroDefinition) -> string {
    var unsafe *mi = md.getMacroInfo()
    if mi == &null {
        return ""
    }

    return file_of_loc(csm, mi->getDefinitionLoc())
}

/// The conditional at `at` was false because of a macro defined in `def`:
/// a MacroEdge, unless `def` is the conditional's own file or includes it,
/// directly or not. An includer's macro (`__need_size_t` before `stddef.h`)
/// chooses what this reading of the file is for that includer, and declares
/// nothing for it elsewhere.
priv fn note_skip(cb: *HeaderSetPPCallbacks, at: clang::SourceLocation, const def: string) {
    var from = file_of_loc(cb->csm, at)
    if def.is_empty() || from.is_empty() || from == def {
        return
    }

    var main = cb->csm->getMainFileID()
    var cur  = cb->csm->getFileID(cb->csm->getExpansionLoc(at))
    while cur.isValid() && cur != main { // each step is one level out, so it ends
        var inc = cb->csm->getIncludeLoc(cur)
        if inc.isInvalid() {
            break
        }

        cur = cb->csm->getFileID(inc)
        if file_of_loc(cb->csm, inc) == def {
            return
        }
    }

    cb->_set->record_macro_edge(from, def)
}

override fn HeaderSetPPCallbacks::Ifndef(self,
                                         loc:        clang::SourceLocation,
                                         const name: clang::Token,
                                         const md:   clang::MacroDefinition) {
    note_skip(&self, loc, def_file_of(self.csm, md))
}

override fn HeaderSetPPCallbacks::Defined(self,
                                          const name: clang::Token,
                                          const md:   clang::MacroDefinition,
                                          range:      clang::SourceRange) {
    var def = def_file_of(self.csm, md)
    if !def.is_empty() {
        self._set->cond_defined.push(def)
    }
}

override fn HeaderSetPPCallbacks::If(self,
                                     loc:   clang::SourceLocation,
                                     range: clang::SourceRange,
                                     value: clang::PPCallbacks::ConditionValueKind) {
    if value == clang::PPCallbacks::CVK_False {
        for *d in self._set->cond_defined {
            note_skip(&self, loc, *d)
        }
    }

    self._set->cond_defined.clear()
}

override fn HeaderSetPPCallbacks::Elif(self,
                                       loc:    clang::SourceLocation,
                                       range:  clang::SourceRange,
                                       value:  clang::PPCallbacks::ConditionValueKind,
                                       if_loc: clang::SourceLocation) {
    if value == clang::PPCallbacks::CVK_False {
        for *d in self._set->cond_defined {
            note_skip(&self, loc, *d)
        }
    }

    self._set->cond_defined.clear()
}

override fn HeaderSetAction::CreateASTConsumer(self,
                                               @inout ci: clang::CompilerInstance,
                                               in_file:   llvm::StringRef) -> cxx::std::unique_ptr<clang::ASTConsumer> {
    // No PCHGenerator: phase B loads the merged CodegenPCH, built
    // for every graph with a header set, and falls back to the sets' text,
    // never to a set's own PCH. Serializing each of the self-host graph's
    // 115 sets was ~11% of their build CPU, and the bytes were kept for the
    // whole run. The parse is still a TU prefix (getTranslationUnitKind).
    var c = cxx::std::make_unique<HeaderSetConsumer>()
    c->_set = self._set
    c->csm  = unsafe &ci.getSourceManager()
    return cxx::std::unique_ptr<clang::ASTConsumer>(c.release())
}

override fn HeaderSetConsumer::shouldSkipFunctionBody(self, d: unsafe *clang::Decl) -> bool {
    if d == &null {
        return true
    }

    var fid = self.csm->getFileID(self.csm->getExpansionLoc(d->getLocation()))
    return self._set->body_files.count(fid.getHashValue() as u64) == 0
}

override fn HeaderSetAction::getTranslationUnitKind(self) -> clang::TranslationUnitKind {
    return clang::TU_Prefix // a PCH is a prefix, never a whole TU.
}

override fn HeaderSetAction::BeginSourceFileAction(self,
                                                   @inout ci: clang::CompilerInstance) -> bool {
    if !clang::ASTFrontendAction::BeginSourceFileAction(self, &ci) {
        return false
    }

    // A header's `#include "x.k"`: clang reads the .k as C++, its
    // errors point into Kairo text, the declarations after it are lost and
    // Sema cascades. The hook hands clang an empty declaration instead, and
    // InclusionDirective records the include for the set to report.
    self.hook.refuse = true
    self.hook.install(&ci)

    var cb = cxx::std::make_unique<HeaderSetPPCallbacks>()
    cb->_set = self._set
    cb->csm  = unsafe &ci.getSourceManager()
    ci.getPreprocessor().addPPCallbacks(
        cxx::std::unique_ptr<clang::PPCallbacks>(cb.release()),
    )

    watch_time_macros(&ci, null, &self._set->time_files)
    return true
}
