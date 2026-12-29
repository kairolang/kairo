/// --- The Kairo Project -------------------- Sema/Foreign/DeclImport.k --- ///
///
/// clang::Decl -> Kairo Decl, into the TU of the header it came
/// from. Two passes over the same decls, called by HeaderIndex:
///
///            declare(d)  mint the Kairo node, register its USR, put its
///                        NAME in the right table. No types, no members.
///            define(d)   fill types, params, fields, bases, layout, the
///                        FFILinkage facts. Every cross-decl reference
///                        resolves through the registry, which pass 1
///                        completed, so a field may name a record declared
///                        three headers later.
///
///   \par What the rest of sema sees
///     An ordinary Decl with every slot T would have filled already filled:
///     `type_` / `aliased` / `InheritEdge.base` / `return_type` hold the
///     CANONICAL node (self-canonical). `NameLookup::ctx_of(d)` is the
///     header's context, so `TypeResolution::_foreign` reads and never
///     dispatches; `lookup_foreign` re-interns through the header's imm
///     table. Nothing after N knows the decl was not parsed.
///
///   \par What is NOT imported (skipped, by design, for this shot)
///     friend classes and friend function templates (a friend FUNCTION is
///     imported, declare_friend), using-directives, static_assert, deduction guides,
///     variable templates, bit-field widths, default-argument EXPRESSIONS
///     (presence is recorded), implicit instantiations found in the header
///     (the registry mints them on demand), non-type template arguments.
///
///   \par Fill mode
///     ForeignInstantiate reuses both passes on ONE ClassTemplateSpecialization-
///     Decl clang just completed, between begin_fill and end_fill (ImportMode).
///     `_fill_target` pins every decl to the primary's header (instantiated
///     members carry the PATTERN's locations, and that header is frozen);
///     `_fill_spec` -> `_fill_scope` maps the specialization to its registry
///     shell; the tables a fill creates go to `_fill_scopes`, which end_fill
///     freezes, not to the target's `scopes`.
///     Only the decl moves: its name token is still minted in the header its
///     location is IN (_home_at), since a token's text is read back through
///     its range.
///
///   \par What a fill may write
///     A fill runs on any Sema thread under ForeignInstantiate's `_mu` only,
///     while other threads read the headers' scope tables with no lock
///     (SymbolTable::lookup_foreign, MemberLookup). So a fill writes no
///     table those readers can reach: only tables it creates itself, on the
///     shell and on records it mints, which become reachable through the
///     shell when ForeignFill publishes it. A published table is frozen, and
///     appending to one ICEs in a debug build (SymbolTable::append); a fill
///     never creates a namespace nor gives a published scope a table (both
///     debug ICEs below). The one write into a published header scope is
///     the dc_decls list of a namespace or TU that a decl the fill mints
///     belongs to (a hidden friend: `operator==` of `__wrap_iter<T>`, in
///     `std`). That list has no reader during Sema but other fills, which
///     `_mu` serialises: every Sema walker of dc_decls walks its own Kairo
///     TU, and MemberLookup's extension index skips header TUs. HeaderIndex
///     writes those lists too, on the driver thread, before Sema starts.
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
ffi "c++" import "Native/ClangPlaceUse.hh"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/Support/xxhash.h"
ffi "c++" import "clang/AST/APValue.h"
ffi "c++" import "clang/AST/ASTContext.h"
ffi "c++" import "clang/AST/Attr.h"
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclBase.h"
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/AST/Expr.h"
ffi "c++" import "clang/AST/RecordLayout.h"
ffi "c++" import "clang/Basic/OperatorKinds.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Sema/Initialization.h"
ffi "c++" import "clang/Sema/Sema.h"
ffi "c++" import "vector"
ffi "c++" import "string"

import AST::ASTSupport::FrozenList
import AST::Context::ASTContext::ASTContext
import AST::Context::CanonicalTypes::CanonicalTypeStore
import AST::Context::DeclContext::DeclContext
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::Context::SymbolTable::{
    DeclName,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_clang,
    decl_ffi_tag_keyword,
    decl_generic_params_slot,
    decl_layout,
    decl_origin_set,
    decl_set_ffi_tag_keyword,
    decl_set_imported,
    decl_set_instantiated_from,
    decl_set_spec_kind,
}
import AST::LangItems::LowerTargets
import AST::Mixin::Annotation::VisibilityKind
import AST::Mixin::FFILinkage::ForeignLayout
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    isa,
}
import AST::Node::Declarations
import Diagnostic::ClangDiagAdapter::ClangDiagAdapter
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Native::ClangEnableIf::{
    EnableIfState,
    clang_enable_if,
}
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Foreign::TypeImport::TypeImport
import Sema::Resolve::NameLookup::NameLookup
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// Per-header import state: the TU being filled, its context, and the
/// tables being built (frozen by HeaderIndex when the set is done).
pub class HeaderTarget {
    pub var fid:    u32              = 0
    pub var ctx:    *ASTContext      = unset_ptr<ASTContext>()
    pub var tu:     *TranslationUnit = unset_ptr<TranslationUnit>()
    pub var frozen: bool             = false ///< already indexed by an earlier set: only DeclImport::late adds to it.
    /// Each declaration outside a record that some set read in this header
    /// (DeclImport::first_read) -> HeaderSet::id of the first that did.
    pub var read_by: llvm::DenseMap<u64, u32>
    /// qualified namespace name -> this header's ModuleDecl for it.
    pub var namespaces: llvm::StringMap<*Declarations::ModuleDecl>
    /// every DeclContext this header owns whose table must be frozen at the end.
    pub var scopes: [*DeclContext]
    fn HeaderTarget(self) { }
}

/// What a DeclImport is importing for. Set once per importer: a header
/// walk (HeaderIndex) never becomes a fill, and a fill is begin_fill ..
/// end_fill on its own importer (ForeignInstantiate, under `_mu`).
///
///   HeaderWalk   a header set's decls into their own headers' TUs.
///   Fill         one completed specialization into its registry shell; every
///                decl lands in `_fill_target`, frozen headers are writable
///                for the tables the fill creates (see the file header).
///   VariantFill  a Fill whose specialization another Kairo instance already
///                owns: its own members go to `_fill_usr`, not the registry.
enum ImportMode derives u8 {
    HeaderWalk,
    Fill,
    VariantFill,
}

/// Where declare() binds the NAME of the decl it is minting, when that is
/// not the decl's own scope. Set and restored around one declare.
///
///   None    the decl's own scope.
///   Friend  declare_friend: the class (`_redirect_scope`) whose table the
///           hidden friend's name goes in; also changes the C++ spelling
///           _stamp gives it.
///   Using   declare_using: the namespace (`_redirect_scope`) whose table
///           the target's name also goes in.
enum NameRedirect derives u8 {
    None,
    Friend,
    Using,
}

pub class DeclImport {
    pub var _set:  unsafe *HeaderSet
    pub var reg:   *ForeignRegistry    = unset_ptr<ForeignRegistry>()
    pub var ksm:   *SourceManager      = unset_ptr<SourceManager>()
    pub var store: *CanonicalTypeStore = unset_ptr<CanonicalTypeStore>()
    pub var instances: *InstantiationRegistry = unset_ptr<InstantiationRegistry>()
    pub var cctx: unsafe *clang::ASTContext
    pub var csm:  unsafe *clang::SourceManager

    /// header fid -> target. Owned by HeaderIndex; borrowed here.
    pub var targets: unsafe *llvm::DenseMap<u32, *HeaderTarget>

    /// ## fill mode (ForeignInstantiate; begin_fill .. end_fill own all of it)

    priv var _mode:        ImportMode          = ImportMode::HeaderWalk
    priv var _fill_target: *HeaderTarget?      = null ///< Fill: every decl lands here.
    priv var _fill_scope:  *DeclContext?       = null ///< Fill: the instance shell.
    priv var _fill_spec:   unsafe *clang::Decl = &null ///< Fill: the ClassTemplateSpecializationDecl it stands for.
    priv var _fill_scopes: [*DeclContext] ///< Fill: every table the fill created; end_fill freezes them.
    /// VariantFill only (else null): the USR -> decl table for the
    /// members this fill mints. `vector<usize>` and `vector<u64>` are two
    /// Kairo instances of ONE clang specialization (`vector<unsigned long>`
    /// on LP64), so every member has one USR. Through the registry the
    /// second fill found the first's members and re-defined them with its
    /// own argument mapping: whichever instance filled LAST decided whether
    /// both `v[i]`s were usize or u64, and the whole-tree result depended on
    /// input order. Members of `_fill_spec` go here instead, so each
    /// instance has its own; anything outside the specialization is still
    /// the registry's. The fill owns the table and drops it after.
    priv var _fill_usr: unsafe *llvm::StringMap<*Decl> = &null
    /// declare() is minting a member of a variant fill: _put goes to _fill_usr.
    priv var _own: bool = false
    /// See NameRedirect; `_redirect_scope` is its clang scope, null for None.
    priv var _redirect:       NameRedirect               = NameRedirect::None
    priv var _redirect_scope: unsafe *clang::DeclContext = &null

    /// Index mode's diagnostics (_conflicting_definition); null in a fill.
    pub var diag: *DiagEngine? = null
    /// Entities already reported by _conflicting_definition.
    priv var _conflicts: [*DeclContext]
    /// Entities this set defines in a header other than the one an earlier
    /// set defined them in: (the entity, this definition's name, the earlier
    /// one's). report_redefinitions reports them after the define pass, so
    /// one whose members differ is R073E only.
    priv var _redefined: [(*Decl, SourceRange, SourceRange)]

    /// Index mode: the tables this set made or added to in a frozen header
    /// (completes(), late); HeaderIndex freezes them after the define pass.
    pub var completed_scopes: [*DeclContext]
    /// Index mode: the frozen headers whose file scope gained a name.
    pub var grown: [*HeaderTarget]
    /// Index mode: the decl being declared is in a frozen header and no
    /// earlier set read it there. Headers share guard macros (`exit` in
    /// mingw-w64's <process.h> and <stdlib.h>), so what a header declares
    /// depends on what its set read before it, and the name is still a
    /// member of every import of the header.
    pub var late: bool = false

    /// Debug: every decl this fill minted, so table_of can tell a scope the
    /// fill made from a published one. Empty in a header walk and in a
    /// release build.
    priv var _fill_minted: [*Decl]

    pub var n_declared: usize = 0
    pub var n_defined:  usize = 0
    pub var n_skipped:  usize = 0

    fn DeclImport(self) { }

    /// Enter fill mode for `spec`, which imports into `shell`'s scope on
    /// header `target`; `own_usr` non-null makes it a VariantFill (see
    /// `_fill_usr`; the caller owns the table and outlives the fill). Once
    /// per importer, before any declare.
    fn begin_fill(self,
                  target:  *HeaderTarget,
                  shell:   *DeclContext?,
                  spec:    unsafe *clang::Decl,
                  own_usr: unsafe *llvm::StringMap<*Decl>) {
        if self._mode != ImportMode::HeaderWalk {
            kairo::std::ice_fail(
                "DeclImport::begin_fill on an importer already filling",
            )
        }

        self._mode = if (own_usr != &null) => (ImportMode::VariantFill) else => (ImportMode::Fill)
        self._fill_target = target
        self._fill_scope  = shell
        self._fill_spec   = spec
        self._fill_usr    = own_usr
    }

    /// Leave fill mode: freeze every table the fill created. The caller
    /// publishes the shell (ForeignFill) only after this, so no reader
    /// ever sees one of them growing.
    fn end_fill(self) {
        for var i: usize = 0; i < self._fill_scopes.size(); ++i {
            if self._fill_scopes[i]->dc_symbols != &null {
                unwrap!(self._fill_scopes[i]->dc_symbols)->freeze()
            }
        }

        self._fill_scopes.clear()
        self._mode        = ImportMode::HeaderWalk
        self._fill_target = &null
        self._fill_scope  = &null
        self._fill_spec   = &null
        self._fill_usr    = &null
    }

    /// A Fill or a VariantFill: frozen headers take this importer's writes.
    fn in_fill(self) -> bool {
        return self._mode != ImportMode::HeaderWalk
    }

    /// # locations

    /// Kairo range for a clang range, or invalid when the loc is not in a
    /// file we minted a fid for (scratch buffers, <built-in>).
    fn range_of(self, d: unsafe *const clang::Decl) -> SourceRange {
        var b  = self.csm->getDecomposedExpansionLoc(d->getBeginLoc())
        var e  = self.csm->getDecomposedExpansionLoc(d->getEndLoc())
        var kb = self._set->kfid_for(b.first)
        if kb == 0 {
            return SourceRange::invalid()
        }

        var ke         = self._set->kfid_for(e.first)
        var len: usize = 1
        if ke == kb && e.second >= b.second {
            len = ((e.second - b.second) as usize) + 1
        }

        return self.ksm->get_range(kb, b.second as usize, len)
    }

    fn name_range_of(self, d: unsafe *const clang::NamedDecl) -> SourceRange {
        return self._set->name_range_at(
            self.csm,
            self.ksm,
            unsafe &self.cctx->getLangOpts(),
            d->getLocation(),
            kairo::std::from_std_string<string>(d->getNameAsString()),
        )
    }

    /// name_range_of for a decl of header set `hs`, which need not be this
    /// importer's: `d` is located through `hs`'s own source manager.
    priv fn _name_range_in(self,
                           hs: unsafe *HeaderSet,
                           d:  unsafe *const clang::NamedDecl) -> SourceRange {
        return hs->name_range_at(
            hs->csm(),
            self.ksm,
            unsafe &hs->ast()->getLangOpts(),
            d->getLocation(),
            kairo::std::from_std_string<string>(d->getNameAsString()),
        )
    }

    /// Where a decl LIVES: the header it was written in, as a target; null
    /// when it is in no file we track. Falls back through redecls so a
    /// definition in a file we never entered still lands next to its
    /// declaration. Scopes, tables and bindings follow this; the decl's name
    /// TOKEN does not (_home_at).
    fn target_of(self, d: unsafe *const clang::Decl) -> *HeaderTarget? {
        // Fill mode: an instantiated member carries its PATTERN's location, so
        // the path below would answer with the pattern's header: frozen
        // since HeaderIndex finished it, and the member would be dropped.
        if self.in_fill() {
            return self._fill_target
        }

        return self._target_for(
            self._set->home_kfid(self.csm, d->getLocation()),
        )
    }

    /// Which header's context owns the interner for a token ranged at `at`:
    /// the file the range is IN, always. Fill mode and `frozen` do not enter
    /// into it: interning a spelling writes no table. Null for a range in
    /// no file we track.
    ///
    /// Not target_of, because TokenText finds a token's imm table from its
    /// RANGE (hard invariant #2, display side). A fill pins every decl to the
    /// primary's header, <__fwd/vector.h>, while `push_back` is written in
    /// <__vector/vector.h>: minting the name in the first and ranging it in
    /// the second read back whatever sat at that index in the second's table,
    /// and `.size` printed as `cend`. Keys never had the problem; _ident_key
    /// interns through the table's own TU.
    priv fn _home_at(self, at: SourceRange) -> *HeaderTarget? {
        if !at.is_valid() {
            return &null
        }

        return self._target_for(self.ksm->get_fid(at))
    }

    priv fn _target_for(self, kf: u32) -> *HeaderTarget? {
        if kf == 0 {
            return &null
        }

        var it = self.targets->find(kf)
        if it == self.targets->end() {
            return &null
        }

        return it->second
    }

    /// # tokens

    fn ident(self, t: *HeaderTarget, const s: string, at: SourceRange) -> Token {
        return self._tok(t, at, TokenKind::LitIdentifier, s)
    }

    /// Every token DeclImport makes goes through here, so its text and its
    /// range agree on a TU (_home_at). `t` answers only for a range in no
    /// tracked file, where no TU can read it back by range anyway.
    priv fn _tok(self, t: *HeaderTarget, at: SourceRange, k: TokenKind, const s: string) -> Token {
        var *ctx = t->ctx
        var *h?  = self._home_at(at)
        if h != &null {
            ctx = h->ctx
        }

        return ctx->make_token(at, k, s)
    }

    priv fn _str(self, s: llvm::StringRef) -> string {
        return string(
            unsafe ((s.data() as unsafe *const u8) as *const u8),
            s.size(),
        )
    }

    priv fn _qual(self, d: unsafe *const clang::NamedDecl) -> string {
        return TypeImport::qualified_name(self.cctx, d)
    }

    /// # tables

    /// The table a decl in clang context `dc` goes into, on header `t`:
    /// the TU for the global namespace, a ModuleDecl for a namespace, the
    /// record's own context for a member.
    fn scope_for(self, t: *HeaderTarget, dc: unsafe *const clang::DeclContext) -> *DeclContext? {
        // Fill mode: the specialization being imported IS the shell. Nothing
        // registered its USR (an implicit specialization is never walked), so
        // the registry probe below would miss it. Records nested in it were
        // declared by this fill and resolve through the registry as usual.
        if self._fill_spec != &null
            && dc != &null
            && clang::Decl::castFromDeclContext(dc) == self._fill_spec {
            return self._fill_scope
        }

        if dc == &null {
            return t->tu
        }

        if DeclImport::_looks_through(dc) {
            return self.scope_for(t, dc->getParent())
        }

        if dc->isTranslationUnit() {
            return t->tu
        }

        var unsafe *ns = llvm::dyn_cast<clang::NamespaceDecl>(dc)
        if ns != &null {
            return self.namespace_for(t, ns)
        }

        var unsafe *rd = clang::Decl::castFromDeclContext(dc)
        if rd != &null {
            var *kd? = self._find(
                (TypeImport::usr_of(rd->getCanonicalDecl())).str(),
            )

            var *kdc? = NameLookup::context_of(kd)
            if kdc != &null {
                return kdc
            }
        }

        // A context with no Kairo scope (a function body, a record nobody
        // imported): the decl has nowhere to live, so it is not imported.
        // Falling back to the TU would make every such decl a global: libc++
        // alone would then have dozens of "ambiguous" `type`s at file scope.
        return &null
    }

    fn table_of(self, t: *HeaderTarget, dc: *DeclContext) -> *SymbolTable? {
        if dc->dc_symbols == &null {
            eval if !defined!(NDEBUG) {
                if self.in_fill() && dc != self._fill_scope && !self._minted_here(dc->dc_owner) {
                    kairo::std::ice_fail(
                        "DeclImport: a fill would give a published scope its first table",
                    )
                }
            }

            var unsafe *tbl = t->ctx->alloc_init_cleanup<SymbolTable>(t->ctx)
            dc->set_symbols(unsafe (tbl as *SymbolTable?))
            // A fill's tables are the fill's to freeze: HeaderIndex froze
            // `t->scopes` once, when the set finished, and never reads it again.
            if self.in_fill() {
                self._fill_scopes.push(dc)
            } else if t->frozen {
                self.completed_scopes.push(dc)
            } else {
                t->scopes.push(dc)
            }
        }

        return dc->dc_symbols
    }

    /// Debug: `d` was minted by this fill.
    priv fn _minted_here(self, d: *Decl?) -> bool {
        for var i: usize = 0; i < self._fill_minted.size(); ++i {
            if self._fill_minted[i] == d {
                return true
            }
        }

        return false
    }

    /// Append `d` under `name` in `dc`'s table unless already there.
    /// A fill writes into a frozen HEADER on purpose: into tables it just
    /// created (the shell's, a nested record's), never one the set froze.
    /// So does a `late` decl of an index walk, into the header's own scopes.
    fn bind(self, t: *HeaderTarget, dc: *DeclContext, name: DeclName, d: *Decl) {
        if t->frozen
            && (!self.in_fill())
            && (!self.late)
            && !DeclImport::_undefined_record(dc->dc_owner) {
            return
        }

        var *tbl? = self.table_of(t, dc)
        var *tbl_ = unwrap!(tbl)

        var *cell? = tbl_->lookup(name)
        if cell != &null {
            for var i: usize = 0; i < cell->size(); ++i {
                if cell->get(i) == d {
                    return
                }
            }
        }

        // A table an earlier set froze is not this set's to write. Reached
        // with a NEW member only when two headers define one entity (one
        // USR) differently: `struct Pt { int x; }` in ha.h and `struct Pt
        // { double y; }` in hb.h, each imported by its own module: the
        // second definition's members land in the first's scope. The
        // insert was a debug-build ICE and, in release, a member grafted
        // onto the other header's record, accepted by Sema and rejected by
        // clang at codegen. An identical second definition binds members
        // already in the cell and never gets here.
        if tbl_->is_frozen() && (!self.in_fill()) {
            if !self.late {
                self._conflicting_definition(t, dc, name, d)
                return
            }

            tbl_->thaw()
            self.completed_scopes.push(dc)
            if tbl == t->tu->dc_symbols {
                self.grown.push(t)
            }
        }

        tbl_->append(name, d)
    }

    /// One error per entity (`dc`) that a second header defines
    /// differently: Kairo keeps the first definition, so the member `d` of
    /// the second is not imported, and the program cannot be compiled as
    /// one C++ translation unit either. Index mode only (driver thread).
    priv fn _conflicting_definition(self,
                                    t:    *HeaderTarget,
                                    dc:   *DeclContext,
                                    name: DeclName,
                                    d:    *Decl?) {
        if self.diag == &null || d == &null {
            return
        }

        for var i: usize = 0; i < self._conflicts.size(); ++i {
            if self._conflicts[i] == dc {
                return
            }
        }

        self._conflicts.push(dc)
        var *owner? = dc->owner_decl()
        var on      = self._clang_name_of(owner)
        // Interned where _ident_key interned it: the scope's own TU.
        var *kctx = t->ctx
        var *ktu? = NameLookup::tu_of(dc)
        if ktu != &null && !is_null_addr(ktu->ctx) {
            kctx = ktu->ctx
        }

        var mn = if (name.is_ident()) => (name.describe(kctx)) else => self._clang_name_of(d)
        var b = unwrap!(self.diag)->report(
            DiagID::R073E,
            d->range.start,
            f"'{on}' is defined differently by two imported headers: Kairo keeps one '{on}', so '{mn}' of this definition is not imported",
        )

        b.first(d->range, f"'{mn}' is not a member of the '{on}' Kairo uses")
        if owner != &null && owner->range.is_valid() {
            b.note(
                owner->range.start,
                f"the definition of '{on}' Kairo uses; one program sees one definition of each C/C++ entity, so give one of the two a different name",
            )
        }

        b.emit()
    }

    /// The definition among `d`'s redeclarations in its own AST, or null.
    /// A template's is its pattern's. Only kinds a second definition in one
    /// C++ translation unit makes a redefinition: tags, functions, variables.
    pub static fn definition_of(d: unsafe *clang::Decl) -> unsafe *clang::Decl {
        var unsafe *p  = d
        var unsafe *td = llvm::dyn_cast<clang::TemplateDecl>(d)
        if td != &null {
            p = unsafe (td->getTemplatedDecl() as unsafe *clang::Decl) // null for a concept.
            if p == &null {
                return &null
            }
        }

        var unsafe *tag = llvm::dyn_cast<clang::TagDecl>(p)
        if tag != &null {
            return unsafe (tag->getDefinition() as unsafe *clang::Decl)
        }

        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(p)
        if fd != &null {
            return unsafe (fd->getDefinition() as unsafe *clang::Decl)
        }

        // every set is a C++ parse, an `ffi "c"` header inside `extern "C"
        // { }`, so `int counter;` is a definition here, never C's tentative one
        var unsafe *vd = llvm::dyn_cast<clang::VarDecl>(p)
        if vd != &null {
            return unsafe (vd->getDefinition() as unsafe *clang::Decl)
        }

        return &null
    }

    /// `d`, being declared by this set, defines `existing`, which an earlier
    /// set registered with a definition in another header. Every header the
    /// program imports is parsed into one C++ translation unit at codegen,
    /// whichever Kairo files import them, so two definitions are a
    /// redefinition there even when they are identical. Only a definition at
    /// namespace scope: a member's is part of its class's. Index mode only.
    priv fn _note_redefinition(self, d: unsafe *clang::Decl, existing: *Decl) {
        // the set that read a late one's header first met no definition here
        if self.diag == &null || self.in_fill() || self.late {
            return
        }

        // Within one set, clang has already judged the redeclarations.
        var unsafe *oset = unsafe (decl_origin_set(existing) as unsafe *HeaderSet)
        if oset == &null || oset == self._set {
            return
        }

        if !d->getDeclContext()->getRedeclContext()->isFileContext() {
            return
        }

        var unsafe *here         = DeclImport::definition_of(d)
        var unsafe *td           = llvm::dyn_cast<clang::TemplateDecl>(d)
        var unsafe *self_pattern = d
        if td != &null {
            self_pattern = unsafe (td->getTemplatedDecl() as unsafe *clang::Decl)
        }

        if here == &null || here != self_pattern {
            return
        }

        var unsafe *od = unsafe (decl_clang(existing) as unsafe *clang::Decl)
        if od == &null {
            return
        }

        var unsafe *there = DeclImport::definition_of(od)
        if there == &null {
            return
        }

        // System headers define one entity in several files under a shared
        // guard macro (`struct timeval` in two Windows headers), and only one
        // of them survives in a translation unit that includes both.
        if self.csm->isInSystemHeader(here->getLocation())
            || oset->csm()->isInSystemHeader(there->getLocation()) {
            return
        }

        var hr = self.name_range_of(llvm::cast<clang::NamedDecl>(here))
        var tr = self._name_range_in(oset, llvm::cast<clang::NamedDecl>(there))
        if !hr.is_valid() || !tr.is_valid() {
            return
        }

        // One header reached by both sets is one definition (its include
        // guard keeps it once in the codegen translation unit). So is one
        // under a guard macro two headers share: a set that read both met
        // one definition, or clang would have rejected it.
        var hf = self.ksm->get_fid(hr)
        var tf = self.ksm->get_fid(tr)
        if hf == tf || DeclImport::_reads(self._set, tf) || DeclImport::_reads(oset, hf) {
            return
        }

        for var i: usize = 0; i < self._redefined.size(); ++i {
            if self._redefined[i].0 == existing {
                return
            }
        }

        self._redefined.push((existing, hr, tr))
    }

    /// The parse of `hs` entered the header `fid`.
    priv static fn _reads(hs: unsafe *HeaderSet, fid: u32) -> bool {
        for *f in hs->files {
            if f->kfid == fid {
                return true
            }
        }

        return false
    }

    /// _note_redefinition for an entity with internal linkage (`static
    /// inline`, a namespace-scope `const`, an anonymous namespace's): its USR
    /// names its header, so another header's identical definition is a
    /// different USR and declare() finds no `existing`. The partner is the
    /// first such entity of the same name and signature in any set
    /// (ForeignRegistry::local); `kd` is `d`'s own entity.
    priv fn _note_local_redefinition(self,
                                     d:   unsafe *clang::Decl,
                                     usr: llvm::StringRef,
                                     kd:  *Decl) {
        if self.diag == &null || self.in_fill() {
            return
        }

        if !d->getDeclContext()->getRedeclContext()->isFileContext() {
            return
        }

        var key = ForeignRegistry::local_key(usr)
        if key.is_empty() {
            return
        }

        var *first = self.reg->local(key, kd)
        if first != kd {
            self._note_redefinition(d, first)
        }
    }

    /// Report each entity _note_redefinition queued that R073E has not
    /// already reported (a definition whose members differ). Once, after the
    /// set's define pass.
    fn report_redefinitions(self) {
        if self.diag == &null {
            return
        }

        for var i: usize = 0; i < self._redefined.size(); ++i {
            var *e      = self._redefined[i].0
            var covered = false
            for var c: usize = 0; c < self._conflicts.size(); ++c {
                if self._conflicts[c]->owner_decl() == e {
                    covered = true
                }
            }

            if covered {
                continue
            }

            var on = self._clang_name_of(e)
            var hr = self._redefined[i].1
            var tr = self._redefined[i].2
            var why = ClangDiagAdapter::two_headers_define(
                self.ksm->get_filename(tr),
                self.ksm->get_filename(hr),
                f"'{on}'",
            )

            var b = unwrap!(self.diag)->report(
                DiagID::R094E,
                hr.start,
                f"'{on}' is defined by two imported headers",
            )

            b.first(hr, f"second definition of '{on}'")
            b.note(tr.start, f"the other definition of '{on}'")
            b.note(why)
            b.emit()
        }

        self._redefined.clear()
    }

    /// The clang name behind imported `d`, or `?`.
    priv fn _clang_name_of(self, d: *Decl?) -> string {
        if d == &null || decl_clang(d) == &null {
            return "?"
        }

        var unsafe *nd = llvm::dyn_cast<clang::NamedDecl>(
            unsafe (decl_clang(d) as unsafe *clang::Decl),
        )

        if nd == &null {
            return "?"
        }

        return self._display_name(nd)
    }

    /// `dc` has no table of its own: its members go in the parent's. Linkage
    /// specs, export blocks, anonymous structs/unions, inline namespaces, and
    /// an unnamed namespace (C++ makes its members names of the enclosing
    /// namespace, so `namespace { struct A; }` is `A`, `lib::A` inside `lib`).
    /// NOT an unscoped enum, which clang also calls transparent: its
    /// enumerators belong in the enum's own table (`Color::Green`), and
    /// _bind_named adds them to the enclosing scope separately.
    priv static fn _looks_through(dc: unsafe *const clang::DeclContext) -> bool {
        if llvm::isa<clang::EnumDecl>(dc) {
            return false
        }

        if dc->isTransparentContext() || dc->isInlineNamespace() {
            return true
        }

        // clang no longer calls an anonymous struct/union transparent, but its
        // fields are names of the enclosing record (C11 6.7.2.1p13).
        var unsafe *rd = llvm::dyn_cast<clang::RecordDecl>(dc)
        if rd != &null && rd->isAnonymousStructOrUnion() {
            return true
        }

        var unsafe *ns = llvm::dyn_cast<clang::NamespaceDecl>(dc)
        return ns != &null && ns->isAnonymousNamespace()
    }

    priv static fn _in_anonymous_record(nd: unsafe *const clang::NamedDecl) -> bool {
        var unsafe *rd = llvm::dyn_cast<clang::RecordDecl>(nd->getDeclContext())
        return rd != &null && rd->isAnonymousStructOrUnion()
    }

    /// One ModuleDecl per (header, qualified namespace). Reopenings within
    /// the header share it; across headers they are distinct decls, linked
    /// into one redeclaration ring (ForeignRegistry::link_namespace) that
    /// ChainBinding's multi-scope Module anchor and ADL both walk.
    fn namespace_for(self,
                     t:  *HeaderTarget,
                     ns: unsafe *const clang::NamespaceDecl) -> *Declarations::ModuleDecl {
        var q  = self._qual(ns)
        var nq = kairo::sref(q)
        var it = t->namespaces.find(nq)
        if it != t->namespaces.end() {
            return it->second
        }

        // A new namespace would go into its parent's published table and
        // `t->namespaces`, both read unlocked (see the file header).
        eval if !defined!(NDEBUG) {
            if self.in_fill() {
                kairo::std::ice_fail(
                    f"DeclImport: a fill would create namespace '{q}' in a published header",
                )
            }
        }

        var *parent? = self.scope_for(t, ns->getParent())
        if parent == &null { // a namespace's parent is always a namespace or the TU.
            parent = t->tu
        }

        var at   = self.range_of(ns)
        var nm   = self._str(ns->getName())
        var name = self.ident(t, nm, self.name_range_of(ns))
        var *m   = Declarations::ModuleDecl::create(t->ctx, at, name, parent)

        m->set_visibility(VisibilityKind::Public, at)
        m->is_inline   = ns->isInline()
        m->lexical_dc  = parent
        m->semantic_dc = parent
        m->mark_definition()
        parent->add_decl(m)
        // Keyed through _ident_key, not the token's imm: the token is interned
        // where its RANGE is (_tok), the key where the TABLE is.
        var was = self.late
        self.late = true // new to this header, so in a frozen one no set has bound it
        self.bind(t, parent, self._ident_key(t, parent, nm), m)
        self.late = was
        t->namespaces.try_emplace(nq, m)
        self.reg->link_namespace(nq, m)
        return m
    }

    /// The Kairo decl registered for `usr`: this variant fill's own first.
    priv fn _find(self, usr: llvm::StringRef) -> *Decl? {
        if self._mode == ImportMode::VariantFill {
            var it = self._fill_usr->find(usr)
            if it != self._fill_usr->end() {
                return it->second
            }
        }

        return self.reg->find(usr)
    }

    /// Register `d` under `usr` (first one wins); a variant fill's member
    /// goes to the fill's own table.
    priv fn _put(self, usr: llvm::StringRef, d: *Decl) -> *Decl {
        if self._own && self._mode == ImportMode::VariantFill {
            var r = self._fill_usr->try_emplace(usr, d)
            return r.first->second
        }

        return self.reg->put(usr, d)
    }

    /// `d` is declared inside the specialization a fill is importing.
    priv fn _in_fill_spec(self, d: unsafe *clang::Decl) -> bool {
        if self._fill_spec == &null {
            return false
        }

        var unsafe *spec = self._fill_spec->getCanonicalDecl()
        var unsafe *dc   = d->getDeclContext()
        while dc != &null {
            var unsafe *cd = clang::Decl::castFromDeclContext(dc)
            if cd != &null && cd->getCanonicalDecl() == spec {
                return true
            }

            dc = dc->getParent()
        }

        // A hidden friend is an entity of the enclosing namespace, so the
        // walk above never meets the specialization; it is WRITTEN in it,
        // and its parameters are spelled with the specialization's own
        // arguments. Two Kairo instances that are one specialization to
        // clang (`Box<usize>` and `Box<u64>`) must each have their own, as
        // they do of every member: sharing the first one's, the second
        // fill re-typed it (define) and the first instance's `==` took the
        // second's types, so whichever file compared next failed (SC063E /
        // SC066E), by check order.
        var unsafe *ldc = d->getLexicalDeclContext()
        while ldc != &null {
            var unsafe *lcd = clang::Decl::castFromDeclContext(ldc)
            if lcd != &null && lcd->getCanonicalDecl() == spec {
                return true
            }

            ldc = ldc->getLexicalParent()
        }

        return false
    }

    /// # pass 1: declare

    /// Mint + register + bind the name. Returns the Kairo decl (existing one
    /// if this USR was already imported by an earlier set or redecl).
    fn declare(self, d: unsafe *clang::Decl) -> *Decl? {
        var unsafe *nd = llvm::dyn_cast<clang::NamedDecl>(d)
        if nd == &null {
            return &null
        }

        // An unnamed enum (`enum { a, b };`, clang::diag's whole interface) is
        // kept: its enumerators are values OF it, so they need an enum to be
        // typed by. Nothing can name it; _display_name gives it a spelling no
        // identifier can collide with, and _bind_named still exposes each
        // enumerator in the enclosing scope.
        // So is an unnamed record a declarator names (`union { ... } Packet;`):
        // its members are reached through that field, so they need a table.
        if nd->getDeclName().isEmpty()
            && !self._anon_with_typedef(nd)
            && !self._unnamed_enum(nd)
            && !self._unnamed_field_record(nd) {
            return &null
        }

        // An anonymous struct/union lends the enclosing record its fields
        // (and the records they are typed by) only: its implicit
        // constructors and assignments are its own, and declared in the
        // parent's table they would be the parent's constructors too.
        if DeclImport::_in_anonymous_record(nd)
            && !llvm::isa<clang::FieldDecl>(nd)
            && !llvm::isa<clang::RecordDecl>(nd) {
            return &null
        }

        var *t? = self.target_of(d)
        if t == &null {
            self.n_skipped += 1
            return &null
        }

        // A namespace is not ONE entity to Kairo: each header's reopening is
        // its own ModuleDecl (namespace_for), unioned by phase I and
        // ChainBinding as a reopened module. Registering it by USR, which
        // every reopening shares, bound the FIRST header's ModuleDecl into
        // each later header's table, while that header's members went into a
        // ModuleDecl nothing bound.
        var unsafe *ns = llvm::dyn_cast<clang::NamespaceDecl>(d)
        if ns != &null {
            return self.namespace_for(t, ns)
        }

        var unsafe *canon = d->getCanonicalDecl()
        var        usr    = TypeImport::usr_of(canon)
        if usr.empty() {
            self.n_skipped += 1
            return &null
        }

        // A member of a variant fill's specialization is this instance's
        // own: the registry's entry under the same USR belongs to the other
        // Kairo instance of that specialization (see _fill_usr).
        var own = self._mode == ImportMode::VariantFill && self._in_fill_spec(d)
        var existing: *Decl? = null
        if own {
            var oi = self._fill_usr->find((usr).str())
            if oi != self._fill_usr->end() {
                existing = oi->second
            }
        } else {
            existing = self._find((usr).str())
        }

        if existing != &null {
            // Second declaration of a known entity: only the NAME binding
            // in THIS header's table is new.
            if !own {
                self._note_redefinition(d, existing)
                self._note_local_redefinition(d, (usr).str(), existing)
            }

            self._bind_named(t, nd, existing)
            return existing
        }

        var was_own = self._own
        self._own = own
        var *kd? = self._mint(t, nd)
        if kd == &null {
            self._own = was_own
            self.n_skipped += 1
            return &null
        }

        var *won = self._put((usr).str(), kd)
        self._own = was_own
        if won != kd {
            self._bind_named(t, nd, won)
            return won
        }

        self._stamp(kd, d, nd, (usr).str(), t)
        self._bind_named(t, nd, kd)
        self._note_local_redefinition(d, (usr).str(), kd)
        self.n_declared += 1
        return kd
    }

    /// A friend function declared in the class `cls`: the hidden friend
    /// `friend bool operator==(const It&, const It&) { ... }` every libc++
    /// node-based iterator compares through. Its entity belongs to the
    /// enclosing namespace, but C++ finds it ONLY by argument-dependent lookup
    /// through `cls`, so its name is bound in the class's table and nowhere
    /// else. It is not a member (no `self`); operator lookup takes such a
    /// function from a class table as a free candidate (OperatorTyping::_gather).
    fn declare_friend(self, fn_: unsafe *clang::Decl, cls: unsafe *clang::DeclContext) -> *Decl? {
        var was    = self._redirect
        var was_at = self._redirect_scope
        self._redirect       = NameRedirect::Friend
        self._redirect_scope = cls
        var *kd? = self.declare(fn_)
        self._redirect       = was
        self._redirect_scope = was_at
        return kd
    }

    /// A namespace-scope using-declaration: `namespace std { using ::sqrt; }`,
    /// which is how libc++'s <cmath>, <cstdlib>, <cstring> put the C library
    /// in std. C++ finds the target under the shadow's namespace as well as
    /// its own, so the target's Kairo decl is bound in both tables: one
    /// entity, two names, and EmitIR keeps spelling it by its home (`::sqrt`).
    /// Without this, `cxx::std::sqrt` is "no member named 'sqrt'" (R025E).
    /// Returns the target's decl; n_declared tells the caller whether it was
    /// minted here and so still needs its pass-2 define.
    fn declare_using(self, sh: unsafe *clang::UsingShadowDecl) -> *Decl? {
        var unsafe *tgt = sh->getTargetDecl()
        if tgt == &null {
            return &null
        }

        var *kd? = self.declare(tgt) // the registry answers an already-imported target.
        if kd == &null {
            return &null
        }

        var *t? = self.target_of(sh)
        if t == &null {
            return kd
        }

        var was    = self._redirect
        var was_at = self._redirect_scope
        self._redirect       = NameRedirect::Using
        self._redirect_scope = sh->getDeclContext()
        self._bind_named(t, tgt, kd)
        self._redirect       = was
        self._redirect_scope = was_at
        return kd
    }

    priv fn _unnamed_enum(self, nd: unsafe *const clang::NamedDecl) -> bool {
        var unsafe *ed = llvm::dyn_cast<clang::EnumDecl>(nd)
        if ed == &null || ed->getTypedefNameForAnonDecl() != &null {
            return false
        }

        // clang's USR for an unnamed enum is its first enumerator's name, so
        // one with none (an empty enum, an opaque `enum : int;`) would share
        // a USR with every other and read as their redeclaration: the
        // registry then saw two definitions of one entity. Nothing could be
        // named through it anyway.
        if !DeclImport::_outside_templates(ed) {
            return false
        }

        for e in ed->enumerators() {
            return true
        }

        return false
    }

    /// An unnamed, non-anonymous record a declarator names: `Packet` in
    /// `union { A *RxData; B *TxData; } Packet;`. clang gives it a USR from its
    /// location, so it is one entity like any named record.
    priv fn _unnamed_field_record(self, nd: unsafe *const clang::NamedDecl) -> bool {
        var unsafe *rd = llvm::dyn_cast<clang::RecordDecl>(nd)
        if rd == &null || rd->getTypedefNameForAnonDecl() != &null {
            return false
        }

        return rd->isEmbeddedInDeclarator()
            && !rd->isAnonymousStructOrUnion()
            && DeclImport::_outside_templates(rd)
    }

    /// Not inside a template or any of its specializations: the instances'
    /// unnamed tags carry the same USR as the pattern's, and a fill walks
    /// them separately.
    priv static fn _outside_templates(d: unsafe *const clang::Decl) -> bool {
        var unsafe *dc = d->getDeclContext()
        while dc != &null && !dc->isTranslationUnit() {
            if dc->isDependentContext() || llvm::isa<clang::ClassTemplateSpecializationDecl>(dc) {
                return false
            }

            dc = dc->getParent()
        }

        return true
    }

    priv fn _anon_with_typedef(self, nd: unsafe *const clang::NamedDecl) -> bool {
        var unsafe *tag = llvm::dyn_cast<clang::TagDecl>(nd)
        if tag == &null {
            return false
        }

        return tag->getTypedefNameForAnonDecl() != &null
    }

    priv fn _display_name(self, nd: unsafe *const clang::NamedDecl) -> string {
        if nd->getDeclName().isEmpty() && self._unnamed_enum(nd) {
            return "(unnamed enum)"
        }

        if nd->getDeclName().isEmpty() && self._unnamed_field_record(nd) {
            return "(unnamed)"
        }

        var unsafe *tag = llvm::dyn_cast<clang::TagDecl>(nd)
        if tag != &null && tag->getTypedefNameForAnonDecl() != &null {
            return self._str(tag->getTypedefNameForAnonDecl()->getName())
        }

        return string(
            unsafe ((nd->getNameAsString().c_str() as unsafe *const u8) as *const u8),
        )
    }

    /// The empty Kairo node of the right kind, parented, no slots filled.
    priv fn _mint(self, t: *HeaderTarget, nd: unsafe *clang::NamedDecl) -> *Decl? {
        var *parent? = self.scope_for(t, nd->getDeclContext())
        if parent == &null { // nowhere to live: see scope_for.
            return &null
        }

        var at = self.range_of(nd)
        var name = self.ident(t, self._display_name(nd), self.name_range_of(nd))
        var out: *Decl? = null

        match nd->getKind() {
            case clang::Decl::Namespace {
                return (self.namespace_for(
                    t,
                    llvm::cast<clang::NamespaceDecl>(nd),
                ))
            } case clang::Decl::CXXRecord, clang::Decl::ClassTemplatePartialSpecialization {
                out = self._mint_record(
                    t,
                    llvm::cast<clang::CXXRecordDecl>(nd),
                    at,
                    name,
                    parent,
                )
            } case clang::Decl::Record {
                out = self._mint_record(
                    t,
                    llvm::cast<clang::RecordDecl>(nd),
                    at,
                    name,
                    parent,
                )
            } case clang::Decl::ClassTemplate {
                var unsafe *ct = llvm::cast<clang::ClassTemplateDecl>(nd)
                out = self._mint_record(
                    t,
                    ct->getTemplatedDecl(),
                    at,
                    name,
                    parent,
                )

                // The template decl and its templated record are one entity to us.
                self._put(
                    (TypeImport::usr_of(
                        ct->getTemplatedDecl()->getCanonicalDecl(),
                    )).str(),
                    out,
                )
            } case clang::Decl::ClassTemplateSpecialization {
                var unsafe *sp = llvm::cast<clang::ClassTemplateSpecializationDecl>(
                    nd,
                )

                // Implicit: the registry's. Inside a fill too: a nested
                // implicit specialization is reached as a TYPE (`traits<A>`
                // in a member typedef), gets its own shell from TypeImport,
                // and is filled on its own first lookup.
                if !sp->isExplicitSpecialization() {
                    return &null
                }

                out = self._mint_record(t, sp, at, name, parent)
            } case clang::Decl::Enum {
                var *e = Declarations::EnumDecl::create(
                    t->ctx,
                    at,
                    name,
                    parent,
                )

                // clang owns its values: open, so no niche and no checked `as`.
                e->is_open = true
                out        = e
            } case clang::Decl::Function,
                   clang::Decl::CXXMethod,
                   clang::Decl::CXXConstructor,
                   clang::Decl::CXXDestructor,
                   clang::Decl::CXXConversion {
                out = Declarations::FunctionDecl::create(
                    t->ctx,
                    at,
                    name,
                    parent,
                )
            } case clang::Decl::FunctionTemplate {
                var unsafe *ft = llvm::cast<clang::FunctionTemplateDecl>(nd)
                out = Declarations::FunctionDecl::create(
                    t->ctx,
                    at,
                    name,
                    parent,
                )

                self._put(
                    (TypeImport::usr_of(
                        ft->getTemplatedDecl()->getCanonicalDecl(),
                    )).str(),
                    out,
                )
            } case clang::Decl::Typedef, clang::Decl::TypeAlias {
                out = Declarations::TypeAliasDecl::create(
                    t->ctx,
                    at,
                    name,
                    &null,
                )
            } case clang::Decl::TypeAliasTemplate {
                var unsafe *at_ = llvm::cast<clang::TypeAliasTemplateDecl>(nd)
                out = Declarations::TypeAliasDecl::create(
                    t->ctx,
                    at,
                    name,
                    &null,
                )

                self._put(
                    (TypeImport::usr_of(
                        at_->getTemplatedDecl()->getCanonicalDecl(),
                    )).str(),
                    out,
                )
            } case clang::Decl::Var {
                var unsafe *v = llvm::cast<clang::VarDecl>(nd)
                var        sc = Declarations::StorageClass::Var
                if v->isConstexpr() || v->getType().isConstQualified() {
                    sc = Declarations::StorageClass::Const
                }

                if v->isStaticDataMember() || v->getStorageClass() == clang::SC_Static {
                    sc = Declarations::StorageClass::Static
                }

                out = Declarations::VariableDecl::create(t->ctx, at, name, sc)
            } case clang::Decl::Field {
                var unsafe *f = llvm::cast<clang::FieldDecl>(nd)
                var *fd = Declarations::FieldDecl::create(
                    t->ctx,
                    at,
                    name,
                    Declarations::StorageClass::Var,
                    &null,
                    f->getFieldIndex(),
                )

                fd->is_bitfield = f->isBitField()
                out             = fd
            } case clang::Decl::EnumConstant {
                var unsafe *ec = llvm::cast<clang::EnumConstantDecl>(nd)
                var unsafe *parent_enum = llvm::dyn_cast<clang::EnumDecl>(
                    ec->getDeclContext(),
                )

                var idx: u32 = 0
                if parent_enum != &null {
                    for e in parent_enum->enumerators() {
                        if e == ec {
                            break
                        }

                        idx += 1
                    }
                }

                out = Declarations::EnumVariantDecl::create(
                    t->ctx,
                    at,
                    name,
                    idx,
                )
            } case clang::Decl::Concept {
                var *i = Declarations::InterfaceDecl::create(
                    t->ctx,
                    at,
                    name,
                    parent,
                )

                i->is_cxx_concept = true
                out               = i
            } default { // using, friend, static_assert, deduction guide, ...
                return &null
            }
        }

        if out == &null {
            return &null
        }

        out->lexical_dc  = parent
        out->semantic_dc = parent
        out->set_visibility(self._vis(nd), at)
        eval if !defined!(NDEBUG) {
            if self.in_fill() {
                self._fill_minted.push(out)
            }
        }

        // In a fill, `parent` can be a published namespace (a hidden
        // friend's): safe only because nothing but fills reads a header
        // scope's dc_decls during Sema (the file header).
        parent->add_decl(out)
        return out
    }

    priv fn _mint_record(self,
                         t:      *HeaderTarget,
                         rd:     unsafe *clang::RecordDecl,
                         at:     SourceRange,
                         name:   Token,
                         parent: *DeclContext) -> *Decl {
        var in_c = rd->getDeclContext()->isExternCContext()
        if rd->isUnion() {
            var *u = Declarations::UnionDecl::create(t->ctx, at, name, parent)

            u->ffi_is_union = true
            u->ffi_c_record = in_c
            if rd->isCompleteDefinition() {
                u->mark_definition()
            }

            return u
        }

        // C++ `struct` and `class` are one thing to clang and two to Kairo;
        // a Kairo `struct` admits no named methods, so everything with a
        // method or a base is a ClassDecl. Plain aggregates stay structs.
        var unsafe *cxx_v = llvm::dyn_cast<clang::CXXRecordDecl>(rd)
        var is_class = cxx_v != &null
            && cxx_v->hasDefinition()
            && (cxx_v->getNumBases() > 0
                || cxx_v->isPolymorphic()
                || self._has_named_methods(cxx_v))
        if is_class || rd->isClass() {
            var *c = Declarations::ClassDecl::create(t->ctx, at, name, parent)

            c->ffi_c_record = in_c
            if rd->isCompleteDefinition() {
                c->mark_definition()
            }

            if cxx_v != &null {
                c->is_final    = cxx_v->hasAttr<clang::FinalAttr>()
                c->is_abstract = cxx_v->hasDefinition() && cxx_v->isAbstract()
            }

            return c
        }

        var *s = Declarations::StructDecl::create(t->ctx, at, name, parent)

        s->ffi_c_record = in_c
        if rd->isCompleteDefinition() {
            s->mark_definition()
        }

        return s
    }

    priv fn _has_named_methods(self, cxx_v: unsafe *const clang::CXXRecordDecl) -> bool {
        for m in cxx_v->methods() {
            if m->isImplicit() {
                continue
            }

            if llvm::isa<clang::CXXConstructorDecl>(m) || llvm::isa<clang::CXXDestructorDecl>(m) {
                continue
            }

            if m->isOverloadedOperator() {
                continue
            }

            return true
        }

        return false
    }

    priv fn _vis(self, nd: unsafe *const clang::NamedDecl) -> VisibilityKind {
        match nd->getAccess() {
            case clang::AS_private {
                return VisibilityKind::Private
            } case clang::AS_protected {
                return VisibilityKind::Protected
            } default {
                return VisibilityKind::Public
            }
        }
    }

    /// A friend function that is ALSO declared outside any class
    /// (`friend const_iterator begin(StringRef, Style);` in llvm::sys::path's
    /// const_iterator, then `const_iterator begin(StringRef, Style = ...)` in
    /// the namespace): it is an ordinary namespace member, found by qualified
    /// lookup, and the bare spelling a hidden friend gets would miss it (clang
    /// finds only the std::begin template). Only a friend never redeclared
    /// stays hidden.
    priv fn _friend_redeclared(self, nd: unsafe *clang::NamedDecl) -> bool {
        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(nd)
        if fd == &null {
            return false
        }

        // TODO: explicit Redeclarable base until using-declaration hiding lands.
        var unsafe *r = (unsafe (fd as unsafe *clang::Redeclarable<clang::FunctionDecl>))->getMostRecentDecl()
        while r != &null {
            if r->getFriendObjectKind() == clang::Decl::FOK_None {
                return true
            }

            r = (unsafe (r as unsafe *clang::Redeclarable<clang::FunctionDecl>))->getPreviousDecl()
        }

        return false
    }

    /// The FFILinkage stamp. Every imported kind derives it except
    /// EnumDecl / InterfaceDecl / EnumVariant / Field / Module; those carry
    /// no per-decl foreign facts sema needs.
    priv fn _stamp(self,
                   kd:  *Decl,
                   d:   unsafe *clang::Decl,
                   nd:  unsafe *clang::NamedDecl,
                   usr: llvm::StringRef,
                   t:   *HeaderTarget) {
        var sp = self._qual(nd)
        // A hidden friend has no qualified spelling: qualified lookup never
        // finds it, only ADL does. Its bare name is what C++ calls it by.
        if self._redirect == NameRedirect::Friend && !self._friend_redeclared(nd) {
            sp = self._display_name(nd)
        }

        var us = string(
            unsafe ((usr.data() as unsafe *const u8) as *const u8),
            usr.size(),
        )

        var unsafe *vset = unsafe (self._set as unsafe *void)
        var unsafe *vd   = unsafe (d as unsafe *void)
        decl_set_imported(kd, vd, us, sp, vset, t->fid)
        // read here, where the caller owns the AST: overload resolution asks
        // it of every imported candidate, from every Sema thread
        var *kf? = dyn_cast<Declarations::FunctionDecl>(kd)
        if kf != &null {
            var why = ""
            kf->ffi_no_enable_if = clang_enable_if(vd, &why) == EnableIfState::None as u8
        }
    }

    /// The name binding: ident key, or ctor / operator key for functions.
    priv fn _bind_named(self, t: *HeaderTarget, nd: unsafe *const clang::NamedDecl, kd: *Decl) {
        // A partial specialization is never the answer to a name: the primary
        // owns it, and partials_of(primary) (M1's pairing, fed by
        // _define_spec's register_partial) is the only reader that wants
        // it. Binding it here would put `vector<bool, A>` beside `vector` (and
        // `unique_ptr<T[], D>` beside its primary) in std's table, and every
        // `std::vector` step would see two entities (R028E). The same rule as a
        // Kairo `class <> Box<[T]>`, which _stmt_decl_imm declines to declare.
        if llvm::isa<clang::ClassTemplatePartialSpecializationDecl>(nd) {
            return
        }

        var dc: *DeclContext? = null
        if self._redirect != NameRedirect::None {
            dc = self.scope_for(t, self._redirect_scope)
        } else {
            dc = self.scope_for(t, nd->getDeclContext())
        }

        if dc == &null {
            return
        }

        // getAsFunction, not a FunctionDecl cast: a FunctionTemplateDecl is
        // not one, and took the ident path below, so every operator template
        // was bound under its display name `operator!=` and no `!=` ever
        // found it: libc++ declares its iterator comparisons that way.
        var unsafe *fn_ = nd->getAsFunction()
        if fn_ != &null {
            if llvm::isa<clang::CXXConstructorDecl>(fn_) {
                self.bind(t, dc, DeclName::ctor(), kd)
                return
            }

            if llvm::isa<clang::CXXDestructorDecl>(fn_) {
                self.bind(
                    t,
                    dc,
                    DeclName::op_name(
                        TokenKind::KwFinally,
                        TokenKind::TkUnknown,
                    ),
                    kd,
                )

                return
            }

            if fn_->isOverloadedOperator() {
                var k0 = TokenKind::TkUnknown
                var k1 = TokenKind::TkUnknown
                if self._op_kinds(fn_->getOverloadedOperator(), &k0, &k1) {
                    self.bind(t, dc, DeclName::op_name(k0, k1), kd)
                }

                return
            }

            if llvm::isa<clang::CXXConversionDecl>(fn_) {
                self.bind(
                    t,
                    dc,
                    DeclName::op_name(TokenKind::KwAs, TokenKind::TkUnknown),
                    kd,
                )

                return
            }
        }

        // C++ tag hiding ([basic.scope.hiding]). A typedef of the same-named
        // tag (`typedef struct X X`) is that tag under its own name: one
        // entity, so only the tag is bound. A tag whose name an ordinary
        // decl takes (`struct timezone` + `extern long timezone`) is bound
        // under the INTERNAL key `struct timezone`, a spelling no source
        // can produce, and the plain name is the ordinary decl's alone.
        // The type itself stays reachable through every signature that
        // names it; TypeImport goes by the clang decl, never by name.
        if self._typedef_of_own_tag(nd) {
            return
        }

        var kw = self._hidden_tag_keyword(nd)
        if kw.size() > 0 {
            decl_set_ffi_tag_keyword(kd, kw) // monotonic: see FFILinkage::ffi_tag_keyword.
            self.bind(
                t,
                dc,
                self._ident_key(t, dc, kw + " " + self._display_name(nd)),
                kd,
            )

            return
        }

        self._mark_hidden_tags(nd)
        self.bind(t, dc, self._ident_key(t, dc, self._display_name(nd)), kd)
        // A member of an inline namespace lives in its parent's table
        // (scope_for), which is how `std::vector` finds libc++'s
        // `std::__1::vector`. C++ also lets the inline namespace be named
        // (`ns::v1::F`), and with nothing in its own table that step fails as
        // R025E "no member named 'F' in module 'v1'". So the decl is bound
        // in each inline namespace it sits in as well; the entity is one.
        if self._redirect == NameRedirect::None {
            var unsafe *cur = nd->getDeclContext()
            while cur != &null && DeclImport::_looks_through(cur) {
                var unsafe *ins = llvm::dyn_cast<clang::NamespaceDecl>(cur)
                if ins != &null && ins->isInline() {
                    var *idc = self.namespace_for(t, ins)
                    self.bind(
                        t,
                        idc,
                        self._ident_key(t, idc, self._display_name(nd)),
                        kd,
                    )
                }

                cur = cur->getParent()
            }
        }

        // An UNSCOPED enumerator is also visible in the enum's enclosing scope.
        // Not for a using-declared enumerator: `using E::A` names A alone,
        // and its enum's scope is not the using's to write into.
        var unsafe *ec = llvm::dyn_cast<clang::EnumConstantDecl>(nd)
        if ec != &null && self._redirect != NameRedirect::Using {
            var unsafe *ed = llvm::dyn_cast<clang::EnumDecl>(
                ec->getDeclContext(),
            )

            if ed != &null && !ed->isScoped() {
                var *outer? = self.scope_for(t, ed->getDeclContext())
                if outer != &null {
                    self.bind(
                        t,
                        outer,
                        self._ident_key(t, outer, self._display_name(nd)),
                        kd,
                    )
                }
            }
        }
    }

    /// The hider's side of tag hiding: `nd` is an ordinary decl, and a tag
    /// of the same name and scope that an EARLIER set imported gets its
    /// keyword here. That set may never have seen `nd` (macOS: `struct
    /// sigaction` in <sys/signal.h> through <unistd.h>, the function only
    /// in <signal.h>), and its frozen header is not walked again, so the
    /// tag's own bind never reruns. A tag not imported yet needs nothing:
    /// its bind in this set sees `nd`.
    priv fn _mark_hidden_tags(self, nd: unsafe *const clang::NamedDecl) {
        if llvm::isa<clang::TagDecl>(nd) || nd->getDeclName().isEmpty() {
            return
        }

        if !nd->isInIdentifierNamespace((clang::Decl::IDNS_Ordinary as u32)) {
            return
        }

        var unsafe *dc = nd->getDeclContext()->getRedeclContext()
        for r in dc->lookup(nd->getDeclName()) {
            var unsafe *tag = llvm::dyn_cast<clang::TagDecl>(r)
            if tag == &null {
                continue
            }

            var usr = TypeImport::usr_of(tag->getCanonicalDecl())
            if usr.empty() {
                continue
            }

            var *kd? = self._find((usr).str())
            if kd == &null || decl_ffi_tag_keyword(kd).size() > 0 {
                continue
            }

            var kw = self._hidden_tag_keyword(tag)
            if kw.size() > 0 {
                decl_set_ffi_tag_keyword(kd, kw) // monotonic: see FFILinkage::ffi_tag_keyword.
            }
        }
    }

    /// `struct` / `class` / `union` / `enum` when `nd` is a named tag whose
    /// name an ORDINARY decl of the same scope also declares, "" otherwise.
    /// Asked of clang's own lookup over the whole set, so a tag in one header
    /// and the variable hiding it in another (glibc's `struct timezone` in
    /// <sys/time.h>, `timezone` in <time.h>) are seen together.
    priv fn _hidden_tag_keyword(self, nd: unsafe *const clang::NamedDecl) -> string {
        var unsafe *tag = llvm::dyn_cast<clang::TagDecl>(nd)
        if tag == &null {
            return ""
        }

        if tag->getTypedefNameForAnonDecl() != &null {
            return ""
        }

        if nd->getDeclName().isEmpty() {
            return ""
        }

        if llvm::isa<clang::ClassTemplateSpecializationDecl>(nd) {
            return ""
        }

        var unsafe *dc    = tag->getDeclContext()->getRedeclContext()
        var unsafe *canon = tag->getCanonicalDecl()
        for r in dc->lookup(nd->getDeclName()) {
            if llvm::isa<clang::TagDecl>(r) {
                continue
            }

            if !r->isInIdentifierNamespace((clang::Decl::IDNS_Ordinary as u32)) {
                continue
            }

            var unsafe *td = llvm::dyn_cast<clang::TypedefNameDecl>(r)
            if td != &null {
                var unsafe *under = td->getUnderlyingType()->getAsTagDecl()
                if under != &null && under->getCanonicalDecl() == canon {
                    continue
                }
            }

            return self._str(tag->getKindName())
        }

        return ""
    }

    /// `typedef struct X X`: a typedef whose underlying type is a tag of the
    /// same name in the same scope.
    priv fn _typedef_of_own_tag(self, nd: unsafe *const clang::NamedDecl) -> bool {
        var unsafe *td = llvm::dyn_cast<clang::TypedefNameDecl>(nd)
        if td == &null {
            return false
        }

        var unsafe *under = td->getUnderlyingType()->getAsTagDecl()
        if under == &null {
            return false
        }

        if under->getDeclName() != td->getDeclName() {
            return false
        }

        return under->getDeclContext()->getRedeclContext()->Equals(
            td->getDeclContext()->getRedeclContext(),
        )
    }

    /// The identifier key for `dc`'s table. A table is keyed by ITS OWN
    /// TU's imms (hard invariant #2), and the TU owning `dc` need not be the
    /// header being walked: a class template forward-declared in one header
    /// and defined in another (all of libc++: <__fwd/vector.h>) gets its
    /// members from the second header, into the first header's decl.
    /// Interning through the walking header would file every such member under a
    /// key no lookup could probe: `v.push_back` would be "no member".
    priv fn _ident_key(self, t: *HeaderTarget, dc: *DeclContext, const s: string) -> DeclName {
        var *ctx = t->ctx
        var *tu? = NameLookup::tu_of(dc)
        if tu != &null && !is_null_addr(tu->ctx) {
            ctx = tu->ctx
        }

        return DeclName::ident(unwrap!(ctx->get_imm_table())->intern_ident_copy(s))
    }

    /// C++ overloaded operator -> the Kairo `fn op` token pair. False for an
    /// operator Kairo has no spelling for; the Kairo decl still exists for
    /// EmitIR, it just is not findable by name.
    ///
    /// NOT here on purpose: OO_New / OO_Delete / OO_Array_New / OO_Array_Delete.
    /// Kairo's `op delete` is the DESTRUCTOR (cleanup of a possibly stack
    /// object, C++ `~T()`), not deallocation; C++ `operator delete` is
    /// allocation-side and has no Kairo counterpart. See _bind_named for the
    /// destructor mapping.
    priv fn _op_kinds(self,
                      oo: clang::OverloadedOperatorKind,
                      k0: *TokenKind,
                      k1: *TokenKind) -> bool {
        *k1 = TokenKind::TkUnknown
        match oo {
            case clang::OO_Plus {
                *k0 = TokenKind::OpPlus
            } case clang::OO_Minus {
                *k0 = TokenKind::OpMinus
            } case clang::OO_Star {
                *k0 = TokenKind::OpStar
            } case clang::OO_Slash {
                *k0 = TokenKind::OpSlash
            } case clang::OO_Percent {
                *k0 = TokenKind::OpPercent
            } case clang::OO_Caret {
                *k0 = TokenKind::OpCaret
            } case clang::OO_Amp {
                *k0 = TokenKind::OpAmp
            } case clang::OO_Pipe {
                *k0 = TokenKind::OpPipe
            } case clang::OO_Tilde {
                *k0 = TokenKind::OpTilde
            } case clang::OO_Exclaim {
                *k0 = TokenKind::OpExclaim
            } case clang::OO_Equal {
                *k0 = TokenKind::OpEqual
            } case clang::OO_Less {
                *k0 = TokenKind::OpLess
            } case clang::OO_Greater {
                *k0 = TokenKind::OpGreater
            } case clang::OO_PlusEqual {
                *k0 = TokenKind::OpPlusEqual
            } case clang::OO_MinusEqual {
                *k0 = TokenKind::OpMinusEqual
            } case clang::OO_StarEqual {
                *k0 = TokenKind::OpStarEqual
            } case clang::OO_SlashEqual {
                *k0 = TokenKind::OpSlashEqual
            } case clang::OO_PercentEqual {
                *k0 = TokenKind::OpPercentEqual
            } case clang::OO_CaretEqual {
                *k0 = TokenKind::OpCaretEqual
            } case clang::OO_AmpEqual {
                *k0 = TokenKind::OpAmpEqual
            } case clang::OO_PipeEqual {
                *k0 = TokenKind::OpPipeEqual
            } case clang::OO_LessLess {
                *k0 = TokenKind::OpLessLess
            } case clang::OO_GreaterGreater {
                *k0 = TokenKind::OpGreaterGreater
            } case clang::OO_LessLessEqual {
                *k0 = TokenKind::OpLessLessEqual
            } case clang::OO_GreaterGreaterEqual {
                *k0 = TokenKind::OpGreaterGreaterEqual
            } case clang::OO_EqualEqual {
                *k0 = TokenKind::OpEqualEqual
            } case clang::OO_ExclaimEqual {
                *k0 = TokenKind::OpExclaimEqual
            } case clang::OO_LessEqual {
                *k0 = TokenKind::OpLessEqual
            } case clang::OO_GreaterEqual {
                *k0 = TokenKind::OpGreaterEqual
            } case clang::OO_Spaceship {
                *k0 = TokenKind::OpLessEqualGreater
            } case clang::OO_AmpAmp {
                *k0 = TokenKind::OpAmpAmp
            } case clang::OO_PipePipe {
                *k0 = TokenKind::OpPipePipe
            } case clang::OO_PlusPlus {
                *k0 = TokenKind::OpPlusPlus
            } case clang::OO_MinusMinus {
                *k0 = TokenKind::OpMinusMinus
            } case clang::OO_Comma {
                *k0 = TokenKind::OpComma
            } case clang::OO_Arrow {
                *k0 = TokenKind::OpArrow
            } case clang::OO_ArrowStar {
                *k0 = TokenKind::OpArrowStar
            } case clang::OO_Call {
                *k0 = TokenKind::OpLParen
                *k1 = TokenKind::OpRParen
            } case clang::OO_Subscript {
                *k0 = TokenKind::OpLSquare
                *k1 = TokenKind::OpRSquare
            } default { // new/delete family, co_await, conditional.
                return false
            }
        }

        return true
    }

    /// A decl of a header an earlier set indexed (frozen) that this set
    /// still imports: a record definition that set never imported, and the
    /// members of one. A header with no include guard declares what each
    /// includer asks for (musl's <bits/alltypes.h>, one `__NEED_*` slice per
    /// include), so the earlier set may have seen `struct timespec` only
    /// declared while this set's parse holds its definition. Index mode only.
    fn completes(self, d: unsafe *clang::Decl) -> bool {
        // walk_declare enters only a record it imports
        if llvm::isa<clang::RecordDecl>(d->getDeclContext()) {
            return true
        }

        var unsafe *rd = llvm::dyn_cast<clang::RecordDecl>(d)
        if rd == &null
            || !rd->isThisDeclarationADefinition()
            || llvm::isa<clang::ClassTemplateSpecializationDecl>(d) {
            return false
        }

        var usr = TypeImport::usr_of(rd->getCanonicalDecl())
        if usr.empty() {
            return false
        }

        var *kd? = self._find((usr).str())
        return kd == &null || DeclImport::_undefined_record(kd)
    }

    /// `kd` is an imported record no set has defined yet: its member table
    /// is still the defining set's to fill.
    priv static fn _undefined_record(kd: *Decl?) -> bool {
        var *lay? = decl_layout(kd)
        return lay != &null && !lay->known
    }

    /// No set before this one read `d` in its header `t`, which the call
    /// records. Keyed by place and name: a header's text is fixed, and what
    /// a macro names there is not. Index mode only.
    fn first_read(self, t: *HeaderTarget, d: unsafe *clang::Decl) -> bool {
        var at = self.csm->getDecomposedExpansionLoc(d->getLocation()).second as u64
        var        h:  u64 = 0
        var unsafe *nd     = llvm::dyn_cast<clang::NamedDecl>(d)
        if nd != &null && nd->getIdentifier() != &null {
            h = llvm::xxh3_64bits(nd->getName()) & 0xFFFFFFFF
        }

        var r = t->read_by.try_emplace(at << 32 | h, self._set->id)
        return r.second || r.first->second == self._set->id
    }

    /// `kd`, just declared for a `late` `d`, is an entity an earlier set
    /// defined through another header: the name is all this header adds. An
    /// enum is walked again for its enumerators' names. `before` is
    /// n_declared ahead of the declare.
    fn only_named(self, d: unsafe *clang::Decl, kd: *Decl?, before: usize) -> bool {
        if !self.late || self.n_declared != before || llvm::isa<clang::EnumDecl>(d) {
            return false
        }

        // a template's layout is never known; a frozen member table says it is defined
        var *dc? = NameLookup::context_of(kd)
        return !DeclImport::_undefined_record(kd)
            || (dc != &null && dc->dc_symbols != &null && unwrap!(dc->dc_symbols)->is_frozen())
    }

    /// # pass 2: define

    /// Fill the slots. walk_declare queues only what this set defines.
    fn define(self, d: unsafe *clang::Decl, kd: *Decl?, ti: *TypeImport) {
        if d == &null || kd == &null {
            return
        }

        var *t? = self.target_of(d)
        if t == &null {
            return
        }

        self.n_defined += 1

        // Which Kairo decl owns each template depth in scope here: without
        // it every `T` in a template's signature imports as opaque.
        ti->tpl_owners.clear()
        self._template_owners(d, &ti->tpl_owners)

        match d->getKind() {
            case clang::Decl::CXXRecord {
                self._define_record(
                    t,
                    llvm::cast<clang::CXXRecordDecl>(d),
                    kd,
                    ti,
                )
            } case clang::Decl::Record {
                self._define_record_c(
                    t,
                    llvm::cast<clang::RecordDecl>(d),
                    kd,
                    ti,
                )
            } case clang::Decl::ClassTemplate {
                self._define_class_template(
                    t,
                    llvm::cast<clang::ClassTemplateDecl>(d),
                    kd,
                    ti,
                )
            } case clang::Decl::ClassTemplateSpecialization {
                self._define_spec(
                    t,
                    llvm::cast<clang::ClassTemplateSpecializationDecl>(d),
                    kd,
                    ti,
                    false,
                )
            } case clang::Decl::ClassTemplatePartialSpecialization {
                self._define_spec(
                    t,
                    llvm::cast<clang::ClassTemplateSpecializationDecl>(d),
                    kd,
                    ti,
                    true,
                )
            } case clang::Decl::Enum {
                self._define_enum(t, llvm::cast<clang::EnumDecl>(d), kd, ti)
            } case clang::Decl::Function,
                   clang::Decl::CXXMethod,
                   clang::Decl::CXXConstructor,
                   clang::Decl::CXXDestructor,
                   clang::Decl::CXXConversion {
                self._define_function(
                    t,
                    llvm::cast<clang::FunctionDecl>(d),
                    kd,
                    ti,
                    &null,
                )
            } case clang::Decl::FunctionTemplate {
                var unsafe *ft = llvm::cast<clang::FunctionTemplateDecl>(d)
                self._define_function(
                    t,
                    ft->getTemplatedDecl(),
                    kd,
                    ti,
                    ft->getTemplateParameters(),
                )
            } case clang::Decl::Typedef, clang::Decl::TypeAlias {
                var unsafe *tdn  = llvm::cast<clang::TypedefNameDecl>(d)
                var        under = tdn->getUnderlyingType()
                // the alignment of `__m128i_u` is on the typedef, not its underlying type
                var *ua? = ti->under_aligned_vector(
                    under,
                    tdn->getMaxAlignment() as u64,
                )

                if ua == &null {
                    ua = ti->_import(under)
                }

                cast<Declarations::TypeAliasDecl>(kd)->aliased = ua

                cast<Declarations::TypeAliasDecl>(
                    kd,
                )->cxx_target = under.getCanonicalType().getAsOpaquePtr()
            } case clang::Decl::TypeAliasTemplate {
                var unsafe *at_ = llvm::cast<clang::TypeAliasTemplateDecl>(d)
                var        *td  = cast<Declarations::TypeAliasDecl>(kd)
                self._generic_params(
                    t,
                    td,
                    at_->getTemplateParameters(),
                    ti,
                    &td->generic_params,
                )

                td->aliased = ti->_import(
                    at_->getTemplatedDecl()->getUnderlyingType(),
                )
            } case clang::Decl::Var {
                var unsafe *v  = llvm::cast<clang::VarDecl>(d)
                var        *kv = cast<Declarations::VariableDecl>(kd)
                kv->type_     = ti->_import(v->getType())
                kv->is_thread = v->getTLSKind() != clang::VarDecl::TLS_None
                kv->cxx_noexcept_value = TypeImport::is_noexcept_fn(
                    v->getType(),
                )

                if kv->is_thread {
                    var unsafe *def = v->getInitializingDeclaration()
                    if def != &null
                        && def->getEvaluatedStmt() != &null
                        && !def->hasConstantInitialization() {
                        kv->ffi_first_use = true
                    }
                }

                self._define_constexpr_var(v, kv)
            } case clang::Decl::Field {
                var unsafe *f  = llvm::cast<clang::FieldDecl>(d)
                var        *kf = cast<Declarations::FieldDecl>(kd)
                kf->type_      = ti->_import(f->getType())
                kf->is_mutable = f->isMutable()
                kf->cxx_noexcept_value = TypeImport::is_noexcept_fn(
                    f->getType(),
                )

                self._alias_field(t, f, kf, ti)
            } case clang::Decl::EnumConstant { // value: EmitIR spells the enumerator by name.

            } case clang::Decl::Concept { // constraint-only bound; no surface to import.

            }
            default { }
        }
    }

    /// The header's spellings EmitIR needs where Kairo's spelling of the
    /// field's type names another C type (FieldDecl::cxx_alias_spellings).
    priv fn _alias_field(self,
                         t:  *HeaderTarget,
                         f:  unsafe *clang::FieldDecl,
                         kf: *Declarations::FieldDecl,
                         ti: *TypeImport) {
        var ft               = f->getType()
        var any              = ti->is_int_alias(ft) || ti->is_alias_indirect(ft)
        var spells: [string]
        if any {
            spells.push(ti->spelling(ft))
        } else {
            spells.push("")
        }

        var unsafe *pt = ft->getAs<clang::PointerType>()
        if pt != &null {
            var unsafe *fpt = pt->getPointeeType()->getAs<clang::FunctionProtoType>()
            if fpt != &null {
                for var i: u32 = 0; i < fpt->getNumParams(); ++i {
                    var q = fpt->getParamType(i)
                    if ti->is_alias_indirect(q) {
                        spells.push(ti->spelling(q))
                        any = true
                    } else {
                        spells.push("")
                    }
                }
            }
        }

        if any {
            kf->cxx_alias_spellings.from_vec_owned(
                &spells,
                &t->ctx->ast_alloc,
                t->ctx->ast_cleanups(),
            )
        }
    }

    /// A `constexpr` variable is a compile-time value to an eval context,
    /// as a `constexpr` function is: C++ computes it there. An integer or
    /// enumeration one also keeps the value clang computed, for ConstEval,
    /// which folds the number itself (an array length, a generic value
    /// argument) after the clang decl is gone. A variable that is not
    /// `constexpr` (`const int` included) stays a run-time value. `define`
    /// runs once per clang redeclaration, so both marks only ever turn on.
    priv fn _define_constexpr_var(self,
                                  v:  unsafe *clang::VarDecl,
                                  kv: *Declarations::VariableDecl) {
        var unsafe *def = v->getInitializingDeclaration()
        if !v->isConstexpr() && (def == &null || !def->isConstexpr()) {
            return
        }

        kv->ffi_constexpr = true
        if def == &null || def->isTemplated() || kv->ffi_value.ok {
            return
        }

        var unsafe *init = def->getInit()
        if init == &null || init->isValueDependent() || init->isTypeDependent() {
            return
        }

        var unsafe *ap = def->evaluateValue()
        if ap != &null && ap->isInt() {
            kv->ffi_value = TypeImport::int_const(ap->getInt())
        }
    }

    /// The constant an imported parameter's default folds to, for a call
    /// that names a later parameter: C++ omits only trailing arguments, so
    /// that slot gets the value itself (ParamDecl::cxx_default). Folded by
    /// clang's evaluator, as _define_constexpr_var's value is. A default
    /// that is dependent, has an effect, or is no integer, enumerator, bool,
    /// `float` / `double` or null pointer stays unfolded, and so does one that
    /// asks for the call's place, which clang folds to its own. A class template
    /// instance's default is the pattern's, uninstantiated: its value holds
    /// for every instance only when it already has this parameter's type.
    priv fn _fold_default(self, p: unsafe *clang::ParmVarDecl, kp: *Declarations::ParamDecl) {
        if !p->hasDefaultArg() || p->hasUnparsedDefaultArg() {
            return
        }

        var dr = p->getDefaultArgRange()
        kp->cxx_default.at = self._set->token_range(
            self.csm,
            self.ksm,
            unsafe &self.cctx->getLangOpts(),
            dr.getBegin(),
            dr.getEnd(),
        )

        var        pt   = p->getType()
        var        inst = p->hasUninstantiatedDefaultArg()
        var unsafe *e   = p->getInit()
        if inst {
            e = p->getUninstantiatedDefaultArg()
        } else {
            e = p->getDefaultArg()
        }

        kp->cxx_default.asks_place = kairo::asks_place(e)
        if e == &null
            || kp->cxx_default.asks_place
            || e->isValueDependent()
            || e->isTypeDependent()
            || e->containsErrors() {
            return
        }

        kp->cxx_default.runs = !e->isEvaluatable(*self.cctx) && e->HasSideEffects(*self.cctx, true)
        if pt->isReferenceType() || pt->isDependentType() {
            return
        }

        if inst && !self.cctx->hasSameUnqualifiedType(e->getType(), pt) {
            return
        }

        var er = clang::Expr::EvalResult()
        if !e->EvaluateAsRValue(&er, *self.cctx, true) || er.HasSideEffects {
            return
        }

        var *d = &kp->cxx_default
        if pt->isBooleanType() && er.Val.isInt() {
            d->int_v = TypeImport::int_const(er.Val.getInt())
            d->kind  = Declarations::CxxDefaultKind::Bool
        } else if pt->isIntegralOrEnumerationType() && er.Val.isInt() {
            // negative values are passed as their 64-bit two's complement
            // cast to the parameter's type: no wider type takes that form
            var c = TypeImport::int_const(er.Val.getInt())
            if c.ok && (!c.neg || self.cctx->getTypeSize(pt) <= 64) {
                d->int_v = c
                d->kind  = Declarations::CxxDefaultKind::Int
            }
        } else if pt->isRealFloatingType() && er.Val.isFloat() {
            // 32 and 64 bits are IEEE single and double on every target;
            // anything else (long double, half) has no exact f64 form here
            var bits = self.cctx->getTypeSize(pt)
            var v    = 0.0
            if bits == 64 {
                v = er.Val.getFloat().convertToDouble()
            } else if bits == 32 {
                v = er.Val.getFloat().convertToFloat()
            } else {
                return
            }

            // NaN and infinities have no literal
            if v == v && v - v == 0.0 {
                d->float_v = v
                d->kind    = Declarations::CxxDefaultKind::Float
            }
        } else if pt->isPointerType() && er.Val.isLValue() && er.Val.isNullPointer() {
            d->kind = Declarations::CxxDefaultKind::Null
        }
    }

    /// Every Kairo decl owning a template parameter list that encloses `d`
    /// (`d`'s own included), outermost first: index = clang depth. A method
    /// of a class template sees the class at depth 0; a member template of
    /// it adds itself at depth 1.
    priv fn _template_owners(self, d: unsafe *clang::Decl, @inout out: [*Decl]) {
        var        inner_first: [*Decl]
        var unsafe *cur                 = d
        while cur != &null {
            var *kd? = self._tpl_owner(cur)
            if kd != &null {
                inner_first.push(kd)
            }

            var unsafe *dc = cur->getDeclContext()
            if dc == &null || dc->isTranslationUnit() {
                break
            }

            cur = clang::Decl::castFromDeclContext(dc)
        }

        var n = inner_first.size()
        for var i: usize = 0; i < n; ++i {
            out.push(inner_first[n - 1 - i])
        }
    }

    /// The Kairo decl for `c` when `c` owns a template parameter list: a
    /// template (registered under its templated decl's USR too), a record or
    /// function a template describes, or a partial specialization.
    priv fn _tpl_owner(self, c: unsafe *clang::Decl) -> *Decl? {
        var unsafe *td = llvm::dyn_cast<clang::TemplateDecl>(c)
        if td != &null {
            var unsafe *inner = td->getTemplatedDecl() // null for a concept.
            if inner == &null {
                return &null
            }

            return self._find(
                (TypeImport::usr_of(inner->getCanonicalDecl())).str(),
            )
        }

        if llvm::isa<clang::ClassTemplatePartialSpecializationDecl>(c) {
            return self._find((TypeImport::usr_of(c->getCanonicalDecl())).str())
        }

        var unsafe *rd = llvm::dyn_cast<clang::CXXRecordDecl>(c)
        if rd != &null && rd->getDescribedClassTemplate() != &null {
            return self._find(
                (TypeImport::usr_of(rd->getCanonicalDecl())).str(),
            )
        }

        var unsafe *fd = llvm::dyn_cast<clang::FunctionDecl>(c)
        if fd != &null && fd->getDescribedFunctionTemplate() != &null {
            return self._find(
                (TypeImport::usr_of(fd->getCanonicalDecl())).str(),
            )
        }

        return &null
    }

    /// ## records

    /// Fill mode's record step: fields, methods, bases and layout of the
    /// completed specialization onto the shell. Runs after its members were
    /// declared and defined: the order HeaderIndex gives a header's records.
    fn define_instance(self,
                       spec:  unsafe *clang::ClassTemplateSpecializationDecl,
                       shell: *Decl?,
                       ti:    *TypeImport) {
        if !self.in_fill() || spec == &null || shell == &null {
            return
        }

        ti->tpl_owners.clear() // concrete: no parameter list encloses a specialization.
        self._define_record(unwrap!(self._fill_target), spec, shell, ti)
    }

    priv fn _define_record_c(self,
                             t:  *HeaderTarget,
                             rd: unsafe *clang::RecordDecl,
                             kd: *Decl,
                             ti: *TypeImport) {
        var unsafe *def = rd->getDefinition()
        if def == &null {
            return
        }

        var fields:  [*Declarations::FieldDecl]
        var unnamed: [u32]
        self._collect_fields(t, def, &fields, &unnamed, ti)
        if isa<Declarations::StructDecl>(kd) {
            cast<Declarations::StructDecl>(kd)->fields.from_vec(
                const &fields,
                t->ctx,
            )
        } else if isa<Declarations::UnionDecl>(kd) {
            cast<Declarations::UnionDecl>(kd)->fields.from_vec(
                const &fields,
                t->ctx,
            )
        } else if isa<Declarations::ClassDecl>(kd) {
            cast<Declarations::ClassDecl>(kd)->fields.from_vec(
                const &fields,
                t->ctx,
            )
        }

        self._layout(def, kd)
    }

    priv fn _define_record(self,
                           t:  *HeaderTarget,
                           rd: unsafe *clang::CXXRecordDecl,
                           kd: *Decl,
                           ti: *TypeImport) {
        var unsafe *def = rd->getDefinition()
        if def == &null {
            return
        }

        var fields:  [*Declarations::FieldDecl]
        var methods: [*Declarations::FunctionDecl]
        var unnamed: [u32]
        self._collect_fields(t, def, &fields, &unnamed, ti)
        for m in def->methods() {
            if m->isImplicit() && !m->isUserProvided() {
                continue
            }

            var *km? = self._find(
                (TypeImport::usr_of(m->getCanonicalDecl())).str(),
            )

            if km == &null {
                continue
            }

            methods.push(cast<Declarations::FunctionDecl>(km))
        }

        var bases: [Declarations::InheritEdge]
        for b in def->bases() {
            var e = Declarations::InheritEdge{}
            e.base       = unwrap!(ti->_import(b.getType()))
            e.is_virtual = b.isVirtual()
            e.visibility = (self._vis_of_access(b.getAccessSpecifier()) as u8)
            e.range      = self.range_of(def)
            bases.push(e)
        }

        if isa<Declarations::ClassDecl>(kd) {
            var *c = cast<Declarations::ClassDecl>(kd)
            c->fields.from_vec(const &fields, t->ctx)
            c->methods.from_vec(const &methods, t->ctx)
            c->derives_list.from_vec(const &bases, t->ctx)
            c->ffi_is_final = def->hasAttr<clang::FinalAttr>()
            // `using B::g;`: g's lookup in this class continues into B
            // (MemberLookup hides a base's name otherwise, as C++ does).
            var usings: [string]
            for ud in def->decls() {
                var unsafe *u = llvm::dyn_cast<clang::UsingDecl>(ud)
                if u == &null {
                    continue
                }

                // An operator is keyed by its token kinds, not a spelling
                // (DeclName::op_name), so MemberLookup cannot ask for one
                // operator: any `using B::operator@;` keeps every operator
                // merged ("operator" marks it; no identifier spells so).
                if u->getDeclName().getNameKind() == clang::DeclarationName::CXXOperatorName {
                    usings.push("operator")
                    continue
                }

                if !u->getDeclName().isIdentifier() {
                    continue
                }

                usings.push(
                    string(
                        unsafe ((u->getNameAsString().c_str() as unsafe *const u8) as *const u8),
                    ),
                )
            }

            c->ffi_usings.from_vec_owned(
                &usings,
                &t->ctx->ast_alloc,
                t->ctx->ast_cleanups(),
            )
        } else if isa<Declarations::StructDecl>(kd) {
            var *s = cast<Declarations::StructDecl>(kd)
            s->fields.from_vec(const &fields, t->ctx)
            s->methods.from_vec(const &methods, t->ctx)
        } else if isa<Declarations::UnionDecl>(kd) {
            var *u = cast<Declarations::UnionDecl>(kd)
            u->fields.from_vec(const &fields, t->ctx)
            u->methods.from_vec(const &methods, t->ctx)
        }

        self._layout(def, kd)
    }

    /// The fields of `def`, which lies in the unnamed records `unnamed`
    /// (FieldDecl::cxx_unnamed), added to `out` in the order of the header.
    priv fn _collect_fields(self,
                            t:              *HeaderTarget,
                            def:            unsafe *clang::RecordDecl,
                            @inout out:     [*Declarations::FieldDecl],
                            @inout unnamed: [u32],
                            ti:             *TypeImport) {
        for f in def->fields() {
            if f->isAnonymousStructOrUnion() {
                // Its members were declared into THIS record's scope
                // (scope_for sees through the transparent context).
                var unsafe *inner = f->getType()->getAsRecordDecl()
                if inner != &null {
                    unnamed.push(
                        (out.size() as u32) * 2 + (if (inner->isUnion()) => (1 as u32) else => 0),
                    )

                    self._collect_fields(t, inner, &out, &unnamed, ti)
                    unnamed.pop()
                }

                continue
            }

            var *kf? = self._find(
                (TypeImport::usr_of(f->getCanonicalDecl())).str(),
            )

            if kf == &null {
                continue
            }

            var *field = cast<Declarations::FieldDecl>(kf)
            field->cxx_unnamed.from_vec(const &unnamed, t->ctx)
            out.push(field)
        }
    }

    priv fn _vis_of_access(self, a: clang::AccessSpecifier) -> VisibilityKind {
        if a == clang::AS_private {
            return VisibilityKind::Private
        }

        if a == clang::AS_protected {
            return VisibilityKind::Protected
        }

        return VisibilityKind::Public
    }

    /// clang's layout onto the mixin. Only for a complete, non-dependent
    /// definition; a template pattern has no layout and `known` stays false.
    priv fn _layout(self, def: unsafe *clang::RecordDecl, kd: *Decl) {
        // Reached with the record's definition only: a template pattern's
        // too, which has no layout below.
        if !def->isInvalidDecl() && def->isCompleteDefinition() {
            if isa<Declarations::ClassDecl>(kd) {
                cast<Declarations::ClassDecl>(kd)->ffi_defined = true
            } else if isa<Declarations::StructDecl>(kd) {
                cast<Declarations::StructDecl>(kd)->ffi_defined = true
            } else if isa<Declarations::UnionDecl>(kd) {
                cast<Declarations::UnionDecl>(kd)->ffi_defined = true
            }
        }

        if def->isDependentType() || def->isInvalidDecl() {
            return
        }

        if !def->isCompleteDefinition() {
            return
        }

        var lay = ForeignLayout()
        var *rl = &self.cctx->getASTRecordLayout(def)
        lay.known       = true
        lay.size_bytes  = (rl->getSize().getQuantity() as u64)
        lay.align_bytes = (rl->getAlignment().getQuantity() as u64)
        var unsafe *cxx_v = llvm::dyn_cast<clang::CXXRecordDecl>(def)
        if cxx_v != &null {
            lay.has_vfptr            = rl->hasOwnVFPtr()
            lay.polymorphic          = cxx_v->isPolymorphic()
            lay.abstract_            = cxx_v->isAbstract()
            lay.trivially_copyable   = cxx_v->isTriviallyCopyable()
            lay.plain_transfer       = self._plain_transfer(cxx_v)
            lay.trivial_dtor         = cxx_v->hasTrivialDestructor()
            lay.trivial_default_ctor = cxx_v->hasTrivialDefaultConstructor()
            lay.no_default_ctor      = self._no_default_ctor(cxx_v)
            lay.empty_list_init      = self._empty_list_init(cxx_v)
            lay.no_assign            = self._no_assign(cxx_v, false)
            lay.no_public_assign     = self._no_assign(cxx_v, true)
            lay.no_copy              = self._no_transfer(cxx_v, false, false)
            lay.hidden_copy          = self._no_transfer(cxx_v, false, true)
            lay.no_move              = self._no_transfer(cxx_v, true, false)
            lay.hidden_move          = self._no_transfer(cxx_v, true, true)
            lay.no_dtor              = self._no_dtor(cxx_v, false)
            lay.hidden_dtor          = self._no_dtor(cxx_v, true)
            // The Itanium rule on every target: the Microsoft ABI's own
            // (canPassInRegisters there) refuses a move-only record and
            // admits a small one with a destructor.
            lay.trivial_for_calls = cxx_v->canPassInRegisters()
            if self.cctx->getTargetInfo().getCXXABI().isMicrosoft() {
                lay.trivial_for_calls = !(cxx_v->hasNonTrivialCopyConstructorForCall()
                    || cxx_v->hasNonTrivialMoveConstructorForCall()
                    || cxx_v->hasNonTrivialDestructorForCall())
            }

            lay.trivial_for_calls = lay.trivial_for_calls || cxx_v->hasAttr<clang::TrivialABIAttr>()
        } else {
            lay.trivially_copyable   = true
            lay.plain_transfer       = true
            lay.trivial_dtor         = true
            lay.trivial_default_ctor = true
            lay.trivial_for_calls    = true
            lay.empty_list_init      = true
        }

        var *dst? = decl_layout(kd)
        if dst != &null {
            *dst = lay
        }
    }

    /// ForeignLayout::no_default_ctor: clang's own lookup for `T t;`, so a
    /// constructor template that takes no arguments counts, and an implicit
    /// default constructor is declared here, deleted when a base or field
    /// can't be built. No viable one, an ambiguous pick, a deleted or a
    /// non-public one: no default, aggregates included (a const or
    /// reference member, a member with no default), so Kairo reports every
    /// such field and local itself. No Sema on the set: unknown, false.
    priv fn _no_default_ctor(self, rd: unsafe *clang::CXXRecordDecl) -> bool {
        var unsafe *hs = self._set
        if hs == &null || hs->sema() == &null {
            return false
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        return self._unusable_member(
            hs->sema()->LookupDefaultConstructor(rd),
            true,
        )
    }

    /// ForeignLayout::no_assign (`public_only` false: a derived class's
    /// `op =` may call a protected one) or no_public_assign: neither
    /// `a = b` from a const lvalue nor `a = T()` finds an assignment
    /// operator Kairo may call. clang's own lookups, so the implicit ones
    /// are declared here and come back deleted when a member can't be
    /// assigned. A move-only record keeps its move assignment and is
    /// assignable. No Sema on the set: unknown, false.
    priv fn _no_assign(self, rd: unsafe *clang::CXXRecordDecl, public_only: bool) -> bool {
        var unsafe *hs = self._set
        if hs == &null || hs->sema() == &null {
            return false
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *ca = hs->sema()->LookupCopyingAssignment(
            rd,
            (clang::Qualifiers::Const as u64) as u32,
            false,
            0,
        )

        var unsafe *ma = hs->sema()->LookupMovingAssignment(rd, 0, false, 0)
        return self._unusable_member(ca, public_only) && self._unusable_member(ma, public_only)
    }

    /// ForeignLayout::no_copy / no_move: the constructor clang's lookup
    /// picks to copy a const lvalue, or with `moving` to move an rvalue (a
    /// copy when no move is declared), is missing, deleted or private. With
    /// `hidden`, hidden_copy / hidden_move instead (_hidden_member). No Sema
    /// on the set: unknown, false.
    priv fn _no_transfer(self,
                         rd:     unsafe *clang::CXXRecordDecl,
                         moving: bool,
                         hidden: bool) -> bool {
        var unsafe *hs = self._set
        if hs == &null || hs->sema() == &null {
            return false
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *m = if (moving) => hs->sema()->LookupMovingConstructor(
                            rd,
                            0,
                        )
                        else => hs->sema()->LookupCopyingConstructor(
                            rd,
                            (clang::Qualifiers::Const as u64) as u32,
                        )

        return if (hidden) => self._hidden_member(m) else => self._unusable_member(m, false)
    }

    /// ForeignLayout::plain_transfer. Only a member template, the class's own
    /// or one a using-declaration names, can take the place of a trivial
    /// member, so a class with neither is not asked about. Quiet, as
    /// _empty_list_init is: a lookup may instantiate a member template.
    priv fn _plain_transfer(self, rd: unsafe *clang::CXXRecordDecl) -> bool {
        var unsafe *hs = self._set
        if hs == &null || hs->sema() == &null {
            return false
        }

        var slock = kairo::std::LockGuard(*hs->sema_lock())
        if !rd->isTriviallyCopyable() {
            return false
        }

        var open = false
        for m in rd->decls() {
            open = open
                || llvm::isa<clang::FunctionTemplateDecl>(m)
                || llvm::isa<clang::UsingDecl>(m)
        }

        if !open {
            return true
        }

        var unsafe *cs    = hs->sema()
        var        *diags = &cs->getDiagnostics()
        var        was    = diags->getSuppressAllDiagnostics()
        diags->setSuppressAllDiagnostics(true)
        var trap  = clang::DiagnosticErrorTrap(&*diags)
        var konst = (clang::Qualifiers::Const as u64) as u32
        var ok = self._plain_member(cs->LookupCopyingConstructor(rd, 0))
            && self._plain_member(cs->LookupCopyingConstructor(rd, konst))
            && self._plain_member(cs->LookupMovingConstructor(rd, 0))
            && self._plain_member(cs->LookupCopyingAssignment(rd, 0, false, 0))
            && self._plain_member(
                cs->LookupCopyingAssignment(rd, konst, false, 0),
            )
            && self._plain_member(cs->LookupMovingAssignment(rd, 0, false, 0))
        diags->setSuppressAllDiagnostics(was)
        return ok && !trap.hasErrorOccurred()
    }

    /// The special member clang's lookup picked runs no code, or is deleted
    /// and so runs nowhere. `T b = a` passes an explicit constructor over,
    /// which the lookup does not.
    priv fn _plain_member(self, m: unsafe *clang::CXXMethodDecl) -> bool {
        if m == &null {
            return false
        }

        var unsafe *c = llvm::dyn_cast<clang::CXXConstructorDecl>(m)
        return (m->isDeleted() || m->isTrivial()) && (c == &null || !c->isExplicit())
    }

    /// ForeignLayout::no_dtor, or with `hidden` hidden_dtor. clang's own
    /// lookup, so an implicit destructor is declared here and comes back
    /// deleted when a member or base can't be destroyed. No Sema on the
    /// set: unknown, false.
    priv fn _no_dtor(self, rd: unsafe *clang::CXXRecordDecl, hidden: bool) -> bool {
        var unsafe *hs = self._set
        if hs == &null || hs->sema() == &null {
            return false
        }

        var        slock = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *m    = hs->sema()->LookupDestructor(rd)
        return if (hidden) => self._hidden_member(m) else => self._unusable_member(m, false)
    }

    /// A special member clang's lookup returned exists and is not deleted
    /// but is private or protected. A deleted one is not hidden: why it is
    /// deleted (a part that can't be copied) is the reason that holds.
    priv fn _hidden_member(self, m: unsafe *clang::CXXMethodDecl) -> bool {
        return m != &null && !m->isDeleted() && m->getAccess() != clang::AS_public
    }

    /// A special member clang's lookup returned is missing (no viable or an
    /// ambiguous pick), deleted, private, or with `public_only` protected.
    priv fn _unusable_member(self, m: unsafe *clang::CXXMethodDecl, public_only: bool) -> bool {
        if m == &null || m->isDeleted() {
            return true
        }

        var acc = m->getAccess()
        return acc == clang::AS_private || (public_only && acc != clang::AS_public)
    }

    /// ForeignLayout::empty_list_init: clang's own check of `T t = {};`.
    /// Quiet: the answer is whether a sequence exists, and a member
    /// template instantiated on the way must not report into the set. It
    /// reads no access (_braces_reach). No Sema on the set: unknown, false.
    priv fn _empty_list_init(self, rd: unsafe *clang::CXXRecordDecl) -> bool {
        var unsafe *hs = self._set
        if hs == &null || hs->sema() == &null {
            return false
        }

        var        slock  = kairo::std::LockGuard(*hs->sema_lock())
        var unsafe *cs    = hs->sema()
        var        *diags = &cs->getDiagnostics()
        var        was    = diags->getSuppressAllDiagnostics()
        diags->setSuppressAllDiagnostics(true)
        var trap = clang::DiagnosticErrorTrap(&*diags)
        var loc  = rd->getLocation()
        var il   = cs->ActOnInitList(loc, clang::MultiExprArg(), loc)
        var ent = clang::InitializedEntity::InitializeTemporary(
            clang::QualType::getFromOpaquePtr(
                (self.cctx->getCanonicalTagType(rd)).getAsOpaquePtr(),
            ),
        )

        var ok = cs->CanPerformCopyInitialization(ent, il)
        diags->setSuppressAllDiagnostics(was)
        return ok && !trap.hasErrorOccurred() && self._braces_reach(rd)
    }

    /// Every default constructor `T t = {};` calls is public. An aggregate
    /// whose own is deleted still builds from `{}`: each base, and each field
    /// with no initializer (of a union, the first field), is built so.
    priv fn _braces_reach(self, rd: unsafe *clang::CXXRecordDecl) -> bool {
        if !self._no_default_ctor(rd) {
            return true
        }

        if !rd->isAggregate() {
            return false
        }

        for b in rd->bases() {
            var unsafe *br = b.getType()->getAsCXXRecordDecl()
            if br != &null && !self._braces_reach(br) {
                return false
            }
        }

        if rd->isUnion() && rd->hasInClassInitializer() {
            return true
        }

        for f in rd->fields() {
            var unsafe *fr = f->getType()->getBaseElementTypeUnsafe()->getAsCXXRecordDecl()
            if !f->hasInClassInitializer() && fr != &null && !self._braces_reach(fr) {
                return false
            }

            if rd->isUnion() {
                break
            }
        }

        return true
    }

    /// ## templates

    priv fn _define_class_template(self,
                                   t:  *HeaderTarget,
                                   ct: unsafe *clang::ClassTemplateDecl,
                                   kd: *Decl,
                                   ti: *TypeImport) {
        var unsafe *gps = decl_generic_params_slot(kd)
        if gps == &null {
            return
        }

        // The registry keys on the USR, so `kd` is defined from whichever
        // redeclaration came first. A forward declaration without the
        // defaults (`template <class V, class A> class StringMap;` in
        // TargetParser/Host.h) would leave `StringMap<u32>` short of an
        // argument; the most recent redeclaration is the one that carries
        // them (its parameters inherit the default from the primary).
        var unsafe *latest = ct->getMostRecentDecl()
        var unsafe *tpl = if (latest != &null) => (latest->getTemplateParameters())
                          else => ct->getTemplateParameters()
        self._generic_params(t, kd, tpl, ti, &*gps)
        self._define_record(t, ct->getTemplatedDecl(), kd, ti)
    }

    /// Explicit (full) and partial specializations register against the
    /// primary exactly as T registers a Kairo `class <> Box<i32>`.
    priv fn _define_spec(self,
                         t:       *HeaderTarget,
                         sp:      unsafe *clang::ClassTemplateSpecializationDecl,
                         kd:      *Decl,
                         ti:      *TypeImport,
                         partial: bool) {
        var *prim? = self._find(
            (TypeImport::usr_of(
                sp->getSpecializedTemplate()->getCanonicalDecl(),
            )).str(),
        )

        if prim == &null {
            return
        }

        var *rep?         = NameLookup::representative(prim)
        var args: [*Type]
        var ok            = true
        var list          = sp->getTemplateArgs().asArray()
        for var i: usize = 0; i < list.size(); ++i {
            // A variadic primary's arguments arrive as one Pack: flattened,
            // as the registry keys an instance (`tuple<i32, f32>` is [i32,
            // f32]). libc++'s `template <> class tuple<>` (an EMPTY pack) must
            // register too: left out, it stays an ordinary record named `tuple`
            // beside the template, and every `cxx::std::tuple<A, B>` is R032E
            // "'tuple' is not generic".
            if list[i].getKind() == clang::TemplateArgument::Pack {
                var pk = list[i].pack_elements()
                for var j: usize = 0; j < pk.size(); ++j {
                    if pk[j].getKind() != clang::TemplateArgument::Type {
                        ok = false
                        break
                    }

                    args.push(unwrap!(ti->_import(pk[j].getAsType())))
                }

                if !ok {
                    break
                }

                continue
            }

            if list[i].getKind() != clang::TemplateArgument::Type {
                ok = false
                break
            }

            args.push(unwrap!(ti->_import(list[i].getAsType())))
        }

        if !ok { // non-type args: no registry shape.
            return
        }

        self._set_spec(
            kd,
            if (partial) => (Declarations::SpecKind::Partial)
            else => Declarations::SpecKind::Explicit,
            rep,
            &args,
            t->ctx,
        )

        if partial {
            var unsafe *ps = llvm::cast<clang::ClassTemplatePartialSpecializationDecl>(
                sp,
            )

            var unsafe *gps = decl_generic_params_slot(kd)
            if gps != &null {
                self._generic_params(
                    t,
                    kd,
                    ps->getTemplateParameters(),
                    ti,
                    &*gps,
                )
            }

            self.instances->register_partial(rep, kd)
        } else {
            self.instances->register_explicit(rep, unsafe &args, kd, t->fid)
        }

        self._define_record(t, sp, kd, ti)
    }

    priv fn _set_spec(self,
                      kd:          *Decl,
                      k:           Declarations::SpecKind,
                      prim:        *Decl?,
                      @inout args: [*Type],
                      ctx:         *ASTContext) {
        decl_set_spec_kind(kd, k)
        decl_set_instantiated_from(kd, prim)
        // spec_args has no slot accessor: the one per-kind write left.
        if isa<Declarations::ClassDecl>(kd) {
            cast<Declarations::ClassDecl>(kd)->spec_args.from_vec(
                const &args,
                ctx,
            )
        } else if isa<Declarations::StructDecl>(kd) {
            cast<Declarations::StructDecl>(kd)->spec_args.from_vec(
                const &args,
                ctx,
            )
        } else if isa<Declarations::UnionDecl>(kd) {
            cast<Declarations::UnionDecl>(kd)->spec_args.from_vec(
                const &args,
                ctx,
            )
        }
    }

    /// TemplateParameterList -> GenericParamDecls, owner stamped so
    /// `generic_param(owner, index)` in TypeImport and ChainBinding's
    /// `_param_of` agree (the same contract T's _push_frame keeps).
    priv fn _generic_params(self,
                            t:          *HeaderTarget,
                            owner:      *Decl,
                            tpl:        unsafe *const clang::TemplateParameterList,
                            ti:         *TypeImport,
                            @inout out: FrozenList<*Declarations::GenericParamDecl>) {
        var gps: [*Declarations::GenericParamDecl]
        for var i: u32 = 0; i < tpl->size(); ++i {
            var unsafe *p = tpl->getParam(i)
            var        nm = self._str(p->getName())
            if nm.size() == 0 {
                nm = LowerTargets::foreign_tparam(i)
            }

            var *gp = Declarations::GenericParamDecl::create(
                t->ctx,
                self.range_of(p),
                self.ident(t, nm, self.range_of(p)),
                i,
            )

            gp->owner      = NameLookup::representative(owner)
            gp->kind_bound = Declarations::GenericParamKindBound::Any // opaque: the Rust rule. A concept bound would go in requires.
            var unsafe *tt = llvm::dyn_cast<clang::TemplateTypeParmDecl>(p)
            if tt != &null {
                gp->is_pack         = tt->isParameterPack()
                gp->ffi_has_default = tt->hasDefaultArgument()
                if tt->hasDefaultArgument() {
                    gp->default_type = ti->_import(
                        tt->getDefaultArgument().getArgument().getAsType(),
                    )
                }
            }

            var unsafe *nt = llvm::dyn_cast<clang::NonTypeTemplateParmDecl>(p)
            if nt != &null {
                gp->is_const_param  = true
                gp->is_pack         = nt->isParameterPack()
                gp->value_type      = ti->_import(nt->getType())
                gp->ffi_has_default = nt->hasDefaultArgument()
                // `template <class T, unsigned N = 3>`: a default clang can
                // fold now is the value argument a Kairo `<.., 3>` would be,
                // so `Buf<i32>` keys as `Buf<i32, 3>` (GenericArgs fills it).
                // One computed from an earlier parameter (SmallVector's
                // `N = CalculateSmallVectorDefaultInlinedElements<T>::value`)
                // has no value until instantiation and stays required.
                if nt->hasDefaultArgument() {
                    var da = nt->getDefaultArgument().getArgument()
                    if da.getKind() == clang::TemplateArgument::Integral {
                        gp->default_type = ti->integral(da.getAsIntegral())
                    } else if da.getKind() == clang::TemplateArgument::Expression {
                        var unsafe *ex = da.getAsExpr()
                        if ex != &null && !ex->isValueDependent() && !ex->isTypeDependent() {
                            var er = clang::Expr::EvalResult()
                            if ex->EvaluateAsInt(&er, *self.cctx) {
                                gp->default_type = ti->integral(er.Val.getInt())
                            }
                        }
                    }
                }
            }

            var unsafe *tm = llvm::dyn_cast<clang::TemplateTemplateParmDecl>(p)
            if tm != &null {
                gp->ffi_has_default = tm->hasDefaultArgument()
            }

            // Template template params: recorded as an opaque type param.
            gp->impl_bounds.from_raw(&null, 0)
            gp->derives_bounds.from_raw(&null, 0)
            gps.push(gp)
        }

        out.from_vec(const &gps, t->ctx)
    }

    /// ## enums

    priv fn _define_enum(self,
                         t:  *HeaderTarget,
                         ed: unsafe *clang::EnumDecl,
                         kd: *Decl,
                         ti: *TypeImport) {
        var unsafe *def = ed->getDefinition()
        var        *ke  = cast<Declarations::EnumDecl>(kd)
        ke->ffi_scoped_enum = ed->isScoped()
        // define() runs once per CLANG redeclaration, and every one of them
        // maps to this one Kairo decl (the registry). Fill and mark it only
        // from the definition itself: libc++ forward-declares enums
        // (`enum class byte : unsigned char;`) and defines them later, and a
        // second mark_definition is the "two definitions in one chain" ICE.
        if def == &null || def != ed {
            return
        }

        // An enum another header set already defined: that set's definition
        // is the one Kairo keeps (a second one is _note_redefinition's
        // R001E), and marking it again is the same ICE.
        if ke->has_definition() {
            return
        }

        ke->mark_definition()
        ke->underlying = ti->_import(def->getIntegerType())
        if !def->getPromotionType().isNull() {
            ke->promoted = ti->_import(def->getPromotionType())
        }

        var vs: [*Declarations::EnumVariantDecl]
        for ec in def->enumerators() {
            var *kv? = self._find(
                (TypeImport::usr_of(ec->getCanonicalDecl())).str(),
            )

            if kv == &null {
                continue
            }

            vs.push(cast<Declarations::EnumVariantDecl>(kv))
        }

        ke->variants.from_vec(const &vs, t->ctx)
        ke->is_adt = false
    }

    /// ## functions

    priv fn _define_function(self,
                             t:   *HeaderTarget,
                             fd:  unsafe *clang::FunctionDecl,
                             kd:  *Decl,
                             ti:  *TypeImport,
                             tpl: unsafe *const clang::TemplateParameterList) {
        var *kf = cast<Declarations::FunctionDecl>(kd)
        if tpl != &null {
            self._generic_params(t, kd, tpl, ti, &kf->generic_params)
        }

        var params: [*Declarations::ParamDecl]
        var spells: [string]
        var idx:    u32                        = 0

        // Receiver. A non-static method gets Kairo's `self`, typed as the
        // record (what T's _synthesize_receiver would write). Statics have
        // no receiver and are found through `Type::m`.
        var unsafe *m      = llvm::dyn_cast<clang::CXXMethodDecl>(fd)
        var        is_ctor = llvm::isa<clang::CXXConstructorDecl>(fd)
        var        is_dtor = llvm::isa<clang::CXXDestructorDecl>(fd)
        if m != &null && !m->isStatic() {
            var at       = self.name_range_of(fd)
            var self_tok = self._tok(t, at, TokenKind::KwSelf, "self")
            var *sp = Declarations::ParamDecl::create_self(t->ctx, at, self_tok)

            sp->type_    = ti->_import(m->getThisType()->getPointeeType())
            sp->is_const = m->isConst()
            sp->index    = 0
            params.push(sp)
            idx = 1
            kf->ffi_ref_qualifier =      if (m->getRefQualifier() == clang::RQ_LValue) => (1)
                                    else if (m->getRefQualifier() == clang::RQ_RValue) => (2)
                                    else => 0
            kf->ffi_virtual      = m->isVirtual()
            kf->ffi_pure_virtual = m->isPureVirtual()
            if m->isVirtual() {
                kf->abi = Declarations::AbiKind::Virtual
            }

            if m->size_overridden_methods() > 0 {
                kf->abi = Declarations::AbiKind::Override
            }
        } else if m != &null {
            kf->ffi_static_member = true
            kf->abi               = Declarations::AbiKind::Static
        }

        for p in fd->parameters() {
            var pat     = self.range_of(p)
            var pnm     = self._str(p->getName())
            var unnamed = pnm.size() == 0
            if unnamed {
                pnm = LowerTargets::foreign_param(idx as usize)
            }

            // `Args&&... args`: the parameter's type is a PackExpansionType,
            // which has no Kairo shape and imports opaque, so no argument
            // converts to it and every emplace_back would be SC063E. A Kairo pack
            // parameter is its ELEMENT's type marked is_pack; the element of
            // a C++ pack is the expansion's pattern (`Args&&`), one per
            // argument (OverloadResolution::_rank_arg).
            var ptype   = p->getType()
            var is_pack = false
            if p->isParameterPack() {
                var unsafe *pe = ptype->getAs<clang::PackExpansionType>()
                if pe != &null {
                    ptype   = pe->getPattern()
                    is_pack = true
                }
            }

            var *kp = Declarations::ParamDecl::create(
                t->ctx,
                pat,
                self.ident(t, pnm, pat),
                ti->_import(ptype),
                idx,
                unnamed,
            )

            kp->is_pack     = is_pack
            kp->has_default = p->hasDefaultArg() // read by OverloadResolution.
            self._fold_default(p, kp)
            kp->cxx_int_alias   = ti->is_int_alias(p->getType())
            kp->cxx_float_alias = ti->is_float_alias(p->getType())
            kp->cxx_alias_ptr   = ti->is_alias_indirect(p->getType())
            kp->cxx_noexcept_fn = TypeImport::is_noexcept_fn(ptype)
            spells.push(ti->param_spelling(p->getType()))
            params.push(kp)
            idx += 1
        }

        kf->params.from_vec(const &params, t->ctx)
        kf->cxx_param_spellings.from_vec_owned(
            &spells,
            &t->ctx->ast_alloc,
            t->ctx->ast_cleanups(),
        )

        kf->is_variadic    = false            // Kairo packs are generic; C `...` is its own flag:
        kf->ffi_c_variadic = fd->isVariadic()

        var rt = fd->getReturnType()
        kf->cxx_return_spelling = ti->spelling(rt)
        kf->cxx_alias_return    = ti->spelled_otherwise(rt)
        kf->cxx_noexcept_value  = TypeImport::is_noexcept_fn(rt)
        if rt->isVoidType() || is_ctor || is_dtor {
            kf->return_type = &null
        } else {
            kf->return_type = ti->_import(rt)
        }

        if fd->isNoReturn() {
            kf->is_noreturn = true
        }

        if fd->isOverloadedOperator() {
            kf->is_operator = true
            var k0 = TokenKind::TkUnknown
            var k1 = TokenKind::TkUnknown
            if self._op_kinds(fd->getOverloadedOperator(), &k0, &k1) {
                var toks: [Token]
                var at            = self.name_range_of(fd)
                toks.push(
                    self._tok(
                        t,
                        at,
                        k0,
                        string(
                            unsafe ((clang::getOperatorSpelling(fd->getOverloadedOperator()) as unsafe *const u8) as *const u8),
                        ),
                    ),
                )

                if k1 != TokenKind::TkUnknown {
                    toks.push(self._tok(t, at, k1, ""))
                }

                kf->op_token.from_vec(const &toks, t->ctx)
            }
        }

        if llvm::isa<clang::CXXConversionDecl>(fd) {
            kf->is_operator       = true
            kf->ffi_conversion_op = true
            var toks: [Token]
            toks.push(
                self._tok(t, self.name_range_of(fd), TokenKind::KwAs, "as"),
            )

            kf->op_token.from_vec(const &toks, t->ctx)
        }

        if is_dtor {
            kf->is_operator = true
            var toks: [Token]
            toks.push(
                self._tok(
                    t,
                    self.name_range_of(fd),
                    TokenKind::KwFinally,
                    "finally",
                ),
            )

            kf->op_token.from_vec(const &toks, t->ctx)
        }

        var mods = Declarations::FnModifier::None
        if m != &null && m->isConst() {
            mods = mods | Declarations::FnModifier::IsConst
        }

        if fd->isConstexpr() {
            kf->ffi_constexpr = true
        }

        if fd->isInlined() {
            mods = mods | Declarations::FnModifier::IsInline
        }

        if fd->hasAttr<clang::FinalAttr>() {
            mods = mods | Declarations::FnModifier::IsFinal
        }

        kf->modifiers = mods

        kf->body_kind = Declarations::FnBodyKind::None
        if fd->isDeleted() {
            kf->body_kind   = Declarations::FnBodyKind::Delete
            kf->ffi_deleted = fd->isDeletedAsWritten()
        } else if fd->isDefaulted() {
            kf->body_kind = Declarations::FnBodyKind::Default
        } else if m != &null && m->isPureVirtual() {
            kf->body_kind = Declarations::FnBodyKind::Virtual
        }

        // `throw()` and __declspec(nothrow) too: a redeclaration of either
        // must not throw, and `noexcept` agrees with both.
        kf->ffi_noexcept = fd->getExceptionSpecType() == clang::EST_BasicNoexcept
            || fd->getExceptionSpecType() == clang::EST_NoexceptTrue
            || fd->getExceptionSpecType() == clang::EST_DynamicNone
            || fd->getExceptionSpecType() == clang::EST_NoThrow
        kf->ffi_c_unspecified = fd->isExternC() && fd->getExceptionSpecType() == clang::EST_None
        if is_ctor {
            var unsafe *c = llvm::cast<clang::CXXConstructorDecl>(fd)
            kf->ffi_explicit = c->isExplicit()
            if c->isCopyConstructor() {
                kf->transfer = Declarations::TransferKind::Copy
            }

            if c->isMoveConstructor() {
                kf->transfer = Declarations::TransferKind::Move
            }
        }

        if llvm::isa<clang::CXXConversionDecl>(fd) {
            kf->ffi_explicit = llvm::cast<clang::CXXConversionDecl>(fd)->isExplicit()
        }
    }
}
