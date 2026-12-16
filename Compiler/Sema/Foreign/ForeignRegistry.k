/// --- The Kairo Project --------------- Sema/Foreign/ForeignRegistry.k --- ///
///
/// Build-wide USR -> Kairo Decl. THE identity for imported entities.
///
///   `c1.h`'s `struct Foo` reached through two different header sets is two
///   clang decls in two ASTContexts and ONE Kairo decl. Every cross-decl
///   reference DeclImport/TypeImport makes (a base, a member's type, a
///   template's primary) goes through here, never through a clang pointer,
///   so a set indexed second finds what the first one made.
///
///   Locked: index() is driver-thread only today, but M2 will resolve
///   clang decls back to Kairo decls from wherever it runs. Every map is
///   private and every accessor takes `_mu` itself (shared to read), so a
///   reader needs no `_fill_locked` around it: note_spec under a fill and
///   spec_of / find from any Sema thread are ordered by `_mu` alone. A leaf
///   lock: nothing below takes another.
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
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/ADT/StringSet.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import AST::LangItems::{
    WellKnownDecls,
    WellKnownType,
}
import AST::Node::Base::Decl
import AST::Node::Declarations::ModuleDecl
import Support::Ascii::string_from_ref

pub class ForeignRegistry {
    /// StringMap, not a map over std::string: it owns the key bytes in the
    /// entry, hashes once, and is probed with the StringRef clang already
    /// hands back, so a lookup allocates nothing.
    priv var _by_usr:   llvm::StringMap<*Decl>
    priv var _mu:       kairo::std::SharedMutex
    priv var _spec_of:  llvm::DenseMap<*Decl, unsafe *void> ///< see note_spec().
    priv var _alias_of: llvm::DenseMap<*Decl, u32>          ///< into _aliases; see note_alias().
    priv var _aliases:  [string]
    priv var _ns_head:  llvm::StringMap<*ModuleDecl>        ///< see link_namespace().
    /// opaque type -> flat (ASTContext, QualType opaque ptr) pairs; see note_opaque_qt().
    priv var _opaque_qt: llvm::DenseMap<unsafe *void, [unsafe *void]>

    /// The build's lang items, for the one Kairo type both directions of the
    /// mapping treat specially: `T?`, which is `::builtin::Null<T>` to
    /// C++ (nullable_lang). Null until the driver binds it; a `T?` argument
    /// has no phase-A spelling while it is null.
    pub var  well_known: *WellKnownDecls?                       = null
    priv var _orphans:   llvm::StringSet<llvm::MallocAllocator> ///< see forget() and adopt().
    pub var  adopted:    [*Decl]
    /// local_key -> the first entity registered under it; see local().
    priv var _by_local: llvm::StringMap<*Decl>

    pub fn ForeignRegistry(self) {
        self._by_usr = llvm::StringMap<*Decl>(4096)
    }

    /// The Null lang item's decl, or null (no builtin root, or not bound
    /// yet). Read at every use rather than cached: the lang items are bound
    /// once the builtin root has resolved, which may be after the driver
    /// wired this registry.
    fn nullable_lang(self) -> *Decl? {
        if self.well_known == &null {
            return &null
        }

        return self.well_known->get(WellKnownType::Null)
    }

    fn find(self, usr: llvm::StringRef) -> *Decl? {
        var rlock = kairo::std::SharedLock(self._mu)
        var it    = self._by_usr.find(usr)
        if it == self._by_usr.end() {
            return &null
        }

        return it->second
    }

    /// Insert if absent; returns the decl that IS registered afterwards
    /// (the existing one on a race or a second set).
    fn put(self, usr: llvm::StringRef, d: *Decl?) -> *Decl {
        var lock = kairo::std::LockGuard(self._mu)
        // One probe: try_emplace leaves an existing entry alone.
        var r = self._by_usr.try_emplace(usr, unwrap!(d))
        return r.first->second
    }

    /// `usr` without the header file name clang puts first in the USR of an
    /// entity with internal linkage outside a system header (`static`
    /// functions, namespace-scope `const` variables, anything in an
    /// anonymous namespace): `c:i1.h@F@helper#I#` -> `c:@F@helper#I#`.
    /// Empty for a USR with no file name (`c:@...`).
    pub static fn local_key(usr: llvm::StringRef) -> string {
        if !usr.starts_with(kairo::sref(r"c:")) || usr.starts_with(kairo::sref(r"c:@")) {
            return ""
        }

        var rest = usr.drop_front(2)
        var at   = rest.find(kairo::sref(r"@"))
        if at >= rest.size() {
            return ""
        }

        return "c:" + string_from_ref(rest.drop_front(at))
    }

    /// The entity first registered under the local_key `key`, or `d`, which
    /// is registered when there is none. Such entities are one entity per
    /// header to clang and to the registry (their USRs differ), but every
    /// imported header shares one C++ translation unit at codegen, where
    /// two definitions of one are a redefinition: DeclImport reports them
    /// through this.
    fn local(self, const key: string, d: *Decl) -> *Decl {
        var lock = kairo::std::LockGuard(self._mu)
        var r    = self._by_local.try_emplace(kairo::sref(key), d)
        return r.first->second
    }

    /// Link `m`, a fresh ModuleDecl for the C++ namespace `qual`, into
    /// the redeclaration ring of the first one minted for that namespace.
    ///
    /// DeclImport mints one ModuleDecl per (header, namespace): one table
    /// each, so a header's names stay in its own TU. But C++ has ONE `std`
    /// however many headers reopen it, and argument-dependent lookup searches
    /// all of it. The ring is the shape a reopened Kairo `module` already has
    /// (NameLookup::module_scopes), so every reader that walks reopenings sees
    /// the whole namespace. Spliced under the lock: a fill can mint a
    /// namespace off the driver thread.
    /// Every USR with its declaration, for a live check's retraction
    /// (Sema/Incremental/Retract.k), which judges each and gives the dead
    /// ones back to forget().
    ///
    /// **Note:** The USRs are VIEWS of the table's keys (a graph that uses C++
    /// containers has hundreds of thousands, and copying them was
    /// most of a retraction): valid until the table changes, which
    /// forget() does.
    pub fn entries(self, usrs: *[llvm::StringRef], decls: *[*Decl]) {
        var rlock = kairo::std::SharedLock(self._mu)
        usrs->reserve(self._by_usr.size() as usize)
        decls->reserve(self._by_usr.size() as usize)
        for var it = self._by_usr.begin(); it != self._by_usr.end(); ++it {
            usrs->push(it->getKey())
            decls->push(it->second)
        }
    }

    /// Drops `usrs`, and what was noted about the shells `shells`: the
    /// next import or stand-in under one of those USRs registers afresh.
    ///
    /// **Note:** `usrs` and `orphans` may be entries()'s views: each is read
    /// before its own key is erased, never after.
    pub fn forget(self, usrs: *[llvm::StringRef], orphans: *[llvm::StringRef], shells: *[*Decl]) {
        var lock = kairo::std::LockGuard(self._mu)
        // A stand-in whose Kairo declaration is being re-read stays
        // declared in the clang AST: the next declaration that asks for a
        // stand-in of that name adopts it (adopt).
        for var i: usize = 0; i < orphans->size(); ++i {
            self._orphans.insert((*orphans)[i])
            self._by_usr.erase((*orphans)[i])
        }

        for var i: usize = 0; i < usrs->size(); ++i {
            // local()'s entry for a dropped entity goes with it; one for
            // another header's entity under the same key stays.
            var key = ForeignRegistry::local_key((*usrs)[i])
            if !key.is_empty() {
                var bt = self._by_usr.find((*usrs)[i])
                var lt = self._by_local.find(kairo::sref(key))
                if bt != self._by_usr.end()
                    && lt != self._by_local.end()
                    && lt->second == bt->second {
                    self._by_local.erase(kairo::sref(key))
                }
            }

            self._by_usr.erase((*usrs)[i])
        }

        for var i: usize = 0; i < shells->size(); ++i {
            self._spec_of.erase((*shells)[i])
        }
    }

    /// `usr` is a stand-in this build declared for a Kairo
    /// declaration that a live check has since re-read: `d`, the
    /// declaration now asking under the same C++ name, takes it over.
    /// False when `usr` is no such stand-in (a header's own type).
    ///
    /// The clang record keeps the layout it was defined with.
    /// `adopted` lists what was taken over, so the caller can
    /// refuse the result when a layout moved (FrontendAction::
    /// refresh compares the interface hashes).
    pub fn adopt(self, usr: llvm::StringRef, d: *Decl) -> bool {
        var lock = kairo::std::LockGuard(self._mu)
        if !self._orphans.contains(usr) {
            return false
        }

        self._orphans.erase(usr)
        self._by_usr.try_emplace(usr, d)
        self.adopted.push(d)
        return true
    }

    fn link_namespace(self, qual: llvm::StringRef, m: *ModuleDecl?) {
        if m == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        var r    = self._ns_head.try_emplace(qual, unwrap!(m))
        if r.second {
            return
        }

        if r.first->second != m {
            m->set_prev(unsafe (r.first->second as unsafe *ModuleDecl))
        }
    }

    fn size(self) -> usize {
        var rlock = kairo::std::SharedLock(self._mu)
        return (self._by_usr.size() as usize)
    }

    /// The clang specialization an instance shell was IMPORTED from, when
    /// TypeImport made the shell from one (`std::ostream` is
    /// `basic_ostream<char>`). A fill completes that decl rather than
    /// re-spelling the shell's Kairo args: the args are lossy (C++ `char`
    /// and `signed char` both import as `i8`, and `i8` exports as
    /// `signed char`), so a round trip can name a DIFFERENT specialization,
    /// one the header may not even allow (`basic_ostream<signed char,
    /// char_traits<char>>` trips libc++'s static_assert). First writer wins,
    /// as for put(). The decl belongs to one set's ASTContext; the reader
    /// checks that before using it. True for the first writer.
    fn note_spec(self, shell: *Decl?, spec: unsafe *void) -> bool {
        if shell == &null || spec == &null {
            return false
        }

        var lock = kairo::std::LockGuard(self._mu)
        return self._spec_of.try_emplace(unwrap!(shell), spec).second // first one wins
    }

    /// The path under `cxx` of the alias the library prefers for the
    /// specialization `shell` was imported from (clang_preferred_alias), as
    /// messages name it. Kept from the import on: the header set is released
    /// before the files that use the type through another file are checked,
    /// and a type has one name in every message.
    fn note_alias(self, shell: *Decl, path: string) {
        var lock = kairo::std::LockGuard(self._mu)
        if self._alias_of.try_emplace(shell, self._aliases.size() as u32).second {
            self._aliases.push(path)
        }
    }

    /// What note_alias kept for `shell`, "" for a type with no such alias.
    fn alias_of(self, shell: *Decl) -> string {
        var rlock = kairo::std::SharedLock(self._mu)
        var it    = self._alias_of.find(unsafe (shell as unsafe *Decl))
        if it == self._alias_of.end() {
            return ""
        }

        return self._aliases[it->second as usize].copy()
    }

    fn spec_of(self, shell: *Decl) -> unsafe *void {
        var rlock = kairo::std::SharedLock(self._mu)
        var it    = self._spec_of.find(unsafe (shell as unsafe *Decl))
        if it == self._spec_of.end() {
            return &null
        }

        return it->second
    }

    /// The clang type `opaque` (an OpaqueFFIType) was imported from in the
    /// ASTContext `cctx`, so TypeExport can spell it back. An opaque
    /// has no Kairo shape to rebuild a clang type from. Without this
    /// `vector<__m128i>` never filled and `std::move(v)` of one never
    /// deduced. Per context: the opaque is build-wide (keyed by spelling),
    /// a clang type is not, and every set that imports the spelling records
    /// its own. First writer per context wins, as for note_spec().
    fn note_opaque_qt(self, opaque: unsafe *void, cctx: unsafe *void, qt: unsafe *void) {
        if opaque == &null || cctx == &null || qt == &null {
            return
        }

        var lock = kairo::std::LockGuard(self._mu)
        var r    = self._opaque_qt.try_emplace(opaque, Vector<unsafe *void>())

        var *row = &r.first->second
        for var i: usize = 0; i + 1 < row->size(); i += 2 {
            if (*row)[i] == cctx {
                return
            }
        }

        row->push(cctx)
        row->push(qt)
    }

    fn opaque_qt(self, opaque: unsafe *void, cctx: unsafe *void) -> unsafe *void {
        var rlock = kairo::std::SharedLock(self._mu)
        var it    = self._opaque_qt.find(opaque)
        if it == self._opaque_qt.end() {
            return &null
        }

        var *row = &it->second
        for var i: usize = 0; i + 1 < row->size(); i += 2 {
            if (*row)[i] == cctx {
                return (*row)[i + 1]
            }
        }

        return &null
    }
}
