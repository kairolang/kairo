/// --- The Kairo Project ------------------ AST/Context/ImportOverlay.k --- ///
///
///   The TU-level import overlay: this-TU-keyed map of imported names to
///   multi-target entries. Built by Sema/ImportResolution (phase I), read
///   LAST in unqualified lookup (Sema/NameLookup primitive 2), after the DC
///   parent chain so a local decl always shadows an imported one.
///
///   Ownership: a this-TU arena structure that REFERENCES source cells/decls,
///   never copies and never owns foreign cells (all arenas stay alive under
///   GlobalDisambigTable). See Sema/RESOLUTION.md §2 "I ImportResolution"
///   (overlay cells are thin and MULTI-TARGET) and hard invariant #2.
///
///   Layer: AST/Context. Imports AST only, never Sema (cycle rule, mirrors
///   SymbolTable / NameLookup direction).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/MapVector.h"
ffi "c++" import "llvm/Support/Allocator.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"

import AST::Context::DepLog::{
    DepLog,
    dep_log_current,
}
import AST::Context::SymbolTable::OverloadCell
import AST::Node::Base::Decl
import AST::Node::Declarations::ImportDecl
import Memory::SmallList::push_small
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr

/// The visibility FACT carried on an overlay target the fact I records
/// and N reads to emit "exists but priv/prot" access errors. I filters by
/// it only between distinct entities of one name: a target the TU cannot
/// name yields to another one (ImportResolution::_yields_as_hidden). A name
/// whose only targets are out of reach keeps one, and N writes the
/// diagnostic (Compiler/Spec/Pipeline.md#sema-pass-order "import EVERYTHING, carry the fact").
pub enum OverlayVisibility derives u8 {
    Public = 0, ///< pub decl / pub edge surface, freely usable.
    Protected,  ///< prot: usable by siblings in the same library; N enforces.
    Private,    ///< priv decl name folded for the "exists but priv" error.
}

/// What an overlay target points at. Function-set targets union into an
/// overload set at resolution; two or more NON-function targets under
/// one key are an ambiguous import (diagnosed in I, never here).
pub enum OverlayTargetKind derives u8 {
    FunctionSet = 0, ///< target is a source OverloadCell of functions (unionable).
    Type, ///< a single non-function type/module/etc. decl target.
    ModuleHandle, ///< a module handle: a Kairo file's ModuleDecl, or one C++ header's under an ffi alias.
}

/// How the import that folded a target named it. A named import beats a
/// wildcard one for a non-function name, and two wildcard imports that
/// bring distinct entities under one name collide only where the name is
/// used (Compiler/Spec/Imports.md#overlay-entries).
pub enum ImportRoute derives u8 {
    Other = 0, ///< a plain or ffi import, a module handle, the cxx root.
    Named,     ///< `import foo::X`, or an item `X` of `import foo::{X}`.
    Wildcard,  ///< `import foo::*`, a `*` item, or a re-export folded through one.
}

/// One reference an overlay entry holds. Points into a SOURCE TU's
/// frozen arena (cell) or at a decl; carries the originating import for
/// diagnostics + edge visibility, and the visibility fact N reads.
///
/// The pointers come first and the byte-sized fields last, so a target is
/// 32 bytes, not 48: an entry holds one in a block of its own.
pub class OverlayTarget {
    pub var cell:    *OverloadCell?    = null ///< set iff kind == FunctionSet.
    pub var decl:    *Decl?            = null ///< set for Type/ModuleHandle.
    pub var origin:  *ImportDecl?      = null ///< the source import.
    pub var src_fid: u32               = 0 ///< source module fid (for dumps/diagnostics).
    pub var kind:    OverlayTargetKind = OverlayTargetKind::Type
    pub var vis:     OverlayVisibility = OverlayVisibility::Public
    /// A C/C++ tag hidden by an imported ordinary name under the same key
    /// (`struct timezone` beside `extern long timezone`). Kept for dumps,
    /// left out of `merged` and of the ambiguity count. One writer: I.
    pub var hidden: bool        = false
    pub var route:  ImportRoute = ImportRoute::Other
}

/// All targets folded under one THIS-TU imm key. Most entries carry a
/// single target; multi-target arises from (a) two imports of the same
/// name, (b) module extension across TUs, (c) a function-set union.
///
/// `merged` is a this-TU OverloadCell that ImportResolution fills with
/// the union of every FunctionSet target's decls, so the lookup path
/// (NameLookup primitive 2) can return ONE *OverloadCell unchanged.
/// For a single non-function target `merged` holds that one decl too,
/// keeping every lookup cell-shaped. It is a VIEW built at fold time;
/// the source cells it references are never mutated.
pub class OverlayEntry {
    pub var targets: [OverlayTarget]
    pub var merged:  OverloadCell    ///< unioned candidate view; what lookup returns.
    /// Ambiguous, and every entity in the collision came from a header or
    /// through a wildcard import: such a collision is an error only where the
    /// name is USED, so I records it here and N / T emit R016E at the use
    /// (Compiler/Spec/Interop.md#ffi-imports, Compiler/Spec/Imports.md#overlay-entries).
    /// A collision a named import takes part in is reported by I, at the import.
    pub var lazy:     bool = false
    pub var reported: bool = false ///< I already emitted the eager R016E for this key.

    fn OverlayEntry(self) { }

    pub fn add_target(self, t: OverlayTarget) {
        // Most entries keep one target.
        push_small(&self.targets, t)
    }

    /// Number of DISTINCT non-function entities held. Two or more is the
    /// ambiguous-import condition (diagnosed in I). Used by I to decide, and
    /// by dumps.
    ///
    /// Distinct by decl identity, not target count: `import foo::MyClass`
    /// alongside `import foo::*` folds the same ClassDecl twice, and naming
    /// one entity by two routes is not an ambiguity: there is nothing for a
    /// reader to choose between.
    fn non_function_count(self) -> usize {
        var seen: [*Decl]
        for var i: usize = 0; i < self.targets.size(); ++i {
            // A module handle names a SCOPE, not an entity: two files
            // reopening `module util` are one namespace, and the N headers of
            // one `ffi import ... as h` closure are one foreign scope. Neither
            // is an ambiguity (Compiler/Spec/Imports.md#overlays-and-visibility).
            var k = self.targets[i].kind
            if k == OverlayTargetKind::FunctionSet || k == OverlayTargetKind::ModuleHandle {
                continue
            }

            if self.targets[i].hidden {
                continue
            }

            var *d? = self.targets[i].decl
            if d == &null {
                continue
            }

            var dup = false
            for var j: usize = 0; j < seen.size(); ++j {
                if seen[j] == d {
                    dup = true
                    break
                }
            }

            if !dup {
                seen.push(d)
            }
        }

        return seen.size()
    }

    pub fn is_ambiguous(self) -> bool {
        return self.non_function_count() >= 2
    }
}

/// Every overlay hit of one TU, for --dump-import-uses (the import
/// lint's input). Exists only under that flag, so the lookup path pays
/// one null check when it is off.
///
/// `at` is the spelled head of the use when the caller had one, and
/// the invalid location for a lookup no token stands behind (lang
/// items, operator fallbacks, spec primaries): the lint must keep
/// such a name importable unqualified, since there is no site to
/// rewrite. Locked because T reads nodes of imported files through
/// THEIR overlay, from another TU's worker.
pub class ImportUseLog {
    pub var  keys: [u32]
    pub var  ats:  [u32]
    priv var _mu:  kairo::std::Mutex

    fn ImportUseLog(self) { }

    pub fn record(self, key: u32, at: u32) {
        var lock = kairo::std::LockGuard(self._mu)
        self.keys.push(key)
        self.ats.push(at)
    }
}

/// Who may write an overlay. Building while phase I folds it, then
/// Frozen for good, except on an import cycle, where the driver's
/// re-export fixpoint (ImportResolution::refold_reexports) takes it
/// Frozen -> Refolding -> Frozen, once per round. Refolding is also
/// what tells a fold to skip a target its entry already holds: a
/// round re-folds what the rounds before it folded.
pub enum OverlayState derives u8 {
    Building = 0, ///< phase I is folding the imports.
    Frozen,       ///< read-only; every later phase reads it.
    Refolding,    ///< a re-export fixpoint round of an import cycle.
}

/// THIS-TU imm-keyed map of imported names -> OverlayEntry.
///
/// Keyed by the IMPORTING TU's imm indices (hard invariant #2): I
/// re-interns each imported spelling into this TU's imm space once,
/// at fold time, and every subsequent lookup is an integer probe.
/// Read LAST in unqualified lookup so TU-local decls shadow imports.
/// Frozen after I completes (I is the sole writer).
pub class ImportOverlay {
    /// MapVector: collect_rows walks entries in the order imports folded
    /// them in, and that walk decides which pair the R016 collision names
    /// (_fold_reexports) and the --print-imports order. Insertion order is
    /// the defined rule; bucket order was an accident.
    ///
    /// The key is the u32 imm WIDENED to u64: lookups arrive unguarded, and
    /// u32(-1) is both "no ident" and DenseMap<u32>'s empty key, which
    /// asserts even on a find. Entries live in _arena; entry_for() hands
    /// out pointers that _fold_reexports holds across later entry_for()s.
    priv var _entries: llvm::MapVector<u64, *OverlayEntry>
    priv var _arena:   llvm::SpecificBumpPtrAllocator<OverlayEntry>
    priv var _state:   OverlayState                                 = OverlayState::Building
    /// Null unless --dump-import-uses is set (FrontendAction::_sema).
    pub var uses: *ImportUseLog? = null

    fn ImportOverlay(self) {
        self._state = OverlayState::Building
    }

    /// Get-or-create the entry for this-TU imm `key`. Write path (I only).
    pub fn entry_for(self, key: u32) -> *OverlayEntry {
        eval if !defined!(NDEBUG) {
            if self._state == OverlayState::Frozen {
                kairo::std::ice_fail(
                    r"ImportOverlay::entry_for after freeze (I is the sole writer)",
                )
            }
        }

        var unsafe **slot = unsafe &self._entries[key]
        if is_null_addr(*slot) {
            var unsafe *e = self._arena.Allocate(1)
            __builtin_construct_at<OverlayEntry>(unsafe (e as unsafe *u8))
            *slot = unsafe (e as *OverlayEntry)
        }

        return *slot
    }

    fn has(self, key: u32) -> bool {
        return self._entries.count(key) > 0
    }

    /// The end of phase I's fold: Building -> Frozen, once.
    pub fn freeze(self) {
        self._move(
            OverlayState::Building,
            OverlayState::Frozen,
            r"ImportOverlay::freeze of an overlay already frozen",
        )
    }

    /// Writable again, for the one sanctioned late writer: the re-export
    /// fixpoint of an import cycle (ImportResolution::refold_reexports).
    /// Frozen -> Refolding; end_refold takes it back.
    pub fn begin_refold(self) {
        self._move(
            OverlayState::Frozen,
            OverlayState::Refolding,
            r"ImportOverlay::begin_refold of an overlay phase I has not frozen",
        )
    }

    pub fn end_refold(self) {
        self._move(
            OverlayState::Refolding,
            OverlayState::Frozen,
            r"ImportOverlay::end_refold without begin_refold",
        )
    }

    pub fn is_refolding(self) -> bool {
        return self._state == OverlayState::Refolding
    }

    pub fn state(self) -> OverlayState {
        return self._state
    }

    /// The only writer of _state: `from` -> `to`, which must be where it is.
    priv fn _move(self, from: OverlayState, to: OverlayState, const why: string) {
        eval if !defined!(NDEBUG) {
            if self._state != from {
                kairo::std::ice_fail(why)
            }
        }

        self._state = to
    }

    /// Targets across every entry: what the fixpoint watches grow.
    pub fn target_count(self) -> usize {
        var n: usize = 0
        for var unsafe *it = self._entries.begin(); it != self._entries.end(); ++it {
            n += it->second->targets.size()
        }

        return n
    }

    pub fn is_frozen(self) -> bool {
        return self._state == OverlayState::Frozen
    }

    pub fn size(self) -> usize {
        return self._entries.size()
    }

    /// # Lookup (read path: NameLookup primitive 2)

    /// The unioned candidate cell for this-TU imm `key`, or null if the name
    /// was never imported. Returns the entry's `merged` view so the caller
    /// stays cell-shaped; ambiguity was already diagnosed in I.
    pub fn lookup_ident(self, key: u32) -> *OverloadCell? {
        self._dep_note(key)
        var unsafe *it = self._entries.find(key as u64)
        if it == self._entries.end() {
            return &null
        }

        return &it->second->merged
    }

    /// A read of this overlay by key, hit or miss, goes into the dependency
    /// log of whichever TU is asking (AST/Context/DepLog.k): the overlay
    /// stands for the file scopes of its sources, and a name they do not
    /// declare today is as much a dependency as one they do.
    priv fn _dep_note(self, key: u32) {
        var unsafe *deps = dep_log_current()
        if deps != &null {
            deps->overlay_probe(
                (unsafe ((&self) as unsafe *void)) as usize as u64,
                key as u64,
            )
        }
    }

    /// The full entry (targets + visibility facts) for a key, or null. N reads
    /// this for access diagnostics; dumps read it for --print-imports.
    pub fn entry(self, key: u32) -> *OverlayEntry? {
        self._dep_note(key)
        var unsafe *it = self._entries.find(key as u64)
        if it == self._entries.end() {
            return &null
        }

        return it->second
    }

    /// # Dump support

    pub class Row {
        pub var key:   u32
        pub var entry: *OverlayEntry = unset_ptr<OverlayEntry>()
    }

    pub fn collect_rows(self, @inout out: [Self::Row]) {
        for var unsafe *it = self._entries.begin(); it != self._entries.end(); ++it {
            var r = Self::Row{}
            r.key   = (it->first as u32)
            r.entry = it->second
            out.push(r)
        }
    }
}
