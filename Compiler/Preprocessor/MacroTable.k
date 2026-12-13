/// --- The Kairo Project -------------------- Preprocessor/MacroTable.k --- ///
///
///   MacroTable: the macro registry, pairing each MacroDecl with its tokens.
///
///   The TU-owned MacroDecl node is the authority; each entry pairs it with
///   OWNED expansion storage: one TokenBuffer holding [body tokens][default
///   runs...], edge newlines trimmed.
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "vector"

import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Declarations::{
    MacroDecl,
    MacroParamSpec,
}
import AST::VisibilityFacts::same_module_dir
import Preprocessor::PreprocessorSymbolTable::SymbolID
import Resolution::ModulePath::ModulePath
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenBuffer::TokenBuffer
import Token::TokenSpan::TokenSpan

pub class MacroEntry {
    pub var decl:       *MacroDecl         = unset_ptr<MacroDecl>() ///< TU-owned AST node
    pub var storage:    *TokenBuffer<512>? ///< body + default runs, OWNED
    pub var body_len:   u32                = 0
    pub var name_sym:   SymbolID           = 0
    pub var scope:      ModulePath
    pub var source_fid: u32                = 0
    pub var visibility: VisibilityKind     = VisibilityKind::Public ///< as written, else the file's default (tu_default_vis)
    pub var order_idx:  u32                = 0

    /// The body and default-argument tokens; every registered entry owns them.
    fn tokens(self) -> *TokenBuffer<512> {
        return unwrap!(self.storage)
    }

    fn body_span(self) -> TokenSpan {
        return TokenSpan(self.storage, 0, self.body_len as usize)
    }

    fn default_span(self, p: *MacroParamSpec) -> TokenSpan {
        return TokenSpan(self.storage, p->default_off as usize, (p->default_len as usize))
    }

    fn accepts_params(self) -> bool {
        return self.decl->params_spec.size() > 0 || self.decl->is_variadic
        // NOTE: `macro f!() {}` (empty parens) accepts_params true with zero
        // params. carried on the decl:
    }

    fn MacroEntry(self) = default

    // Move-only: the destructor destroys `storage`, so a copy would destroy it
    // twice. The source is left with no storage.
    @move fn MacroEntry(self, other: Self) {
        self.decl       = other.decl
        self.storage    = other.storage
        self.body_len   = other.body_len
        self.name_sym   = other.name_sym
        self.scope      = other.scope
        self.source_fid = other.source_fid
        self.visibility = other.visibility
        self.order_idx  = other.order_idx
        other.storage   = &null
    }

    fn op finally (self) {
        if self.storage != &null {
            @destroy self.storage
            self.storage = &null
        }
    }
}

pub class MacroTable {
    priv var _mu: kairo::std::SharedMutex
    /// Never iterated, only probed by scope, so hash order cannot show. The
    /// inner tables and _by_fid are keyed `sym/fid as u64` (clear of
    /// DenseMap's two reserved keys) and are iterated only to count or free.
    priv var _global: {ModulePath: llvm::DenseMap<u64, *MacroEntry>}
    priv var _by_fid: llvm::DenseMap<u64, [*MacroEntry]> ///< owns; each vector in insertion order

    /// A `pub` or `prot` import written in scope `from`: the target's macros
    /// resolve under `from` too, all of them (`all`, a wildcard) or the one
    /// `name`. A `prot` edge carries them only to files of the module of
    /// the file that wrote it (VisibilityFacts::reexports_to).
    struct ReExport {
        var target:      ModulePath
        var name:        SymbolID   = 0
        var all:         bool       = false
        var module_only: bool       = false
        var fid:         u32        = 0     ///< the file that wrote the import, for forget_fid
    }

    /// keyed by the re-exporting scope, probed like _global, never iterated
    priv var _reexports: {ModulePath: [Self::ReExport]}

    /// the scopes each fid re-exported into, so forget_fid finds its edges
    priv var _reexport_scopes: llvm::DenseMap<u64, [ModulePath]>

    /// each walked file's module directory ("" = in no module), what a
    /// `prot` macro or a `prot` edge is checked against; set by the walker
    /// before the file registers or looks up anything
    priv var _module_dirs: llvm::DenseMap<u64, string>

    /// records the module directory of `fid` (VisibilityFacts::module_dir_of_path)
    fn set_module_dir(self, fid: u32, const dir: string) {
        var wlock = kairo::std::UniqueLock(self._mu)
        self._module_dirs[fid as u64] = dir.copy()
    }

    /// files `a` and `b` are one file or files of one module; caller holds _mu
    priv fn _same_module(self, a: u32, b: u32) -> bool {
        if a == b {
            return true
        }

        var ia = self._module_dirs.find(a as u64)
        var ib = self._module_dirs.find(b as u64)
        if ia == self._module_dirs.end() || ib == self._module_dirs.end() {
            return false
        }

        return same_module_dir(ia->second, ib->second)
    }

    /// register at collection point. false = duplicate (scope, name).
    fn register_macro(self, entry: *MacroEntry) -> bool {
        var wlock = kairo::std::UniqueLock(self._mu)

        var *names? = self._global.get_mut(entry->scope)
        if names != &null {
            if !unwrap!(names)->try_emplace(entry->name_sym as u64, entry).second {
                if !is_null_addr(entry) {
                    @destroy entry
                }

                return false
            }
        } else {
            var m = llvm::DenseMap<u64, *MacroEntry>()
            m[entry->name_sym as u64] = entry
            self._global.insert(entry->scope.copy(), m)
        }

        var of_fid: *[*MacroEntry] = &self._by_fid[entry->source_fid as u64]
        of_fid->push(entry)
        return true
    }

    /// exact (scope, name) lookup. visibility enforcement:
    ///   priv -> requesting_fid must equal source_fid
    ///   prot -> requesting_fid must be source_fid or a file of its module
    ///   pub  -> always visible
    ///
    /// A miss at `scope` follows the `pub` and `prot` imports registered for
    /// it (register_reexport), transitively, so a macro reaches every file a
    /// declaration re-exported the same way reaches.
    fn find(self, const scope: ModulePath, name: SymbolID, requesting_fid: u32) -> *MacroEntry? {
        var rlock                        = kairo::std::SharedLock(self._mu)
        var seen_scopes:    [ModulePath]
        var seen_importers: [u32]
        return self._find_visible(
            scope,
            name,
            requesting_fid,
            requesting_fid,
            false,
            &seen_scopes,
            &seen_importers,
        )
    }

    /// find's walk; caller holds _mu. `importer_fid` is the file whose
    /// import reached `scope`: `requesting_fid` at the top, then the file
    /// that wrote the edge just followed. A `prot` edge is checked against
    /// that importer at each hop, like VisibilityFacts::reexports_to, so an
    /// outside `pub import` in the chain does not launder a `prot import`;
    /// the entry's own `prot`/`priv` is checked against `requesting_fid`.
    /// `seen_scopes`/`seen_importers` are parallel and hold each (scope,
    /// importer) whose re-exports were followed: a cycle ends, and a scope
    /// first reached with an importer that a `prot` edge skips does not
    /// block a later path to it from an importer it reaches.
    /// `ignore_visibility`: the entry as registered, priv or not, reached
    /// through the same re-exports (find_ignoring_visibility): a `prot`
    /// edge that does not reach its importer is not followed either way,
    /// since past it the macro is not imported at all.
    priv fn _find_visible(self,
                          const scope:       ModulePath,
                          name:              SymbolID,
                          requesting_fid:    u32,
                          importer_fid:      u32,
                          ignore_visibility: bool,
                          seen_scopes:       *[ModulePath],
                          seen_importers:    *[u32]) -> *MacroEntry? {
        var *e? = self._entry(scope, name)
        if e != &null {
            if ignore_visibility {
                return e
            }

            var e_ = unwrap!(e)

            if e_->visibility == VisibilityKind::Private && e_->source_fid != requesting_fid {
                return &null
            }

            if e_->visibility == VisibilityKind::Protected
                && !self._same_module(e_->source_fid, requesting_fid) {
                return &null
            }

            return e
        }

        var *lst? = self._reexports.get(scope)
        if lst == &null {
            return &null
        }

        for var i: usize = 0; i < seen_scopes->size(); ++i {
            if (*seen_importers)[i] == importer_fid && (*seen_scopes)[i] == scope {
                return &null
            }
        }

        seen_scopes->push(scope.copy())
        seen_importers->push(importer_fid)
        for const *r in *unwrap!(lst) {
            if !r->all && r->name != name {
                continue
            }

            if r->module_only && !self._same_module(r->fid, importer_fid) {
                continue
            }

            var *hit? = self._find_visible(
                r->target,
                name,
                requesting_fid,
                r->fid,
                ignore_visibility,
                seen_scopes,
                seen_importers,
            )

            if hit != &null {
                return hit
            }
        }

        return &null
    }

    /// records a `pub import` (`module_only`: a `prot import`) written in
    /// scope `from` of file `fid`: `all` re-exports every macro `target`
    /// resolves (a wildcard), otherwise only `name`. Off a cycle the
    /// importee is walked before its importers, so the edge is in place
    /// before any importer looks through `from`; on a cycle there is no
    /// such order, and PPWalker::collect_macros registers the cycle's edges
    /// before any of its files is walked. The walk registers them again: an
    /// edge already held is not added twice.
    fn register_reexport(self,
                         const from:   ModulePath,
                         const target: ModulePath,
                         name:         SymbolID,
                         all:          bool,
                         module_only:  bool,
                         fid:          u32) {
        var wlock = kairo::std::UniqueLock(self._mu)

        var r = Self::ReExport{}
        r.target      = target.copy()
        r.name        = name
        r.all         = all
        r.module_only = module_only
        r.fid         = fid

        var *lst? = self._reexports.get_mut(from)
        if lst != &null {
            for const *h in *unwrap!(lst) {
                if h->fid == fid
                    && h->name == name
                    && h->all == all
                    && h->module_only == module_only
                    && h->target == target {
                    return
                }
            }

            unwrap!(lst)->push(r)
        } else {
            var v: [Self::ReExport]
            v.push(r)
            self._reexports.insert(from.copy(), v)
        }

        var of_fid: *[ModulePath] = &self._reexport_scopes[fid as u64]
        of_fid->push(from.copy())
    }

    /// drops the re-export edges `fid` registered; caller holds _mu.
    priv fn _forget_reexports(self, fid: u32) {
        var it = self._reexport_scopes.find(fid as u64)
        if it == self._reexport_scopes.end() {
            return
        }

        for *from in it->second {
            var *lst? = self._reexports.get_mut(*from)
            if lst == &null {
                continue
            }

            var l                      = unwrap!(lst)
            var keep: [Self::ReExport]
            for *r in *l {
                if r->fid == fid {
                    continue
                }

                var k = Self::ReExport{}
                k.target      = r->target.copy()
                k.name        = r->name
                k.all         = r->all
                k.module_only = r->module_only
                k.fid         = r->fid
                keep.push(k)
            }

            *l = keep
        }

        self._reexport_scopes.erase(it)
    }

    /// find() with no visibility gate: what tells "not visible" (R047E)
    /// from "no such macro" (R011E), through the re-exports find() follows
    /// for `requesting_fid`.
    fn find_ignoring_visibility(self,
                                const scope:    ModulePath,
                                name:           SymbolID,
                                requesting_fid: u32) -> *MacroEntry? {
        var rlock                        = kairo::std::SharedLock(self._mu)
        var seen_scopes:    [ModulePath]
        var seen_importers: [u32]
        return self._find_visible(
            scope,
            name,
            requesting_fid,
            requesting_fid,
            true,
            &seen_scopes,
            &seen_importers,
        )
    }

    /// same-fid lookup with no visibility gate (a file always sees its own).
    fn find_same_fid(self, const scope: ModulePath, name: SymbolID, fid: u32) -> *MacroEntry? {
        var rlock = kairo::std::SharedLock(self._mu)
        var *e?   = self._entry(scope, name)
        if e == &null || unwrap!(e)->source_fid != fid {
            return &null
        }

        return e
    }

    /// (scope, name) as registered, no visibility gate; caller holds _mu.
    priv fn _entry(self, const scope: ModulePath, name: SymbolID) -> *MacroEntry? {
        var *names? = self._global.get(scope)
        if names == &null {
            return &null
        }

        var it = unwrap!(names)->find(name as u64)
        if it == unwrap!(names)->end() {
            return &null
        }

        return it->second
    }

    /// undef! builtin support.
    fn undef(self, const scope: ModulePath, name: SymbolID) -> bool {
        var wlock   = kairo::std::UniqueLock(self._mu)
        var *names? = self._global.get_mut(scope)
        if names == &null {
            return false
        }

        return unwrap!(names)->erase(name as u64)
        // entry stays owned by _by_fid; it just stops resolving.
    }

    /// Total live entries. Grows only if a reparse re-registers without the
    /// matching forget_fid, so a reparse loop can watch it for exactly that.
    fn size(self) -> usize {
        var rlock       = kairo::std::SharedLock(self._mu)
        var n:    usize = 0
        for *fid_entry in self._by_fid {
            n += fid_entry->second.size()
        }

        return n
    }

    /// Whether a macro named `name` is registered in any scope, whatever its
    /// visibility: a -D, or a file walked already. The dependency scan asks
    /// it of a `defined!` name, which a walk answers from these first.
    fn defines_name(self, name: SymbolID) -> bool {
        var rlock = kairo::std::SharedLock(self._mu)
        for *fid_entry in self._by_fid {
            for e in fid_entry->second {
                if !is_null_addr(e) && e->name_sym == name {
                    return true
                }
            }
        }

        return false
    }

    /// the entries `fid` defined, in declaration order.
    ///
    /// A snapshot of borrowed pointers taken under the read lock, for
    /// --print-macros. The table keeps ownership, so the caller must
    /// not hold the result across forget_fid(`fid`).
    pub fn entries_of_fid(self, fid: u32) -> [*MacroEntry] {
        var rlock               = kairo::std::SharedLock(self._mu)
        var out:  [*MacroEntry]
        var it                  = self._by_fid.find(fid as u64)
        if it == self._by_fid.end() {
            return out
        }

        for e in it->second {
            if is_null_addr(e) {
                continue
            }

            out.push(e)
        }

        return out
    }

    /// drops every macro defined by `fid`, from both indexes.
    ///
    /// MANDATORY before `fid`'s ASTContext is destroyed. MacroEntry
    /// holds `decl` as an obs<MacroDecl> pointing into that context's
    /// arena, so an entry that outlives the context dangles, and
    /// register()'s duplicate check would then KEEP the stale entry
    /// and destroy the freshly-built replacement, so the table
    /// silently converges on all-dangling decls across reparses.
    ///
    /// ### Returns
    /// number of entries dropped.
    fn forget_fid(self, fid: u32) -> usize {
        var wlock = kairo::std::UniqueLock(self._mu)

        self._forget_reexports(fid)
        self._module_dirs.erase(fid as u64)

        var it = self._by_fid.find(fid as u64)
        if it == self._by_fid.end() {
            return 0
        }

        var n: usize = 0
        for e in it->second {
            if is_null_addr(e) {
                continue
            }

            // Unpublish before destroying: _global holds a borrowed pointer
            // and would otherwise resolve to freed memory.
            var *names? = self._global.get_mut(e->scope)
            if names != &null {
                var g = unwrap!(names)->find(e->name_sym as u64)
                if g != unwrap!(names)->end() && g->second == e {
                    unwrap!(names)->erase(g)
                }
            }

            if !is_null_addr(e) {
                @destroy e
            }

            n += 1
        }

        self._by_fid.erase(it)
        return n
    }

    fn clear(self) {
        var wlock = kairo::std::UniqueLock(self._mu)
        for *fid_entry in self._by_fid {
            for e in fid_entry->second {
                if !is_null_addr(e) {
                    @destroy e
                }
            }
        }

        self._by_fid.clear()
        self._global.clear()
        self._reexports.clear()
        self._reexport_scopes.clear()
        self._module_dirs.clear()
    }

    fn op finally (self) {
        self.clear()
    }
}
