/// --- The Kairo Project ------------------- Sema/Foreign/HeaderIndex.k --- ///
///
/// Driver-thread index of a built HeaderSet: mint a Kairo fid, an
/// ASTContext and a TranslationUnit per header clang touched (in
/// the order it touched them), then two passes of DeclImport over
/// the clang TU, then freeze every table this set created.
///
///   \par Order
///     Fids are minted from HeaderSet::files in first-touch order, so the
///     Kairo SM and the phase-A clang SM agree on the order files entered.
///     A header some earlier set already minted keeps its fid and its TU;
///     this set adds only the declarations no earlier one read there
///     (HeaderTarget::frozen, DeclImport::late),
///     but still records cfid -> kfid for it so locations in this set's AST
///     that fall in that header map.
///
///   \par Threading
///     Driver thread only. Everything it touches (SM, TCM, GlobalDisambig-
///     Table, the header contexts' arenas) is driver-owned. importer_for /
///     walk_declare are also ForeignInstantiate's, which serializes its own
///     callers.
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
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/Attr.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclBase.h"
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/AST/DeclFriend.h"
ffi "c++" import "clang/AST/ODRHash.h"
ffi "c++" import "clang/Lex/MacroInfo.h"
ffi "c++" import "clang/Lex/Preprocessor.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "llvm/Support/xxhash.h"

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::DeclContext
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::SymbolTable::SymbolTable
import AST::Context::TranslationUnit::{
    HeaderName,
    TranslationUnit,
}
import AST::LangItems::cxx_std_name
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::Decl
import AST::Node::Declarations::ModuleDecl
import Config::Invocation::CompilerInvocation
import Diagnostic::Code::DiagCode
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Interop::Clang::HeaderSetCache::HeaderSetCache
import Lexer::Immediate::Immediate
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Sema::Foreign::DeclImport::{
    DeclImport,
    HeaderTarget,
}
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Foreign::TypeImport::TypeImport
import Support::Ascii::{
    is_ident_char,
    is_ident_start,
    string_from_ref,
}
import Support::EvalHash::compute_hash
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Support::TimeReport::TimeRegion
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenKind::TokenKind
import std

/// One entity of a header as one header set read it (report_clashes).
struct HeaderEntity {
    pub var shape: u64                      = 0
    pub var set:   usize                    = 0
    pub var decl:  unsafe *clang::NamedDecl = &null
    pub var kfid:  u32                      = 0
    pub var told:  bool                     = false ///< R077E reported for this USR, or the USR is ambiguous
    /// the declaration the USR named in the newest set that read it
    pub var last_set: usize                    = 0
    pub var last:     unsafe *clang::NamedDecl = &null
}

pub class HeaderIndex {
    priv var _sm:   *SourceManager
    priv var _tcm:  *TokenCacheManager
    priv var _diag: *DiagEngine
    priv var _res:  *ImportResolver
    priv var _inv:  *CompilerInvocation
    priv var _g:    *GlobalDisambigTable
    priv var _reg:  *ForeignRegistry

    /// header fid -> target, across every set indexed by this compiler.
    priv var _targets: llvm::DenseMap<u32, *HeaderTarget> ///< fid -> target; 0 is the invalid fid, never ~0. Iterated only to destroy.

    pub fn HeaderIndex(self,
                       sm:   *SourceManager,
                       tcm:  *TokenCacheManager,
                       diag: *DiagEngine,
                       res:  *ImportResolver,
                       inv:  *CompilerInvocation,
                       g:    *GlobalDisambigTable,
                       reg:  *ForeignRegistry) {
        self._sm   = sm
        self._tcm  = tcm
        self._diag = diag
        self._res  = res
        self._inv  = inv
        self._g    = g
        self._reg  = reg
    }

    // Move-only: the destructor destroys every target, so a copy would destroy
    // them twice. The source is left with none.
    @move fn HeaderIndex(self, other: Self) {
        self._sm       = other._sm
        self._tcm      = other._tcm
        self._diag     = other._diag
        self._res      = other._res
        self._inv      = other._inv
        self._g        = other._g
        self._reg      = other._reg
        self._targets  = std::move(other._targets)
        other._targets = llvm::DenseMap<u32, *HeaderTarget>()
    }

    fn op finally (self) {
        for var it = self._targets.begin(); it != self._targets.end(); ++it {
            if !is_null_addr(it->second) {
                @destroy it->second
            }
        }

        self._targets.clear()
    }

    /// The Kairo SourceManager the headers' fids are minted in.
    fn ksm(self) -> *SourceManager {
        return self._sm
    }

    fn target_for_fid(self, fid: u32) -> *HeaderTarget? {
        var it = self._targets.find(fid)
        if it == self._targets.end() {
            return &null
        }

        return it->second
    }

    /// The one way to mint a foreign TU from outside the index.
    fn ensure_target(self, fid: u32, const path: string) -> *HeaderTarget {
        return self._target(fid, path)
    }

    /// A DeclImport wired to `hs` and this index's targets. index() builds
    /// one per set; ForeignInstantiate builds one per fill and switches it to
    /// fill mode (DeclImport::in_fill).
    fn importer_for(self, hs: unsafe *HeaderSet) -> DeclImport {
        var di = DeclImport()
        di._set      = hs
        di.reg       = self._reg
        di.ksm       = self._sm
        di.store     = self._g->types()
        di.instances = self._g->instances()
        di.cctx      = hs->ast()
        di.csm       = hs->csm()
        di.targets   = unsafe &self._targets
        di.diag      = self._diag
        return di
    }

    /// A TypeImport against `hs`'s AST. `kctx` interns opaque names; `fid`
    /// is the home of any registry entry it mints.
    fn type_importer_for(self, hs: unsafe *HeaderSet, kctx: *ASTContext?, fid: u32) -> TypeImport {
        return TypeImport(
            self._g->types(),
            self._g->instances(),
            self._reg,
            hs->ast(),
            kctx,
            fid,
        )
    }

    /// I102F for a header of `hs` whose size on disk differs from what clang
    /// parsed, at the import that names it (the set's first import for a
    /// header only reached through another one).
    priv fn _report_changed(self,
                            hs:         unsafe *HeaderSet,
                            const path: string,
                            csize:      usize,
                            ksize:      usize) {
        var j  = hs->header_of(path)
        var at = SourceRange::invalid()
        if j < hs->header_locs.size() {
            at = hs->header_locs[j]
        } else if hs->header_locs.size() > 0 {
            at = hs->header_locs[0]
        }

        var b = self._diag->report(
            DiagID::I102F,
            at.start,
            f"C or C++ header '{path}' changed on disk while it was being compiled; nothing is imported from this set of headers",
        )

        if at.is_valid() {
            b.first(
                at,
                "the headers this import names were parsed from different bytes",
            )
        }

        b.note(
            f"'{path}' had {csize} bytes when clang parsed it and {ksize} bytes when it was read again; compile again once it stops changing",
        )

        b.emit()
    }

    /// The one entry point. Idempotent per set.
    pub fn index(self, hs: unsafe *HeaderSet) -> bool {
        if hs->indexed {
            return true
        }

        if !hs->is_built() {
            return false
        }

        hs->indexed = true
        if !hs->ok || hs->ast() == &null {
            // A bad header already reached the user as clang's own error; this
            // is a breadcrumb then. Only a failure clang said nothing about
            // (no target, backend not ready, PCH incomplete) is ours.
            if hs->diag_buf.error_count() > 0 {
                kairo::Logger::warn(
                    kairo::Logger::Stage::Driver,
                    "HeaderIndex: set failed to build; nothing imported",
                )
            } else {
                kairo::Logger::error(
                    kairo::Logger::Stage::Driver,
                    "HeaderIndex: set failed to build; nothing imported (no clang diagnostic)",
                )
            }

            return false
        }

        var _t = TimeRegion("HeaderIndex")

        // The builtin singletons are built once per build, normally by the
        // first SemaContext, and headers are indexed BEFORE any sema runs.
        // Unbuilt, CanonicalTypeStore::builtin answers null and every `int`
        // in every header imports as opaque. init() is first-caller-wins, so
        // the width comes from exactly where SemaContext takes it; a second
        // source would give usize two sizes depending on who ran first.
        var pbits:   usize   = 64
        var i64_long         = true
        var ldb:     usize   = 0
        var lda:     usize   = 0
        var wcb:     usize   = 0
        var aligns:  [usize]
        if !is_null_addr(self._inv) {
            pbits    = self._inv->target.pointer_width
            i64_long = self._inv->target.int64_is_long
            ldb      = self._inv->target.long_double_bits
            lda      = self._inv->target.long_double_align
            wcb      = self._inv->target.wchar_bits
            aligns   = self._inv->target.builtin_align.copy()
        }

        if pbits == 0 {
            pbits    = 64
            i64_long = true
        }

        self._g->types()->init(pbits, i64_long, ldb, lda, wcb, aligns)

        // 0. Kairo reads each header after clang did (or before, for a path
        // another set loaded): a file rewritten between the two reads gives
        // clang offsets past the end of Kairo's bytes, and every range built
        // from them would ICE. Checked for all files before any is mapped.
        var loaded: [u32]
        var changed       = false
        for var i: usize = 0; i < hs->files.size(); ++i {
            var *f    = &hs->files[i]
            var sized = self._sm->fid_of_size(Path(f->path), f->csize, true) // a known path answers with its existing fid (VFM cache hit).
            loaded.push(sized.fid)
            if sized.changed {
                changed = true
                self._report_changed(hs, f->path, f->csize, sized.size)
            }
        }

        if changed {
            // Failed like a bad header: the importers' unresolved names get
            // the "headers did not compile" note, codegen replays nothing.
            hs->ok = false
            return false
        }

        // 1. fids + contexts + TUs, in clang's touch order.
        var fresh: [*HeaderTarget]
        for var i: usize = 0; i < hs->files.size(); ++i {
            var *f  = &hs->files[i]
            var fid = loaded[i]
            if fid == u32::MAX {
                continue
            }

            f->kfid = fid
            hs->cfid_to_kfid.try_emplace(f->cfid_hash as u64, fid)
            var *t = self._target(fid, f->path)
            if !t->frozen {
                fresh.push(t)
            }
        }

        // 2. import.
        var di = self.importer_for(hs)

        var any_ctx: *ASTContext? = null
        if fresh.size() > 0 {
            any_ctx = fresh[0]->ctx
        } else if hs->files.size() > 0 {
            any_ctx = self._target(hs->files[0].kfid, hs->files[0].path)->ctx
        }

        var home_fid: u32 = if (fresh.size() > 0) => (fresh[0]->fid) else => 0
        var ti            = self.type_importer_for(hs, any_ctx, home_fid)

        var pairs: [(unsafe *void, *Decl)] // (clang::Decl*, Kairo decl) for pass 2.
        self.walk_declare(hs->ast()->getTranslationUnitDecl(), &di, &pairs)
        for var i: usize = 0; i < pairs.size(); ++i {
            di.define(
                unsafe (pairs[i].0 as unsafe *clang::Decl),
                pairs[i].1,
                &ti,
            )
        }

        di.report_redefinitions()
        for var i: usize = 0; i < di.completed_scopes.size(); ++i {
            if di.completed_scopes[i]->dc_symbols != &null {
                unwrap!(di.completed_scopes[i]->dc_symbols)->freeze()
            }
        }

        for *t in di.grown {
            self._list_names(*t)
        }

        // 3. freeze what this set created.
        for var i: usize = 0; i < fresh.size(); ++i {
            var *t = fresh[i]
            for var s: usize = 0; s < t->scopes.size(); ++s {
                if t->scopes[s]->dc_symbols != &null {
                    unwrap!(t->scopes[s]->dc_symbols)->freeze()
                }
            }

            if t->tu->dc_symbols == &null { // a header that declared nothing at file scope still needs a table.
                var unsafe *tbl = t->ctx->alloc_init_cleanup<SymbolTable>(
                    t->ctx,
                )

                tbl->freeze()
                t->tu->set_symbols(unsafe (tbl as *SymbolTable?))
            }

            self._module_self(t)
            self._list_names(t)
            t->frozen = true
        }

        hs->contributed.store(
            fresh.size() > 0 || di.n_declared > 0,
            kairo::std::MemoryOrder::relaxed,
        )

        kairo::Logger::info(
            kairo::Logger::Stage::Driver,
            f"HeaderIndex: {fresh.size()} new header TU(s), {di.n_declared} decl(s) declared, {di.n_defined} defined, {di.n_skipped} skipped, {ti.n_opaque} opaque type(s)",
        )

        return true
    }

    /// Get-or-create the target for a header fid. Creating means: an
    /// ImmediateTable for the fid (no lexing: the header is C++, not Kairo),
    /// an ASTContext, a TranslationUnit shell.
    priv fn _target(self, fid: u32, const path: string) -> *HeaderTarget {
        var it = self._targets.find(fid)
        if it != self._targets.end() {
            return it->second
        }

        self._tcm->ensure_imm_table(fid) // spec: new TCM entry point; see below.

        var mp = ModulePath()
        var *ctx = self._g->get_or_create_context(
            fid,
            self._sm,
            self._tcm,
            self._diag,
            self._res,
            self._inv,
            mp,
        )

        var *tu? = ctx->tu
        if tu == &null {
            tu = unsafe (ctx->alloc_init_pp_cleanup<TranslationUnit>(
                ctx,
                fid,
                self._g,
            ) as *TranslationUnit)

            tu->is_foreign = true // spec: new flag; _sema and _parse skip it.
            ctx->tu        = tu
        }

        var *t = @create HeaderTarget()
        t->fid = fid
        t->ctx = ctx
        t->tu  = tu
        t->frozen = tu->dc_symbols != &null && unwrap!(tu->dc_symbols)->is_frozen()
        self._targets.try_emplace(fid, t)
        return t
    }

    /// TranslationUnit::header_names, from `t`'s frozen table: again when a
    /// later set added to it.
    priv fn _list_names(self, t: *HeaderTarget) {
        var *imms? = t->ctx->get_imm_table()
        if imms == &null {
            return
        }

        t->tu->header_names.clear()
        var rows: [SymbolTable::Entry]
        unwrap!(t->tu->dc_symbols)->collect_entries(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            // operators are keyed structurally and never folded
            if !rows[r].name.is_ident() || is_null_addr(rows[r].cell) {
                continue
            }

            // Bare `std` is never a header's: it is reached through
            // `cxx::std`. A space is a hidden tag's internal key (`struct
            // timezone`, DeclImport::_bind_named), which no source spells.
            var unsafe *id = imms->get<Immediate::IdentData>(
                rows[r].name.payload,
            )

            var nm = imms->get_ident(rows[r].name.payload)
            if nm.size() == 0 || nm == cxx_std_name() || " " in nm {
                continue
            }

            var n = HeaderName{}
            n.text = id->ptr
            n.len  = id->len as usize
            n.hash = compute_hash(n.text, n.len)
            n.cell = rows[r].cell
            t->tu->header_names.push(n)
        }
    }

    /// The synthetic per-file module a plain `ffi import "h" as h` binds:
    /// a ModuleDecl SHARING the TU's table (the A2 model the parser uses
    /// for Kairo files). Named after the header's basename.
    priv fn _module_self(self, t: *HeaderTarget) {
        if t->tu->module_self != &null {
            return
        }

        var base  = Path(self._sm->get_filename(t->fid)).stem() // VERIFY: Path::stem()
        var ident = ""
        for var i: usize = 0; i < base.size(); ++i {
            var c = base.data()[i]
            var ok = c >= ('a' as u8) && c <= ('z' as u8)
                || c >= ('A' as u8) && c <= ('Z' as u8)
                || c >= ('0' as u8) && c <= ('9' as u8)
                || c == ('_' as u8)
            ident.push(if (ok) => (c) else => ('_' as u8))
        }

        // TokenText finds the interner FROM THE RANGE's fid: an invalid range
        // spells as "$FALLBACK-MISSING-INTERN$". A zero-length range at the
        // header's start is resolvable and honest: the module IS the file
        // (the same token ASTParse synthesizes for a Kairo file's module).
        var start = self._sm->get_loc(t->fid, 0)
        var at    = SourceRange(start, start)
        var tok   = t->ctx->make_token(at, TokenKind::LitIdentifier, ident)
        var *m    = ModuleDecl::create(t->ctx, at, tok, t->tu)

        m->set_symbols(t->tu->dc_symbols)
        m->is_implicit = true
        m->mark_definition()
        m->set_visibility(VisibilityKind::Public, SourceRange::invalid())
        t->tu->module_self = m
    }

    /// Pass 1 over a clang DeclContext, recursing into namespaces, records,
    /// enums, linkage specs, templates. Records (clang decl, Kairo decl) for
    /// pass 2 in the same order, so a record is defined after its members
    /// were declared. Public for ForeignInstantiate, which walks a completed
    /// ClassTemplateSpecializationDecl the same way.
    fn walk_declare(self,
                    dc:         unsafe *clang::DeclContext,
                    di:         *DeclImport,
                    @inout out: [(unsafe *void, *Decl)]) {
        // clang declares a record's implicit special members lazily (the
        // default constructor of `struct S : B { APValue v; }` only when
        // something looks it up). Kairo never asks clang, it reads decls(), so
        // without this `S()` finds only the copy / move constructors that an
        // earlier lookup happened to declare. Before the loop: declaring adds
        // to the very list it iterates.
        var unsafe *crd = llvm::dyn_cast<clang::CXXRecordDecl>(dc)
        if crd != &null
            && crd->hasDefinition()
            && crd->isCompleteDefinition()
            && !crd->isDependentContext()
            && !crd->isInvalidDecl() {
            var unsafe *hs = di->_set
            if hs != &null && hs->sema() != &null {
                var slock = kairo::std::LockGuard(*hs->sema_lock())
                hs->sema()->ForceDeclarationOfImplicitMembers(crd)
            }
        }

        for d in dc->decls() {
            var kind = d->getKind()
            // clang marks every UsingShadowDecl implicit (its using-declaration
            // is the written decl), so the shadow is let through by kind.
            if d->isImplicit()
                && !llvm::isa<clang::CXXMethodDecl>(d)
                && kind != clang::Decl::UsingShadow {
                continue
            }

            // A header an earlier set indexed is frozen, and what that set read
            // in it is imported already: walking it again cost a USR and a
            // registry probe per decl for every later set. The self-host
            // graph's 115 sets re-walked the same LLVM/libc++ headers. What
            // that set skipped (a guard macro another header had defined)
            // is imported now (DeclImport::late).
            // Namespaces and transparent containers still recurse: a header
            // they open may be one this set brings in first. Never in a fill.
            di->late = false
            if (!di->in_fill())
                && kind != clang::Decl::Namespace
                && kind != clang::Decl::LinkageSpec
                && kind != clang::Decl::Export {
                var *ft? = di->target_of(d)
                if ft != &null {
                    var first = crd == &null && di->first_read(ft, d)
                    di->late = ft->frozen && first
                    if ft->frozen && !first && !di->completes(d) {
                        continue
                    }
                }
            }

            var before = di->n_declared

            // Transparent containers: recurse, no node.
            if kind == clang::Decl::LinkageSpec || kind == clang::Decl::Export {
                self.walk_declare(llvm::cast<clang::DeclContext>(d), di, &out)
                continue
            }

            if kind == clang::Decl::Namespace {
                var *kd? = di->declare(d)
                self.walk_declare(llvm::cast<clang::DeclContext>(d), di, &out)
                continue
            }

            if kind == clang::Decl::ClassTemplate
                || kind == clang::Decl::FunctionTemplate
                || kind == clang::Decl::TypeAliasTemplate {
                var *kd? = di->declare(d)
                if kd != &null && !di->only_named(d, kd, before) {
                    out.push((unsafe (d as unsafe *void), unwrap!(kd)))
                    // Members of a CLASS template only. A templated FunctionDecl
                    // is a DeclContext too, and its decls() are the function's
                    // locals and parameters: walking it filed every local of
                    // every inline libc++ template (`__i`, `__c`) as a global.
                    var unsafe *td = llvm::cast<clang::TemplateDecl>(d)->getTemplatedDecl()
                    var unsafe *tdc = llvm::dyn_cast<clang::DeclContext>(td)
                    if tdc != &null && llvm::isa<clang::RecordDecl>(td) {
                        self.walk_declare(tdc, di, &out)
                    }

                    // User-written specializations live in the template's spec list, not in any DeclContext walk.
                    var unsafe *ct = llvm::dyn_cast<clang::ClassTemplateDecl>(d)
                    if ct != &null {
                        for sp in ct->specializations() {
                            if !sp->isExplicitSpecialization() {
                                continue
                            }

                            var *ks? = di->declare(sp)
                            if ks == &null {
                                continue
                            }

                            out.push((unsafe (sp as unsafe *void), unwrap!(ks)))
                            self.walk_declare(sp, di, &out)
                        }

                        var parts: llvm::SmallVector<unsafe *clang::ClassTemplatePartialSpecializationDecl, 8>
                        ct->getPartialSpecializations(&parts)
                        for var i: usize = 0; i < parts.size(); ++i {
                            var *ks? = di->declare(parts[i])
                            if ks == &null {
                                continue
                            }

                            out.push((unsafe (parts[i] as unsafe *void), unwrap!(ks)))

                            self.walk_declare(parts[i], di, &out)
                        }
                    }
                }

                continue
            }

            // A friend FUNCTION of a class (the hidden friend operators of
            // every node-based libc++ iterator): declared, bound in the class.
            // Not in a template's PATTERN, whose friend is dependent on the
            // class's parameters; a fill walks each specialization, where
            // clang has instantiated the friend's declaration concretely.
            if kind == clang::Decl::Friend {
                var unsafe *fr = llvm::cast<clang::FriendDecl>(d)->getFriendDecl()
                if fr != &null && llvm::isa<clang::FunctionDecl>(fr) && !fr->isTemplated() {
                    var *kf? = di->declare_friend(fr, dc)
                    if kf != &null {
                        out.push((unsafe (fr as unsafe *void), unwrap!(kf)))
                    }
                }

                continue
            }

            // `using ::sqrt;` in a namespace: the target is bound there too
            // (DeclImport::declare_using). Not in a class: `using B::g;` is
            // ClassDecl::ffi_usings, and MemberLookup continues into B for
            // it; binding B's g in the derived table as well would hand
            // overload resolution the same candidate twice. Not at file
            // scope either: libc++'s <math.h> does `using
            // std::__math::sqrt;` there, and its f32 / long double overloads
            // beside the C `sqrt` make a plain `sqrt(2.0)` SC064E (an untyped
            // float literal ranks every float parameter alike).
            if kind == clang::Decl::UsingShadow {
                var unsafe *rdc = dc->getRedeclContext()
                if rdc->isFileContext() && !rdc->isTranslationUnit() {
                    var unsafe *sh  = llvm::cast<clang::UsingShadowDecl>(d)
                    var        *kt? = di->declare_using(sh)
                    if kt != &null && di->n_declared != before {
                        out.push(
                            (unsafe (sh->getTargetDecl() as unsafe *void), unwrap!(kt)),
                        )
                    }
                }

                continue
            }

            var *kd? = di->declare(d)
            if kd == &null {
                // Anonymous struct/union: its members are the parent's.
                var unsafe *rd = llvm::dyn_cast<clang::RecordDecl>(d)
                if rd != &null && rd->isAnonymousStructOrUnion() {
                    self.walk_declare(rd, di, &out)
                }

                continue
            }

            if di->only_named(d, kd, before) {
                continue
            }

            out.push((unsafe (d as unsafe *void), unwrap!(kd)))

            // Scopes with members: records and enums (their members are
            // declared BEFORE the record's define sees them).
            var unsafe *sub = llvm::dyn_cast<clang::DeclContext>(d)
            if sub != &null && (llvm::isa<clang::RecordDecl>(d) || llvm::isa<clang::EnumDecl>(d)) {
                // Only the definition has members; a forward decl walks nothing.
                var unsafe *tag = llvm::cast<clang::TagDecl>(d)
                // A nested class of an implicit instantiation is only DECLARED
                // until something requires it complete; ForeignInstantiate
                // completes the ones a fill reaches and walks them itself.
                if tag->isCompleteDefinition() {
                    self.walk_declare(sub, di, &out)
                }
            }
        }
    }

    /// # Clashes between header sets

    /// The program's header sets checked against each other, once, after a
    /// clean Sema. First the one parse of them all that every object is
    /// compiled against (HeaderSetCache::report_view). When that parses, a
    /// header two sets both read is compared between them: the parse reads
    /// a guarded header once, so a set that read it under other macros
    /// would build against a definition its own Sema never saw (R077E).
    /// Nothing runs for one set, nor when no header is in two.
    pub fn report_clashes(self, cache: *HeaderSetCache, sets: [const unsafe *HeaderSet;]) {
        if cache->report_view(sets, self._diag, self._sm) || !HeaderSetCache::comparable(sets) {
            return
        }

        var once:  {u32}
        var twice: {u32}
        for var i: usize = 0; i < sets.size(); ++i {
            for *f in sets[i]->files {
                if f->kfid == 0 {
                    continue
                }

                if f->kfid in once {
                    twice.insert(f->kfid)
                } else {
                    once.insert(f->kfid)
                }
            }
        }

        if twice.size() == 0 {
            return
        }

        var at                   = llvm::StringMap<u32>() // USR -> index in `seen`
        var seen: [HeaderEntity]
        for var i: usize = 0; i < sets.size(); ++i {
            var unsafe *hs  = unsafe (sets[i] as unsafe *HeaderSet)
            var unsafe *ctx = hs->ast()
            if ctx == &null {
                continue
            }

            self._compare_dc(
                ctx->getTranslationUnitDecl(),
                hs,
                i,
                sets,
                twice,
                &at,
                &seen,
            )
        }
    }

    /// Every entity of `dc` in a header of `twice`, against the same USR as
    /// an earlier set read it. Namespaces and transparent containers
    /// recurse; a record's members are part of its shape.
    priv fn _compare_dc(self,
                        dc:          unsafe *clang::DeclContext,
                        hs:          unsafe *HeaderSet,
                        si:          usize,
                        sets:        [const unsafe *HeaderSet;],
                        const twice: {u32},
                        @inout at:   llvm::StringMap<u32>,
                        @inout seen: [HeaderEntity]) {
        var unsafe *csm = hs->csm()
        for d in dc->decls() {
            if d->isImplicit() {
                continue
            }

            var kind = d->getKind()
            if kind == clang::Decl::Namespace
                || kind == clang::Decl::LinkageSpec
                || kind == clang::Decl::Export {
                self._compare_dc(
                    llvm::cast<clang::DeclContext>(d),
                    hs,
                    si,
                    sets,
                    twice,
                    &at,
                    &seen,
                )

                continue
            }

            var unsafe *nd = llvm::dyn_cast<clang::NamedDecl>(d)
            if nd == &null {
                continue
            }

            var kf = hs->home_kfid(csm, d->getLocation())
            if kf == 0 || !(kf in twice) {
                continue
            }

            var shape = HeaderIndex::_shape(d)
            if shape == 0 {
                continue
            }

            var usr = TypeImport::usr_of(d)
            if usr.size() == 0 {
                continue
            }

            var it = at.find(usr.str())
            if it == at.end() {
                var e = HeaderEntity{}
                e.shape    = shape
                e.set      = si
                e.kfid     = kf
                e.decl     = nd
                e.last_set = si
                e.last     = nd
                at.try_emplace(usr.str(), seen.size() as u32)
                seen.push(e)
                continue
            }

            var *e = &seen[it->second as usize]
            if e->told {
                continue
            }

            // one USR for two entities of one set: the USR leaves out a
            // dependent argument (`__pointer_of<P, enable_if_t<...>>` beside
            // another partial spec), so there's no one entity to compare
            if e->last_set == si && e->last->getCanonicalDecl() != nd->getCanonicalDecl() {
                e->told = true
                continue
            }

            e->last_set = si
            e->last     = nd
            if e->set == si || e->kfid != kf || e->shape == shape {
                continue
            }

            e->told = true
            var unsafe *first = unsafe (sets[e->set] as unsafe *HeaderSet)
            self._report_clash(first, e->decl, hs, nd, kf)
        }
    }

    /// What two sets must agree on for `d`, as a nonzero hash, or 0 for a
    /// declaration not compared. clang's ODR hash, without function bodies:
    /// a set keeps the bodies of the headers its files import by name
    /// only, so one header can come with bodies in one set and without in
    /// another.
    priv static fn _shape(d: unsafe *clang::Decl) -> u64 {
        var unsafe *e  = d
        var unsafe *td = llvm::dyn_cast<clang::TemplateDecl>(d)
        if td != &null {
            e = unsafe (td->getTemplatedDecl() as unsafe *clang::Decl) // null for a concept.
            if e == &null {
                return 0
            }
        }

        var        h:     clang::ODRHash
        var        label: u64            = 0
        var unsafe *tag                  = llvm::dyn_cast<clang::TagDecl>(e)
        if tag != &null {
            // the definition only: a forward declaration has no shape
            if DeclImport::definition_of(d) != e {
                return 0
            }

            HeaderIndex::_add_tag(&h, tag)
        } else if d->getCanonicalDecl() != d {
            // only the first declaration is compared: every set reads it
            // first, and a later definition hashes differently anyway
            // (libc++ declares `__copy` with unnamed params, defines it later)
            return 0
        } else if llvm::isa<clang::FunctionDecl>(e) {
            var unsafe *fd = llvm::cast<clang::FunctionDecl>(e)
            h.AddFunctionDecl(fd, true)
            // the symbol a call binds: glibc's __REDIRECT renames `fcntl` to
            // `fcntl64` under _FILE_OFFSET_BITS, one signature, two symbols,
            // and the ODR hash leaves attributes out
            var unsafe *al = fd->getAttr<clang::AsmLabelAttr>()
            if al != &null {
                label = llvm::xxh3_64bits(al->getLabel()) | 1
            }
        } else if llvm::isa<clang::TypedefNameDecl>(e) {
            h.AddQualType(
                llvm::cast<clang::TypedefNameDecl>(e)->getUnderlyingType(),
            )
        } else {
            return 0
        }

        return ((h.CalculateHash() as u64) | ((1 as u64) << 32)) ^ (label << 33)
    }

    /// A record's bases, members and nested types, or an enum's
    /// enumerators, into `h`: every member function by its signature.
    priv static fn _add_tag(h: *clang::ODRHash, tag: unsafe *clang::TagDecl) {
        h->AddDecl(tag)
        var unsafe *ed = llvm::dyn_cast<clang::EnumDecl>(tag)
        if ed != &null {
            h->AddEnumDecl(ed)
            return
        }

        var unsafe *crd = llvm::dyn_cast<clang::CXXRecordDecl>(tag)
        if crd != &null {
            for b in crd->bases() {
                h->AddQualType(b.getType())
                h->AddBoolean(b.isVirtual())
            }
        }

        for m in tag->decls() {
            if m->isImplicit() {
                continue
            }

            var unsafe *mt = m
            var unsafe *td = llvm::dyn_cast<clang::TemplateDecl>(m)
            if td != &null {
                mt = unsafe (td->getTemplatedDecl() as unsafe *clang::Decl)
                if mt == &null {
                    continue
                }
            }

            var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(mt)
            if fd != &null {
                h->AddFunctionDecl(fd, true)
                continue
            }

            var unsafe *inner = llvm::dyn_cast<clang::TagDecl>(mt)
            if inner != &null {
                if inner->isCompleteDefinition() {
                    HeaderIndex::_add_tag(h, inner)
                }

                continue
            }

            var unsafe *vd = llvm::dyn_cast<clang::DeclaratorDecl>(mt)
            if vd != &null {
                h->AddDecl(vd)
                h->AddQualType(vd->getType())
                continue
            }

            var unsafe *tn = llvm::dyn_cast<clang::TypedefNameDecl>(mt)
            if tn != &null {
                h->AddDecl(tn)
                h->AddQualType(tn->getUnderlyingType())
            }
        }
    }

    /// R077E at `later` (set `b`), which set `a` read as `earlier`: both in
    /// the header `kf`. The note at the macro names why, when one is found.
    priv fn _report_clash(self,
                          a:       unsafe *HeaderSet,
                          earlier: unsafe *clang::NamedDecl,
                          b:       unsafe *HeaderSet,
                          later:   unsafe *clang::NamedDecl,
                          kf:      u32) {
        var name = kairo::std::from_std_string<string>(later->getNameAsString())
        var hdr  = Path(self._sm->get_filename(kf)).filename()
        var at_b = HeaderIndex::_name_at(
            b,
            self._sm,
            later->getLocation(),
            name,
        )

        var at_a = HeaderIndex::_name_at(
            a,
            self._sm,
            earlier->getLocation(),
            name,
        )

        if !at_b.is_valid() {
            return
        }

        var bld = self._diag->report(
            DiagID::R077E,
            at_b.start,
            f"'{name}' is defined differently by two header lists of this program: '{hdr}' is read under other macros by each, and the program is compiled with one definition",
        )

        bld.first(at_b, "defined this way for one header list")
        if at_a.is_valid() {
            bld.note(
                DiagCode(DiagID::R077N),
                at_a.start,
                f"and this way for another; import the same headers before '{hdr}' in every file that imports it",
            )->child_first(at_a)
        }

        var mac = self._changed_macro(a, b, kf, later->getLocation())
        if mac.is_valid() {
            bld.note(
                DiagCode(DiagID::R077N),
                mac.start,
                "this macro is defined differently for the two header lists",
            )->child_first(mac)
        }

        bld.emit()
    }

    /// The Kairo range of `name` at `loc` in set `hs`.
    priv static fn _name_at(hs:         unsafe *HeaderSet,
                            ksm:        *SourceManager,
                            loc:        clang::SourceLocation,
                            const name: string) -> SourceRange {
        var unsafe *ci = hs->unpinned_instance()
        if ci == &null {
            return SourceRange::invalid()
        }

        return hs->name_range_at(
            unsafe &ci->getSourceManager(),
            ksm,
            unsafe &ci->getLangOpts(),
            loc,
            name,
        )
    }

    /// The first name in header `kf` that is a macro defined in one of the
    /// two sets and not the other, or defined differently in each, with the
    /// definition not in `kf` itself: a macro the header defines follows
    /// from the one that chose its branch. `loc` is in the header, in `b`.
    /// Its definition in `b` when `b` has one, else in `a`; invalid when
    /// there is none.
    priv fn _changed_macro(self,
                           a:   unsafe *HeaderSet,
                           b:   unsafe *HeaderSet,
                           kf:  u32,
                           loc: clang::SourceLocation) -> SourceRange {
        var unsafe *ca = a->unpinned_instance()
        var unsafe *cb = b->unpinned_instance()
        if ca == &null || cb == &null || !ca->hasPreprocessor() || !cb->hasPreprocessor() {
            return SourceRange::invalid()
        }

        var unsafe *pa            = unsafe &ca->getPreprocessor()
        var unsafe *pb            = unsafe &cb->getPreprocessor()
        var unsafe *csm           = unsafe &cb->getSourceManager()
        var        fid            = csm->getDecomposedExpansionLoc(loc).first
        var        buf            = csm->getBufferData(fid)
        var        done: {string}
        var        i:    usize    = 0
        while i < buf.size() {
            var c = (buf[i] as u8)
            if !is_ident_start(c) {
                i += 1
                continue
            }

            var s = i
            while i < buf.size() && is_ident_char(buf[i] as u8) {
                i += 1
            }

            var word = string_from_ref(buf.substr(s, i - s))
            if word in done {
                continue
            }

            done.insert(word.copy())
            var unsafe *ma = HeaderIndex::_macro_of(pa, word)
            var unsafe *mb = HeaderIndex::_macro_of(pb, word)
            if ma == &null && mb == &null {
                continue
            }

            if ma != &null && mb != &null && ma->isIdenticalTo(*mb, &*pb, false) {
                continue
            }

            var unsafe *hs = b
            var unsafe *mi = mb
            if mi == &null {
                hs = a
                mi = ma
            }

            var unsafe *mcsm = hs->csm()
            if hs->home_kfid(mcsm, mi->getDefinitionLoc()) == kf {
                continue
            }

            var r = HeaderIndex::_name_at(
                hs,
                self._sm,
                mi->getDefinitionLoc(),
                word,
            )

            if r.is_valid() {
                return r
            }
        }

        return SourceRange::invalid()
    }

    /// `name`'s macro at the end of `pp`'s parse, or null: find, never get,
    /// which would add the identifier.
    priv static fn _macro_of(pp:         unsafe *clang::Preprocessor,
                             const name: string) -> unsafe *const clang::MacroInfo {
        var it = pp->getIdentifierTable().find(kairo::sref(name))
        if it == pp->getIdentifierTable().end() || !it->second->hasMacroDefinition() {
            return &null
        }

        return pp->getMacroInfo(it->second)
    }
}
