/// --- The Kairo Project -------------- Sema/Resolve/ImportResolution.k --- ///
///
/// Phase I. Build this TU's import_overlay from its ImportDecls, so
/// every name visible in the TU is findable in a local table or the
/// overlay. After I the TU is SELF-CONTAINED: later phases only
/// READ other TUs; the only cross-TU writes go to the locked canonical
/// store and instantiation registry (Compiler/Spec/Imports.md#import-resolution).
///
///   One error, one home (hard invariant #3):
///     - import EXISTENCE (selective miss)  -> here (R015).
///     - import AMBIGUITY (>=2 non-fn same key) -> here (R016), unless
///       every colliding entity came from a header or a wildcard import:
///       then N / T at the use (Compiler/Spec/Interop.md#ffi-imports,
///       Compiler/Spec/Imports.md#overlay-entries).
///     - import ACCESS ("exists but priv/prot") -> N(b), reading the
///       visibility fact THIS pass records on the overlay entry. Not here,
///       except a path STEP (`cache` in `import a::cache::f`): it never
///       enters the overlay, so N can't see it (_step_visible, R047E).
///
///   Cross-TU discipline: source tables are keyed by the SOURCE TU's imms;
///   this pass spells each imported name and re-interns it BOTH ways once
///   (SymbolTable::lookup_foreign for the source probe, sc->imm_table for the
///   overlay key). The hot unqualified path stays integer-keyed.
///
///   Phase: I. Imports SemaContext, never Sema.k (cycle rule).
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
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "vector"
ffi "c++" import "string"

import AST::Context::DeclContext::DeclContext
import AST::Context::ImportOverlay::{
    ImportOverlay,
    ImportRoute,
    ImportUseLog,
    OverlayEntry,
    OverlayTarget,
    OverlayTargetKind,
    OverlayVisibility,
}
import AST::Context::SymbolTable::{
    DeclName,
    DeclNameKind,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::{
    BlockOverlay,
    TranslationUnit,
}
import AST::DeclFacts::{
    decl_ffi_hides_tag,
    decl_is_ffi,
    decl_is_ffi_tag,
    decl_is_ffi_typedef_of,
    decl_name_tok,
    decl_set_ffi_tag_target,
    import_names_cxx_overlay,
}
import AST::LangItems::{
    cxx_root_name,
    cxx_std_name,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::Decl
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    FunctionDecl,
    ImportDecl,
    ImportKind,
    MacroDecl,
    ModuleDecl,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
}
import AST::VisibilityFacts::{
    default_visibility_of,
    overlay_target_decl,
    overlay_target_hidden_why,
    overlay_target_tu,
    overlay_target_visible,
    target_reexports_to,
    tu_module_dir,
}
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Lexer::Immediate::ImmediateTable
import Location::SourceRange::SourceRange
import Preprocessor::ImportPlace::note_unfound_pin
import Resolution::SearchRoot::split_module_name
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::Resolve::NameLookup::{
    NameLookup,
    QualifiedUse,
}
import Sema::Resolve::NameSuggest::{
    NameSuggester,
    SuggestWant,
    insert_import_fixit,
}
import Sema::Resolve::RedeclMerge::RedeclMerge
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind
import std
import std::c_char

pub class ImportResolution {
    priv var sc: *SemaContext
    /// The decls already in run()'s `cxx_std` list, by address (never a
    /// reserved key). _collect_cxx_std probed the list linearly for every
    /// header of every ffi import's closure, and the list grows by one
    /// `namespace std` reopening per header: quadratic in the closure.
    priv var _cxx_std_seen: llvm::DenseSet<u64>
    /// Header fids _collect_cxx_std already read this run. Every ffi import's
    /// closure repeats most headers, and a second read of one adds nothing:
    /// its `std` openings are all in _cxx_std_seen and its probe is logged.
    priv var _cxx_std_fids: llvm::DenseSet<u64>
    /// Header fids a bare ffi import of this file already folded into the
    /// file's overlay (_resolve_ffi).
    priv var _ffi_folded: llvm::DenseSet<u64>
    /// Overlay entries whose merged cell is stale. _add rebuilt it on every
    /// target added (linear in the entry, so quadratic per name); nothing
    /// reads it before the overlay is frozen, or through _reexported_cell,
    /// and both flush first (_flush_merged).
    priv var _merge_set:  llvm::DenseSet<u64>
    priv var _merge_list: [*OverlayEntry]

    pub fn ImportResolution(self, sc: *SemaContext) {
        self.sc = sc
    }

    /// Entry point. Allocate the overlay, fold every import into it, freeze.
    fn run(self) -> bool {
        self.sc->require_phase(SemaPhase::Parsed)
        var *tu? = self.sc->tu
        if tu == &null {
            return true
        }

        var overlay: *ImportOverlay = unsafe (self.sc->ctx->alloc_init_pp_cleanup<ImportOverlay>() as *ImportOverlay)
        tu->import_overlay = overlay
        tu->block_overlays.clear()
        if self.sc->opts.log_import_uses {
            overlay->uses = unsafe (self.sc->ctx->alloc_init_pp_cleanup<ImportUseLog>() as *ImportUseLog?)
        }

        // Every top-level `std` opening reachable through this TU's ffi
        // closure, accumulated across imports and bound ONCE as `cxx::std`
        // below. Collected here rather than in _resolve_ffi because `cxx` is
        // one name for the whole TU, not one per import.
        var cxx_std: [*Decl]
        self._cxx_std_seen.clear()
        self._cxx_std_fids.clear()
        self._ffi_folded.clear()
        var ffi_orig: *ImportDecl? = null
        // `import cxx::...` paths: they start at the `cxx` bound below
        var cxx_imps: [*ImportDecl]
        // what an untaken import that lists names folds into: its names are
        // checked (R015E) and bind nothing
        var scratch: *ImportOverlay? = null

        for var i: usize = 0; i < tu->imports.size(); ++i {
            var **slot = tu->imports.at(i) // *(*Decl)
            if is_null_addr(slot) {
                continue
            }

            // an untaken import binds nothing; one naming the module was only resolved
            var *id? = dyn_cast<ImportDecl>(*slot)
            if id == &null || (id->untaken && !id->names_items()) {
                continue
            }

            if id->untaken {
                if scratch == &null {
                    scratch = unsafe (self.sc->ctx->alloc_init_pp_cleanup<ImportOverlay>() as *ImportOverlay)
                }

                self._resolve_one(id, unwrap!(scratch), &cxx_std)
                continue
            }

            if id->has_ffi_linkage() && id->resolved_fid != 0 && ffi_orig == &null {
                ffi_orig = id
            }

            if self._names_cxx(id) {
                cxx_imps.push(id)
                continue
            }

            self._resolve_one(id, self._overlay_for(id, overlay), &cxx_std)
        }

        if cxx_std.size() > 0 && ffi_orig != &null {
            self._bind_cxx(overlay, cxx_std, ffi_orig)
        }

        for var i: usize = 0; i < cxx_imps.size(); ++i {
            self._resolve_cxx(
                cxx_imps[i],
                self._overlay_for(cxx_imps[i], overlay),
                ffi_orig,
            )
        }

        if ffi_orig != &null {
            self._bind_ffi_forwards(tu)
        }

        self._flush_merged()
        overlay->freeze()
        for var i: usize = 0; i < tu->block_overlays.size(); ++i {
            unwrap!(tu->block_overlays[i].overlay)->freeze()
        }

        return true
    }

    /// Where `id` folds: the file's overlay, or, for an import written in a
    /// block, a new overlay of its own that answers only inside that block
    /// (TranslationUnit::block_overlay_at).
    priv fn _overlay_for(self, id: *ImportDecl, file: *ImportOverlay) -> *ImportOverlay {
        if !id->block_scoped {
            return file
        }

        var *tu = unwrap!(self.sc->tu)
        var ov: *ImportOverlay = unsafe (self.sc->ctx->alloc_init_pp_cleanup<ImportOverlay>() as *ImportOverlay)
        var b = BlockOverlay{}
        b.from    = id->range.start.raw()
        b.overlay = ov
        if id->block_end.is_valid() {
            b.to = id->block_end.start.raw()
        }

        tu->block_overlays.push(b)
        return ov
    }

    /// One round of the re-export fixpoint of an import cycle. Phase I
    /// folds a wildcard source's re-exports from the source's overlay, which
    /// DAG order guarantees complete, except on a cycle, where the TUs run
    /// I in lockstep (CompilerInstance::_sema_group) and the one that goes
    /// first folds from an overlay not built yet. A mutual `pub import`
    /// pair then never saw each other's transitive re-exports. The driver
    /// calls this on every TU of the cycle until no overlay grows; each
    /// round adds only targets the overlay does not already hold.
    ///
    /// ### Returns
    /// true when this TU's overlay grew.
    pub fn refold_reexports(self) -> bool {
        var *tu? = self.sc->tu
        if tu == &null || tu->import_overlay == &null {
            return false
        }

        var *overlay? = tu->import_overlay
        var before    = unwrap!(overlay)->target_count()
        // A TU whose I ran and nothing after it: the driver's lockstep
        // calls this for every TU of the cycle right after the group's I,
        // and only then (a group it resumes past I is not refolded:
        // a round would find nothing new and take the overlay Frozen ->
        // Refolding -> Frozen under readers in other groups).
        eval if !defined!(NDEBUG) {
            if (self.sc->phase as u8) < (SemaPhase::ImportsResolved as u8) {
                kairo::std::ice_fail(
                    r"ImportResolution::refold_reexports before phase I",
                )
            }

            if (self.sc->phase as u8) > (SemaPhase::ImportsResolved as u8) {
                kairo::std::ice_fail(
                    r"ImportResolution::refold_reexports on a TU past phase I",
                )
            }
        }

        self.sc->ctx->refold_rounds += 1

        unwrap!(overlay)->begin_refold()
        for var i: usize = 0; i < tu->imports.size(); ++i {
            var **slot = tu->imports.at(i)
            if is_null_addr(slot) {
                continue
            }

            // a block's import re-exports nothing, so its overlay never grows
            var *id? = dyn_cast<ImportDecl>(*slot)
            if id == &null
                || id->has_ffi_linkage()
                || !id->is_wildcard
                || id->block_scoped
                || id->untaken {
                continue
            }

            if id->file_seg_count == 0 {
                continue
            }

            if !((id->file_seg_count as usize) >= id->path_segments.size()) { // a symbol path, not a module.
                continue
            }

            for *f in self._set_fids(id) {
                var *src_tu? = self._source_tu(*f)
                if src_tu == &null {
                    continue
                }

                self._fold_reexports(id, overlay, src_tu, *f)
            }
        }

        self._flush_merged()
        unwrap!(overlay)->end_refold()
        return unwrap!(overlay)->target_count() > before
    }

    priv fn _resolve_one(self, id: *ImportDecl, overlay: *ImportOverlay, @inout cxx_std: [*Decl]) {
        // ffi: clang parsed the header set and Sema/Foreign indexed it into
        // one Kairo TU per header BEFORE sema; the driver stamped the closure
        // (the header and everything it transitively includes) onto the node.
        // resolved_fid 0: the spelling never resolved, and the set's own
        // diagnostics already said so.
        if id->has_ffi_linkage() {
            if id->resolved_fid == 0 {
                return
            }

            self._resolve_ffi(id, overlay, &cxx_std)
            return
        }

        // native: fid -> source TU
        var fid = id->resolved_fid
        // Unresolved; PP already errored. Not `fid == 0`: that is the first
        // input, and a module it imports may import it back.
        if id->file_seg_count == 0 {
            return
        }

        var set = self._set_fids(id)
        if set.size() > 1 {
            self._resolve_set(id, overlay, set)
            return
        }

        var *src_tu? = self._source_tu(fid)
        if src_tu == &null {
            return
        }

        var *src_syms? = src_tu->symbols()
        if src_syms == &null {
            return
        }

        var *src_imms? = self.sc->ctx->tcm->get_imm_table_for_fid(fid)
        if src_imms == &null {
            return
        }

        // `import foo::mac!`: a macro, which the preprocessor resolved and
        // bound (FileImportIndex::record, R011E on a miss). Macros are not
        // in the source's symbol table, so walking the path here reported
        // the import's own macro as "not declared in module" (R015E).
        // Nothing to fold: the expansion is already in the token stream.
        if id->last_seg_is_macro {
            return
        }

        // A symbol path (`import foo::MyClass`): the leading file_seg_count
        // segments named the FILE; the rest is a path INSIDE it.
        if id->file_seg_count > 0 && (id->file_seg_count as usize) < id->path_segments.size() {
            self._fold_symbol_path(id, overlay, src_tu, src_syms, src_imms, fid)
            return
        }

        if id->is_wildcard {
            self._fold_wildcard(id, overlay, src_syms, fid, null)
            // Re-export: the source's own pub/prot imports are part of its
            // surface (Compiler/Spec/Pipeline.md#sema-pass-order, two walls). DAG order guarantees the
            // source overlay is complete, and transitively closed, by now.
            //
            // Only for a WILDCARD: a selective import names exactly what it
            // takes, and a PLAIN import reaches re-exports through `foo::name`,
            // which needs no fold, because foo's ModuleDecl shares foo's
            // TABLE while its re-exported names live in foo's OVERLAY, so the
            // step consults that overlay directly
            // (MemberLookup::reexport_lookup).
            self._fold_reexports(id, overlay, src_tu, fid)
            return
        }

        if id->has_items {
            self._fold_selective(
                id,
                overlay,
                src_syms,
                src_imms,
                fid,
                src_tu,
                null,
            )

            return
        }

        self._fold_plain(id, overlay, src_tu, fid)
    }

    priv fn _set_fids(self, id: *ImportDecl) -> [u32] {
        return import_fids(self.sc->tu, id)
    }

    /// One source file of an import: its TU, table and immediates, all null
    /// when any is missing.
    struct Src {
        var tu:   *TranslationUnit? = null
        var syms: *SymbolTable?     = null
        var imms: *ImmediateTable?  = null
    }

    priv fn _src(self, fid: u32) -> Self::Src {
        var s        = Self::Src{}
        var *src_tu? = self._source_tu(fid)
        if src_tu == &null {
            return s
        }

        var *syms? = src_tu->symbols()
        var *imms? = self.sc->ctx->tcm->get_imm_table_for_fid(fid)
        if syms == &null || imms == &null {
            return s
        }

        s.tu   = src_tu
        s.syms = syms
        s.imms = imms
        return s
    }

    /// `id` over a module that the files `fids` all pin. A plain import
    /// binds one handle to each file's module (handles under one name are
    /// one module, _add), a wildcard takes every file's names, and a name a
    /// symbol path or a braced item spells comes from the files declaring it.
    priv fn _resolve_set(self, id: *ImportDecl, overlay: *ImportOverlay, const fids: [u32]) {
        if id->last_seg_is_macro {
            return
        }

        self._check_set_redefinitions(id, fids)
        var start = (id->file_seg_count as usize)
        if start < id->path_segments.size() {
            var path: [Token]
            for var i: usize = start; i < id->path_segments.size(); ++i {
                path.push(id->path_segments[i])
            }

            var from = self._declaring(
                fids,
                path,
                id->is_wildcard || id->has_items,
            )

            var take = self._items_by_file(id, from, path)
            for var k: usize = 0; k < from.size(); ++k {
                var s = self._src(from[k])
                if s.tu == &null || (id->has_items && take[k].is_empty()) {
                    continue
                }

                self._fold_symbol_path(
                    id,
                    overlay,
                    unwrap!(s.tu),
                    unwrap!(s.syms),
                    unwrap!(s.imms),
                    from[k],
                    const &take[k],
                )
            }

            return
        }

        if id->has_items {
            for var j: usize = 0; j < id->items.size(); ++j {
                var it = id->items[j]
                if !it.is_wildcard && (it.sub_path.size() == 0 || it.is_macro) {
                    continue
                }

                var from: [u32]
                if it.is_wildcard {
                    for const *f in fids {
                        from.push(*f)
                    }
                } else {
                    var path: [Token]
                    for var i: usize = 0; i < it.sub_path.size(); ++i {
                        path.push(it.sub_path[i])
                    }

                    from = self._declaring(fids, path, false)
                }

                for *f in from {
                    var s = self._src(*f)
                    if s.tu != &null {
                        self._fold_item(
                            id,
                            j,
                            overlay,
                            unwrap!(s.syms),
                            unwrap!(s.imms),
                            *f,
                            unwrap!(s.tu),
                            null,
                        )
                    }
                }
            }

            return
        }

        for const *f in fids {
            var s = self._src(*f)
            if s.tu == &null {
                continue
            }

            if id->is_wildcard {
                self._fold_wildcard(id, overlay, unwrap!(s.syms), *f, null)
                self._fold_reexports(id, overlay, unwrap!(s.tu), *f)
            } else {
                self._fold_plain(id, overlay, unwrap!(s.tu), *f)
            }
        }
    }

    /// The files of `fids` in which `path`, the names written after the
    /// module, leads to a declaration; with `enter`, to a scope this file may
    /// take names from. When none does, the one file whose walk gets furthest,
    /// so the miss is reported once, at the name that is missing.
    priv fn _declaring(self, const fids: [u32], const path: [Token], enter: bool) -> [u32] {
        var out:  [u32]
        var need        = path.size() + (if (enter) => (1) else => 0)
        var best: usize = 0
        var at:   usize = 0
        for var i: usize = 0; i < fids.size(); ++i {
            var n = self._reach(fids[i], path, enter)
            if n == need {
                out.push(fids[i])
            } else if n > best {
                best = n
                at   = i
            }
        }

        if out.size() == 0 && fids.size() > 0 {
            out.push(fids[at])
        }

        return out
    }

    /// The names of `path` the file `fid` answers, by the walk that folds
    /// them (_walk_segment) with nothing reported; one more when `enter` and
    /// the scope the whole path names is visible here.
    priv fn _reach(self, fid: u32, const path: [Token], enter: bool) -> usize {
        var s = self._src(fid)
        if s.tu == &null {
            return 0
        }

        var cell: *OverloadCell? = null
        for var i: usize = 0; i < path.size(); ++i {
            cell = self._walk_segment(
                cell,
                "",
                SourceRange::invalid(),
                false,
                unwrap!(s.syms),
                unwrap!(s.imms),
                self.sc->ctx->get_spelling(path[i]),
                path[i].range,
                unwrap!(s.tu),
                true,
            )

            if cell == &null {
                return i
            }
        }

        if enter
            && cell != &null
            && self._step_visible(unwrap!(cell), "", SourceRange::invalid(), true) {
            return path.size() + 1
        }

        return path.size()
    }

    /// For each file of `from`, which all hold the scope `path` names, the
    /// items of `id`'s braces it declares there. An item that names no
    /// declaration (`mac!`) goes to the first file.
    priv fn _items_by_file(self,
                           id:         *ImportDecl,
                           const from: [u32],
                           const path: [Token]) -> [[usize]] {
        var out: [[usize]]
        for var k: usize = 0; k < from.size(); ++k {
            out.push(Vector<usize>())
        }

        for var j: usize = 0; j < id->items.size(); ++j {
            var it = id->items[j]
            if it.is_wildcard {
                for var k: usize = 0; k < from.size(); ++k {
                    out[k].push(j)
                }

                continue
            }

            if it.sub_path.size() == 0 || it.is_macro {
                out[0].push(j)
                continue
            }

            var full: [Token]
            for const *seg in path {
                full.push(*seg)
            }

            for var i: usize = 0; i < it.sub_path.size(); ++i {
                full.push(it.sub_path[i])
            }

            var owners = self._declaring(from, full, false)
            for var k: usize = 0; k < from.size(); ++k {
                if from[k] in owners {
                    out[k].push(j)
                }
            }
        }

        return out
    }

    /// Two files of one pinned module declaring one name share one
    /// namespace, so it is one entity defined twice: R029E at `id`, with a
    /// note at each. Functions may overload across the files, so only two
    /// of one signature that both have a body are reported. Module blocks are
    /// one namespace reopened, so the rule holds for the names in them.
    priv fn _check_set_redefinitions(self, id: *ImportDecl, const fids: [u32]) {
        for var a: usize = 0; a < fids.size(); ++a {
            for var b: usize = a + 1; b < fids.size(); ++b {
                var sa = self._src(fids[a])
                var sb = self._src(fids[b])
                if sa.tu != &null && sb.tu != &null {
                    self._check_redefined(
                        id,
                        self._module_display_name(id),
                        fids[a],
                        unwrap!(sa.syms),
                        unwrap!(sb.syms),
                        unwrap!(sb.imms),
                    )
                }
            }
        }
    }

    /// _check_set_redefinitions for one scope, `where_`: `a` is its table in
    /// the file `fid`, `b` and `b_imms` are another file's.
    priv fn _check_redefined(self,
                             id:           *ImportDecl,
                             const where_: string,
                             fid:          u32,
                             a:            *SymbolTable,
                             b:            *SymbolTable,
                             b_imms:       *ImmediateTable) {
        var rows: [SymbolTable::Entry]
        a->collect_entries(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            if rows[r].name.kind != DeclNameKind::Identifier || is_null_addr(rows[r].cell) {
                continue
            }

            var nm      = rows[r].name.describe(self.sc->g->get_context(fid))
            var *other? = SymbolTable::lookup_foreign(b, b_imms, nm)
            if other == &null || other->size() == 0 || rows[r].cell->size() == 0 {
                continue
            }

            var *da? = rows[r].cell->get(0)
            var *db? = other->get(0)
            if self._is_module_cell(rows[r].cell) && self._is_module_cell(unwrap!(other)) {
                for var i: usize = 0; i < rows[r].cell->size(); ++i {
                    for var j: usize = 0; j < other->size(); ++j {
                        var *ma? = NameLookup::context_of(rows[r].cell->get(i))
                        var *mb? = NameLookup::context_of(other->get(j))
                        if ma == &null
                            || mb == &null
                            || ma->dc_symbols == &null
                            || mb->dc_symbols == &null {
                            continue
                        }

                        self._check_redefined(
                            id,
                            f"{where_}::{nm}",
                            fid,
                            unwrap!(ma->dc_symbols),
                            unwrap!(mb->dc_symbols),
                            b_imms,
                        )
                    }
                }

                continue
            }

            if self._is_function_cell(rows[r].cell) && self._is_function_cell(other) {
                // overloads may span the files; one signature defined in both may not
                var twice = self._defined_twice(rows[r].cell, unwrap!(other))
                if twice.size() == 0 {
                    continue
                }

                da = twice[0]
                db = twice[1]
            }

            if da == &null || db == &null {
                continue
            }

            var m = self.sc->diag->report(
                DiagID::R029E,
                id->range.start,
                f"'{nm}' is defined in two files of module '{where_}', which share one namespace",
            )

            m.first(id->range)
            m.note(
                DiagCode(DiagID::R029N),
                da->range.start,
                f"'{nm}' is defined here",
            )->child_first(da->range)

            m.note(DiagCode(DiagID::R029N), db->range.start, "and here")->child_first(
                db->range,
            )

            m.emit()
        }
    }

    /// The first function of `a` and of `b` that are one function defined
    /// twice (RedeclMerge::defined_twice), as a pair; empty when none are.
    /// Read off the files' finished signatures: in the importer's own import
    /// cycle they have none yet, and nothing pairs.
    priv fn _defined_twice(self, a: *OverloadCell, b: *OverloadCell) -> [*Decl] {
        var out: [*Decl]
        var rm           = RedeclMerge(self.sc)
        for var i: usize = 0; i < a->size(); ++i {
            var *fa? = dyn_cast_if_present<FunctionDecl>(a->get(i))
            for var j: usize = 0; fa != &null && j < b->size(); ++j {
                var *fb? = dyn_cast_if_present<FunctionDecl>(b->get(j))
                if fb != &null && rm.defined_twice(unwrap!(fa), unwrap!(fb)) {
                    out.push(unwrap!(a->get(i)))
                    out.push(unwrap!(b->get(j)))
                    return out
                }
            }
        }

        return out
    }

    /// Fold every target the SOURCE TU re-exports (its own pub/prot imports)
    /// under the same spelling. Carries each target's existing kind, vis,
    /// cell/decl and src_fid: what is re-exported is the original thing, not
    /// a copy of it. A target whose origin import is private is never folded
    /// (wall 1), nor one whose origin is a `prot import` when this TU is not
    /// in the source's module (VisibilityFacts::target_reexports_to).
    priv fn _fold_reexports(self,
                            id:      *ImportDecl,
                            overlay: *ImportOverlay?,
                            src_tu:  *TranslationUnit,
                            fid:     u32) {
        var *src_overlay? = src_tu->import_overlay
        if src_overlay == &null {
            return
        }

        var *src_ctx? = self.sc->g->get_context(fid)
        if src_ctx == &null {
            return
        }

        var *src_imms? = src_ctx->get_imm_table()
        if src_imms == &null {
            return
        }

        var rows: [ImportOverlay::Row]
        src_overlay->collect_rows(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            var *e = rows[r].entry
            if is_null_addr(e) {
                continue
            }

            var spelling = src_imms->get_ident(rows[r].key)
            if spelling.size() == 0 {
                continue
            }

            var key = u32::MAX // interned at the first target taken
            for var i: usize = 0; i < e->targets.size(); ++i {
                var t = e->targets[i]
                if !target_reexports_to(&t, src_tu, self.sc->tu) {
                    continue
                }

                // In THIS overlay the target arrived through `id`, so `id`
                // is its origin: whether this TU hands it on is `id`'s
                // pub/prot, not that of the edge it crossed in the source.
                // Keeping the source's origin let every target that ever
                // crossed a `pub import` (all of builtin's surface, through
                // each TU's prelude) count as surface of every TU after it:
                // wall 1 broke transitively, and each overlay entry gained
                // one duplicate per import path, so a TU deep in a large
                // DAG spent minutes here rebuilding entries thousands of
                // targets long.
                t.origin = id
                t.route  = ImportRoute::Wildcard // only a wildcard import folds re-exports
                if key == u32::MAX {
                    key = self._key(spelling)
                }

                self._add(unwrap!(overlay), key, t)
            }
        }
    }

    priv fn _fold_plain(self,
                        id:      *ImportDecl,
                        overlay: *ImportOverlay,
                        src_tu:  *TranslationUnit,
                        fid:     u32) {
        // The bound name is the alias (`as m`) or the last path segment. It
        // references the source module handle; `m::foo` resolves later through
        // the trie walk (decl->dc_symbols per segment), no unfold pass.
        var handle_spelling = self._handle_name(id)
        if handle_spelling.size() == 0 {
            return
        }

        // The handle binds the source file's synthetic module node (a real
        // ModuleDecl sharing the source TU's dc_symbols). `m::foo` resolves
        // later through the trie walk (context_of(module) -> dc_symbols per
        // segment), no unfold pass. A null module_self means an anonymous root
        // file, which has no importable handle nothing to bind.
        var *mod? = src_tu->module_self
        if mod == &null {
            return
        }

        var t = OverlayTarget{}
        t.kind   = OverlayTargetKind::ModuleHandle
        t.decl   = mod                             // real *Decl (ModuleDecl), no reinterpret.
        t.origin = id
        // `vis` is the ACCESS fact N reads, not the edge's pub/prot. A file
        // you imported is a scope you may name; whether the edge re-exports
        // it is a separate question, answered from `origin` in the re-export
        // fold. Recording the edge here made every plain `import foo` report
        // "'foo' is imported but is declared private in its module".
        t.vis     = OverlayVisibility::Public
        t.src_fid = fid

        self._add(overlay, self._key(handle_spelling), t)
    }

    /// Compiler/Spec/Imports.md#import-resolution. Walk `path_segments[file_seg_count ..]` inside the
    /// already-resolved source file and fold the cell the last segment names.
    ///
    /// Aliases are NOT expanded here: expansion is T's job and T has not run
    /// for this TU, so an alias as an INTERMEDIATE segment is an error.
    ///
    /// `only`: the brace items to take from this file, by index; null is all.
    priv fn _fold_symbol_path(self,
                              id:       *ImportDecl,
                              overlay:  *ImportOverlay,
                              src_tu:   *TranslationUnit,
                              src_syms: *SymbolTable,
                              src_imms: *ImmediateTable,
                              fid:      u32,
                              only:     *const [usize]? = null) {
        var start = (id->file_seg_count as usize)
        if start == 0 {
            return
        }

        if start > id->path_segments.size() {
            return
        }

        var prev_name = self.sc->ctx->get_spelling(id->path_segments[start - 1])
        var prev_at                  = id->path_segments[start - 1].range
        var first                    = true
        var last_name                = prev_name.copy()
        var cell:     *OverloadCell? = null

        for var i: usize = start; i < id->path_segments.size(); ++i {
            var tok  = id->path_segments[i]
            var name = self.sc->ctx->get_spelling(tok)
            cell = self._walk_segment(
                cell,
                prev_name,
                prev_at,
                first,
                src_syms,
                src_imms,
                name,
                tok.range,
                src_tu,
                false,
                id,
            )

            if cell == &null {
                return
            }

            prev_name = name.copy()
            prev_at   = tok.range
            last_name = name.copy()
            first     = false
        }

        // `import a::inner::*` / `import a::inner::{f}` over a module block:
        // the block is the module whose declarations the import takes
        // (Compiler/Spec/Imports.md#import-forms, forms 5 and 6), not a name
        // to bind. The block's own `pub import`s are not folded here.
        // A brace list over a type (`a::Col::{Red}`) takes its members
        // likewise; a `*` over anything but a module is refused.
        var listing = id->is_wildcard || id->has_items
        var of_item = listing && !self._is_module_cell(unwrap!(cell))
        if of_item && id->is_wildcard {
            self._report_wildcard_over(
                last_name,
                prev_at,
                SourceRange::from_bounds(prev_at.end, id->range.end),
            )

            return
        }

        if of_item || (listing && self._is_block_cell(unwrap!(cell), fid)) {
            // checked once here: the items' walks then find the scope visible
            if !self._step_visible(unwrap!(cell), last_name, prev_at) {
                return
            }

            if id->is_wildcard {
                self._fold_wildcard(id, overlay, src_syms, fid, cell)
            } else {
                self._fold_selective(
                    id,
                    overlay,
                    src_syms,
                    src_imms,
                    fid,
                    src_tu,
                    cell,
                    only,
                )
            }

            return
        }

        var visible = last_name.copy()
        if id->has_alias {
            visible = self.sc->ctx->get_spelling(id->alias)
        }

        if visible.size() == 0 {
            return
        }

        self._fold_cell(
            id,
            overlay,
            self._key(visible),
            cell,
            fid,
            ImportRoute::Named,
        )
    }

    /// One segment of a symbol path inside an already-resolved source file.
    ///
    ///   prev == null   -> `name` is looked up in the file's top-level table
    ///   prev != null   -> `name` is looked up in the scope prev's first decl
    ///                     owns, through its redecl canonical
    ///
    /// Returns null after reporting. R015E is the sole home for every miss
    /// on this path (Compiler/Spec/Imports.md#import-resolution), R047E for
    /// a step `prev` (spelled at `prev_at`) this file cannot see. `quiet`
    /// returns the same null with no report (_reach). `id` is the import
    /// whose own path this is, for the report; a brace item gives none, since
    /// it names a declaration and never a file.
    priv fn _walk_segment(self,
                          prev:            *OverloadCell?,
                          const prev_name: string,
                          prev_at:         SourceRange,
                          prev_is_module:  bool,
                          src_syms:        *SymbolTable,
                          src_imms:        *ImmediateTable,
                          const name:      string,
                          at:              SourceRange,
                          src_tu:          *TranslationUnit,
                          quiet:           bool         = false,
                          id:              *ImportDecl? = null) -> *OverloadCell? {
        var disp = if (prev_is_module) => (f"module '{prev_name}'") else => f"'{prev_name}'"
        var cell: *OverloadCell? = null
        if prev == &null {
            cell = SymbolTable::lookup_foreign(src_syms, src_imms, name)
        } else {
            var *d? = prev->get(0)
            if d == &null {
                return &null
            }

            if isa<TypeAliasDecl>(d) {
                if quiet {
                    return &null
                }

                // FIXME(diag-table)
                self.sc->diag->report(
                    DiagID::R015E,
                    at.start,
                    f"cannot import through a type alias '{prev_name}'",
                ).first(at)->emit()
                return &null
            }

            var *dc? = NameLookup::context_of(NameLookup::representative(d))

            if dc == &null {
                if quiet {
                    return &null
                }

                // FIXME(diag-table)
                self.sc->diag->report(
                    DiagID::R015E,
                    at.start,
                    f"{disp} is not a scope; '{name}' cannot be imported through it",
                ).first(at)->emit()
                return &null
            }

            if !self._step_visible(prev, prev_name, prev_at, quiet) {
                return &null
            }

            // probed in the scope's own TU, never src's: a re-exported
            // header's namespace or `as` handle is keyed in the header's
            // table. A module or namespace is every opening in the cell; any
            // other step is the first decl's scope only.
            var cands: [*Decl]
            cands.push(unwrap!(d))
            if isa<ModuleDecl>(d) {
                for var i: usize = 1; i < prev->size(); ++i {
                    if isa_and_present<ModuleDecl>(prev->get(i)) {
                        cands.push(unwrap!(prev->get(i)))
                    }
                }
            }

            cell = self._member_cell(cands, name)
        }

        if cell == &null && prev == &null {
            // Top level of the source FILE: its pub/prot imports are part of
            // its surface (two walls). They live in its overlay, not its
            // table. DAG order guarantees the overlay is complete.
            cell = self._reexported_cell(src_tu, src_imms, name)
        }

        if cell == &null && quiet {
            return &null
        }

        if cell == &null {
            // `import lib::getter` where lib has `macro getter!`: a macro is
            // imported by its `!` spelling (`import lib::getter!`), and the
            // bare one names a declaration. Said here, where the miss is
            // already established: a file may declare both `fn getter` and
            // `macro getter!`, and then the bare import is the function's.
            var b = self.sc->diag->report(
                DiagID::R015E,
                at.start,
                f"'{name}' is not declared in {disp}",
            )

            b.first(at)
            if prev == &null && self._declares_macro(src_tu, name) {
                b.note(
                    f"'{name}!' is a macro there; a macro is imported with its '!'",
                )

                b.insert(at.end, "!", f"import the macro '{name}!'")
            } else {
                // what the source scope declares that the name may mean
                var ns = NameSuggester(name, SuggestWant::Member)
                if prev == &null {
                    ns.offer_table(src_tu, 0, self.sc->tu)
                } else {
                    ns.offer_table(
                        NameLookup::context_of(
                            NameLookup::representative(prev->get(0)),
                        ),
                        0,
                        self.sc->tu,
                    )
                }

                ns.emit(self.sc, &b, at)
            }

            // a file of the library the path starts in, left out of the search
            var *res? = self.sc->ctx->resolver
            if id != null && id->import_kind == ImportKind::Native && res != null {
                var path: [string]
                for var i: usize = 0; i < id->path_segments.size(); ++i {
                    path.push(self.sc->ctx->get_spelling(id->path_segments[i]))
                }

                var file = Path(
                    self.sc->ctx->sm->get_filename(self.sc->ctx->fid),
                )

                note_unfound_pin(
                    &b,
                    res,
                    path,
                    id->file_seg_count as usize,
                    Path::parent_of(file.full_path()),
                )
            }

            b.emit()
            return &null
        }

        return cell
    }

    /// `src_tu` defines a macro spelled `name` (`macro name! ...`), at
    /// any visibility: the hint only names the spelling, and a private
    /// one is then the preprocessor's R011E.
    priv fn _declares_macro(self, src_tu: *TranslationUnit?, const name: string) -> bool {
        if src_tu == &null || is_null_addr(src_tu->ctx) {
            return false
        }

        for var i: usize = 0; i < src_tu->macros.size(); ++i {
            var *md? = dyn_cast<MacroDecl>(*src_tu->macros.get(i))
            if md != &null && src_tu->ctx->get_spelling(md->name) == name {
                return true
            }
        }

        return false
    }

    priv fn _reexported_cell(self,
                             src_tu:     *TranslationUnit?,
                             src_imms:   *ImmediateTable,
                             const name: string) -> *OverloadCell? {
        if src_tu == &null || src_tu->import_overlay == &null {
            return &null
        }

        // Not a race: src_tu is an import, whose group finished all of
        // its Sema before this group's front was queued (_sema_parallel's
        // maxdep), or this group's own cycle member, run on this thread.
        self._flush_merged()                 // the source may be the overlay being built.
        var key = src_imms->find_ident(name) // probe only; never intern.
        if key == u32::MAX {
            return &null
        }

        var *entry? = unwrap!(src_tu->import_overlay)->entry(key)
        if entry == &null {
            return &null
        }

        for var i: usize = 0; i < entry->targets.size(); ++i {
            if target_reexports_to(&entry->targets[i], src_tu, self.sc->tu) {
                return &entry->merged
            }
        }

        return &null // private edge, or prot outside its module: not surface.
    }

    priv fn _fold_selective(self,
                            id:       *ImportDecl,
                            overlay:  *ImportOverlay,
                            src_syms: *SymbolTable,
                            src_imms: *ImmediateTable,
                            fid:      u32,
                            src_tu:   *TranslationUnit,
                            block:    *OverloadCell?,
                            only:     *const [usize]? = null) {
        for var j: usize = 0; j < id->items.size(); ++j {
            if only != &null && !(j in *unwrap!(only)) {
                continue
            }

            self._fold_item(
                id,
                j,
                overlay,
                src_syms,
                src_imms,
                fid,
                src_tu,
                block,
            )
        }
    }

    /// R001E for a `*` over `name`, which is no module, so there is no
    /// module's names to take. `drop` is the `::*` to remove, or invalid.
    priv fn _report_wildcard_over(self, const name: string, at: SourceRange, drop: SourceRange) {
        var b = self.sc->diag->report(
            DiagID::R001E,
            at.start,
            f"'{name}' is not a module, so '*' cannot import from it",
        )

        b.first(at)
        b.note("list the names to import: '" + name + "::{...}'")
        if drop.is_valid() {
            b.remove(drop, "remove '::*'")
        }

        b.emit()
    }

    /// Item `j` of `id`'s braces, taken from the file `fid` (_fold_selective).
    priv fn _fold_item(self,
                       id:       *ImportDecl,
                       j:        usize,
                       overlay:  *ImportOverlay,
                       src_syms: *SymbolTable,
                       src_imms: *ImmediateTable,
                       fid:      u32,
                       src_tu:   *TranslationUnit,
                       block:    *OverloadCell?) {
        var it = id->items[j]
        if it.is_wildcard {
            if block != &null && !self._is_module_cell(unwrap!(block)) {
                var last = id->path_segments[id->path_segments.size() - 1]
                self._report_wildcard_over(
                    self.sc->ctx->get_spelling(last),
                    it.range,
                    SourceRange::invalid(),
                )
            } else {
                self._fold_wildcard(id, overlay, src_syms, fid, block)
            }

            return
        }

        // `import foo::{mac!, f}`: the macro item is the preprocessor's
        // (see the `import foo::mac!` case in _resolve_one).
        if it.sub_path.size() == 0 || it.is_macro {
            return
        }

        var orig_tok    = it.sub_path[it.sub_path.size() - 1]
        var visible_tok = orig_tok
        if it.has_alias {
            visible_tok = it.alias
        }

        var visible = self.sc->ctx->get_spelling(visible_tok)

        // A multi-segment item (`import foo::{x::Y}`) walks exactly the
        // same way a symbol-path import does; a single-segment item is
        // that walk with one step.
        // Inside a module block the walk starts at the block, as the
        // walk of `import a::inner::f` does after its `inner` step.
        var prev_name                = self._module_display_name(id)
        var prev_at                  = SourceRange::invalid()
        var first                    = block == &null || self._is_module_cell(unwrap!(block))
        var cell:     *OverloadCell? = block
        if block != &null {
            var last = id->path_segments[id->path_segments.size() - 1]
            prev_name = self.sc->ctx->get_spelling(last)
            prev_at   = last.range
        }

        for var s: usize = 0; s < it.sub_path.size(); ++s {
            var tok = it.sub_path[s]
            var nm  = self.sc->ctx->get_spelling(tok)
            cell = self._walk_segment(
                cell,
                prev_name,
                prev_at,
                first,
                src_syms,
                src_imms,
                nm,
                tok.range,
                src_tu,
            )

            if cell == &null {
                break
            }

            prev_name = nm.copy()
            prev_at   = tok.range
            first     = false
        }

        if cell == &null {
            return
        }

        self._fold_cell(
            id,
            overlay,
            self._key(visible),
            cell,
            fid,
            ImportRoute::Named,
        )
    }

    /// `block` null: every name of the file's own table. Otherwise the
    /// module block a symbol path named: each opening of it in the file is
    /// one of its scopes (Compiler/Spec/Imports.md#reopened-namespaces).
    priv fn _fold_wildcard(self,
                           id:       *ImportDecl,
                           overlay:  *ImportOverlay,
                           src_syms: *SymbolTable,
                           fid:      u32,
                           block:    *OverloadCell?) {
        if block == &null {
            self._fold_all_cells(id, overlay, src_syms, fid)
            return
        }

        for var i: usize = 0; i < unwrap!(block)->size(); ++i {
            var *dc? = NameLookup::context_of(unwrap!(block)->get(i))
            if dc == &null || unwrap!(dc)->dc_symbols == &null {
                continue
            }

            self._fold_all_cells(
                id,
                overlay,
                unwrap!(unwrap!(dc)->dc_symbols),
                fid,
            )
        }
    }

    /// Every name of one scope of the Kairo file `fid`, for `import foo::*`
    /// and a `*` item. A header's names are _fold_header's.
    priv fn _fold_all_cells(self,
                            id:       *ImportDecl,
                            overlay:  *ImportOverlay,
                            src_syms: *SymbolTable,
                            fid:      u32) {
        var rows: [SymbolTable::Entry]
        src_syms->collect_entries(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            var e = rows[r]
            // Only plain-identifier names enter the overlay under a string key;
            // operators/ctors are keyed structurally and are not folded here.
            if e.name.kind != DeclNameKind::Identifier {
                continue
            }

            if is_null_addr(e.cell) {
                continue
            }

            var spelling = e.name.describe(self.sc->g->get_context(fid))
            if spelling.size() == 0 {
                continue
            }

            self._fold_cell(
                id,
                overlay,
                self._key(spelling),
                e.cell,
                fid,
                ImportRoute::Wildcard,
            )
        }
    }

    /// Every name of one header, for a bare ffi import. Route Other: its
    /// collisions follow the header rule, not the wildcard one.
    priv fn _fold_header(self,
                         id:      *ImportDecl,
                         overlay: *ImportOverlay,
                         src_tu:  *TranslationUnit,
                         fid:     u32) {
        var *imms = self.sc->imm_table()
        for var i: usize = 0; i < src_tu->header_names.size(); ++i {
            var *n  = &src_tu->header_names[i]
            var key = imms->intern_ident(n->text, n->len, n->hash)
            self._fold_cell(id, overlay, key, n->cell, fid, ImportRoute::Other)
        }
    }

    /// `spelling` as this TU's overlay key.
    priv fn _key(self, const spelling: string) -> u32 {
        return self.sc->imm_table()->intern_ident_copy(spelling)
    }

    priv fn _fold_cell(self,
                       id:      *ImportDecl,
                       overlay: *ImportOverlay,
                       key:     u32,
                       cell:    *OverloadCell?,
                       fid:     u32,
                       route:   ImportRoute) {
        var t = OverlayTarget{}
        t.origin  = id
        t.src_fid = fid
        t.vis     = self._cell_vis(unwrap!(cell))
        t.route = route

        if self._is_function_cell(cell) {
            t.kind = OverlayTargetKind::FunctionSet
            t.cell = cell
        } else if unwrap!(cell)->size() > 1
            && (self._is_ffi_cell(unwrap!(cell)) || self._is_module_cell(unwrap!(cell))) {
            // A header cell holding more than one entity: two inline
            // namespaces declaring one name, or a tag a set saw unhidden.
            // Each is its own target, so hiding and the ambiguity count see
            // all of them instead of only the first. A C++ namespace's
            // openings in several headers are separate decls with no ring
            // between them (`cxx::std::chrono`): each is a handle too, or
            // the names of every opening but the first are lost.
            self._fold_ffi_cell(overlay, key, unwrap!(cell), t)
            return
        } else {
            t.decl = unwrap!(cell)->get(0)
            // A module named through a symbol path is still a module handle,
            // not an entity: two files reopening it are one namespace, so it
            // must not count toward the ambiguity tally (Compiler/Spec/Imports.md#overlays-and-visibility).
            t.kind = if (isa_and_present<ModuleDecl>(t.decl)) => (OverlayTargetKind::ModuleHandle)
                     else => OverlayTargetKind::Type
        }

        self._add(overlay, key, t)
    }

    /// One target per distinct entity of a mixed header cell; its functions
    /// (if any) as one function set in a cell of their own.
    priv fn _fold_ffi_cell(self,
                           overlay: *ImportOverlay,
                           key:     u32,
                           cell:    *OverloadCell,
                           proto:   OverlayTarget) {
        var fns:  *OverloadCell? = null
        var seen: [*Decl]
        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null {
                continue
            }

            if isa<FunctionDecl>(d) {
                if fns == &null {
                    fns = unsafe (self.sc->ctx->alloc_init_cleanup<OverloadCell>() as *OverloadCell?)
                }

                unwrap!(fns)->append(d)
                continue
            }

            // Never the answer to a name; M1 pairs it with its primary.
            if NameLookup::is_specialization(d) {
                continue
            }

            var *r? = NameLookup::representative(d)
            var dup = false
            for var j: usize = 0; j < seen.size(); ++j {
                if seen[j] == r {
                    dup = true
                    break
                }
            }

            if dup {
                continue
            }

            seen.push(unwrap!(r))
            var t = proto
            t.decl = d
            t.kind = if (isa<ModuleDecl>(d)) => (OverlayTargetKind::ModuleHandle)
                     else => OverlayTargetKind::Type
            self._add(overlay, key, t)
        }

        if fns != &null {
            var t = proto
            t.kind = OverlayTargetKind::FunctionSet
            t.cell = fns
            self._add(overlay, key, t)
        }
    }

    priv fn _is_module_cell(self, cell: *OverloadCell) -> bool {
        for var i: usize = 0; i < cell->size(); ++i {
            if !isa_and_present<ModuleDecl>(cell->get(i)) {
                return false
            }
        }

        return true
    }

    /// Module blocks the file `fid` declares. A module handle the file
    /// re-exports is another file's: its names are spelled in that file's
    /// interner, which _fold_all_cells, keyed by `fid`, cannot read.
    priv fn _is_block_cell(self, cell: *OverloadCell, fid: u32) -> bool {
        if !self._is_module_cell(cell) {
            return false
        }

        for var i: usize = 0; i < cell->size(); ++i {
            var *c? = NameLookup::ctx_of(cell->get(i))
            if c == &null || unwrap!(c)->fid != fid {
                return false
            }
        }

        return true
    }

    priv fn _is_ffi_cell(self, cell: *OverloadCell) -> bool {
        for var i: usize = 0; i < cell->size(); ++i {
            if !decl_is_ffi(cell->get(i)) {
                return false
            }
        }

        return true
    }

    /// Compiler/Spec/Interop.md#ffi-imports. `ffi import "h" as z`: ONE key, one ModuleHandle per
    /// header in the closure. non_function_count skips ModuleHandle, so N
    /// headers under one alias are one scope spread over N tables: the
    /// reopened-module shape ChainBinding's multi-scope Module anchor already
    /// searches (§4.3). Bare `ffi import "h"`: every name of every header in
    /// the closure, unqualified, as the `#include` it stands for would.
    priv fn _resolve_ffi(self, id: *ImportDecl, overlay: *ImportOverlay, @inout cxx_std: [*Decl]) {
        var alias: string = ""
        if id->has_alias {
            alias = self.sc->ctx->get_spelling(id->alias)
        }

        for var i: usize = 0; i < id->ffi_closure_fids.size(); ++i {
            var fid      = id->ffi_closure_fids[i]
            var *src_tu? = self._source_tu(fid)
            if src_tu == &null {
                continue
            }

            // `std` for the `cxx` overlay, collected for BOTH shapes and
            // BEFORE the aliased branch returns: an aliased ffi import still
            // puts C++'s std in this TU's closure, and `cxx::std` is not a
            // per-import name.
            self._collect_cxx_std(src_tu, fid, &cxx_std)

            if id->has_alias {
                if alias.size() == 0 || src_tu->module_self == &null {
                    continue
                }

                var t = OverlayTarget{}
                t.kind    = OverlayTargetKind::ModuleHandle
                t.decl    = src_tu->module_self
                t.origin  = id
                t.vis     = OverlayVisibility::Public       // a scope you named; see _fold_plain.
                t.src_fid = fid
                self._add(overlay, self._key(alias), t)
                continue
            }

            // A file's ffi imports reach most of the same headers, and a
            // second fold of one would only add each target again under
            // another origin: ffi targets never leave an entry. The origin
            // counts only on a `pub` or `prot` import, which re-exports what
            // it brings itself (target_reexports_to). A block's import has an
            // overlay of its own.
            if !id->block_scoped
                && !self._ffi_folded.insert(fid as u64).second
                && !id->is_public()
                && !id->is_protected() {
                continue
            }

            self._fold_header(id, overlay, src_tu, fid)
        }
    }

    /// Compiler/Spec/Interop.md#ffi-imports. A bodiless top-level `ffi "c" struct timezone` (or
    /// `class`, `union`) in a TU with ffi imports names the header's TAG:
    /// the one bound under the internal key a hidden tag gets (`struct
    /// timezone`, DeclImport::_bind_named), else a visible tag of that name.
    /// It is how source names a tag an ordinary name hides. No such tag in
    /// the closure leaves the declaration what it always was, a Kairo
    /// forward declaration.
    priv fn _bind_ffi_forwards(self, tu: *TranslationUnit) {
        var *syms? = tu->symbols()
        if syms == &null {
            return
        }

        var rows: [SymbolTable::Entry]
        syms->collect_entries(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            var e = rows[r]
            if e.name.kind != DeclNameKind::Identifier || is_null_addr(e.cell) {
                continue
            }

            for var i: usize = 0; i < e.cell->size(); ++i {
                var *d? = e.cell->get(i)
                if !self._is_ffi_forward(d) {
                    continue
                }

                var nm = self.sc->ctx->get_spelling(decl_name_tok(d))
                if nm.size() == 0 {
                    continue
                }

                var *tag? = self._find_header_tag(tu, nm)
                if tag != &null {
                    decl_set_ffi_tag_target(d, tag)
                }
            }
        }
    }

    priv fn _is_ffi_forward(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        if isa<ClassDecl>(d) {
            var *c = cast<ClassDecl>(d)
            return c->has_ffi_linkage()
                && !c->is_imported()
                && !c->is_this_definition
                && c->generic_params.size() == 0
        }

        if isa<StructDecl>(d) {
            var *s = cast<StructDecl>(d)
            return s->has_ffi_linkage()
                && !s->is_imported()
                && !s->is_this_definition
                && s->generic_params.size() == 0
        }

        if isa<UnionDecl>(d) {
            var *u = cast<UnionDecl>(d)
            return u->has_ffi_linkage()
                && !u->is_imported()
                && !u->is_this_definition
                && u->generic_params.size() == 0
        }

        return false
    }

    /// The imported tag named `nm` in any closure header of `tu`'s ffi
    /// imports: a hidden one first (its internal key), then a visible one.
    priv fn _find_header_tag(self, tu: *TranslationUnit, const nm: string) -> *Decl? {
        var hidden_keys: [string]
        hidden_keys.push("struct " + nm)
        hidden_keys.push("class " + nm)
        hidden_keys.push("union " + nm)
        for var pass: usize = 0; pass < 2; ++pass {
            for var i: usize = 0; i < tu->imports.size(); ++i {
                var **slot = tu->imports.at(i)
                if is_null_addr(slot) {
                    continue
                }

                var *id? = dyn_cast<ImportDecl>(*slot)
                if id == &null || !id->has_ffi_linkage() || id->resolved_fid == 0 {
                    continue
                }

                for var f: usize = 0; f < id->ffi_closure_fids.size(); ++f {
                    var fid   = id->ffi_closure_fids[f]
                    var *src? = self._source_tu(fid)
                    if src == &null {
                        continue
                    }

                    var *hsyms? = src->symbols()
                    var *imms?  = self.sc->ctx->tcm->get_imm_table_for_fid(fid)

                    if hsyms == &null || imms == &null {
                        continue
                    }

                    if pass == 0 {
                        for var k: usize = 0; k < hidden_keys.size(); ++k {
                            var *c? = SymbolTable::lookup_foreign(
                                hsyms,
                                imms,
                                hidden_keys[k],
                            )

                            if c != &null && c->size() > 0 && decl_is_ffi_tag(c->get(0)) {
                                return c->get(0)
                            }
                        }

                        continue
                    }

                    var *c? = SymbolTable::lookup_foreign(hsyms, imms, nm)
                    if c == &null {
                        continue
                    }

                    for var j: usize = 0; j < c->size(); ++j {
                        var *d? = c->get(j)
                        if decl_is_ffi_tag(d) && !isa_and_present<EnumDecl>(d) {
                            return d
                        }
                    }
                }
            }
        }

        return &null
    }

    /// Append every top-level `std` ModuleDecl of one closure header. Probed
    /// by SPELLING through the header TU's own imm table, like every other
    /// cross-TU read (hard invariant #2).
    priv fn _collect_cxx_std(self, src_tu: *TranslationUnit, fid: u32, @inout out: [*Decl]) {
        if !self._cxx_std_fids.insert(fid as u64).second {
            return
        }

        var *syms? = src_tu->symbols()
        if syms == &null {
            return
        }

        var *imms? = self.sc->ctx->tcm->get_imm_table_for_fid(fid)
        if imms == &null {
            return
        }

        var *cell? = SymbolTable::lookup_foreign(syms, imms, cxx_std_name())

        if cell == &null {
            return
        }

        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null {
                continue
            }

            if !isa<ModuleDecl>(d) { // a C++ namespace; anything
                continue
            }

            // else under that name is
            // not a scope to step into.
            // The list keeps first-seen order (what _bind_cxx binds); the
            // set only answers "already in it".
            if self._cxx_std_seen.insert(d as usize as u64).second {
                out.push(d)
            }
        }
    }

    /// Compiler/Spec/Interop.md#ffi-imports. Bind `cxx`, whose ONE member `std` is C++'s `std`.
    ///
    /// A TRANSPARENT alias: it binds a name and nothing else. The decls it
    /// reaches are the header TUs' own, they keep their own DC chains and
    /// their own paths, and codegen spells them `::std::…` exactly as it did
    /// when bare `std` reached them. It exists for one reason: bare `std`
    /// is Kairo's (`import std` binds `kairo::std`) or nothing, never C++'s.
    ///
    /// No new lookup arm. `cxx::std::cout` walks the path that already
    /// exists: `cxx` is a Module anchor (module_scopes on a ring of one
    /// yields its own scope), `std` under it is an all-module cell (§4.3's
    /// multi-scope rule), and `cout` searches every reopening. A TU with no
    /// ffi import never gets here, so `cxx::std` is an ordinary miss there.
    ///
    /// This is the one SymbolTable built outside ASTParse::_build_symbols. It
    /// holds foreign decls by REFERENCE, never copies, and is frozen before
    /// anything can read it: the same shape OverlayEntry::merged already
    /// has, so hard invariant #2 stands.
    priv fn _bind_cxx(self, overlay: *ImportOverlay, const std_mods: [*Decl], origin: *ImportDecl) {
        var at = origin->range

        // Both halves of a synthesized token belong to THIS file: the imm in
        // this TU's imm space, the range in this file, because TokenText
        // resolves the interner FROM the range's fid.
        var tok = Token()
        tok.kind  = TokenKind::LitIdentifier
        tok.range = at
        tok.imm   = self.sc->imm_table()->intern_ident_copy(cxx_root_name())

        var unsafe *tbl = self.sc->ctx->alloc_init_cleanup<SymbolTable>(
            self.sc->ctx,
        )

        var skey = self.sc->imm_table()->intern_ident_copy(cxx_std_name())
        for var i: usize = 0; i < std_mods.size(); ++i {
            tbl->append_ident(skey, std_mods[i])
        }

        tbl->freeze()

        var *tu_dc = unwrap!(self.sc->tu)
        var *md    = ModuleDecl::create(self.sc->ctx, at, tok, tu_dc)
        md->set_symbols(unsafe (tbl as *SymbolTable?))

        unwrap!(self.sc->tu)->cxx_module = md

        var t = OverlayTarget{}
        t.kind    = OverlayTargetKind::ModuleHandle
        t.decl    = md
        t.origin  = origin
        t.vis     = OverlayVisibility::Public
        t.src_fid = self.sc->ctx->fid
        self._add(overlay, self._key(cxx_root_name()), t)
    }

    /// `import cxx::...` that no file answered (FileImportIndex leaves it
    /// to this pass, import_names_cxx_overlay).
    priv fn _names_cxx(self, id: *ImportDecl) -> bool {
        if id->file_seg_count != 0 || id->path_segments.size() == 0 {
            return false
        }

        return import_names_cxx_overlay(
            id,
            self.sc->ctx->get_spelling(id->path_segments[0]),
        )
    }

    /// Compiler/Spec/Interop.md#cxxstd. `import cxx::std::vector`, its
    /// `as` form and the brace list bind the C++ entity the path names under
    /// the last segment or the alias, through _fold_cell like a named Kairo
    /// import, so the collision rules are a named import's: R016E at the
    /// import against a Kairo entity, at the use between two C++ ones.
    /// `ffi_orig` is the TU's first ffi import, for the notes.
    priv fn _resolve_cxx(self, id: *ImportDecl, overlay: *ImportOverlay, ffi_orig: *ImportDecl?) {
        var path = self._cxx_path(id, id->path_segments.size())
        // `pub` / `prot` re-export what the path binds, as on any import
        // (target_reexports_to); `cxx` itself stays the file's
        var *md? = unwrap!(self.sc->tu)->cxx_module
        if md == &null {
            var b = self.sc->diag->report(
                DiagID::R011E,
                id->range.start,
                f"failed to resolve import path '{path}'",
            )

            b.first(id->range)
            b.note(
                "'cxx::std' is the C++ standard library, there only in a file that imports a C++ header declaring it ('ffi \"c++\" import \"vector\"')",
            )

            b.emit()
            return
        }

        var nseg = id->path_segments.size()
        if nseg == 1 && !id->is_wildcard && !id->has_items {
            var b = self.sc->diag->report(
                DiagID::R053E,
                id->range.start,
                "'cxx' cannot be imported on its own: its one member is 'std'; import a name from 'cxx::std'",
            )

            b.first(id->range)->emit()
            return
        }

        if id->is_wildcard {
            self._cxx_wildcard(id->range, path)
            return
        }

        var cands: [*Decl]
        cands.push(unwrap!(md))
        for var i: usize = 1; i < nseg; ++i {
            var tok = id->path_segments[i]
            if !self._cxx_step(&cands, self._cxx_path(id, i), tok, ffi_orig) {
                return
            }
        }

        if !id->has_items {
            var last = id->path_segments[nseg - 1]
            var vis  = if (id->has_alias) => (id->alias) else => last
            self._fold_cxx(id, overlay, cands, vis, id->has_alias)
            return
        }

        for var j: usize = 0; j < id->items.size(); ++j {
            var it = id->items[j]
            if it.is_wildcard {
                self._cxx_wildcard(it.range, path)
                continue
            }

            if it.sub_path.size() == 0 {
                continue
            }

            var ic      = cands.copy()
            var at_path = path.copy()
            var ok      = true
            for var s: usize = 0; s < it.sub_path.size(); ++s {
                var tok = it.sub_path[s]
                if !self._cxx_step(&ic, at_path, tok, ffi_orig) {
                    ok = false
                    break
                }

                at_path = at_path + "::" + self.sc->ctx->get_spelling(tok)
            }

            if !ok {
                continue
            }

            var last = it.sub_path[it.sub_path.size() - 1]
            var vis  = if (it.has_alias) => (it.alias) else => last
            self._fold_cxx(id, overlay, ic, vis, it.has_alias)
        }
    }

    /// The first `n` segments of `id`'s path, as written.
    priv fn _cxx_path(self, id: *ImportDecl, n: usize) -> string {
        var out = ""
        for var i: usize = 0; i < n && i < id->path_segments.size(); ++i {
            if i > 0 {
                out = out + "::"
            }

            out = out + self.sc->ctx->get_spelling(id->path_segments[i])
        }

        return out
    }

    /// One `::` step of a cxx path: `tok` in every opening of the
    /// namespaces in `cands`, which becomes what it names. Only a namespace
    /// is stepped through, as a C++ using-declaration at namespace scope
    /// names a namespace member. False after reporting (R015E).
    priv fn _cxx_step(self,
                      @inout cands:  [*Decl],
                      const at_path: string,
                      tok:           Token,
                      ffi_orig:      *ImportDecl?) -> bool {
        var name = self.sc->ctx->get_spelling(tok)
        for var i: usize = 0; i < cands.size(); ++i {
            if !isa<ModuleDecl>(cands[i]) {
                var b = self.sc->diag->report(
                    DiagID::R015E,
                    tok.range.start,
                    f"'{at_path}' is not a namespace; '{name}' cannot be imported through it",
                )

                b.first(tok.range)
                var *d = cands[i]
                if d->range.is_valid() {
                    b.note(d->range.start, named_declared_here(at_path))->child_first(
                        d->range,
                    )
                }

                b.emit()
                return false
            }
        }

        var next: [*Decl]
        self._members_in(cands, name, &next)
        if next.size() > 0 {
            cands = next
            return true
        }

        var b = self.sc->diag->report(
            DiagID::R015E,
            tok.range.start,
            f"'{name}' is not declared in '{at_path}'",
        )

        b.first(tok.range)
        if at_path == cxx_root_name() {
            b.note("'cxx' has one member, 'std': the C++ standard library")
        } else if ffi_orig != &null {
            b.note(
                ffi_orig->range.start,
                "a C++ name is found only in the headers this file imports",
            )->child_first(ffi_orig->range)
        }

        b.emit()
        return false
    }

    /// `name` in the scopes `cands` denote, each decl once, into `out`: every
    /// opening of a module or namespace (NameLookup::module_scopes_once),
    /// else the one scope the decl owns. Each scope is probed in its own
    /// TU's identifier space (MemberLookup::in_scope).
    ///
    /// ### Returns
    /// the frozen cell when exactly one scope answered, else null.
    priv fn _members_in(self,
                        const cands: [*Decl],
                        const name:  string,
                        @inout out:  [*Decl]) -> *OverloadCell? {
        var scopes: [*DeclContext]
        var have                   = llvm::DenseSet<u64>()
        for var i: usize = 0; i < cands.size(); ++i {
            if isa<ModuleDecl>(cands[i]) {
                NameLookup::module_scopes_once(cands[i], &have, &scopes)
                continue
            }

            var *dc? = NameLookup::context_of(
                NameLookup::representative(cands[i]),
            )

            if dc != &null && have.insert(dc as usize as u64).second {
                scopes.push(unwrap!(dc))
            }
        }

        var imm = self.sc->imm_table()->intern_ident_copy(name)
        var ml  = MemberLookup(self.sc)
        return ml.in_scopes(scopes, DeclName::ident(imm), name, &out)
    }

    /// _members_in as one cell: the frozen one when a single scope answered,
    /// a new one holding the union when several did, null on a miss.
    priv fn _member_cell(self, const cands: [*Decl], const name: string) -> *OverloadCell? {
        var found:   [*Decl]
        var *frozen?         = self._members_in(cands, name, &found)
        if frozen != &null {
            return frozen
        }

        if found.size() == 0 {
            return &null
        }

        return self._new_cell(found)
    }

    /// A fresh cell holding `decls`, in order.
    priv fn _new_cell(self, const decls: [*Decl]) -> *OverloadCell {
        var *cell = unsafe (self.sc->ctx->alloc_init_cleanup<OverloadCell>() as *OverloadCell)
        for var i: usize = 0; i < decls.size(); ++i {
            cell->append(decls[i])
        }

        return cell
    }

    /// Bind what a cxx path named under `vis`. Never under `std`: a bare
    /// `std` is Kairo's standard library or nothing
    /// (Compiler/Spec/Interop.md#cxxstd).
    priv fn _fold_cxx(self,
                      id:          *ImportDecl,
                      overlay:     *ImportOverlay,
                      const cands: [*Decl],
                      vis:         Token,
                      aliased:     bool) {
        var visible = self.sc->ctx->get_spelling(vis)
        if visible.size() == 0 {
            return
        }

        if visible == cxx_std_name() {
            var what = if (aliased) => ("'as std'")
                       else => f"'import {self._cxx_path(id, id->path_segments.size())}'"
            var b = self.sc->diag->report(
                DiagID::R092E,
                vis.range.start,
                f"{what} would bind 'std', which names Kairo's standard library; import the C++ name under another name with 'as'",
            )

            b.first(vis.range)->emit()
            return
        }

        var *cell = self._new_cell(cands)
        var fid   = self.sc->ctx->fid
        var *tu?  = NameLookup::tu_of(cands[0]->lexical_dc)
        if tu != &null {
            fid = tu->fid
        }

        self._fold_cell(
            id,
            overlay,
            self._key(visible),
            cell,
            fid,
            ImportRoute::Named,
        )
    }

    /// `import cxx::std::*`, `{*}`: open (a glob over a C++ namespace
    /// would fold each name once per header that opens it), refused.
    priv fn _cxx_wildcard(self, at: SourceRange, const path: string) {
        self.sc->diag->report(
            DiagID::R093E,
            at.start,
            f"'{path}' is a C++ namespace and cannot be imported with '*': name each item, as in 'import {path}::" + "{a, b}'",
        ).first(at)->emit()
    }

    /// An imported C++ variable already held under this key. The import
    /// registry keys decls by USR across header sets, so a variable two
    /// closures both reach (glibc's `extern FILE *stdout` under <cstdio> and
    /// <string>) arrives as the SAME VariableDecl twice, not as two decls.
    /// non_function_count dedups by pointer so it is no ambiguity, but the
    /// merged cell would list it twice, and a variable has no redeclaration
    /// ring to collapse that on: ExprTyper reads two candidates as an
    /// overload set and never promotes it (EmitIR: unpromoted overload set).
    /// Returns the target held, or null.
    priv fn _held_ffi_var(self, entry: *OverlayEntry, t: OverlayTarget) -> *OverlayTarget? {
        if t.kind != OverlayTargetKind::Type || t.decl == &null {
            return &null
        }

        if !isa<VariableDecl>(t.decl) || !decl_is_ffi(t.decl) {
            return &null
        }

        for var i: usize = 0; i < entry->targets.size(); ++i {
            var *o  = &entry->targets[i]
            var *d? = o->decl
            if o->kind != OverlayTargetKind::Type || d == &null {
                continue
            }

            if d == t.decl {
                return o
            }

            if !isa<VariableDecl>(d) || !decl_is_ffi(d) {
                continue
            }

            // Distinct decls of one entity (no shared registry): same USR.
            var u = cast<VariableDecl>(t.decl)->usr.copy()
            if u.size() > 0 && u == cast<VariableDecl>(d)->usr {
                return o
            }
        }

        return &null
    }

    /// Add the target under `key`, the visible name in THIS TU's imm space,
    /// rebuild the merged candidate cell, and diagnose a fresh
    /// non-function collision exactly once (R016; a header-only collision
    /// is marked lazy instead, Compiler/Spec/Interop.md#ffi-imports).
    priv fn _add(self, overlay: *ImportOverlay, key: u32, t: OverlayTarget) {
        var *entry = overlay->entry_for(key)
        // Most names get one target, and every rule below weighs `t` against
        // another. A re-exported one carries its source overlay's `hidden`.
        if entry->targets.is_empty() {
            entry->add_target(t)
            entry->targets[0].hidden = false
            self._mark_merged(entry)
            return
        }

        // A fixpoint round re-folds what an earlier round already folded.
        if overlay->is_refolding() {
            for var i: usize = 0; i < entry->targets.size(); ++i {
                var o = entry->targets[i]
                if o.kind == t.kind && o.cell == t.cell && o.decl == t.decl {
                    return
                }
            }
        }

        // One C++ variable reached through two header closures folds once
        // (_held_ffi_var), under the import that re-exports it if one does.
        var *held? = self._held_ffi_var(entry, t)
        if held != &null {
            var *was? = held->origin
            var *now? = t.origin
            if was != &null
                && now != &null
                && !was->is_public()
                && (now->is_public() || now->is_protected()) {
                held->origin = now
            }

            return
        }

        // Shadowing a PRELUDE module handle. Two ModuleHandle targets under
        // one key UNION into a multi-scope module: non_function_count
        // exempts ModuleHandle so reopened namespaces and ffi closures work
        // (§4.3), so is_ambiguous() never fires. Left alone, a
        // user's own `import std` (or a root they named `std`) would silently
        // MERGE their namespace with `kairo::std` instead of shadowing it,
        // and nothing anywhere would say so.
        //
        // So: a real import evicts a prelude handle of the same name, and a
        // prelude handle never lands on a name a real import already bound.
        // Handles only here; the prelude's other targets yield below.
        if self._is_prelude_handle(t) {
            for var i: usize = 0; i < entry->targets.size(); ++i {
                if !self._is_prelude_handle(entry->targets[i]) {
                    return
                }
            }
        } else {
            self._drop_prelude_handles(entry)
        }

        // The prelude is consulted last: a name an import the user wrote
        // brings shadows the builtin library's, so a new public builtin
        // name never breaks a program that declares its own. A prelude
        // target yields to any other target and is kept only when it is the
        // name's sole target (a private one is then R047E, "declared
        // private", rather than an unknown name). Function sets still merge
        // into one overload set, as two imports' do.
        if self._yields_to_imports(t) {
            for var i: usize = 0; i < entry->targets.size(); ++i {
                if !self._yields_to_imports(entry->targets[i]) {
                    return
                }
            }
        } else {
            self._drop_prelude_yielders(entry)
        }

        // An import makes a name reachable, not visible: a non-function
        // target this file cannot name (another file's `priv`, a `prot` of
        // another module) yields to a target of another entity, and is kept
        // only when nothing else holds the name, so the use is R047E. Two
        // privates of different files never collide here.
        if self._yields_as_hidden(t, entry) {
            return
        }

        self._drop_hidden_rivals(entry, t)

        // A named import beats a wildcard one: `import a::C` beside
        // `import b::*` means a's C, with nothing to report. Only between
        // distinct entities: one entity reached both ways keeps both
        // targets, since either may be the one a `pub` edge re-exports.
        for var i: usize = 0; i < entry->targets.size(); ++i {
            if self._yields_to_named(t, entry->targets[i]) {
                return
            }
        }

        self._drop_wildcard_rivals(entry, t)

        entry->add_target(t)

        // C++ tag hiding across headers: a tag one header declares and an
        // ordinary name another declares (glibc: `struct timezone` in
        // <sys/time.h>, `timezone` in <time.h>) meet here, not in any one
        // header's table.
        self._apply_hiding(entry)

        // Rebuild the merged view: union every function-set target's decls, and
        // include a single non-function target's decl. (On ambiguity the merged
        // cell still holds something so lookup never crashes; the error below
        // is the authoritative signal.)
        self._mark_merged(entry)

        if !entry->is_ambiguous() {
            entry->lazy = false
            return
        }

        // Every colliding entity from a header or a wildcard import: the
        // duplicate alone is no error, a header set routinely declares names
        // nobody uses and two wildcards often share one. N / T report it at
        // the use (MemberLookup::report_lazy_ambiguity).
        if self._collision_waits_for_use(entry) {
            entry->lazy = true
            return
        }

        entry->lazy = false

        // A named Kairo import takes part: the import itself is the mistake.
        if entry->reported {
            return
        }

        // Blame an import the user WROTE. The builtin prelude is synthesized
        // at 1:1; a user `ImmBigInt` colliding with builtin's was reported
        // there, on a line that names nothing.
        var *d? = self._blame_import(entry, t)
        if d != &null {
            entry->reported = true
            // Contained, not a hard stop: every use of the name is poisoned
            // where it is looked up (MemberLookup::report_use_ambiguity), so
            // nothing downstream binds a guess. Stopping the TU instead left
            // every signature in it unresolved: `ctx->alloc<T>()` in each
            // importer of ASTContext failed over an unrelated `ImmBigInt`.
            self.sc->contained_errors += 1
            var visible = self.sc->imm_table()->get_ident(key)
            var b = self.sc->diag->report(
                DiagID::R016E,
                d->range.start,
                f"ambiguous import: '{visible}' names more than one non-function symbol",
            )

            b.first(d->range)
            var seen: [*Decl]
            for var i: usize = 0; i < entry->targets.size(); ++i {
                var o = entry->targets[i]
                if o.kind != OverlayTargetKind::Type || o.hidden || o.decl == &null {
                    continue
                }

                var dup = false
                for var j: usize = 0; j < seen.size(); ++j {
                    if seen[j] == o.decl {
                        dup = true
                        break
                    }
                }

                if dup {
                    continue
                }

                seen.push(o.decl)
                var what = MemberLookup::kind_word(o.decl)
                b.note(
                    DiagCode(DiagID::R016N),
                    o.decl->range.start,
                    f"'{visible}' could be the {what} declared here",
                )->child_first(o.decl->range)
            }

            b.emit()
        }
    }

    /// The ImportDecl an eager R016E is reported at: `t`'s own unless that
    /// is the synthesized prelude import, then the first written import
    /// among the entry's targets. Null when neither exists.
    priv fn _blame_import(self, entry: *OverlayEntry, t: OverlayTarget) -> *ImportDecl? {
        var *d? = dyn_cast_if_present<ImportDecl>(t.origin)
        if d != &null && !d->is_prelude {
            return d
        }

        for var i: usize = 0; i < entry->targets.size(); ++i {
            var *o? = dyn_cast_if_present<ImportDecl>(entry->targets[i].origin)
            if o != &null && !o->is_prelude {
                return o
            }
        }

        return d
    }

    /// Mark every Type target C++ would hide: an imported tag beside an
    /// imported ordinary name (another Type target, or an imported function
    /// set), and a `typedef struct X X` beside its own tag (one entity).
    /// Recomputed from scratch on every add; targets only ever accumulate.
    priv fn _apply_hiding(self, entry: *OverlayEntry) {
        var n = entry->targets.size()
        for var i: usize = 0; i < n; ++i {
            var *ti = &entry->targets[i]
            ti->hidden = false
            if ti->kind != OverlayTargetKind::Type {
                continue
            }

            var *d? = ti->decl
            if d == &null || !decl_is_ffi(d) {
                continue
            }

            // Every Type target of one decl gets one answer: the pairs below
            // skip targets of that same decl, so each sees the same others.
            // An entry reached through N header closures holds N of them;
            // copy the first one's flag instead of redoing its row.
            var copied = false
            for var k: usize = 0; k < i; ++k {
                var *tk = &entry->targets[k]
                if tk->kind == OverlayTargetKind::Type && tk->decl == d {
                    ti->hidden = tk->hidden
                    copied     = true
                    break
                }
            }

            if copied {
                continue
            }

            for var j: usize = 0; j < n; ++j {
                if i == j {
                    continue
                }

                var *o = &entry->targets[j] // no copy per pair: this loop is quadratic in the entry
                if o->kind == OverlayTargetKind::FunctionSet {
                    if decl_is_ffi_tag(d)
                        && o->cell != &null
                        && unwrap!(o->cell)->size() > 0
                        && decl_is_ffi(unwrap!(o->cell)->get(0)) {
                        ti->hidden = true
                        break
                    }

                    continue
                }

                if o->kind != OverlayTargetKind::Type {
                    continue
                }

                if o->decl == &null || o->decl == d {
                    continue
                }

                if decl_is_ffi_tag(d) && decl_ffi_hides_tag(o->decl, d) {
                    ti->hidden = true
                    break
                }

                if decl_is_ffi_tag(o->decl) && decl_is_ffi_typedef_of(d, o->decl) {
                    ti->hidden = true
                    break
                }
            }
        }
    }

    /// True when every entity in an ambiguous entry's collision came from
    /// a header or through a Kairo wildcard import, or from the builtin
    /// prelude beside at least one of those. The prelude is part of every
    /// TU, so a header that merely declares a builtin's name (zlib's
    /// `typedef unsigned char Byte`) is no import the user wrote wrong:
    /// reported eagerly, it killed the whole header over a name nothing
    /// used. A foreign collision and a wildcard one are both errors only
    /// at a use (docs c-cpp-calling and imports, R016E).
    priv fn _collision_waits_for_use(self, entry: *OverlayEntry) -> bool {
        var any_late    = false
        var any_prelude = false
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var t = entry->targets[i]
            if t.kind != OverlayTargetKind::Type {
                continue
            }

            if t.hidden || t.decl == &null {
                continue
            }

            if decl_is_ffi(t.decl) {
                any_late = true
                continue
            }

            var *o? = dyn_cast_if_present<ImportDecl>(t.origin)
            if o != &null && (!o->is_prelude) && t.route == ImportRoute::Wildcard {
                any_late = true
                continue
            }

            if o == &null || (!o->is_prelude) {
                return false
            }

            any_prelude = true
        }

        return any_late || (!any_prelude)
    }

    /// `w`, a non-function target a wildcard folded, yields to `named`, one
    /// a named import folded, of another entity.
    priv fn _yields_to_named(self, w: OverlayTarget, named: OverlayTarget) -> bool {
        return w.route == ImportRoute::Wildcard
            && w.kind == OverlayTargetKind::Type
            && named.route == ImportRoute::Named
            && named.kind == OverlayTargetKind::Type
            && w.decl != named.decl
    }

    /// Drops every target of `entry` that yields to `t` (_yields_to_named).
    priv fn _drop_wildcard_rivals(self, entry: *OverlayEntry, t: OverlayTarget) {
        // Look before copying: almost no entry holds a rival.
        var any = false
        for var i: usize = 0; i < entry->targets.size(); ++i {
            if self._yields_to_named(entry->targets[i], t) {
                any = true
                break
            }
        }

        if !any {
            return
        }

        var keep: [OverlayTarget]
        for var i: usize = 0; i < entry->targets.size(); ++i {
            if !self._yields_to_named(entry->targets[i], t) {
                keep.push(entry->targets[i])
            }
        }

        keep.shrink_to_fit() // the entry keeps a block the size of what it keeps
        entry->targets = std::move(keep)
    }

    /// `t` is a non-function target this TU cannot name
    /// (overlay_target_visible).
    priv fn _is_hidden_here(self, t: OverlayTarget) -> bool {
        return t.kind == OverlayTargetKind::Type
            && t.decl != &null
            && !overlay_target_visible(&t, self.sc->tu)
    }

    /// `t` is hidden here and `entry` already holds a target of another
    /// entity: the name already has an answer, and `t` adds nothing to it but
    /// a false R016E.
    priv fn _yields_as_hidden(self, t: OverlayTarget, entry: *OverlayEntry) -> bool {
        if !self._is_hidden_here(t) {
            return false
        }

        for var i: usize = 0; i < entry->targets.size(); ++i {
            var o = entry->targets[i]
            if o.kind == OverlayTargetKind::ModuleHandle {
                continue
            }

            if overlay_target_decl(&o) != t.decl {
                return true
            }
        }

        return false
    }

    /// `t` can be named here: drop every hidden target of another entity,
    /// folded before `t` arrived.
    priv fn _drop_hidden_rivals(self, entry: *OverlayEntry, t: OverlayTarget) {
        if t.kind == OverlayTargetKind::ModuleHandle || self._is_hidden_here(t) {
            return
        }

        var *td? = overlay_target_decl(&t)
        // Look before copying: almost no entry holds a hidden rival.
        var any = false
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var o = entry->targets[i]
            if self._is_hidden_here(o) && o.decl != td {
                any = true
                break
            }
        }

        if !any {
            return
        }

        var keep: [OverlayTarget]
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var o = entry->targets[i]
            if !(self._is_hidden_here(o) && o.decl != td) {
                keep.push(o)
            }
        }

        keep.shrink_to_fit() // the entry keeps a block the size of what it keeps
        entry->targets = std::move(keep)
    }

    /// A module handle bound by an injected prelude import, as opposed to one
    /// the TU actually wrote.
    priv fn _is_prelude_handle(self, t: OverlayTarget) -> bool {
        if t.kind != OverlayTargetKind::ModuleHandle {
            return false
        }

        var *o? = dyn_cast_if_present<ImportDecl>(t.origin)
        if o == &null {
            return false
        }

        return o->is_prelude
    }

    priv fn _yields_to_imports(self, t: OverlayTarget) -> bool {
        var *o? = dyn_cast_if_present<ImportDecl>(t.origin)
        if o == &null || !o->is_prelude {
            return false
        }

        return t.vis == OverlayVisibility::Private || t.kind != OverlayTargetKind::FunctionSet
    }

    priv fn _drop_prelude_yielders(self, entry: *OverlayEntry) {
        var any = false
        for var i: usize = 0; i < entry->targets.size(); ++i {
            if self._yields_to_imports(entry->targets[i]) {
                any = true
                break
            }
        }

        if !any {
            return
        }

        var keep: [OverlayTarget]
        for var i: usize = 0; i < entry->targets.size(); ++i {
            if !self._yields_to_imports(entry->targets[i]) {
                keep.push(entry->targets[i])
            }
        }

        keep.shrink_to_fit() // the entry keeps a block the size of what it keeps
        entry->targets = std::move(keep)
    }

    priv fn _drop_prelude_handles(self, entry: *OverlayEntry) {
        // Look before copying: almost no entry holds a prelude handle, and
        // copying every target into a fresh vector per _add was the cost.
        var any = false
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var *t = &entry->targets[i]
            if t->kind == OverlayTargetKind::ModuleHandle && self._is_prelude_handle(*t) {
                any = true
                break
            }
        }

        if !any {
            return
        }

        var keep: [OverlayTarget]
        for var i: usize = 0; i < entry->targets.size(); ++i {
            if self._is_prelude_handle(entry->targets[i]) {
                continue
            }

            keep.push(entry->targets[i])
        }

        keep.shrink_to_fit() // the entry keeps a block the size of what it keeps
        entry->targets = std::move(keep)
    }

    priv fn _mark_merged(self, entry: *OverlayEntry) {
        if self._merge_set.insert(entry as usize as u64).second {
            self._merge_list.push(entry)
        }
    }

    /// Rebuild every entry _mark_merged collected. The cells it reads are
    /// the source tables', which nothing appends to while I runs, so the
    /// result is the one a rebuild after each add left behind.
    priv fn _flush_merged(self) {
        for var i: usize = 0; i < self._merge_list.size(); ++i {
            self._rebuild_merged(self._merge_list[i])
        }

        self._merge_list.clear()
        self._merge_set.clear()
    }

    priv fn _rebuild_merged(self, entry: *OverlayEntry) {
        // Reset and refill. Rebuild in place by constructing a fresh cell and
        // re-appending each target's decls.
        entry->merged = OverloadCell()
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var t = entry->targets[i]
            if t.hidden {
                continue
            }

            if t.kind == OverlayTargetKind::FunctionSet {
                if t.cell == &null {
                    continue
                }

                for var k: usize = 0; k < t.cell->size(); ++k {
                    var *d? = t.cell->get(k)
                    if d != &null {
                        entry->merged.append(d)
                    }
                }
            } else if t.kind == OverlayTargetKind::Type
                || t.kind == OverlayTargetKind::ModuleHandle {
                // A module handle is a real ModuleDecl (a Kairo file's, or a
                // C++ header's under an ffi alias): a legitimate lookup answer,
                // a name denoting a scope. One entity reached by two routes
                // (`import b::*` with b's `pub import a::*`, beside
                // `import a::*`) holds two targets, either of which a `pub`
                // edge may re-export; the cell lists it once, or lookup
                // reads a constant as a two-candidate overload set.
                if t.decl != &null && !entry->merged.holds(unwrap!(t.decl)) {
                    entry->merged.append(unwrap!(t.decl))
                }
            }
        }
    }

    priv fn _source_tu(self, fid: u32) -> *TranslationUnit? {
        var *ctx? = self.sc->g->get_context(fid)
        if ctx == &null {
            return &null
        }

        return ctx->tu
    }

    /// The FILE the import resolved to, spelled for a diagnostic: the last
    /// segment the PP consumed to reach it.
    priv fn _module_display_name(self, id: *ImportDecl) -> string {
        var n = (id->file_seg_count as usize)
        if n == 0 || n > id->path_segments.size() {
            n = id->path_segments.size()
        }

        if n == 0 {
            return "the imported module"
        }

        return self.sc->ctx->get_spelling(id->path_segments[n - 1])
    }

    /// The name a plain/aliased import binds: alias if present, else last seg.
    priv fn _handle_name(self, id: *ImportDecl) -> string {
        if id->has_alias {
            return self.sc->ctx->get_spelling(id->alias)
        }

        if id->path_segments.size() == 0 {
            return ""
        }

        return self.sc->ctx->get_spelling(
            id->path_segments[id->path_segments.size() - 1],
        )
    }

    /// A cell is a function set iff every decl in it is a FunctionDecl. A mixed
    /// or non-function cell is treated as a (non-unionable) type target.
    priv fn _is_function_cell(self, cell: *OverloadCell?) -> bool {
        if cell == &null || cell->size() == 0 {
            return false
        }

        for var i: usize = 0; i < cell->size(); ++i {
            if !isa_and_present<FunctionDecl>(cell->get(i)) {
                return false
            }
        }

        return true
    }

    /// `cell`, a scope an import path steps through (`cache` in `import
    /// a::cache::f`, the block of `import a::cache::*`), is visible from this
    /// file; else R047E at the step. A `pub` member doesn't lift its scope:
    /// a `priv` block, or a `prot` one outside its module, hides all of it.
    /// `quiet` answers with no report.
    priv fn _step_visible(self,
                          cell:       *OverloadCell,
                          const name: string,
                          at:         SourceRange,
                          quiet:      bool = false) -> bool {
        var t = OverlayTarget{}
        t.vis  = self._cell_vis(cell)
        t.decl = cell->get(0)
        if overlay_target_visible(&t, self.sc->tu) || overlay_target_tu(&t) == self.sc->tu {
            return true
        }

        if quiet {
            return false
        }

        report_not_visible(
            self.sc,
            &t,
            name,
            f"'{name}' ",
            ", so nothing in it can be imported here",
            at,
        )

        return false
    }

    /// Carried visibility for a folded decl: the DECL's own visibility (the
    /// fact N reads to emit "exists but priv/prot"). A decl that writes none
    /// is what its file's default makes it (AST/VisibilityFacts.k: `priv`,
    /// `prot` in a module, Public for builtin and
    /// std), and a header's entities carry no Kairo visibility at all,
    /// which is Public. Falling back to the import edge's own
    /// visibility instead (private unless written `pub import`) made
    /// every unannotated function or class reached through a plain
    /// `import m::*` R047E at its first use in an expression (the same
    /// mistake §2.3 records for module handles); whether the edge re-exports
    /// is answered from `origin` (§4.4), never from this fact.
    priv fn _cell_vis(self, cell: *OverloadCell) -> OverlayVisibility {
        var *d? = cell->get(0)
        if d != &null {
            if d->is_private() {
                return OverlayVisibility::Private
            }

            if d->is_protected() {
                return OverlayVisibility::Protected
            }

            if d->visibility == VisibilityKind::None {
                var dv = default_visibility_of(d)
                if dv == VisibilityKind::Private {
                    return OverlayVisibility::Private
                }

                if dv == VisibilityKind::Protected {
                    return OverlayVisibility::Protected
                }
            }
        }

        return OverlayVisibility::Public
    }
}

/// R047E, the one report of an imported name that exists but is out of
/// reach from `sc`'s file, at a use of it (N) or at an import path's step
/// (I): `head`, why (written `priv`, written `prot` outside its module, or
/// its file's default), then `tail`. Note at the declaration, a fix-it
/// making it `pub`, and SC272W chained when a `prot` failed for want of a
/// module.k.
pub fn report_not_visible(sc:         *SemaContext,
                          t:          *OverlayTarget,
                          const nm:   string,
                          const head: string,
                          const tail: string,
                          at:         SourceRange) {
    var *d?       = overlay_target_decl(t)
    var *home?    = overlay_target_tu(t)
    var in_module = !tu_module_dir(home).is_empty()
    var is_prot   = t->vis == OverlayVisibility::Protected

    var msg = head.copy()
    msg.push_string(overlay_target_hidden_why(t))
    msg.push_string(tail)

    var b = sc->diag->report(DiagID::R047E, at.start, msg.copy())
    b.first(at)
    if d != &null && d->range.is_valid() {
        var nt = decl_name_tok(d).range
        b.note(DiagCode(DiagID::R047N), nt.start, named_declared_here(nm))->child_first(
            nt,
        )

        b.fix_make_pub(d->visibility_range(), d->range.start, nm)
    }

    if is_prot && !in_module {
        b.warning(
            DiagCode(DiagID::SC272W),
            at.start,
            f"'{nm}' is 'prot', but its file has no module.k above it, so it is shared with no other file; add a module.k to the directory that should share it",
        )->child_first(at)
    }

    b.emit()
}

/// How many times a file may name one module by its full path, with no
/// import of it, before R079W asks for the import.
pub const QUALIFIED_USES_SILENT: usize = 3

/// The files `id` of `tu` resolved to: resolved_fid, then the other files
/// of a module several files pin (Compiler/Spec/Imports.md#module-pinning),
/// each of which the walk gave an edge of `id`'s own (PPWalker).
pub fn import_fids(tu: *TranslationUnit?, id: *ImportDecl) -> [u32] {
    var out: [u32]
    out.push(id->resolved_fid)
    if tu == &null || !tu->shares_module {
        return out
    }

    for var i: usize = 0; i < tu->import_edges.size(); ++i {
        var *e = tu->import_edges.get(i)
        if e->decl == &null || unwrap!(e->decl) != id {
            continue
        }

        var have = false
        for *f in out {
            have = have || *f == e->target_fid
        }

        if !have {
            out.push(e->target_fid)
        }
    }

    return out
}

/// What qualified_head matched: the module a path names with no import.
pub struct QualifiedHead {
    var decl:   *Decl?       = null ///< the module's file (its module_self).
    var origin: *ImportDecl? = null ///< the walk's import of it.
    var count:  usize        = 0 ///< the leading names of the path the module spans.
    var decls:  [*Decl] ///< every file's module_self, `decl` first: a pinned module is several files.
}

/// `segs`, a `::` path as written (`std`, `io`, `println`), against the
/// modules `sc`'s file names by full path without importing them (the
/// walk's imports with a qualified_path): the longest whose path is a
/// prefix of `segs`. N asks for an expression head nothing else binds, T
/// for a type head; each binds the head and the module's other names to
/// the module's file, and walks the rest as members of it, of every file
/// when several pin the module (`decls`), as an import of it does.
pub fn qualified_head(sc: *SemaContext, const segs: [string]) -> QualifiedHead {
    var out  = QualifiedHead{}
    var *tu? = sc->tu
    if tu == &null || segs.size() < 2 {
        return out
    }

    var prefixes: [string]
    var prefix             = ""
    for var i: usize = 0; i < segs.size(); ++i {
        if i > 0 {
            prefix += "::"
        }

        prefix += segs[i]
        prefixes.push(prefix.copy())
    }

    for var i: usize = 0; i < tu->imports.size(); ++i {
        var *id? = dyn_cast_if_present<ImportDecl>(*tu->imports.get(i))
        if id == &null || id->qualified_path.is_empty() {
            continue
        }

        for var j: usize = out.count; j < prefixes.size(); ++j {
            if prefixes[j] != id->qualified_path {
                continue
            }

            var mods: [*Decl]
            for *f in import_fids(tu, id) {
                var *ctx? = sc->g->get_context(*f)
                if ctx != &null && ctx->tu != &null && unwrap!(ctx->tu)->module_self != &null {
                    mods.push(unwrap!(unwrap!(ctx->tu)->module_self))
                }
            }

            if mods.size() == 0 {
                break
            }

            out.decl   = mods[0]
            out.decls  = mods
            out.origin = id
            out.count  = j + 1
            break
        }
    }

    return out
}

/// A path with no import that leads to a file only by its place, when the
/// file pins its own module path: R001E at `at`, as an import of the path is
/// (FileImportIndex). The path still binds, so its uses do not cascade.
pub fn report_pinned_place(sc: *SemaContext, const q: QualifiedHead, at: SourceRange) {
    var *res? = sc->ctx->resolver
    var *tu?  = sc->tu
    if q.origin == &null || res == &null || tu == &null {
        return
    }

    var fid  = unwrap!(q.origin)->resolved_fid
    var file = Path(sc->ctx->sm->get_filename(fid))
    if !unwrap!(res)->pins_itself(file) {
        return
    }

    var written  = unwrap!(q.origin)->qualified_path.copy()
    var dir      = sc->ctx->sm->get_file_dir(tu->fid)
    var anchored = written.starts_with("self::")
    var segs = split_module_name(
        if (anchored) => (written[6..].copy()) else => written.copy(),
    )

    var rr = if (anchored) => (unwrap!(res)->resolve_module_in(segs, dir))
                   else => unwrap!(res)->resolve_module_rel(segs, dir, true)
    if !rr.by_place || sc->ctx->sm->find_fid(rr.path) != fid {
        return
    }

    var why = unwrap!(res)->pinned_place_refusal(file, written)
    sc->diag->report(DiagID::R001E, at.start, why).first(at)->emit()
}

/// A written import of `tu`'s file is of the module `origin`, the walk's
/// import, is of: one of its edges reaches a file of that module, an item of
/// its brace list spells the module (`import std::{io}`), or it is a glob of
/// the module's parent (`import std::*`), which binds the module's name.
priv fn file_imports(sc: *SemaContext, tu: *TranslationUnit, origin: *ImportDecl) -> bool {
    var fids = import_fids(tu, origin)
    for var i: usize = 0; i < tu->import_edges.size(); ++i {
        var *d? = tu->import_edges.get(i)->decl
        if d != &null
            && !d->is_prelude
            && !d->untaken
            && tu->import_edges.get(i)->target_fid in fids {
            return true
        }
    }

    for var i: usize = 0; i < tu->imports.size(); ++i {
        var *id? = dyn_cast_if_present<ImportDecl>(*tu->imports.get(i))
        if id == &null || id->is_prelude || id->untaken {
            continue
        }

        var base = ""
        for var s: usize = 0; s < id->path_segments.size(); ++s {
            base += sc->ctx->get_spelling(id->path_segments[s])
            base += "::"
        }

        if id->is_wildcard && origin->qualified_path.starts_with(base) {
            var leaf = ""
            leaf += origin->qualified_path[base.size()..origin->qualified_path.size()]
            if !("::" in leaf) {
                return true
            }
        }

        for var k: usize = 0; k < id->items.size(); ++k {
            var item = id->items[k]
            var path = base.copy()
            for var s: usize = 0; s < item.sub_path.size(); ++s {
                if s > 0 {
                    path += "::"
                }

                path += sc->ctx->get_spelling(item.sub_path[s])
            }

            if path == origin->qualified_path {
                return true
            }
        }
    }

    return false
}

/// R079W: one module named by its full path, with no import of it, more
/// than QUALIFIED_USES_SILENT times in `sc`'s file. One report per module,
/// at the first use past the limit, with a note at each use before it. The
/// fix-it adds the import and shortens every use it can, unless the name
/// the import binds already means something at file scope, where the
/// import would collide with it. Run once T has bound the type heads.
pub fn report_qualified_uses(sc: *SemaContext) {
    var *tu?  = sc->tu
    var *uses = &sc->lookup.qualified_uses
    if tu == &null || uses->size() <= QUALIFIED_USES_SILENT {
        return
    }

    var done: [*ImportDecl?]
    for var i: usize = 0; i < uses->size(); ++i {
        var *o? = (*uses)[i].origin
        if o == &null {
            continue
        }

        var seen = false
        for var k: usize = 0; k < done.size() && !seen; ++k {
            seen = done[k] == o
        }

        if seen {
            continue
        }

        done.push(o)
        if file_imports(sc, unwrap!(tu), unwrap!(o)) {
            continue
        }

        // this module's uses, in source order: N and T each record theirs
        var mine: [usize]
        for var j: usize = i; j < uses->size(); ++j {
            if (*uses)[j].origin != o {
                continue
            }

            mine.push(j)
            var at = mine.size() - 1
            while at > 0
                && (*uses)[mine[at - 1]].at.start.raw() > (*uses)[mine[at]].at.start.raw() {
                var t = mine[at - 1]
                mine[at - 1] = mine[at]
                mine[at]     = t
                at -= 1
            }
        }

        if mine.size() <= QUALIFIED_USES_SILENT {
            continue
        }

        // the name `import <path>` binds: the path's last name
        var path         = unwrap!(o)->qualified_path.copy()
        var start: usize = 0
        for var c: usize = 0; c + 1 < path.size(); ++c {
            if path.data()[c] == (':' as u8) && path.data()[c + 1] == (':' as u8) {
                start = c + 2
            }
        }

        var name = ""
        name += path[start..path.size()]

        var *nth = &(*uses)[mine[QUALIFIED_USES_SILENT]]
        var b = sc->diag->report(
            DiagID::R079W,
            nth->at.start,
            f"'{path}' is named by its full path {mine.size()} times in this file, with no import of it",
        )

        b.first(nth->at)
        for var k: usize = 0; k < QUALIFIED_USES_SILENT; ++k {
            var *u = &(*uses)[mine[k]]
            b.note(
                DiagCode(DiagID::R079N),
                u->at.start,
                "named by its full path here",
            )->child_first(u->at)
        }

        var file_dc: *DeclContext? = sc->tu
        var imm                    = sc->imm_table()->find_ident(name)
        var taken = imm != u32::MAX && sc->lookup.unqualified(file_dc, DeclName::ident(imm)).found()
        if !taken {
            insert_import_fixit(sc, &b, unwrap!(tu), f"import {path}")
            for var k: usize = 0; k < mine.size(); ++k {
                b.remove((*uses)[mine[k]].cut, f"write '{name}::'")
            }
        }

        b.emit()
    }
}
