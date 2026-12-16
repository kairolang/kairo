/// --- The Kairo Project --------------- Preprocessor/FileImportIndex.k --- ///
///
///   FileImportIndex: one file's resolved imports, built in the PP walk.
///
///   The ImportDecl nodes are the authority (they live in the TU for klib);
///   this index is a lookup accelerator over them, plus the resolution results
///   (source fids / scopes) the macro resolver needs.
///
///   A single-item macro import (`import Foo::mac!`) and the braced form
///   (`import Foo::{mac!}`) both register `mac` (or its alias) in `named`, so a
///   bare `mac!` resolves after either.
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
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::DeclFacts::import_names_cxx_overlay
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Declarations::{
    ImportDecl,
    ImportKind,
}
import AST::VisibilityFacts::{
    module_dir_of_path,
    not_visible_reason,
}
import Config::LibraryRoots::library_roots
import Config::Preprocessor::PreprocessorOptions
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Engine::DiagEngine
import Diagnostic::NoteText::named_declared_here
import Diagnostic::Registry::DiagID
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Preprocessor::ImportPlace::{
    drop_importer,
    join_import_segments,
    resolve_import_place,
}
import Preprocessor::MacroTable::{
    MacroEntry,
    MacroTable,
}
import Preprocessor::PreprocessorSymbolTable::{
    PreprocessorSymbolTable,
    SymbolID,
}
import Resolution::ImportProbe::ImportResolver
import Resolution::ModulePath::ModulePath
import Support::Ascii::copy_strings
import Support::FileIO::Path::Path
import Support::Spelling::{
    closest_spellings,
    quoted_alternatives,
}
import Token::IdentifierToken::IdentifierToken
import Token::Token::Token
import Token::TokenCacheManager::TokenCacheManager
import Token::TokenText::TokenText

pub class FileImportIndex {
    /// alias-name -> resolved macro entry (bare-name macro imports). Both
    /// maps are keyed `sym as u64` (a u32 key would reserve two SymbolIDs as
    /// DenseMap's empty/tombstone) and are only probed, never iterated.
    pub var named: llvm::DenseMap<u64, *MacroEntry>

    /// resolved source scopes for wildcard imports (`import Foo::*`)
    pub var wildcards: [ModulePath]

    /// module aliases for QUALIFIED invocation (`import Foo` -> Foo::mac!,
    /// `import Foo as f` -> f::mac!)
    pub var module_aliases: llvm::DenseMap<u64, ModulePath>

    /// The other files of the module the last record() resolved, when
    /// several files pin its path (ImportPlace::extra_fids): the walk gives
    /// each an import edge beside the one to the returned fid.
    pub var extra_fids: [u32]

    /// Items imported WITHOUT a `!` (`import Foo::mac`, `import Foo::{mac}`):
    /// a declaration's spelling, which R013E reads only when a macro of
    /// that name is unknown (bare_macro_import), to say the import needed
    /// the `!`. Never consulted on a successful lookup.
    struct BareItem {
        var name:  SymbolID
        var scope: ModulePath
        var at:    SourceRange
    }

    priv var _bare: [Self::BareItem]

    /// A named macro import that always takes effect: in no block and no
    /// `eval if` branch still open. Two naming different macros alike are
    /// R016E.
    struct Named {
        var name:  SymbolID
        var entry: *MacroEntry
        var at:    SourceRange
    }

    priv var _fixed: [Self::Named]

    /// How far a block import's bindings reach back (mark, rewind).
    pub struct Mark {
        var named:     usize = 0
        var aliases:   usize = 0
        var wildcards: usize = 0
    }

    /// The bindings block imports covered, newest last, for rewind to put
    /// back: an import inside a block is seen only in that block.
    struct CoveredName {
        var name:  SymbolID
        var prior: *MacroEntry?
    }

    struct CoveredAlias {
        var name:  SymbolID
        var had:   bool       = false
        var scope: ModulePath
    }

    priv var _covered_names:   [Self::CoveredName]
    priv var _covered_aliases: [Self::CoveredAlias]

    priv var _sym:  *PreprocessorSymbolTable
    priv var _sm:   *SourceManager
    priv var _tcm:  *TokenCacheManager
    priv var _res:  *ImportResolver
    priv var _tbl:  *MacroTable
    priv var _diag: *DiagEngine
    priv var _fid:  u32

    /// record_reexports: only the re-export edges, nothing reported
    priv var _reexports_only: bool = false

    /// This file's own directory: where `import self::x` looks, and the
    /// plain form's migration fallback (see _resolve).
    priv var _dir:     Path
    priv var _has_dir: bool = false

    /// Per row of library_roots(): the flags took that library out of the
    /// build, so an import of it is an ordinary unresolved import.
    priv var _taken_out: [bool]

    fn FileImportIndex(self,
                       sym:        *PreprocessorSymbolTable,
                       sm:         *SourceManager,
                       tcm:        *TokenCacheManager,
                       res:        *ImportResolver,
                       tbl:        *MacroTable,
                       diag:       *DiagEngine,
                       fid:        u32,
                       const opts: PreprocessorOptions) {
        self._sym  = sym
        self._sm   = sm
        self._tcm  = tcm
        self._res  = res
        self._tbl  = tbl
        self._diag = diag
        self._fid  = fid
        for *row in *library_roots() {
            self._taken_out.push(opts.removes(row->gate))
        }

        self._dir     = sm->get_file_dir(fid)
        self._has_dir = self._dir.full_path().size() > 0
    }

    /// Where the bindings stand before a block import.
    fn mark(self) -> Self::Mark {
        var m = Self::Mark{}
        m.named     = self._covered_names.size()
        m.aliases   = self._covered_aliases.size()
        m.wildcards = self.wildcards.size()
        return m
    }

    /// Drops what was bound since `m`, at the close of the block.
    fn rewind(self, const m: Self::Mark) {
        while self.wildcards.size() > m.wildcards {
            self.wildcards.pop()
        }

        while self._covered_names.size() > m.named {
            var *c = &self._covered_names[self._covered_names.size() - 1]
            if c->prior == &null {
                self.named.erase(c->name as u64)
            } else {
                self.named[c->name as u64] = unwrap!(c->prior)
            }

            self._covered_names.pop()
        }

        while self._covered_aliases.size() > m.aliases {
            var *c = &self._covered_aliases[self._covered_aliases.size() - 1]
            if c->had {
                self.module_aliases[c->name as u64] = c->scope.copy()
            } else {
                self.module_aliases.erase(c->name as u64)
            }

            self._covered_aliases.pop()
        }
    }

    /// Binds the bare name `name!`; `block`: until the block closes.
    priv fn _bind_named(self, name: SymbolID, entry: *MacroEntry, block: bool) {
        if block {
            var c = Self::CoveredName{}
            c.name = name
            var it = self.named.find(name as u64)
            if it != self.named.end() {
                c.prior = it->second
            }

            self._covered_names.push(c)
        }

        self.named[name as u64] = entry
    }

    /// Binds the module alias `name` of `name::mac!`; `block` as above.
    priv fn _bind_alias(self, name: SymbolID, const scope: ModulePath, block: bool) {
        if block {
            var c = Self::CoveredAlias{}
            c.name = name
            var it = self.module_aliases.find(name as u64)
            if it != self.module_aliases.end() {
                c.had   = true
                c.scope = it->second.copy()
            }

            self._covered_aliases.push(c)
        }

        self.module_aliases[name as u64] = scope.copy()
    }

    priv fn _spell(self, t: Token) -> string {
        return TokenText::spelling(t, self._tcm)
    }

    /// resolves an ImportDecl and records its macro-relevant surface.
    /// ffi imports are never passed here (walk skips them).
    /// Returns the resolved source-module fid (0 = unresolved), and stamps it
    /// onto `id->resolved_fid` as the one writer of that fact. The caller
    /// (Preprocessor::_handle_import) turns a non-zero return into a TU import
    /// edge; a zero return contributes no edge.
    ///
    /// `from` is the scope the import is written in: a `pub` import's
    /// macros are re-exported under it (_reexport).
    ///
    /// `dead`: the import is in an `eval if` branch decided false. It binds no
    /// macro and re-exports none, but must still resolve (language/eval.mdx,
    /// Eval If), and a macro it names is still checked. One that is no macro
    /// import is marked ImportDecl::untaken: naming a module, its alias or all
    /// of it (`m::*`) it is only resolved; naming something in the module
    /// (`m::f`) it keeps its edge, so phase I can check its names.
    ///
    /// `open`: the import is in an `eval if` branch only Sema decides.
    fn record(self,
              id:         *ImportDecl,
              const from: ModulePath,
              dead:       bool = false,
              open:       bool = false) -> u32 {
        self.extra_fids.clear()

        var untaken = dead && !id->last_seg_is_macro
        var always  = !open && !id->block_scoped
        /// ## base path segments -> strings
        var segs: [string]
        for var i: usize = 0; i < id->path_segments.size(); ++i {
            segs.push(self._spell(id->path_segments[i]))
        }

        if segs.size() == 0 {
            return 0
        }

        /// ## selective / wildcard / bare split
        if id->is_wildcard {
            var rr = self._resolve(segs, id)
            if rr.found && untaken && rr.seg_count == segs.size() {
                id->resolved_fid   = rr.target_fid
                id->file_seg_count = (rr.seg_count as u32)
                id->untaken        = true
                return rr.target_fid
            }

            if rr.found {
                if !dead {
                    self._reexport(id, -1, from, rr.source_scope, 0, true)
                    self.wildcards.push(rr.source_scope)
                }

                id->resolved_fid   = rr.target_fid
                id->file_seg_count = (rr.seg_count as u32)
                return rr.target_fid
            } else {
                self._unresolved(id, segs)
                return 0
            }
        }

        if id->has_items {
            var rr = self._resolve(segs, id)
            if !rr.found {
                self._unresolved(id, segs)
                return 0
            }

            id->untaken = untaken

            // always record the module alias too (Foo::{...} still allows Foo::x)
            if !dead {
                self._bind_alias(
                    self._sym->intern(segs[segs.size() - 1].copy()),
                    rr.full_scope,
                    id->block_scoped,
                )
            }

            id->resolved_fid   = rr.target_fid
            id->file_seg_count = (rr.seg_count as u32)

            for var i: usize = 0; i < id->items.size(); ++i {
                var it = id->items[i]
                if it.is_wildcard {
                    if !dead {
                        self._reexport(
                            id,
                            i as i64,
                            from,
                            rr.source_scope,
                            0,
                            true,
                        )

                        self.wildcards.push(rr.source_scope.copy())
                    }

                    continue
                }

                if !it.is_macro { // non-macro items are the AST's concern
                    self._note_bare(rr.source_scope, it.sub_path, it.range)
                    continue
                }

                // item scope = source_scope + all-but-last sub_path segment
                var item_scope = rr.source_scope.copy()
                for var s: usize = 0; it.sub_path.size() > 0 && s + 1 < it.sub_path.size(); ++s {
                    var seg_id = IdentifierToken()
                    seg_id.name = self._sym->intern(self._spell(it.sub_path[s]))
                    seg_id.token = &null
                    item_scope.segments.push(seg_id)
                }

                var last     = it.sub_path[it.sub_path.size() - 1]
                var name_sym = self._sym->intern(self._spell(last))
                if it.has_alias {
                    self._macro_alias(name_sym, it.alias)
                }

                if !dead {
                    self._reexport(
                        id,
                        i as i64,
                        from,
                        item_scope,
                        name_sym,
                        false,
                    )
                }

                self._record_named(
                    item_scope,
                    name_sym,
                    it.range,
                    dead,
                    always,
                    id->block_scoped,
                )
            }

            return rr.target_fid
        }

        /// ## bare path
        if id->last_seg_is_macro {
            // `import Foo::mac!` resolve Foo (all but last), macro = last seg.
            // Registers the bare name the same way the braced form does.
            var base: [string]
            for var i: usize = 0; i + 1 < segs.size(); ++i {
                base.push(segs[i].copy())
            }

            var rr = self._resolve(base, id)
            if !rr.found {
                self._unresolved(id, segs)
                return 0
            }

            var name_sym = self._sym->intern(segs[segs.size() - 1].copy())
            if id->has_alias {
                self._macro_alias(name_sym, id->alias)
            }

            if !dead {
                self._reexport(id, -1, from, rr.source_scope, name_sym, false)
            }

            self._record_named(
                rr.source_scope,
                name_sym,
                id->range,
                dead,
                always,
                id->block_scoped,
            )

            id->resolved_fid   = rr.target_fid
            id->file_seg_count = (rr.seg_count as u32)
            return rr.target_fid
        }

        // plain `import Foo` / `import Foo::Bar` / `import Foo as m`
        var rr = self._resolve(segs, id)
        if !rr.found {
            self._unresolved(id, segs)
            return 0
        }

        if untaken && rr.seg_count == segs.size() {
            id->resolved_fid   = rr.target_fid
            id->file_seg_count = (rr.seg_count as u32)
            id->untaken        = true
            return rr.target_fid
        }

        // `import Foo::mac` reaching past the file: a symbol path, which
        // may have meant the macro `mac!`.
        if rr.seg_count < segs.size() {
            id->untaken = untaken
            var last       = id->path_segments[id->path_segments.size() - 1]
            var item_scope = rr.source_scope
            item_scope.segments.pop()
            var bi = Self::BareItem{}
            bi.name  = self._sym->intern(segs[segs.size() - 1].copy())
            bi.scope = item_scope
            bi.at    = last.range
            self._bare.push(bi)
        }

        var alias_key = if (id->has_alias) => (self._sym->intern(
                            self._spell(id->alias),
                        ))
                        else => self._sym->intern(segs[segs.size() - 1].copy())
        if !dead {
            self._bind_alias(alias_key, rr.full_scope, id->block_scoped)
        }

        id->resolved_fid   = rr.target_fid
        id->file_seg_count = (rr.seg_count as u32)
        return rr.target_fid
    }

    /// The import `id` read in collect_macros (an import cycle's first
    /// read): its re-export edges only, so every file on the cycle sees a
    /// macro re-exported on it whatever the walk order. Nothing is
    /// reported, the walk records the import again in full.
    fn record_reexports(self, id: *ImportDecl, const from: ModulePath) {
        self._reexports_only = true
        finally {
            self._reexports_only = false
        }

        self.record(id, from)
    }

    /// Whether `id` re-exports macros to every importer: `item` -1 asks for
    /// the import as a whole (`import m::*`, `import m::mac!`), else for its
    /// `items[item]` (`{*}`, `{mac!}`). A `pub import` re-exports macros as
    /// it does declarations (macros.mdx: macros follow the visibility rules
    /// of other declarations); a plain module import or a non-macro item
    /// carries none. A `prot import` re-exports them only to the files of
    /// its own module (_reexport). The language server's tables call this
    /// too, to offer what the compiler expands and nothing else.
    pub static fn reexports_macros(id: *ImportDecl, item: i64) -> bool {
        return id->is_public() && Self::imports_macros(id, item)
    }

    /// Whether `id` re-exports macros only to the files of the importing
    /// file's module: a `prot import` that brings macros in; `item` as
    /// reexports_macros reads it. MacroTable::find checks the module at each
    /// hop; the language server's tables record it beside reexports_macros.
    pub static fn reexports_macros_to_module(id: *ImportDecl, item: i64) -> bool {
        return id->is_protected() && Self::imports_macros(id, item)
    }

    /// Whether `id` brings macros into the importing file's bare scope,
    /// whatever its visibility; `item` as reexports_macros reads it. Only
    /// a wildcard or a named macro does: `import m` leaves `m`'s macros
    /// reachable as `m::mac!` alone.
    pub static fn imports_macros(id: *ImportDecl, item: i64) -> bool {
        if item < 0 {
            return id->is_wildcard || id->last_seg_is_macro
        }

        var it = id->items[item as usize]
        return it.is_wildcard || it.is_macro
    }

    /// The edge of a re-exporting import: `all` for a wildcard, else the
    /// one macro `name`; `item` as reexports_macros reads it. A `prot`
    /// import's edge is marked so MacroTable::find follows it only for a
    /// file of this file's module (VisibilityFacts::reexports_to).
    priv fn _reexport(self,
                      id:           *ImportDecl,
                      item:         i64,
                      const from:   ModulePath,
                      const target: ModulePath,
                      name:         SymbolID,
                      all:          bool) {
        var to_all = Self::reexports_macros(id, item)
        if to_all || Self::reexports_macros_to_module(id, item) {
            self._tbl->register_reexport(
                from,
                target,
                name,
                all,
                !to_all,
                self._fid,
            )
        }
    }

    /// `import Foo::mac! as m`: the language reference gives a macro import
    /// no `as` (macros.mdx, imports.mdx define it for declarations only), so
    /// it is an error naming the form that works, and the macro is bound
    /// under its own name.
    priv fn _macro_alias(self, name: SymbolID, alias: Token) {
        if self._reexports_only {
            return
        }

        var nm = self._sym_name(name)
        self._diag->report(
            DiagCode(DiagID::R072E),
            alias.range.start,
            f"a macro import takes no 'as': import it as '{nm}!' and invoke '{nm}!'",
        ).first(alias.range)->emit()
    }

    /// A braced item without `!` (`import Foo::{a::mac}`), recorded as
    /// a BareItem under `base` plus every segment but its last.
    priv fn _note_bare(self,
                       const base: ModulePath,
                       const sub:  FrozenList<Token>,
                       at:         SourceRange) {
        if sub.size() == 0 {
            return
        }

        var scope = base.copy()
        for var s: usize = 0; s + 1 < sub.size(); ++s {
            var seg_id = IdentifierToken()
            seg_id.name  = self._sym->intern(self._spell(sub[s]))
            seg_id.token = &null
            scope.segments.push(seg_id)
        }

        var last = sub[sub.size() - 1]
        var bi   = Self::BareItem{}
        bi.name  = self._sym->intern(self._spell(last))
        bi.scope = scope
        bi.at    = last.range
        self._bare.push(bi)
    }

    /// The name token of an import that spelled macro `name` without its
    /// `!` (`import lib::getter` for `macro getter!` in lib), or an invalid
    /// range. Read by R013E only, so the cost is on the error path.
    fn bare_macro_import(self, name: SymbolID) -> SourceRange {
        for var i: usize = 0; i < self._bare.size(); ++i {
            var *b = &self._bare[i]
            if b->name == name
                && self._tbl->find_ignoring_visibility(
                    b->scope,
                    name,
                    self._fid,
                ) != &null {
                return b->at
            }
        }

        return SourceRange()
    }

    /// # named macro import: resolve eagerly, enforce visibility

    priv fn _record_named(self,
                          const scope: ModulePath,
                          name:        SymbolID,
                          loc:         SourceRange,
                          dead:        bool,
                          always:      bool,
                          block:       bool) {
        if self._reexports_only {
            return
        }

        var *entry? = self._tbl->find(scope, name, self._fid)
        if entry == &null {
            // could be unresolved OR a visibility violation find() returns
            // null for both. Distinguish for a good message:
            var *raw? = self._tbl->find_ignoring_visibility(
                scope,
                name,
                self._fid,
            )

            if raw != &null {
                self._report_hidden_macro(unwrap!(raw), name, loc)
            } else {
                self._diag->report(
                    DiagCode(DiagID::R011E),
                    loc.start,
                    f"cannot resolve imported macro '{self._sym_name(name)}!'",
                ).first(loc)->emit()
            }

            return
        }

        if dead {
            return
        }

        var found = unwrap!(entry)
        if always {
            for var i: usize = 0; i < self._fixed.size(); ++i {
                var *first = &self._fixed[i]
                if first->name == name && first->entry != found {
                    self._report_two_named(name, loc, first->at)
                    return
                }
            }

            var fixed = Self::Named{}
            fixed.name  = name
            fixed.entry = found
            fixed.at    = loc
            self._fixed.push(fixed)
        }

        self._bind_named(name, found, block)
    }

    /// R016E for a second named import of `name!` that names another macro:
    /// both were written by hand and no use could pick one.
    priv fn _report_two_named(self, name: SymbolID, loc: SourceRange, first: SourceRange) {
        var nm = self._sym_name(name) + "!"
        var b = self._diag->report(
            DiagCode(DiagID::R016E),
            loc.start,
            f"ambiguous import: macro '{nm}' is brought by two named imports",
        )

        b.first(loc)
        b.note(
            DiagCode(DiagID::R016N),
            first.start,
            f"'{nm}' is first imported here",
        )->child_first(first)

        b.emit()
    }

    /// R047E for a named import of `e`, which exists but is out of reach:
    /// why, a note at its name, and a fix-it making it `pub` (the written
    /// `priv` / `prot` replaced, else `pub ` inserted).
    priv fn _report_hidden_macro(self, e: *MacroEntry, name: SymbolID, loc: SourceRange) {
        var nm      = self._sym_name(name) + "!"
        var *d      = e->decl
        var written = d->visibility
        var in_module = !module_dir_of_path(
            self._sm->get_filename(e->source_fid),
            self._res,
        ).is_empty()
        var b = self._diag->report(
            DiagCode(DiagID::R047E),
            loc.start,
            f"macro '{nm}' is not visible here (it " + not_visible_reason(
                written,
                e->visibility == VisibilityKind::Protected,
                in_module,
            ) + ")",
        )

        b.first(loc)
        var nt = d->name.range
        if nt.is_valid() {
            b.note(DiagCode(DiagID::R047N), nt.start, named_declared_here(nm))->child_first(
                nt,
            )
        }

        if d->range.is_valid() {
            b.fix_make_pub(d->visibility_range(), d->range.start, nm)
        }

        b.emit()
    }

    priv fn _sym_name(self, id: SymbolID) -> string {
        var unsafe *p = self._sym->resolve(id)
        return if (p == &null) => ("<unknown>") else => p->copy()
    }

    /// # resolution glue over ImportResolver

    struct ResolveOut {
        var found:        bool       = false
        var source_scope: ModulePath         ///< scope to look up the imported symbol in
        var full_scope:   ModulePath         ///< module alias target (source + resolved prefix)
        var target_fid:   u32        = 0     ///< source-module fid (the file the import points at)
        var seg_count:    usize      = 0     ///< leading segments consumed to reach that file
    }

    /// Longest-prefix resolution through resolve_import_place, the rule the
    /// dependency scan applies too.
    ///
    /// Path semantics live in ImportResolver: each import form looks in one
    /// place: the search roots (plain), this file's directory (`self::`)
    /// or this file's module root (`module::`). The scopes handed back are
    /// built on the resolution's CANONICAL segments, not on the segments
    /// the import spelled, so a module's identity (and therefore its C++
    /// namespace path) is the same in every file that imports it, however
    /// it was anchored.
    priv fn _resolve(self, const segs: [string], id: *ImportDecl) -> Self::ResolveOut {
        var out = Self::ResolveOut()
        if segs.size() == 0 {
            return out
        }

        var diag: *DiagEngine? = null
        if !self._reexports_only {
            diag = self._diag
        }

        var place = resolve_import_place(
            self._res,
            self._sm,
            id->import_kind,
            segs,
            self._dir,
            self._has_dir,
            diag,
            id->range,
        )

        if place.no_module_root {
            self._no_module_root(id, segs)
            return out
        }

        if !place.found {
            // A `self::` import in a file with no directory looked nowhere,
            // so the resolver's sweeps found nothing new to report.
            if id->import_kind == ImportKind::Native || self._has_dir {
                self._drain_collisions()
            }

            return out
        }

        drop_importer(&place, self._fid)
        for *f in place.extra_fids {
            self.extra_fids.push(*f)
        }

        // canonical ++ whatever the import spelled past the file: for a
        // root-relative import this is exactly `segs`.
        var src = copy_strings(place.canonical)
        for var i: usize = place.seg_count; i < segs.size(); ++i {
            src.push(segs[i].copy())
        }

        out.found        = true
        out.source_scope = self._segs_to_path(src)
        out.full_scope   = self._segs_to_path(place.canonical)
        out.target_fid   = place.fid
        out.seg_count    = place.seg_count

        // Compatibility (Compiler/Spec/Imports.md#migration): the plain form
        // once resolved beside the importing file. A path only that
        // directory holds still resolves to the file it always meant, and is
        // reported with the `self::` that says so.
        if place.legacy_sibling {
            self._legacy_sibling(id, segs, out.seg_count)
        }

        if id->import_kind != ImportKind::Native {
            self._anchored_pin(id, segs, out.seg_count, place.fid)
        }

        self._drain_collisions()
        return out
    }

    /// A plain import only the importing file's directory answered.
    priv fn _legacy_sibling(self, id: *ImportDecl, const segs: [string], seg_count: usize) {
        if self._reexports_only {
            return
        }

        var file: [string]
        for var i: usize = 0; i < seg_count && i < segs.size(); ++i {
            file.push(segs[i].copy())
        }

        var first = id->path_segments[0].range
        // An error. The import still resolves (to the file the author
        // meant) so one stale line does not cascade into unresolved-name
        // errors; the fallback itself is the retry in resolve_import_place.
        var b = self._diag->report(
            DiagCode(DiagID::R068E),
            first.start,
            f"'{join_import_segments(file)}' is not in any library or search directory; it is the file beside this one, which a plain import does not reach: write 'self::{join_import_segments(segs)}'",
        )

        b.first(id->range)
        b.insert(
            first.start,
            "self::",
            "import it from this file\x27s directory",
        )

        b.emit()
    }

    /// An anchored import of a file that pins its own module path
    /// (ImportResolver::anchored_pin_refusal). It still resolves to the
    /// file, so one line does not cascade into unresolved names.
    priv fn _anchored_pin(self, id: *ImportDecl, const segs: [string], seg_count: usize, fid: u32) {
        if self._reexports_only {
            return
        }

        var written = if (id->import_kind == ImportKind::SelfRelative) => ("self::")
                      else => "module::"
        var file: [string]
        for var i: usize = 0; i < seg_count && i < segs.size(); ++i {
            file.push(segs[i].copy())
        }

        written += join_import_segments(file)
        var why = self._res->anchored_pin_refusal(
            Path(self._sm->get_filename(fid)),
            written,
        )

        if why.is_empty() {
            return
        }

        self._diag->report(DiagCode(DiagID::R001E), id->range.start, why).first(
            id->range,
        )->emit()
    }

    /// `import module::x` in a file with no module.k at or above it.
    priv fn _no_module_root(self, id: *ImportDecl, const segs: [string]) {
        if self._reexports_only {
            return
        }

        var b = self._diag->report(
            DiagCode(DiagID::R069E),
            id->range.start,
            f"cannot import 'module::{join_import_segments(segs)}': this file is in no module",
        )

        b.first(id->range)
        b.note(
            DiagCode(DiagID::R069N),
            id->range.start,
            "'module::' starts at the module root: the nearest directory, at or above this file, that holds a module.k; there is none (an empty module.k is enough), or write 'self::' for a path beside this file",
        )

        b.emit()
    }

    /// Report module-name collisions discovered by the resolver's directory
    /// sweep. Two files claiming one module identity is the same fault as an
    /// ambiguous import, one layer down, so it is found in the same pass; the
    /// resolver sweeps each directory once, so each collision is reported once
    /// no matter how many imports walk through it.
    priv fn _drain_collisions(self) {
        // the walk's to take and report, not a silent read's
        if self._reexports_only {
            return
        }

        Self::report_collisions(self._res, self._diag)
    }

    /// What _drain_collisions reports, for the driver: the preprocessor
    /// takes what the dependency scan's sweeps found before the walk starts
    /// (Preprocessor::preprocess), so no walk of the wave races another to
    /// take them, which would decide where they print.
    pub static fn report_collisions(res: *ImportResolver, diag: *DiagEngine) {
        var found = res->take_collisions()
        for var i: usize = 0; i < found.size(); ++i {
            var *c = &found[i]
            if c->case_only {
                diag->report(
                    DiagCode(DiagID::P002E),
                    f"'{c->a}' and '{c->b}' in '{c->dir}' differ only by case: they are two "
                    "modules on Linux and one file on default macOS/Windows; rename one",
                ).emit()
            } else {
                diag->report(
                    DiagCode(DiagID::R018E),
                    f"'{c->a}' and '{c->b}' in '{c->dir}' both name module '{c->ident}' "
                    "('-' in a module filename means '_'); rename one",
                ).emit()
            }
        }

        // Two files one module path names, and a pinned directory claiming
        // a library's name, found by a resolution. Fatal for
        // the same reason as a duplicate root: the two would share one C++
        // namespace and one object path.
        for var msg in res->take_late_collisions() {
            diag->report(DiagCode(DiagID::R018E), msg.copy()).emit()
        }
    }

    priv fn _segs_to_path(self, const segs: [string]) -> ModulePath {
        var p = ModulePath()
        for var i: usize = 0; i < segs.size(); ++i {
            var id = IdentifierToken()
            id.name  = self._sym->intern(segs[i].copy())
            id.token = &null
            p.segments.push(id)
        }

        return p
    }

    priv fn _unresolved(self, id: *ImportDecl, segs: [string]) {
        if self._reexports_only {
            return
        }

        // `import module::x` with no module root already said why.
        if id->import_kind == ImportKind::ModuleRelative && !self._has_module_root() {
            return
        }

        // no file named cxx: the path names C++ entities, phase I binds or
        // reports it once the header closure is indexed
        if segs.size() > 0 && import_names_cxx_overlay(id, segs[0]) {
            return
        }

        // A toolchain library (os, sys) the build has no directory for:
        // name it and its flag instead of the bare path. Not one discovery
        // already warned about (`missing`), nor one the flags took out.
        if id->import_kind == ImportKind::Native && segs.size() > 0 {
            for var i: usize = 0; i < library_roots()->size(); ++i {
                var *row = &(*library_roots())[i]
                if row->missing.is_empty()
                    && !self._taken_out[i]
                    && row->spelling == segs[0]
                    && !self._res->has_root_spelled(row->spelling) {
                    self._diag->report(
                        DiagCode(DiagID::R120E),
                        id->range.start,
                        f"the '{row->spelling}' library is not available: no '{row->subdir}' directory was found for it; pass --{row->flag}=<dir>",
                    ).first(id->range)->emit()
                    return
                }
            }
        }

        var shown = join_import_segments(segs)
        if id->import_kind == ImportKind::SelfRelative {
            shown = "self::" + shown
        }

        if id->import_kind == ImportKind::ModuleRelative {
            shown = "module::" + shown
        }

        var b = self._diag->report(
            DiagCode(DiagID::R011E),
            id->range.start,
            f"failed to resolve import path '{shown}'",
        )

        b.first(id->range)
        self._suggest_path(&b, id, segs)
        if id->import_kind == ImportKind::Native {
            var deep = self._res->deeper_pin(segs)
            if !deep.is_empty() {
                b.note(
                    f"'{deep}' pins this module path, but files that pin a path are looked for only in a search directory and its immediate subdirectories; pass '-I {Path::parent_of(deep)}'",
                )
            }
        }

        b.emit()
    }

    /// "did you mean" for an import path that names no file: the module
    /// names beside the segment where the path went wrong (names_near),
    /// ranked by spelling; the fix-it rewrites that segment when one name
    /// is the clear best.
    priv fn _suggest_path(self, b: *DiagBuilder, id: *ImportDecl, const segs: [string]) {
        var anchored = id->import_kind != ImportKind::Native
        var anchor   = self._dir.copy()
        if id->import_kind == ImportKind::ModuleRelative {
            anchor = Path(self._res->module_dir_of(self._dir.full_path()))
        }

        if anchored && !self._has_dir {
            return
        }

        var at:  usize = 0
        var near       = self._res->names_near(segs, anchor, anchored, &at)
        if at >= segs.size() || at >= id->path_segments.size() {
            return
        }

        var best = closest_spellings(segs[at], near)
        if best.size() == 0 {
            return
        }

        var seg_at = id->path_segments[at].range
        b->note(
            DiagCode(DiagID::R078N),
            seg_at.start,
            f"did you mean {quoted_alternatives(best)}?",
        )

        if best.size() == 1 {
            b->fix(seg_at, best[0], f"replace '{segs[at]}' with '{best[0]}'")
        }
    }

    priv fn _has_module_root(self) -> bool {
        return self._has_dir && !self._res->module_dir_of(self._dir.full_path()).is_empty()
    }
}
