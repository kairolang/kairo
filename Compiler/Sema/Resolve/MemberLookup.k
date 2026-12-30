/// --- The Kairo Project ------------------ Sema/Resolve/MemberLookup.k --- ///
///
/// Member lookup over a CANONICAL type: own table, folded
/// extensions, then the inheritance DAG. The component Compiler/Spec/Pipeline.md
/// §2b describes; ChainBinding and (later) inference stand on it.
///
///   \detail
///     Compiler/Spec/Generics.md#partial-selection, locked:
///
///       MERGE, not hide. A derived member named `foo` does not hide base
///       `foo` overloads; it joins them. The whole DAG is walked (dedup
///       across virtual bases), every matching cell is UNIONED, and the
///       result is handed to overload resolution.
///
///     This class implements exactly that union and nothing more. It does
///     NOT select overloads, check access, resolve virtual dispatch, or
///     diagnose ambiguity: each has its own home. It returns the candidate
///     set; the caller judges it.
///
///   \par Extensions
///     `extend Foo { }` members live in the ExtensionDecl's OWN table (parser
///     rule). Folding them into Foo's lookup is sema's job and this is where
///     it happens: an index from canonical type -> extensions targeting it,
///     built once per run over every parsed TU (sema runs in import-DAG
///     order, so an imported file's extensions are parsed and T-resolved by
///     the time the importer looks).
///
///     Extensions on non-record types (`extend i32 { }`, `extend *T { }`) are
///     keyed by the target's canonical POINTER. Extensions on records are
///     keyed by the record's DECL, so `extend <T> Vec<T>` matches every
///     Vec<X>: at NAME-lookup level a partial-specialization extension
///     contributes its members to all instances; which instance's body runs
///     is dispatch, decided later.
///
///   \par needs_using (§2b)
///     The merge is C++'s lookup under a `using Base::m;` in the derived
///     class, and InterfaceEmitter::_base_usings writes one for every
///     method name a class shares with a base, straight from the decls; no
///     slot is recorded here. OverloadResolution::_hide applies the
///     using-declaration's override/hide rule to the merged set. An
///     IMPORTED class is not merged: its lookup hides as C++'s does
///     (_walk_record, step 3).
///
///   Phase: LOWER (component; PRE: T complete, base types must be canonical)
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
ffi "c++" import "llvm/ADT/MapVector.h"
ffi "c++" import "vector"

import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::ImportOverlay::{
    ImportOverlay,
    OverlayEntry,
    OverlayTargetKind,
}
import AST::Context::SymbolTable::{
    DeclName,
    DeclNameKind,
    OverloadCell,
    SymbolTable,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_extension_pattern,
    decl_instantiated,
    decl_instantiated_from,
    decl_is_cxx_instance,
    decl_is_imported,
    decl_is_instance,
    decl_name_tok,
    decl_spec_kind,
    for_each_unwrapped_decl,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    QualifiedType,
    RecordType,
    canon_quals,
    canon_unqual,
    type_word,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    ChainType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::OperatorFacts::op_decl_name
import AST::VisibilityFacts::target_reexports_to
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceRange::SourceRange
import Memory::SmallList::push_small
import Sema::Expand::DeclaredQuery::DeclaredQuery
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::{
    ExtensionIndex,
    SemaContext,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::TokenKind::TokenKind

/// The extension-visibility rule (Compiler/Spec/MemberLookup.md): TU `sc` sees `extend`
/// block `e`, written in file `efid`, when that file is its own, a
/// builtin file, one it imports or one those re-export (all three
/// SemaContext::sees_extension_file), or the file that declares the
/// extended record: an extension written beside its type travels with it.
///
/// A conditional extension (ExtensionDecl::gate) is asked one thing more,
/// after the file rule and whichever arm of it held, the builtin subtree
/// included: this TU declares the paths its clause asks about
/// (extension_gate_holds).
pub fn extension_visible(sc: *SemaContext, e: *Declarations::ExtensionDecl?, efid: u32) -> bool {
    return extension_file_visible(sc, e, efid) && extension_gate_holds(sc, e)
}

/// A conditional extension exists in TU `sc`: DeclaredQuery::gate_holds,
/// asked once per TU and extension. True for an extension with no gate.
pub fn extension_gate_holds(sc: *SemaContext?, e: *Declarations::ExtensionDecl?) -> bool {
    if e == &null || e->gate == &null || sc == &null {
        return true
    }

    var key = e as usize as u64
    var it  = sc->gate_answers.find(key)
    if it != sc->gate_answers.end() {
        return it->second
    }

    var ok = DeclaredQuery(sc).gate_holds(e)
    sc->gate_answers[key] = ok
    return ok
}

/// extension_visible's file rule alone.
pub fn extension_file_visible(sc:   *SemaContext?,
                              e:    *Declarations::ExtensionDecl?,
                              efid: u32) -> bool {
    if sc == &null || sc->sees_extension_file(efid) {
        return true
    }

    if e == &null || e->target == &null || unwrap!(e->target)->canonical == &null {
        return false
    }

    var *c? = canon_unqual(unwrap!(e->target)->canonical)
    if !isa_and_present<RecordType>(c) {
        return false
    }

    var *rd? = cast<RecordType>(unwrap!(c))->decl
    if rd != &null && decl_is_instance(rd) && decl_instantiated_from(rd) != &null {
        rd = decl_instantiated_from(rd)
    }

    var *rc? = NameLookup::ctx_of(rd)
    return rc != &null && rc->fid == efid
}

/// The `extend` blocks of `dc` and of the modules nested in it, appended to
/// `out` in source order, through visibility groups and `eval` blocks: the
/// walk MemberLookup's index makes of a file.
pub fn extension_decls_in(dc: *DeclContext?, out: *[*Declarations::ExtensionDecl]) {
    if dc == &null {
        return
    }

    for var i: usize = 0; i < dc->dc_decls.size(); ++i {
        var *d = *dc->dc_decls.get(i)
        if is_null_addr(d) {
            continue
        }

        for_each_unwrapped_decl(
            d,
            fn (x: *Decl) { _extension_decl_into(x, out) },
        )
    }
}

priv fn _extension_decl_into(d: *Decl, out: *[*Declarations::ExtensionDecl]) {
    if isa<Declarations::ExtensionDecl>(d) {
        out->push(cast<Declarations::ExtensionDecl>(d))
        return
    }

    if isa<Declarations::ModuleDecl>(d) {
        extension_decls_in(NameLookup::context_of(d), out)
    }
}

/// extension_decls_in, only the blocks whose target resolved. An unresolved
/// target is an error T already reported, so no check reads such a block.
pub fn resolved_extensions_in(dc: *DeclContext?, out: *[*Declarations::ExtensionDecl]) {
    var all: [*Declarations::ExtensionDecl]
    extension_decls_in(dc, &all)
    for var i: usize = 0; i < all.size(); ++i {
        if extension_target_resolved(all[i]) {
            out->push(all[i])
        }
    }
}

/// Extension `e`'s target resolved; an unresolved one is an error T
/// already reported.
pub fn extension_target_resolved(e: *Declarations::ExtensionDecl) -> bool {
    return e->target != &null && unwrap!(e->target)->canonical != &null
}

/// The `final class` `c` is, or an instance of, or null. A class imported
/// from C++ is not one: its `final` is about C++ derivation, and `extend`
/// on it adds Kairo members only.
pub fn final_class_of(c: *Type?) -> *Declarations::ClassDecl? {
    if !isa_and_present<RecordType>(c) {
        return &null
    }

    var *d? = cast<RecordType>(unwrap!(c))->decl
    if d != &null && decl_is_instance(d) && decl_instantiated_from(d) != &null {
        d = decl_instantiated_from(d)
    }

    var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(d)
    if cd == &null || !unwrap!(cd)->is_final || decl_is_imported(cd) {
        return &null
    }

    return cd
}

/// A list of record-keyed index `m` (ExtensionIndex::by_decl or
/// hidden_by_decl) extends a `final class`: a list's blocks all extend the
/// record its key names, so its first block answers for it.
priv fn _extends_final_class(m: *llvm::MapVector<u64, [*Declarations::ExtensionDecl]>) -> bool {
    for var unsafe *it = m->begin(); it != m->end(); ++it {
        if it->second.size() > 0
            && final_class_of(canon_unqual(unwrap!(it->second[0]->target)->canonical)) != &null {
            return true
        }
    }

    return false
}

/// `a::b::Point<T>` -> `Point`: the name the written target of extension
/// `e` ends with, read off its path node; "" for a target that is no path
/// (`[T]`, `*T`, `T?`). Spelling only; for a note, never for lookup.
pub fn extension_target_leaf(e: *Declarations::ExtensionDecl?) -> string {
    if e == &null {
        return ""
    }

    var *ct? = dyn_cast_if_present<ChainType>(e->target)
    var *ec? = NameLookup::ctx_of(e)
    if ct == &null || ec == &null || ct->segments.size() == 0 {
        return ""
    }

    var *seg = ct->segments.get(ct->segments.size() - 1)
    if is_null_addr(seg) || is_null_addr(seg->name) {
        return ""
    }

    return ec->get_spelling(seg->name->name)
}

pub class MemberLookup {
    pub var sc: *SemaContext = unset_ptr<SemaContext>()

    /// This MemberLookup's own extension index, for a TU whose MemberLookups
    /// cannot share sc->ext_index (_ix).
    priv var _own: ExtensionIndex

    // No by-shape index: `extend <T> [T]` targets
    // record(Vector, [T]) and keys on the Vector primary through
    // ExtensionIndex::by_decl like any other generic extension on a record.

    fn MemberLookup(self) { }

    pub fn MemberLookup(self, sc: *SemaContext) {
        self.sc = sc
    }

    @move fn MemberLookup(self, other: Self) = default

    /// # Extension index

    /// The index this lookup reads: the TU's shared one when every TU it
    /// covers stays as it is for the rest of the TU's Sema (SemaContext::
    /// ext_stable), else its own, built at its first use: a TU whose
    /// extensions T is still resolving must not answer from an index built
    /// before they resolved
    priv fn _ix(self) -> *ExtensionIndex {
        if !is_null_addr(self.sc) && self.sc->ext_stable {
            return &self.sc->ext_index
        }

        return &self._own
    }

    /// Build the extension index over every TU the build knows: one pass over
    /// each file's `extend` blocks, a finished file's from the list its Sema
    /// left (TranslationUnit::extension_decls). Idempotent. Visibility is not
    /// asked here: _split asks it per target, when a lookup first reaches it,
    /// so a gate (DeclaredQuery) is evaluated only for targets this TU uses.
    fn index_extensions(self) {
        var *ix = self._ix()
        if ix->built {
            return
        }

        ix->built = true
        var fids: [u32]
        self._extension_fids(&fids)
        var live: [*Declarations::ExtensionDecl]
        for var i: usize = 0; i < fids.size(); ++i {
            var *blocks = self._extensions_of_file(fids[i], &live)
            for var j: usize = 0; j < blocks->size(); ++j {
                self._index_ext(ix, (*blocks)[j], fids[i])
            }
        }
    }

    /// The files of the build that may hold an `extend` block, in the
    /// graph's order: every Kairo TU but those that declare none.
    priv fn _extension_fids(self, out: *[u32]) {
        if is_null_addr(self.sc) || is_null_addr(self.sc->g) {
            return
        }

        var fids = self.sc->g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            var *ctx? = self.sc->g->get_context(fids[i])
            if ctx == &null {
                continue
            }

            var *tu? = ctx->tu
            if tu == &null {
                continue
            }

            // A C++ header's TU holds no ExtensionDecl (only the parser makes
            // one), and its namespaces are most of the graph's decls: every
            // MemberLookup (one per Substitution associated-type lookup)
            // walked them all.
            if tu->is_foreign {
                continue
            }

            // Nothing to find, and its lists may be mid-rewrite on another
            // pool worker (its own E or lowerings).
            if tu->no_extensions {
                continue
            }

            out->push(fids[i])
        }
    }

    /// The `extend` blocks of file `fid` (one _extension_fids gave), in
    /// source order: a finished file's list its Sema left
    /// (TranslationUnit::extension_decls), whose tree lowerings may rewrite,
    /// else the tree's, read into `live`. Not copied: every MemberLookup's
    /// index makes this walk.
    priv fn _extensions_of_file(self,
                                fid:  u32,
                                live: *[*Declarations::ExtensionDecl]) -> *[*Declarations::ExtensionDecl] {
        live->clear()
        var *tu? = unwrap!(self.sc->g->get_context(fid))->tu
        if tu == &null {
            return live
        }

        // the acquire pairs with Sema's release store after it filled the list
        if __builtin_atomic_load(&tu->sema_complete, MemoryOrder::Acquire) == 0 {
            extension_decls_in(tu, live)
            return live
        }

        return &tu->extension_decls
    }

    /// A resolved `extend` block of the build is a `final extend` or
    /// extends a `final class`: without one, no block is closed anywhere,
    /// and FinalExtensionCheck has nothing to judge. Read off the index,
    /// which most TUs build for their lookups anyway; the final-class test
    /// is per extended record here, not per block in every index's walk.
    pub fn any_closing_extension(self) -> bool {
        self.index_extensions()
        var *ix = self._ix()
        return ix->closing
            || _extends_final_class(&ix->by_decl)
            || _extends_final_class(&ix->hidden_by_decl)
    }

    /// Every resolved `extend` block this TU sees by the file rule
    /// (extension_file_visible), in the graph's file order and each file's
    /// source order: the index's blocks in an order that does not depend on
    /// addresses. A conditional block's gate is the caller's to ask
    /// (extension_gate_holds), of the blocks it uses: asked of every block,
    /// it runs DeclaredQuery in every TU for targets the TU never uses.
    pub fn seen_extensions(self, out: *[*Declarations::ExtensionDecl]) {
        var fids: [u32]
        self._extension_fids(&fids)
        var live: [*Declarations::ExtensionDecl]
        for var i: usize = 0; i < fids.size(); ++i {
            var *blocks = self._extensions_of_file(fids[i], &live)
            for var j: usize = 0; j < blocks->size(); ++j {
                var *e = (*blocks)[j]
                if extension_target_resolved(e) && extension_file_visible(self.sc, e, fids[i]) {
                    out->push(e)
                }
            }
        }
    }

    // Not a race: index_extensions walks only TUs with
    // no_extensions false, i.e. serial (barrier) groups, which run alone
    // after every front in flight, and finished ones, read from their list;
    // a front's TU is skipped above. This is the extension index only: a
    // header TU's tables can still grow under a fill on another thread
    // (`_mu` only).
    priv fn _index_ext(self, ix: *ExtensionIndex, e: *Declarations::ExtensionDecl, fid: u32) {
        if e->target == &null {
            return
        }

        if unwrap!(e->target)->canonical == &null { // errored, or a TU whose T has not run.
            if !self.sc->sees_extension_file(fid) {
                ix->hidden_unresolved.push(e)
            }

            return
        }

        var *c? = canon_unqual(unwrap!(e->target)->canonical)
        if e->is_final {
            ix->closing = true
        }

        if isa_and_present<RecordType>(c) {
            // Keyed by DECL: `extend <T> Vec<T>` contributes to every
            // Vec<X> at name level. RecordType::decl for a dependent
            // target is the primary (#12), which is the key we want.
            var *key_decl? = cast<RecordType>(unwrap!(c))->decl
            var key = (if (key_decl != null) => (unwrap!(key_decl) as usize) else => (0 as usize)) as u64
            var list: *[*Declarations::ExtensionDecl] = &ix->by_decl[key]
            push_small(list, e)
            var at: *[u32] = &ix->fid_by_decl[key]
            push_small(at, fid)
        } else {
            // `extend i32 { }`, `extend [u8] { }`: one exact canonical
            // (a nullable of a record: its primary, _type_key).
            var tk = MemberLookup::_type_key(c)
            var list: *[*Declarations::ExtensionDecl] = &ix->by_type[tk]
            push_small(list, e)
            var at: *[u32] = &ix->fid_by_type[tk]
            push_small(at, fid)
        }
    }

    /// Splits target `key`'s extensions, once, into the ones this TU sees
    /// (left in `all`, in walk order) and the rest (`hidden`, in walk order):
    /// the visibility rule is here, once, so every reader of the index
    /// (member and operator lookup, conformance, Substitution's associated
    /// types) follows it. Inserts only into `hidden`, so a pointer into
    /// `all` a caller holds stays valid.
    priv fn _split(self,
                   all:    *llvm::MapVector<u64, [*Declarations::ExtensionDecl]>,
                   fids:   *llvm::DenseMap<u64, [u32]>,
                   done:   *llvm::DenseSet<u64>,
                   hidden: *llvm::MapVector<u64, [*Declarations::ExtensionDecl]>,
                   key:    u64) {
        if !done->insert(key).second {
            return
        }

        var unsafe *it = all->find(key)
        var        ft  = fids->find(key)
        if it == all->end() || ft == fids->end() {
            return
        }

        var seen: [*Declarations::ExtensionDecl]
        for var i: usize = 0; i < it->second.size(); ++i {
            var *e = it->second[i]
            if extension_visible(self.sc, e, ft->second[i]) {
                push_small(&seen, e)
            } else {
                var list: *[*Declarations::ExtensionDecl] = &(*hidden)[key]
                push_small(list, e)
            }
        }

        it->second = seen
        fids->erase(ft)
    }

    priv fn _split_decl(self, ix: *ExtensionIndex, key: u64) {
        self._split(
            &ix->by_decl,
            &ix->fid_by_decl,
            &ix->split_decl,
            &ix->hidden_by_decl,
            key,
        )
    }

    priv fn _split_type(self, ix: *ExtensionIndex, key: u64) {
        self._split(
            &ix->by_type,
            &ix->fid_by_type,
            &ix->split_type,
            &ix->hidden_by_type,
            key,
        )
    }

    /// The `extend` blocks of record decl `d` this TU sees, in walk order,
    /// or null. The pointer stays valid for this MemberLookup's life.
    pub fn extensions_of_decl(self, d: *Decl?) -> unsafe *[*Declarations::ExtensionDecl] {
        self.index_extensions()
        var *ix = self._ix()
        var key = (if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64
        self._split_decl(ix, key)
        var unsafe *it = ix->by_decl.find(key)
        if it == ix->by_decl.end() || it->second.size() == 0 {
            return &null
        }

        return unsafe &it->second
    }

    /// The ExtensionIndex::by_type key of non-record canonical `c`: its address,
    /// except a nullable of a record (`[T]?`, `Box<i32>?`), which keys on
    /// the record's primary, tagged so it can meet no type's address (decls
    /// and types are both 8-aligned): `extend <T> [T]?` then reaches every
    /// `[X]?` at name level, as `extend <T> [T]` reaches every `[X]` through
    /// by_decl, and which instance runs is overload resolution's.
    priv static fn _type_key(c: *Type?) -> u64 {
        if c != &null && isa<NullableType>(c) && !is_null_addr(cast<NullableType>(c)->inner) {
            var *inner = cast<NullableType>(c)->inner
            var *ic? = canon_unqual(
                if (inner->canonical != &null) => (inner->canonical) else => inner,
            )

            if ic != &null && isa<RecordType>(ic) && cast<RecordType>(ic)->decl != &null {
                var *d? = cast<RecordType>(ic)->decl
                if decl_is_instance(d) && decl_instantiated_from(d) != &null {
                    d = decl_instantiated_from(d)
                }

                return ((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64) + 1
            }
        }

        return type_word(c) as u64
    }

    /// The `extend` blocks of non-record canonical `c` this TU sees (the
    /// language server lists a primitive's statics from them), or null.
    pub fn extensions_of_type(self, c: *Type?) -> unsafe *[*Declarations::ExtensionDecl] {
        self.index_extensions()
        var *ix = self._ix()
        var key = MemberLookup::_type_key(c)
        self._split_type(ix, key)
        var unsafe *it = ix->by_type.find(key)
        if it == ix->by_type.end() || it->second.size() == 0 {
            return &null
        }

        return unsafe &it->second
    }

    /// Every member named `name` of every `extend` block this TU sees,
    /// whatever its target, appended to `out` target by target, in the order
    /// the walk first met each (ExtensionIndex). For a call whose receiver
    /// only the instance types (ExtensionLowering, CallExpr::dep_ext): which
    /// target, if any, matches is the instance's question
    pub fn extension_members_named(self, name: DeclName, out: *[*Decl]) {
        self.index_extensions()
        var *ix      = self._ix()
        var spelling = self._spell(name)
        // a split writes values and `hidden`, never a key of the map walked
        for var unsafe *it = ix->by_decl.begin(); it != ix->by_decl.end(); ++it {
            self._split_decl(ix, it->first)
            self._append_from_extensions(it->second, name, spelling, out)
        }

        for var unsafe *it = ix->by_type.begin(); it != ix->by_type.end(); ++it {
            self._split_type(ix, it->first)
            self._append_from_extensions(it->second, name, spelling, out)
        }
    }

    /// An extension of `c` this TU does not see that declares `name`, or
    /// null: the lookup's miss is then "import it", not "no such member".
    fn hidden_extension(self, c_in: *Type, name: DeclName) -> *Declarations::ExtensionDecl? {
        self.index_extensions()
        var *c? = canon_unqual(c_in)
        if c == &null {
            return &null
        }

        var *ix = self._ix()
        var key = MemberLookup::_type_key(c)
        if !isa<RecordType>(c) {
            self._split_type(ix, key)
        }

        var unsafe *hit = ix->hidden_by_type.find(key)
        var unsafe *end = ix->hidden_by_type.end()
        if isa<RecordType>(c) {
            var *d? = cast<RecordType>(c)->decl
            if d != &null && decl_is_instance(d) && decl_instantiated_from(d) != &null {
                d = decl_instantiated_from(d)
            }

            key = (if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64
            self._split_decl(ix, key)
            hit = ix->hidden_by_decl.find(key)
            end = ix->hidden_by_decl.end()
        }

        var spelled = self._spell(name)
        if hit != end {
            for var i: usize = 0; i < hit->second.size(); ++i {
                var *e = hit->second[i]
                if self.in_scope(e, name, spelled) != &null {
                    return e
                }
            }
        }

        if !isa<RecordType>(c) || ix->hidden_unresolved.size() == 0 {
            return &null
        }

        var *rd? = cast<RecordType>(c)->decl
        var *rc? = NameLookup::ctx_of(rd)
        if rc == &null {
            return &null
        }

        var leaf = rc->get_spelling(decl_name_tok(rd))
        for var i: usize = 0; i < ix->hidden_unresolved.size(); ++i {
            var *e = ix->hidden_unresolved[i]
            if e->target == &null || extension_target_leaf(e) != leaf {
                continue
            }

            if self.in_scope(e, name, spelled) != &null {
                return e
            }
        }

        return &null
    }

    /// The members named `name` of the extension hidden_extension finds
    /// for `c`, appended to `out`: what ConformanceChecking matches a
    /// requirement against when lookup (which skips that extension) found
    /// no witness, so the miss says "import it" rather than "no member".
    fn hidden_extension_members(self, c: *Type, name: DeclName, out: *[*Decl]) {
        var *e? = self.hidden_extension(c, name)
        if e == &null || is_null_addr(out) {
            return
        }

        var *cell? = self.in_scope(e, name, self._spell(name))

        if cell == &null {
            return
        }

        for var i: usize = 0; i < cell->size(); ++i {
            out->push(unwrap!(cell->get(i)))
        }
    }

    /// # The lookup

    /// Every decl named `name` reachable from canonical type `c`: own
    /// members, extension members, base members (transitively, deduped).
    /// Appends to `out` in walk order: own first, extensions, then each base
    /// depth-first (a base's own bases before its next sibling): the order
    /// overload resolution and diagnostics want.
    ///
    /// ### Returns
    /// true if anything was found. A const vector has vector's
    /// members; which of them may be called on a const object is decided
    /// where the call is typed, by the receiver's conversion.
    pub fn lookup(self, c_in: *Type?, name: DeclName, out: *[*Decl]) -> bool {
        var *c? = canon_unqual(c_in)
        if c == &null {
            return false
        }

        var before = out->size()

        // Spelled once per lookup, not once per scope: the walk can cross into
        // several TUs (a base class in one file, an extension in another) and
        // each of their tables is keyed by its own imms. Handed down the
        // walk as an argument, so a lookup started from inside another one
        // on this object cannot change the name the outer walk compares.
        var spelling = self._spell(name)

        if isa<RecordType>(c) {
            var seen = llvm::DenseSet<u64>() // decl addresses: never the reserved ~0 / ~0-1 keys
            // A dependent `Store<*P>` whose pattern a partial specialization
            // matches has that partial's members, not the primary's (an
            // instance carries the same choice; 2b below).
            var *root? = cast<RecordType>(c)->decl
            if root != &null && !decl_is_instance(root) && !is_null_addr(self.sc) {
                var *b? = self.sc->record_body(c)
                if b != &null {
                    root = b
                }
            }

            self._walk_record(root, name, spelling, out, &seen, c)
        } else {
            var unsafe *exts = self.extensions_of_type(c)
            if exts != &null {
                self._append_from_extensions(*exts, name, spelling, out)
            }
        }

        return out->size() > before
    }

    /// # Single-scope lookup, correct across TUs

    /// Look one identifier up in ONE scope, whichever TU that scope lives in.
    ///
    /// A DeclContext's table is keyed by ITS OWN TU's imms (hard invariant
    /// #2), so probing a foreign scope with this TU's imm index is not a miss:
    /// it is a silent WRONG answer whenever the two interners happen to
    /// agree on an index. `spelling` is the escape hatch: for a foreign scope
    /// the name is re-interned into that TU's imm space and probed there.
    fn in_scope(self, dc: *DeclContext?, name: DeclName, const spelling: string) -> *OverloadCell? {
        if dc == &null {
            return &null
        }

        // Only IDENTIFIER payloads are per-TU. Operator and ctor keys are
        // built from TokenKinds, which are stable across the build.
        if name.kind != DeclNameKind::Identifier {
            return dc->lookup_symbol(name)
        }

        if spelling.size() == 0 {
            return dc->lookup_symbol(name)
        }

        var *tu? = NameLookup::tu_of(dc)
        if tu == &null || tu == self.sc->tu {
            return dc->lookup_symbol(name)
        }

        var *imms? = self.sc->ctx->tcm->get_imm_table_for_fid(tu->fid)
        if imms == &null {
            return &null
        }

        return SymbolTable::lookup_foreign(dc->dc_symbols, imms, spelling)
    }

    /// `name` in every scope of `scopes`, the reopenings one module or
    /// namespace denotes (libc++ opens `std` in dozens of headers), each
    /// decl once, appended to `out`. Own tables only: a module's re-exports
    /// are the caller's (reexport_lookup).
    ///
    /// ### Returns
    /// the one frozen cell when a single scope answered, so a caller may
    /// keep it as the set; null when none did or several did (the union is
    /// then a new set).
    fn in_scopes(self,
                 const scopes:   [*DeclContext],
                 name:           DeclName,
                 const spelling: string,
                 @inout out:     [*Decl]) -> *OverloadCell? {
        var nhit                   = 0
        var frozen: *OverloadCell? = null
        for var si: usize = 0; si < scopes.size(); ++si {
            var *cell? = self.in_scope(scopes[si], name, spelling)
            if cell == &null || cell->size() == 0 {
                continue
            }

            nhit += 1
            frozen = cell
            for var i: usize = 0; i < cell->size(); ++i {
                var *d? = cell->get(i)
                if d == &null {
                    continue
                }

                var dup = false
                for var k: usize = 0; k < out.size(); ++k {
                    if out[k] == d {
                        dup = true
                        break
                    }
                }

                if !dup {
                    out.push(d)
                }
            }
        }

        if nhit > 1 {
            return &null
        }

        return frozen
    }

    /// This TU's spelling of an identifier DeclName, for re-interning into a
    /// foreign scope's imm space. Empty for a non-identifier key, which needs
    /// no translation.
    priv fn _spell(self, name: DeclName) -> string {
        if name.kind != DeclNameKind::Identifier {
            return ""
        }

        var *imms? = self.sc->ctx->get_imm_table()
        if imms == &null {
            return ""
        }

        return imms->get_ident(name.payload)
    }

    /// The names a module RE-EXPORTS, for a `mod::name` step that missed in
    /// the module's own table.
    ///
    /// A file's `pub import bar` is part of its surface (Compiler/Spec/Pipeline.md#sema-pass-order,
    /// two walls), but a re-exported name lives in the source TU's OVERLAY,
    /// not in its symbol table, and a plain `import foo` in a third file
    /// binds foo's ModuleDecl, whose shared table is exactly that symbol
    /// table. So `foo::f` has to ask foo's overlay, which is what this does.
    ///
    /// Returns null unless some target under that key came in through an
    /// import that re-exports to this TU (VisibilityFacts::target_reexports_to): a
    /// PRIVATE import edge in the source is never surface (wall 1), and a
    /// `prot` one only for files of the source's module.
    ///
    /// The overlay is the whole file's (the PP hoists every import, one in
    /// a block too), so a `module Util { }` block answers only for imports
    /// written in it, or `foo::Util::f` finds the f that foo re-exports.
    /// The file's own scope (the TU or its module_self) answers for all.
    fn reexport_lookup(self, scope: *DeclContext?, const spelling: string) -> *OverloadCell? {
        var block: *Decl? = null
        var *tu?          = self._reexport_source(scope, &block)
        if tu == &null {
            return &null
        }

        var *imms? = self.sc->ctx->tcm->get_imm_table_for_fid(tu->fid)
        if imms == &null {
            return &null
        }

        var key = imms->find_ident(spelling) // probe only; never intern.
        if key == u32::MAX {
            return &null
        }

        var *entry? = unwrap!(tu->import_overlay)->entry(key)
        if entry == &null || !self._entry_reexports(entry, tu, block, self.sc->tu) {
            return &null
        }

        return unwrap!(tu->import_overlay)->lookup_ident(key)
    }

    /// Every decl a module re-exports to `importer` (null: to a file of no
    /// module, so only a `pub import`'s names), appended to `out`: what
    /// reexport_lookup answers for each name, for a list of them.
    /// Overlay order; a decl a `pub import` brings twice is listed once.
    pub fn reexport_decls(self,
                          scope:      *DeclContext?,
                          importer:   *TranslationUnit?,
                          @inout out: [*Decl]) {
        var block: *Decl? = null
        var *tu?          = self._reexport_source(scope, &block)
        if tu == &null {
            return
        }

        // A set seeded with what `out` holds, not a scan of it: a pub ffi import
        // of a large header re-exports thousands of names.
        var seen = llvm::DenseSet<u64>()
        for var i: usize = 0; i < out.size(); ++i {
            seen.insert(out[i] as usize as u64)
        }

        var rows: [ImportOverlay::Row]
        unwrap!(tu->import_overlay)->collect_rows(&rows)
        for var r: usize = 0; r < rows.size(); ++r {
            var *entry = rows[r].entry
            if !self._entry_reexports(entry, tu, block, importer) {
                continue
            }

            for var i: usize = 0; i < entry->merged.size(); ++i {
                var *d? = entry->merged.get(i)
                if d == &null {
                    continue
                }

                if seen.insert(d as usize as u64).second {
                    out.push(d)
                }
            }
        }
    }

    /// The file whose overlay answers a re-export query on `scope`, null
    /// when none can: `scope` is its TU, its module_self, or a module block
    /// of it, and the TU has run phase I. `block` is that module block, null
    /// for the file's own scope.
    priv fn _reexport_source(self,
                             scope:        *DeclContext?,
                             @inout block: *Decl?) -> *TranslationUnit? {
        block = null
        if scope == &null {
            return &null
        }

        var *tu? = NameLookup::tu_of(scope)
        if tu == &null {
            return &null
        }

        var tu_dc: *DeclContext? = tu
        if scope != tu_dc
            && (tu->module_self == &null || scope != NameLookup::context_of(tu->module_self)) {
            block = dyn_cast_if_present<Declarations::ModuleDecl>(
                scope->owner_decl(),
            )

            if block == &null {
                return &null
            }
        }

        if tu->import_overlay == &null {
            return &null
        }

        return tu
    }

    /// Some target of `entry` (an entry of `tu`'s overlay) came in through an
    /// import, written in `block` when there is one, that re-exports to
    /// `importer`.
    priv fn _entry_reexports(self,
                             entry:    *OverlayEntry,
                             tu:       *TranslationUnit,
                             block:    *Decl?,
                             importer: *TranslationUnit?) -> bool {
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var *o? = dyn_cast_if_present<Declarations::ImportDecl>(
                entry->targets[i].origin,
            )

            if o == &null {
                continue
            }

            if block != &null && !self._written_in(block, o) {
                continue
            }

            if target_reexports_to(&entry->targets[i], tu, importer) {
                return true
            }
        }

        return false
    }

    /// true when import `id` is written in module block `block` itself:
    /// inside its braces and not inside a named block nested in it. An
    /// anonymous block's names are its parent's, so one in between keeps
    /// the import `block`'s unless a named block inside that holds it.
    priv fn _written_in(self, block: *Decl?, id: *Decl?) -> bool {
        if block == &null || id == &null {
            return false
        }

        if !block->range.contains(id->range.start) {
            return false
        }

        var *dc? = NameLookup::context_of(block)
        if dc == &null {
            return true
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *md? = dyn_cast_if_present<Declarations::ModuleDecl>(
                *dc->dc_decls.get(i),
            )

            if md == &null || !md->range.contains(id->range.start) {
                continue
            }

            if md->is_anonymous {
                return self._written_in(md, id)
            }

            return false
        }

        return true
    }

    /// Own table -> extensions -> bases. `seen` dedups the DAG so a virtual
    /// base reached twice contributes once.
    priv fn _walk_record(self,
                         d:              *Decl?,
                         name:           DeclName,
                         const spelling: string,
                         out:            *[*Decl],
                         seen:           *llvm::DenseSet<u64>,
                         of:             *Type? = null) {
        if d == &null {
            return
        }

        // A class that derives its type parameter is walked once per
        // instance, not once: `Hooked<Hooked<Other>>` reaches the pattern
        // twice, each time with another base. The canonical instance is
        // the key there.
        var key = (d as usize as u64)
        if of != &null && self._derives_param(d) {
            key = (of as usize as u64)
        }

        if !seen->insert(key).second {
            return
        }

        // 0. An instance of an IMPORTED template has an empty table until
        //    clang fills it. Fill BEFORE step 1 reads that table: at 2b the
        //    first lookup through a fresh instance would miss every member it
        //    was about to get. A failed fill leaves it unfilled, and 2b walks
        //    the pattern exactly as before fills existed.
        MemberLookup::ensure_filled(self.sc, d)

        // An interface's members are its COMPOSED requirement list
        // (InterfaceComposition): own and derived, deduplicated, `-` and `&`
        // applied. Not its table plus a walk of its derives edges, which
        // would answer `X - Y` with Y's members too.
        var *cid? = dyn_cast<Declarations::InterfaceDecl>(d)
        if cid != &null && cid->compose_state == (Declarations::ComposeState::Done as u8) {
            for var i: usize = 0; i < cid->requirements.size(); ++i {
                var *rd = cid->requirements.get(i)->decl
                if !self._names(rd, name, spelling) {
                    continue
                }

                var dup = false
                for var j: usize = 0; j < out->size(); ++j {
                    if (*out)[j] == rd {
                        dup = true
                        break
                    }
                }

                if !dup {
                    out->push(rd)
                }
            }

            return
        }

        // 1. own table. Unlike C++, an anonymous union field's members are
        //    not injected here and never found by name: only compiler-minted
        //    field_of chains reach them, carrying the member FieldDecl
        //    itself (see FieldDecl::is_anonymous_union).
        var *dc?       = NameLookup::context_of(d)
        var own_hit    = false
        var before_own = out->size()
        if dc != &null {
            var *cell? = self.in_scope(dc, name, spelling)
            if cell != &null {
                self._append_cell(cell, &*out)
                own_hit = cell->size() > 0
            }
        }

        // 2. extensions on this exact decl, and on the PRIMARY this decl is
        //    an instance of: `extend <T> Vec<T>` contributes to `Vec<i32>`
        //    whether that instance is implicit or a user-written spec (#12).
        var unsafe *exts = self.extensions_of_decl(d)
        if exts != &null {
            self._append_from_extensions(*exts, name, spelling, out)
        }

        var *pat? = MemberLookup::_extended_pattern(d)
        if pat != &null {
            var unsafe *pexts = self.extensions_of_decl(pat)
            if pexts != &null {
                self._append_from_extensions(*pexts, name, spelling, out)
            }

            // 2b. An implicit instantiation nobody has filled (M2, or clang
            //     via step 0) has an empty table and an empty base list. The
            //     names it WILL have are the pattern's: walk that instead
            //     (seen dedups).
            //     The pattern is the partial specialization the registry
            //     selected for these args, when one was.
            if MemberLookup::unfilled(d) {
                var *body? = if (!is_null_addr(self.sc)) => (self.sc->body_of(d)) else => pat
                self._walk_record(body, name, spelling, out, seen, of)
                return
            }
        }

        // 3. bases. NOT the interfaces an `impl` clause names: an interface
        //    has no default bodies (interfaces.md), so each requirement is
        //    met by a member this walk already finds (own, extension or
        //    base), and the bodiless requirement beside it made every direct
        //    call `x.f()` an SC064E tie between the two. A bounded receiver
        //    reaches requirements through its bounds, not through here.
        //
        //    An IMPORTED class is C++'s, and so is its lookup: a name its own
        //    table answers HIDES the bases' ([class.member.lookup]). Merged,
        //    `d.h(x)` with `int B::h(int)` beside `double D::h(double)` bound
        //    B's, while the emitted `d.h(x)` called D's: the result typed
        //    i32 and computed as a converted double. A Kairo class cannot
        //    hide (InterfaceEmitter writes a `using` for every shared name
        //    instead), and neither does a name the header's class merges
        //    with a `using B::g;` (ClassDecl::ffi_usings). An operator hides
        //    the same way ([over.match.oper]/3.1: the member candidates are
        //    the QUALIFIED lookup of operator@ in the class, so a derived
        //    `operator*` hides the base's: llvm::iterator_adaptor_base's
        //    beside DeclTemplate.h's SpecIterator::operator* was SC064E).
        //    An operator has no spelling, so a `using B::operator@;` anywhere
        //    in the class keeps all of its operators merged.
        if own_hit
            && decl_is_imported(d)
            && isa<Declarations::ClassDecl>(d)
            && (spelling.size() > 0 || name.is_op()) {
            var merged = false
            var *us    = &cast<Declarations::ClassDecl>(d)->ffi_usings
            var want = if (!name.is_op()) => (spelling.copy()) else => "operator"
            for var i: usize = 0; i < us->size(); ++i {
                if *us->get(i) == want {
                    merged = true
                    break
                }
            }

            if !merged {
                return
            }
        }

        // A FIELD (or nested type) the class declares hides a base's of the
        // same name, as in C++: there is no `using` that could merge two
        // fields, and the emitted class hides it the same way. Only an
        // overload set merges. Walking on, `self.ctx` in a visitor deriving
        // RecursiveASTVisitor (both declare `ctx`) was R028E ambiguous.
        if own_hit {
            var all_fields = true
            for var i: usize = before_own; i < out->size(); ++i {
                if isa<Declarations::FunctionDecl>((*out)[i]) {
                    all_fields = false
                    break
                }
            }

            if all_fields {
                return
            }
        }

        if isa<Declarations::ClassDecl>(d) {
            var *cd = cast<Declarations::ClassDecl>(d)
            for var i: usize = 0; i < cd->derives_list.size(); ++i {
                self._walk_edge(
                    cd->derives_list.get(i),
                    name,
                    spelling,
                    out,
                    seen,
                    of,
                )
            }

            return
        }

        if isa<Declarations::StructDecl>(d) {
            return
        }

        if isa<Declarations::InterfaceDecl>(d) {
            var *id = cast<Declarations::InterfaceDecl>(d)
            for var i: usize = 0; i < id->derives_list.size(); ++i {
                self._walk_edge(
                    id->derives_list.get(i),
                    name,
                    spelling,
                    out,
                    seen,
                )
            }

            return
        }

        // UnionDecl / EnumDecl: no bases.
    }

    /// The primary whose extensions instance `d` also has (step 2 of
    /// _walk_record: `extend <T> Vec<T>` reaches `Vec<i32>`), or null. An
    /// explicit specialization has none (decl_extension_pattern).
    priv static fn _extended_pattern(d: *Decl?) -> *Decl? {
        var *pat? = decl_extension_pattern(d)
        return if (pat != d) => (pat) else => &null
    }

    /// `ty` is an explicit specialization and a generic `extend` of its
    /// primary declares `name`: that block does not apply to it. Notes the
    /// block and the specialization on `b`; nothing otherwise.
    pub fn note_unapplied_extension(self,
                                    b:             *DiagBuilder,
                                    ty:            *Type?,
                                    name:          DeclName,
                                    const spelled: string) {
        var *u? = canon_unqual(ty)
        if u == &null || !isa<RecordType>(u) {
            return
        }

        var *body? = self.sc->record_body(u)
        if body == &null || decl_spec_kind(body) != Declarations::SpecKind::Explicit {
            return
        }

        var *prim?                                = decl_instantiated_from(body)
        var exts:  [*Declarations::ExtensionDecl]
        self.extensions_declaring(prim, name, spelled, &exts)
        if exts.size() == 0 {
            return
        }

        var tu = TypeUtil(self.sc)
        b->note(
            exts[0]->range.start,
            f"a generic extension of '{tu.decl_name(prim)}' declares '{spelled}', and does not apply to an explicit specialization",
        )

        b->note(
            body->range.start,
            f"'{tu.str(u)}' is an explicit specialization: it has only the members it declares itself",
        )
    }

    /// Every `extend` block of record `d` that declares `name`, appended
    /// to `out` in the order _walk_record's step 2 reads them: `d`'s own,
    /// then the primary's when `d` is an instance of one. A primary's
    /// list holds every extension with a dependent target (`extend <T>
    /// Wrap<Box<T>>` too), so the caller matches each target against the
    /// instance. Nothing for a decl that is not a record.
    pub fn extensions_declaring(self,
                                d:              *Decl?,
                                name:           DeclName,
                                const spelling: string,
                                out:            *[*Declarations::ExtensionDecl]) {
        if !isa_and_present<Declarations::ClassDecl>(d)
            && !isa_and_present<Declarations::StructDecl>(d)
            && !isa_and_present<Declarations::EnumDecl>(d) {
            return
        }

        var exts: [*Declarations::ExtensionDecl]
        self.extensions_of_record(d, &exts)
        for var i: usize = 0; i < exts.size(); ++i {
            var *e     = exts[i]
            var *cell? = self.in_scope(e, name, spelling)
            if cell != &null && unwrap!(cell)->size() > 0 {
                out->push(e)
            }
        }
    }

    /// Every `extend` block this TU sees on record `d`, appended to `out`:
    /// `d`'s own, then the primary's when `d` is an instance of one. The
    /// primary's list holds every block with a dependent target, so the
    /// caller matches each target against `d`.
    pub fn extensions_of_record(self, d: *Decl?, out: *[*Declarations::ExtensionDecl]) {
        for var k: usize = 0; k < 2; ++k {
            var *key? = if (k == 0) => (d) else => MemberLookup::_extended_pattern(d)
            if key == &null {
                continue
            }

            var unsafe *exts = self.extensions_of_decl(key)
            if exts == &null {
                continue
            }

            for var i: usize = 0; i < exts->size(); ++i {
                out->push((*exts)[i])
            }
        }
    }

    /// An instance whose table is still empty. `instantiated` is the one
    /// answer for both fillers: M2 sets it for a Kairo pattern,
    /// ForeignInstantiate for an imported one. It must not be short-circuited
    /// by filled_by_clang (which is true for the instance's whole life): a
    /// filled foreign instance walking its pattern would see the pattern's
    /// dependent spellings (`size_type` unresolved) instead of clang's.
    /// Public because TypeResolve asks the same question of a `::` head.
    static fn unfilled(d: *Decl?) -> bool {
        return decl_is_instance(d) && !decl_instantiated(d)
    }

    /// THE fill trigger: if `d` is an unfilled shell of an imported
    /// template, have clang fill it now. Both readers of a shell's table
    /// call this before reading it: member lookup (`c.size`) and
    /// TypeResolve's `::` step (`traits<alloc>::size_type`), so neither
    /// can miss a member the other would have filled in. A failed fill is
    /// sticky (one no set tried could spell is retried for another TU's
    /// set) and leaves `d` unfilled; callers fall back exactly as they did
    /// before fills existed. True when `d`'s own table is readable.
    static fn ensure_filled(sc: *SemaContext, d: *Decl?) -> bool {
        if !MemberLookup::unfilled(d) {
            return true
        }

        if !MemberLookup::filled_by_clang(d) { // M2's, not clang's.
            return false
        }

        if is_null_addr(sc) || sc->foreign == &null {
            return false
        }

        var fid: i64 = -1
        if !is_null_addr(sc->ctx) {
            fid = (sc->ctx->fid)
        }

        // The demanding TU's own set: the fill's fallback when the primary
        // is another set's that cannot see every argument's header.
        var alt: unsafe *HeaderSet = &null
        if sc->tu != &null && unwrap!(sc->tu)->header_set != &null {
            alt = unsafe (unwrap!(sc->tu)->header_set as unsafe *HeaderSet)
        }

        return unwrap!(sc->foreign)->fill(d, sc->diag, fid, alt)
    }

    /// True when the C++ headers `sc`'s file imports failed to compile.
    /// Nothing is imported from a set clang rejected (HeaderIndex::index), so
    /// every name the file takes from it is undeclared: two headers that
    /// define one `struct Base` left only "unknown type name 'Base'" under
    /// clang's redefinition error. The unresolved-name errors say why.
    static fn headers_failed(sc: *SemaContext) -> bool {
        if is_null_addr(sc) || sc->tu == &null || unwrap!(sc->tu)->header_set == &null {
            return false
        }

        var unsafe *hs = unsafe (unwrap!(sc->tu)->header_set as unsafe *HeaderSet)
        return hs->is_built() && !hs->ok
    }

    /// The note headers_failed() asks for, on an unresolved-name error at `at`.
    static fn note_failed_headers(sc: *SemaContext, b: *DiagBuilder, at: SourceRange) {
        if !MemberLookup::headers_failed(sc) {
            return
        }

        b->note(
            at.start,
            "the C++ headers this file imports did not compile (see clang's errors), so no name from them is visible",
        )
    }

    /// True when `d` is an instance whose primary came from a C++ header:
    /// before AND after it is filled. Such an instance is clang's: M2 must
    /// SKIP it, and its members come from ForeignInstantiate::fill (clang's
    /// own instantiation, imported), not from substituting into the pattern.
    /// Public because M2 is the other reader.
    static fn filled_by_clang(d: *Decl?) -> bool {
        return decl_is_cxx_instance(d)
    }

    static fn primary_is_imported(p: *Decl?) -> bool {
        return decl_is_imported(p)
    }

    /// # ADL

    /// The scopes argument-dependent lookup searches for a value of type `t`:
    /// every module enclosing the record's declaration, innermost first, up to
    /// (excluding) its TU, then the same for each generic argument. Pointers,
    /// references and nullables peel to what they refer to: C++ associates
    /// `T*` and `T&` with T's namespaces, and `op <<` on `std::ostream&` is
    /// the case this exists for. A C++ namespace imported by Sema/Foreign is
    /// a ModuleDecl, so `std` lands here exactly as a Kairo `module` does.
    ///
    /// Appends only scopes not already in `out`, so callers accumulate over
    /// every operand / argument into one list.
    fn associated_scopes(self, t: *Type, out: unsafe *[*DeclContext]) {
        // Deduped through a set seeded with what `out` already holds: a
        // type in `std` brings every reopening of the namespace (hundreds,
        // one ModuleDecl per header), and the linear _has_dc made each call
        // quadratic in them. Same scopes, same order.
        var seen = llvm::DenseSet<u64>()
        for var i: usize = 0; i < out->size(); ++i {
            seen.insert((*out)[i] as usize as u64)
        }

        self._associated_scopes(t, out, &seen)
    }

    priv fn _associated_scopes(self,
                               t:    *Type,
                               out:  unsafe *[*DeclContext],
                               seen: *llvm::DenseSet<u64>) {
        var *c = self._peel(t)
        if is_null_addr(c) || !isa<RecordType>(c) {
            return
        }

        var *rt = cast<RecordType>(c)
        self._enclosing_modules(rt->decl, &*out, seen)
        for var i: usize = 0; i < rt->args.size(); ++i {
            self._associated_scopes(rt->args[i], out, seen)
        }
    }

    /// The FILE scope a value's record type was declared in, for OPERATOR
    /// lookup only. _enclosing_modules stops at the TU on purpose: every free
    /// function in the declaring file would otherwise be an ADL candidate
    /// wherever the type is used. An operator is the one thing a file declares
    /// FOR its types, and without this a free `op *` beside a file-scope type
    /// is unreachable from every file, its own included.
    fn declaring_scope(self, t: *Type, out: unsafe *[*DeclContext]) {
        var *c = self._peel(t)
        if is_null_addr(c) || !isa<RecordType>(c) {
            return
        }

        var *d? = cast<RecordType>(c)->decl
        if d == &null {
            return
        }

        if d->semantic_dc == &null {
            var *p? = decl_instantiated_from(d)
            if p != &null {
                d = p
            }
        }

        var *tu? = NameLookup::tu_of(d->semantic_dc)
        if tu == &null {
            return
        }

        var dc: *DeclContext = tu
        if !self._has_dc(*out, dc) {
            out->push(dc)
        }
    }

    /// Functions named `name` in each of `scopes`, minus anything already in
    /// `skip` (member lookup's answer) or `out`: the ADL half of an operator
    /// or unqualified-call candidate set. A decl reached two ways is one
    /// candidate, the same identity rule as _append_cell.
    fn adl_candidates(self,
                      scopes:         unsafe *[*DeclContext],
                      name:           DeclName,
                      const spelling: string,
                      skip:           unsafe *[*Decl],
                      out:            unsafe *[*Decl]) {
        for var s: usize = 0; s < scopes->size(); ++s {
            var *cell? = self.in_scope((*scopes)[s], name, spelling)
            if cell == &null {
                continue
            }

            for var i: usize = 0; i < cell->size(); ++i {
                var *d? = cell->get(i)
                if d == &null || !isa<Declarations::FunctionDecl>(d) {
                    continue
                }

                if self._has(skip, d) || self._has(out, d) {
                    continue
                }

                out->push(d)
            }
        }
    }

    /// A C++ reference names its referee, and a qualifier names the same
    /// object: neither has members of its own. Loops, so `const T&`
    /// (cxx_lref(qualified(CONST, T))) peels to T in one call. Separate
    /// from _peel because the member step must NOT peel pointers or
    /// nullables, which belong to the separator (`.` vs `->`, `?.`).
    fn peel_ref(self, t: *Type?) -> *Type? {
        var *c? = t
        while c != &null {
            if isa<CXXLValueRefType>(c) {
                c = cast<CXXLValueRefType>(c)->referee
                continue
            }

            if isa<CXXRValueRefType>(c) {
                c = cast<CXXRValueRefType>(c)->referee
                continue
            }

            if isa<QualifiedType>(c) {
                c = cast<QualifiedType>(c)->inner
                continue
            }

            break
        }

        return c
    }

    /// The cv of the object an expression of type `t` names: `t`'s own,
    /// read through a C++ reference (`const T&` names a const object).
    fn object_quals(self, t: *Type?) -> u8 {
        var *c? = t
        while c != &null {
            if isa<CXXLValueRefType>(c) {
                c = cast<CXXLValueRefType>(c)->referee
                continue
            }

            if isa<CXXRValueRefType>(c) {
                c = cast<CXXRValueRefType>(c)->referee
                continue
            }

            break
        }

        return canon_quals(c)
    }

    priv fn _peel(self, t: *Type) -> *Type {
        var *c = t
        while !is_null_addr(c) {
            if isa<PointerType>(c) {
                c = cast<PointerType>(c)->pointee
                continue
            }

            if isa<NullableType>(c) {
                c = cast<NullableType>(c)->inner
                continue
            }

            var *r? = self.peel_ref(c)
            if r != c {
                c = unwrap!(r)
                continue
            }

            break
        }

        return c
    }

    /// Stops AT the TU: a Kairo file's top level is its own module_self, so
    /// adding it would make every free function in the declaring file an ADL
    /// candidate everywhere the type is used. Consequence for C++: a type in
    /// the global namespace associates no scope, so a global `operator<<` for
    /// it is not found this way.
    priv fn _enclosing_modules(self,
                               d:          *Decl?,
                               @inout out: [*DeclContext],
                               seen:       *llvm::DenseSet<u64>) {
        if d == &null {
            return
        }

        var *src? = d
        // An implicit instance may not carry a semantic_dc of its own; its
        // primary's is the answer either way.
        if src->semantic_dc == &null {
            var *p? = decl_instantiated_from(d)
            if p != &null {
                src = p
            }
        }

        var *dc? = src->semantic_dc
        while dc != &null {
            if dc->dc_kind == DeclContextKind::TranslationUnit {
                return
            }

            if dc->dc_kind == DeclContextKind::Module {
                if seen->insert(dc as usize as u64).second {
                    out.push(dc)
                }

                // The namespace, not the one block of it the record sits in:
                // C++ searches every reopening. Sema/Foreign gives each
                // header's `namespace std { }` its own ModuleDecl, and libc++
                // forward-declares __wrap_iter in <__iterator/iterator_traits.h>
                // but declares its operators in <__iterator/wrap_iter.h>, so
                // the record's own block never held a `==` to find.
                var scopes: [*DeclContext]
                NameLookup::module_scopes(dc->owner_decl(), &scopes)
                for var i: usize = 0; i < scopes.size(); ++i {
                    if seen->insert(scopes[i] as usize as u64).second {
                        out.push(scopes[i])
                    }
                }
            }

            dc = dc->parent_context()
        }
    }

    priv fn _has(self, v: unsafe *[*Decl], d: *Decl) -> bool {
        if v == &null {
            return false
        }

        for var i: usize = 0; i < v->size(); ++i {
            if (*v)[i] == d {
                return true
            }
        }

        return false
    }

    priv fn _has_dc(self, const v: [*DeclContext], dc: *DeclContext) -> bool {
        for var i: usize = 0; i < v.size(); ++i {
            if (v)[i] == dc {
                return true
            }
        }

        return false
    }

    /// `d` is a class with a base that is a type parameter.
    priv fn _derives_param(self, d: *Decl) -> bool {
        var *cd? = dyn_cast<Declarations::ClassDecl>(d)
        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if !is_null_addr(e)
                && !is_null_addr(e->base)
                && e->base->canonical != &null
                && isa_and_present<GenericParamType>(
                    canon_unqual(e->base->canonical),
                ) {
                return true
            }
        }

        return false
    }

    priv fn _walk_edge(self,
                       e:              *Declarations::InheritEdge?,
                       name:           DeclName,
                       const spelling: string,
                       out:            *[*Decl],
                       seen:           *llvm::DenseSet<u64>,
                       of:             *Type? = null) {
        if e == &null || is_null_addr(e->base) {
            return
        }

        var *c? = canon_unqual(e->base->canonical)
        if c == &null { // dependent base: M2's problem.
            return
        }

        if !isa<RecordType>(c) {
            // A base that is the class's own type parameter: the members of
            // `of`'s argument for it when the walk came through an
            // instance (`Hooked<Concrete>`), else of the class the
            // parameter's `derives` bound names: all a body checked once
            // may read of its base (TypeUtil::param_edge_bases). Anything
            // else that is no record ConformanceChecking diagnoses.
            var pbs = TypeUtil(self.sc).param_edge_bases(of, e)
            for var i: usize = 0; i < pbs.size(); ++i {
                var *bt? = canon_unqual(pbs[i])
                if bt == &null || !isa<RecordType>(bt) {
                    continue
                }

                var *rd? = cast<RecordType>(bt)->decl
                if rd != &null && !decl_is_instance(rd) && !is_null_addr(self.sc) {
                    var *b? = self.sc->record_body(bt)
                    if b != &null {
                        rd = b
                    }
                }

                self._walk_record(rd, name, spelling, out, seen, bt)
            }

            return
        }

        self._walk_record(
            cast<RecordType>(c)->decl,
            name,
            spelling,
            out,
            seen,
            c,
        )
    }

    priv fn _append_from_extensions(self,
                                    const exts:     [*Declarations::ExtensionDecl],
                                    name:           DeclName,
                                    const spelling: string,
                                    out:            *[*Decl]) {
        for var i: usize = 0; i < exts.size(); ++i {
            var *e     = (exts)[i]
            var *dc    = e
            var *cell? = self.in_scope(dc, name, spelling)
            if cell != &null {
                self._append_cell(cell, &*out)
            }
        }
    }

    /// Append every decl of a cell, skipping duplicates by identity (a decl
    /// reached through two paths is one candidate).
    /// Requirement `d` is named `name`. The requirement may be another
    /// TU's, so an identifier compares by `spelling` (this TU's spelling
    /// of `name`), not imm.
    priv fn _names(self, d: *Decl, name: DeclName, const spelling: string) -> bool {
        var *f? = dyn_cast<Declarations::FunctionDecl>(d)
        if f != &null && f->is_operator {
            if name.kind != DeclNameKind::Operator {
                return false
            }

            // The key every lookup carries leaves the `l` / `r` marker
            // out, so `++` on a bounded value names both requirements.
            return op_decl_name(f).as_key() == name.as_key()
        }

        if name.kind != DeclNameKind::Identifier {
            return false
        }

        var *ctx? = NameLookup::ctx_of(d)
        if ctx == &null {
            return false
        }

        return ctx->get_spelling(decl_name_tok(d)) == spelling
    }

    priv fn _append_cell(self, cell: *OverloadCell, @inout out: [*Decl]) {
        for var i: usize = 0; i < cell->size(); ++i {
            var *d? = cell->get(i)
            if d == &null {
                continue
            }

            var dup = false
            for var j: usize = 0; j < out.size(); ++j {
                if (out)[j] == d {
                    dup = true
                    break
                }
            }

            if !dup {
                out.push(d)
            }
        }
    }

    /// ## unqualified member types (the `Self::` readability lint)
    ///
    /// classes.md "Members always need a qualifier": a nested type, type alias
    /// or associated type of the enclosing type MAY be named bare inside its
    /// body (`Node` means `Self::Node`), the one exception to the qualifier
    /// rule. It stays legal; it is warned, because at the use nothing says
    /// the name is a member and not something from the module. N reports the
    /// expression position (`Node { .. }`, `Node::make()`), T the type
    /// position; each reaches a use once, so each use is warned once.

    /// `d`, the decl a BARE name resolved to, is a member type of `owner`
    /// (the record `Self` denotes at the use). Only the innermost Self: a
    /// sibling of an enclosing type, seen from inside a nested one, is not a
    /// member of Self, and `Self::` would name the wrong scope; nor is a
    /// type's own name, which answers from the scope around it. Nested
    /// modules are scopes too but are not warned: `Self::` reads as a type,
    /// and a module is not one.
    static fn is_member_type_of(d: *Decl?, owner: *Decl?) -> bool {
        if d == &null || owner == &null {
            return false
        }

        var kind_ok = isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::EnumDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::InterfaceDecl>(d)
            || isa<Declarations::TypeAliasDecl>(d)
        if !kind_ok {
            return false
        }

        if d->semantic_dc == &null {
            return false
        }

        var *home? = (unwrap!(d->semantic_dc))->owner_decl()
        if home == &null {
            return false
        }

        var *a? = NameLookup::representative(home)
        var *b? = NameLookup::representative(owner)
        return a == b
    }

    /// SC001W at `at`, the bare spelling of member type `d` of `owner`:
    /// a note at its name, and the fix-it that writes `Self::`.
    static fn warn_unqualified_member_type(sc:    *SemaContext,
                                           at:    SourceRange,
                                           d:     *Decl,
                                           owner: *Decl?) {
        if !at.is_valid() {
            return
        }

        var *dctx? = NameLookup::ctx_of(d)
        var *octx? = NameLookup::ctx_of(owner)
        if dctx == &null {
            dctx = sc->ctx
        }

        if octx == &null {
            octx = sc->ctx
        }

        var tok  = decl_name_tok(d)
        var otok = decl_name_tok(owner)
        if tok.kind == TokenKind::TkUnknown || otok.kind == TokenKind::TkUnknown {
            return
        }

        var nm = dctx->get_spelling(tok)
        var on = octx->get_spelling(otok)

        var what = "nested type"
        var *ta? = dyn_cast<Declarations::TypeAliasDecl>(d)
        if ta != &null {
            what = "type alias"
            if ta->is_associated {
                what = "associated type"
            }
        }

        var b = sc->diag->report(
            DiagID::SC243W,
            at.start,
            f"{what} '{nm}' of '{on}' is named without a qualifier; write 'Self::{nm}' so it reads as a member",
        )

        b.first(at)
        if tok.range.is_valid() {
            b.note(
                DiagCode(DiagID::SC243N),
                tok.range.start,
                f"'{nm}' is declared here, in '{on}'",
            )->child_first(tok.range)
        }

        b.insert(at.start, "Self::", f"qualify with 'Self::'")
        b.emit()
    }

    /// The R016E deferred to the use: `imm`, found through the overlay of
    /// `found_in`'s TU, names an entry I marked `lazy` (every colliding
    /// entity came from a header or a wildcard import,
    /// ImportResolution::_add). Reports at `at` with one note per candidate
    /// and returns true. An entry I already
    /// reported at a Kairo import returns true without a second report (the
    /// caller poisons the use); false, silently, for every other entry. N
    /// calls it for expression heads, T for type names.
    static fn report_lazy_ambiguity(sc:       *SemaContext,
                                    found_in: *DeclContext?,
                                    imm:      u32,
                                    const nm: string,
                                    at:       SourceRange) -> bool {
        var *tu? = NameLookup::tu_of(found_in)
        if tu == &null || tu->import_overlay == &null {
            return false
        }

        var *entry? = unwrap!(tu->import_overlay)->entry(imm)
        if entry == &null || !entry->is_ambiguous() {
            return false
        }

        // A collision a named Kairo import took part in was reported once, at
        // that import (ImportResolution::_add), and I let the TU go on because
        // every use lands here: poison it, quietly. Binding the merged
        // cell's stand-in would type the use as a guess.
        if !entry->lazy {
            return entry->reported
        }

        var b = sc->diag->report(
            DiagID::R016E,
            at.start,
            f"ambiguous import: '{nm}' names more than one non-function symbol",
        )

        b.first(at)
        var seen: [*Decl]
        for var i: usize = 0; i < entry->targets.size(); ++i {
            var t = entry->targets[i]
            if t.kind != OverlayTargetKind::Type {
                continue
            }

            if t.hidden || t.decl == &null {
                continue
            }

            var dup = false
            for var j: usize = 0; j < seen.size(); ++j {
                if seen[j] == t.decl {
                    dup = true
                    break
                }
            }

            if dup {
                continue
            }

            seen.push(t.decl)
            var what = MemberLookup::kind_word(t.decl)
            b.note(
                DiagCode(DiagID::R016N),
                t.decl->range.start,
                f"'{nm}' could be the {what} declared here",
            )->child_first(t.decl->range)
        }

        b.emit()
        // the caller poisons the use, so resolving goes on past it
        sc->contained_errors += 1
        return true
    }

    /// The word a note uses for `d`'s kind ("class", "typedef", ...).
    pub static fn kind_word(d: *Decl) -> string {
        if isa<Declarations::VariableDecl>(d) {
            return "variable"
        }

        if isa<Declarations::TypeAliasDecl>(d) {
            return "typedef"
        }

        if isa<Declarations::EnumVariantDecl>(d) {
            return "enumerator"
        }

        if isa<Declarations::StructDecl>(d) {
            return "struct"
        }

        if isa<Declarations::ClassDecl>(d) {
            return "class"
        }

        if isa<Declarations::UnionDecl>(d) {
            return "union"
        }

        if isa<Declarations::EnumDecl>(d) {
            return "enum"
        }

        if isa<Declarations::ModuleDecl>(d) {
            return "namespace"
        }

        if isa<Declarations::FunctionDecl>(d) {
            return "function"
        }

        return "declaration"
    }
}
