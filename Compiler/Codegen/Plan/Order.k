/// --- The Kairo Project ------------------------- Codegen/Plan/Order.k --- ///
///
///   EmitPlan, part: ordering. The emission order of the working set: a
///   stable topological sort on Complete edges, the needs each entry has of
///   the others, and the specializations kept after their primary.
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
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts
import AST::Kind::DeclKind::DeclKind
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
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
    FixedArrayType,
    PointerType,
    TypeExpr,
}
import Codegen::Interface::Witness::{
    EmitWitness,
    WitnessPiece,
}
import Codegen::Plan::Early
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    LayoutSpine,
    NeedRow,
    PlanEntry,
    PlanMode,
    PlanNeed,
    PlanTier,
    plan_under_duck,
}
import Codegen::Plan::Homes
import Codegen::Plan::Layout
import Codegen::Spell::Spell::Speller
import Support::NullAddr::is_null_addr

extend EmitPlan {
    /// # Ordering

    priv fn _order(self) {
        self._early()
        // Tier 0: forward declarations. Namespace-scope types only; a nested
        // type cannot be forward-declared outside its owner.
        var t0: [PlanEntry]
        for var i: usize = 0; i < self._set.size(); ++i {
            var *d = self._set[i]
            if !self._is_type_decl(d) {
                continue
            }

            t0.push(self._entry(d, PlanNeed::Fwd, PlanTier::FwdDecls))
        }

        // The closure is done, so _scopes is fixed and entries may point in.
        for var i: usize = 0; i < self._scopes.size(); ++i {
            var e = self._entry(
                self._scopes[i].anchor,
                PlanNeed::Fwd,
                PlanTier::FwdDecls,
            )

            e.scope = &self._scopes[i]
            t0.push(e)
        }

        // A witness primary is declared up front, so a specialization or a
        // body can name it in any order tier 1 settles on.
        for var i: usize = 0; i < self._witnesses.size(); ++i {
            if self._witnesses[i].row != &null {
                continue
            }

            var e = self._entry(
                self._witnesses[i].iface,
                PlanNeed::Fwd,
                PlanTier::FwdDecls,
            )

            e.witness = &self._witnesses[i]
            e.own     = true // written wherever it is needed; one text everywhere (§7b.6).
            t0.push(e)
        }

        self._sort(&t0)
        self._specs_after_primary(&t0)
        // Three runs: every forward declaration whose head names no concept,
        // then the concepts (a requires-parameter needs its type declared, not
        // complete; a base's concept first), then the bounded records' forward
        // declarations, whose heads name them (Compiler/Spec/Witnesses.md#the-concept).
        var bounded = llvm::SmallVector<PlanEntry, 2>()
        for var i: usize = 0; i < t0.size(); ++i {
            var *e = &t0[i]
            if e->witness == &null
                && e->scope == &null
                && self._spell.requires_clause(e->decl).size() > 0 {
                bounded.push_back(t0[i])
                continue
            }

            self.entries.push(t0[i])
        }

        var cs: [PlanEntry]
        for var i: usize = 0; i < self._witnesses.size(); ++i {
            if self._witnesses[i].row != &null {
                continue
            }

            var e = self._entry(
                self._witnesses[i].iface,
                PlanNeed::Fwd,
                PlanTier::FwdDecls,
            )

            e.witness    = &self._witnesses[i]
            e.is_concept = true
            e.own        = true
            cs.push(e)
        }

        self._sort(&cs)
        self._toposort(&cs)
        for var i: usize = 0; i < cs.size(); ++i {
            self.entries.push(cs[i])
        }

        for var i: usize = 0; i < bounded.size(); ++i {
            self.entries.push(bounded[i])
        }

        // Last, the std::hash adapters' classes (WitnessPiece::std_hash): each
        // names its K, now declared, and every record definition below may
        // instantiate it through a container's hasher.
        for var i: usize = 0; i < self._witnesses.size(); ++i {
            if !self._witnesses[i].std_hash {
                continue
            }

            var e = self._entry(
                self._witnesses[i].iface,
                PlanNeed::Fwd,
                PlanTier::FwdDecls,
            )

            e.witness = &self._witnesses[i]
            e.own     = true
            self.entries.push(e)
        }

        // Tier 1: definitions, toposorted on Complete edges.
        var t1: [PlanEntry]
        for var i: usize = 0; i < self._set.size(); ++i {
            var *d = self._set[i]
            if !self._is_type_decl(d) {
                continue
            }

            if self._need[i] != PlanNeed::Complete {
                continue
            }

            t1.push(self._entry(d, PlanNeed::Complete, PlanTier::Definitions))
        }

        // Every scope a preamble touches is defined (its members' out-of-line
        // definitions and every call need the class); a header defines the ones
        // its roots reach and only declares the rest.
        for var i: usize = 0; i < self._scopes.size(); ++i {
            if self._mode != PlanMode::Preamble && !self._scopes[i].reachable {
                continue
            }

            var e = self._entry(
                self._scopes[i].anchor,
                PlanNeed::Complete,
                PlanTier::Definitions,
            )

            e.scope = &self._scopes[i]
            t1.push(e)
        }

        for var i: usize = 0; i < self._witnesses.size(); ++i {
            var e = self._entry(
                self._witnesses[i].iface,
                PlanNeed::Complete,
                PlanTier::Definitions,
            )

            e.witness = &self._witnesses[i]
            e.own     = true
            t1.push(e)
        }

        // The early items (Compiler/Spec/Eval.md#value-nodes), each where its edges put it: after the
        // records its definition needs complete, before the records whose
        // types evaluate it.
        for var i: usize = 0; i < self.early.size(); ++i {
            var e = self._entry(
                self.early[i],
                PlanNeed::Complete,
                PlanTier::Definitions,
            )

            e.eval_item = self.early[i]
            t1.push(e)
        }

        self._sort(&t1)
        self._toposort(&t1)
        for var i: usize = 0; i < t1.size(); ++i {
            self.entries.push(t1[i])
        }

        // Tier 2: functions and globals. Extension members are declared by
        // their scope's definition and never listed here.
        var t2: [PlanEntry]
        for var i: usize = 0; i < self._set.size(); ++i {
            var *d = self._set[i]
            if d->kind != DeclKind::FunctionDecl && d->kind != DeclKind::VariableDecl {
                continue
            }

            t2.push(self._entry(d, PlanNeed::Fwd, PlanTier::Functions))
        }

        self._sort(&t2)
        self._specs_after_primary(&t2)
        for var i: usize = 0; i < t2.size(); ++i {
            self.entries.push(t2[i])
        }

        self._order_instances()
    }

    /// Tier 3: the plan's instances, appended to `entries`. On its own
    /// because it is the one part of the order the instance homes decide
    /// (EmitPlan::rehome writes it again once they are assigned).
    priv fn _order_instances(self) {
        // Tier 3: instantiations. Home = the entry's home_fid; in header mode
        // only instances homed inside this file's own root are listed, as
        // `extern`, because the header ships with that root's objects.
        var t3:    [PlanEntry]
        var unused             = self._reached_elsewhere()
        self.id_only = []
        for var i: usize = 0; i < self._insts.size(); ++i {
            var *ie    = self._insts[i]
            var *prim? = Speller::rep(ie->primary)
            if unused.contains(ie as usize as u64) {
                var *en? = dyn_cast_if_present<Declarations::EnumDecl>(prim)
                if en != &null && en->adt_explicit_tags {
                    self.id_only.push(ie)
                }

                continue
            }

            // An explicit specialization is the instance's definition; an
            // explicit instantiation after it would have no effect
            // ([temp.explicit]/4) and draws clang's warning.
            if isa_and_present<Declarations::FunctionDecl>(prim)
                && Speller::fn_spec_for(prim, &ie->args, self._cg->instances) != &null {
                continue
            }

            var e = self._entry(
                prim,
                PlanNeed::Complete,
                PlanTier::Instantiations,
            )

            // The codegen home (assign_homes), graph-independent; home_fid
            // when the driver set none.
            var hf = EmitPlan::home_of(ie)
            e.inst    = ie
            e.is_home = hf == self._home
            if !self._lists_instance(hf) {
                continue
            }

            if self._mode == PlanMode::Header {
                e.is_home = false
            }

            // Sorted by the primary's place (_entry's fid and offset), never by
            // the home: the home is decided over every TU of the graph, and a
            // TU that only lists the instance `extern` must write the same
            // stream (so key the same object) in every graph that holds it.
            // Instances of one primary keep the order this TU admitted them in.
            e.own = hf == self._home
            t3.push(e)
        }

        self._sort(&t3)
        // Two Kairo instances can be one C++ entity: `usize` is its own type to
        // Kairo, but on Linux size_t IS `unsigned long`, so `Box<usize>` beside
        // `Box<u64>` (or `Panic<i32, usize>` beside `Panic<i32, u64>`) would be
        // `template struct Box<unsigned long>;` twice, clang's "duplicate
        // explicit instantiation". Key each instance by its arguments
        // spelled with usize / isize folded to what the target says they are
        // (Speller::size_fold), and list one per key: the home
        // one when either is, since a definition after an `extern template`
        // is fine and the reverse is not.
        var keys:   [string]
        var folded: [u8]
        var drop:   [u8]
        // key names the C++ entity, so `unsafe *T` must spell as `*T` does:
        // may_alias off here, run() turns it on after the first order and
        // rehome() orders this tier again under it
        var may_alias = self._cg->may_alias
        self._cg->may_alias = false
        for var i: usize = 0; i < t3.size(); ++i {
            // no line, so nothing to collide
            if EmitPlan::over_computed_value(unwrap!(t3[i].inst)) {
                keys.push("")
                folded.push(0)
                drop.push(0)
                continue
            }

            self._spell.fold_sizes   = true
            self._spell.sizes_folded = 0
            keys.push(self._spell.instance_args(t3[i].inst))
            folded.push((self._spell.sizes_folded > 0) as u8)
            self._spell.fold_sizes = false
            drop.push(0)
        }

        self._cg->may_alias = may_alias

        // A pair with a folded side is checked as above. Two instances one
        // C++ entity with no folded side (`*T` and
        // `unsafe *T` spell alike) share a home (assign_homes), so both are
        // home or neither: two homes write the instantiation twice
        // (CL001E), so the second goes; two `extern template`s are legal and
        // stay as they were.
        for var i: usize = 0; i < t3.size(); ++i {
            if drop[i] != 0 {
                continue
            }

            if folded[i] == 0 && !t3[i].is_home {
                continue
            }

            for var j: usize = 0; j < t3.size(); ++j {
                if j == i || drop[j] != 0 || t3[j].decl != t3[i].decl || keys[j] != keys[i] {
                    continue
                }

                if folded[i] == 0 && folded[j] == 0 && !t3[j].is_home {
                    continue
                }

                var keep_i = t3[i].is_home && !t3[j].is_home
                    || t3[i].is_home == t3[j].is_home && i < j
                if keep_i {
                    drop[j] = 1
                    continue
                }

                drop[i] = 1
                break
            }
        }

        for var i: usize = 0; i < t3.size(); ++i {
            if drop[i] == 0 {
                self.entries.push(t3[i])
            }
        }
    }

    /// The instances of the plan that get no line here, as only bodies other
    /// units compile reach them. The rest are what this unit names, what is
    /// homed here, and what a body of those that is instantiated here reaches.
    /// Leaving out one that is used after all costs a second copy, which the
    /// linker drops: its types, witnesses and type ids are here either way.
    /// Homes decide a part of it, names() does not change with them
    priv fn _reached_elsewhere(self) -> llvm::DenseSet<u64> {
        var out = llvm::DenseSet<u64>()
        if !self._tracks_names() {
            return out
        }

        var work = self._named.copy()
        for *ie in self._insts {
            if EmitPlan::home_of(*ie) == self._home {
                work.push(*ie)
            }
        }

        var listed = llvm::DenseSet<u64>()
        while work.size() > 0 {
            var *ie = work[work.size() - 1]
            work.pop()
            if listed.insert(ie as usize as u64).second && self._instantiated_here(ie) {
                self._body_reach(ie, &work)
            }
        }

        for *ie in self._insts {
            if !listed.contains(*ie as usize as u64) {
                out.insert(*ie as usize as u64)
            }
        }

        return out
    }

    /// What the instantiated body of `ie` reaches, appended to `out`: as
    /// _admit_instance admits it, and its panic results
    priv fn _body_reach(self, ie: *InstanceEntry, out: *[*InstanceEntry]) {
        unwrap!(self._cg->instances)->reached_of(ie, out)
        for var at: usize = 0; at < ie->on_owners.size(); ++at {
            self._held_owner_reach(ie, at, out)
        }

        for var i: usize = 0; i < ie->panic_types.size(); ++i {
            var *c? = canon_unqual(ie->panic_types[i])
            if !isa_and_present<RecordType>(c) {
                continue
            }

            var *pe? = self._spell.instance_entry(cast<RecordType>(unwrap!(c))->decl)
            if pe != &null {
                out->push(unwrap!(pe))
            }
        }
    }

    /// Whether this unit's object has the code of an instance it lists: the
    /// one homed here, and one every unit that names it compiles for itself (a
    /// member template, _compiled_where_used, one with no line in any unit)
    priv fn _instantiated_here(self, ie: *InstanceEntry) -> bool {
        var *prim? = Speller::rep(ie->primary)
        return EmitPlan::home_of(ie) == self._home
            || self._member_of_template(prim)
            || self._compiled_where_used(prim)
            || EmitPlan::over_computed_value(ie)
    }

    /// An argument of `ie` is a value C++ computes (`Buf<twice(1)>`,
    /// Compiler/Spec/Eval.md 0.2): it may be the very specialization another
    /// spelling names (`Buf<2>`), and C++ rejects two explicit instantiations
    /// of one, so it has no line in any unit
    pub static fn over_computed_value(ie: *InstanceEntry) -> bool {
        for *a in ie->args {
            var *v? = dyn_cast<TypeExpr>(*a)
            if v != &null && v->is_computed() {
                return true
            }
        }

        return false
    }

    /// Whether every unit that names an instance of `prim` compiles its body,
    /// whichever unit defines it: a `<T: type>` record, and an
    /// `@always_inline` function or a class with such a member, which clang
    /// inlines at -O0 too.
    fn _compiled_where_used(self, prim: *Decl?) -> bool {
        if plan_under_duck(prim) {
            return true
        }

        var *fd? = dyn_cast_if_present<Declarations::FunctionDecl>(prim)
        if fd != &null {
            return fd->always_inline
        }

        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(prim)
        if cd == &null {
            return false
        }

        for var i: usize = 0; i < cd->methods.size(); ++i {
            var *m = cd->methods[i]
            if !is_null_addr(m) && m->always_inline {
                return true
            }
        }

        return false
    }

    /// Tier 3 writes a line for an instance homed at `hf`: always, except a
    /// header lists only the ones homed inside its own root.
    fn _lists_instance(self, hf: u32) -> bool {
        return self._mode != PlanMode::Header || self._same_root(hf, self._home)
    }

    fn _same_root(self, a: u32, b: u32) -> bool {
        return self._root_key(a) == self._root_key(b)
    }

    /// What _same_root compares: the search root `fid`'s directory is in, as
    /// a number (0 for none), or the fid itself where there is no resolver
    /// to ask. Not cheap (the resolver walks its roots under its lock), so a
    /// caller that asks about one file many times keeps the answer.
    fn _root_key(self, fid: u32) -> usize {
        var *sm   = self._cg->ctx->sm
        var *res? = self._cg->ctx->resolver
        if is_null_addr(sm) || res == &null {
            return fid as usize
        }

        var *root? = res->root_for_dir(sm->get_file_dir(fid))
        if root == &null {
            return 0
        }

        return unwrap!(root) as usize
    }

    fn _same_ns_vec(self, const a: [string], const b: [string]) -> bool {
        if a.size() != b.size() {
            return false
        }

        for var i: usize = 0; i < a.size(); ++i {
            if (a)[i] != (b)[i] {
                return false
            }
        }

        return true
    }

    priv fn _entry(self, d: *Decl?, need: PlanNeed, tier: PlanTier) -> PlanEntry {
        var e = PlanEntry()
        e.decl = d
        e.need = need
        e.tier = tier
        e.fid  = Speller::fid_of(d)
        e.off  = self._off_of(unwrap!(d))
        e.own = e.fid == self._home
        // A tuple record (TupleRecords) is minted from no file and sits in no
        // module's header: it is OWN everywhere, so a header defines it (under
        // InterfaceEmitter's guard) instead of including the builtin root's,
        // which never declares it.
        var *ts? = dyn_cast_if_present<Declarations::StructDecl>(d)
        if ts != &null && ts->tuple_arity > 0 {
            e.own = true
        }

        return e
    }

    /// (file rank, offset) ascending, entries that tie keeping their order.
    /// Each entry's rank is read once and its place in `v` breaks every tie,
    /// so the order does not depend on the sort that runs: a plan of a large
    /// program's TU holds thousands of entries.
    priv fn _sort(self, @inout v: [PlanEntry]) {
        var n = v.size()
        if n < 2 {
            return
        }

        // By the file's rank (set_file_ranks), not its fid: the order is then
        // the same in every graph that holds the TU.
        var rank: [u64]
        var off:  [usize]
        var ix:   [usize]
        for var i: usize = 0; i < n; ++i {
            rank.push(self._rank_of((v)[i].fid))
            off.push((v)[i].off)
            ix.push(i)
        }

        var *ranks = &rank
        var *offs  = &off
        ix.sort_by(
            fn (a: *const usize, b: *const usize) |ranks, offs| -> Ordering {
                if (*ranks)[*a] != (*ranks)[*b] {
                    return (*ranks)[*a] <=> (*ranks)[*b]
                }

                if (*offs)[*a] != (*offs)[*b] {
                    return (*offs)[*a] <=> (*offs)[*b]
                }

                return *a <=> *b
            },
        )

        var out: [PlanEntry]
        for var i: usize = 0; i < n; ++i {
            out.push((v)[ix[i]])
        }

        for var i: usize = 0; i < n; ++i {
            (v)[i] = out[i]
        }
    }

    /// Stable topological sort on Complete edges. A cycle of them has no order,
    /// which is an ICE: by-value cycles are TypeCycleCheck's to reject.
    ///
    /// Each round takes the LOWEST-index entry none of whose untaken entries it
    /// needs. The edges are asked once each (n^2 _entry_needs calls, each a walk
    /// of a record's fields and methods) into a matrix, and a per-entry count of
    /// untaken needs replaces the rescan: asking them per round was n^3 calls,
    /// the single biggest cost of codegen's serial pre-pass on a large graph.
    /// Same picks in the same order as the rescanning form.
    priv fn _toposort(self, @inout v: [PlanEntry]) {
        var n = v.size()
        if n < 2 {
            return
        }

        var out:   [PlanEntry]
        var taken: [u8]
        // needs[i * n + j]: entry i must follow entry j. pending[i]: how many
        // untaken j entry i still needs.
        var needs:   [u8]
        var pending: [usize]
        var wanted:  [usize] // pending[i], for the preferences alone
        needs.resize(n * n, 0 as u8)
        for var i: usize = 0; i < n; ++i {
            taken.push(0)
            var c: usize = 0
            for var j: usize = 0; j < n; ++j {
                if j == i {
                    continue
                }

                if self._entry_needs(&(v)[i], &(v)[j]) {
                    needs[i * n + j] = (1)
                    c += 1
                }
            }

            pending.push(c)
        }

        // What a record's inline bodies may instantiate (NeedRow::held), marked
        // 2: it goes first as well where some order allows it.
        var at_of: llvm::DenseMap<u64, u64>
        for var j: usize = 0; j < n; ++j {
            if self._is_record_entry(&(v)[j]) {
                at_of.try_emplace(self._spine_key((v)[j].decl), j as u64)
            }
        }

        for var i: usize = 0; i < n; ++i {
            // A witness or a scope compiles its forwarders where it is defined,
            // over the records it already follows.
            var *e       = &(v)[i]
            var c: usize = 0
            if e->witness != &null {
                var *deps = &unwrap!(e->witness)->deps
                for var k: usize = 0; k < deps->size(); ++k {
                    c += self._prefer_held((*deps)[k], i, n, &at_of, &needs)
                }
            } else if e->scope != &null {
                var *deps = &unwrap!(e->scope)->deps
                for var k: usize = 0; k < deps->size(); ++k {
                    c += self._prefer_held((*deps)[k], i, n, &at_of, &needs)
                }
            } else if self._is_record_entry(e) {
                c = self._prefer_held(e->decl, i, n, &at_of, &needs, true)
            }

            wanted.push(c)
        }

        for var round: usize = 0; round < n; ++round {
            var picked = usize::MAX
            for var i: usize = 0; i < n; ++i {
                if taken[i] == 0 && pending[i] == 0 && wanted[i] == 0 {
                    picked = i
                    break
                }
            }

            if picked == usize::MAX {
                picked = self._drop_preference(&needs, &taken, &pending)
            }

            if picked == usize::MAX {
                // A cycle through an early item (Compiler/Spec/Eval.md#value-nodes) is EvalUsageChecking's
                // to report.
                var stuck = usize::MAX
                for var i: usize = 0; i < n; ++i {
                    if taken[i] != 0 {
                        continue
                    }

                    if (v)[i].eval_item != &null {
                        self._ice(
                            unwrap!(v[i].decl)->range,
                            "EmitPlan: no order defines the eval items a declaration's type computes from ahead of it; EvalUsageChecking::_check_order should have reported the cycle",
                        )
                    }

                    if stuck == usize::MAX {
                        stuck = i
                    }
                }

                // In every build: there is no entry to take.
                self._ice(
                    unwrap!(v[stuck].decl)->range,
                    "EmitPlan: no order defines these declarations; each needs another of them complete first",
                )
            }

            taken[picked] = 1
            out.push((v)[picked])
            for var i: usize = 0; i < n; ++i {
                if taken[i] != 0 {
                    continue
                }

                if needs[i * n + picked] == 1 {
                    pending[i] -= 1
                } else if needs[i * n + picked] == 2 {
                    wanted[i] -= 1
                }
            }
        }

        for var i: usize = 0; i < n; ++i {
            (v)[i] = out[i]
        }
    }

    /// Entry `i` prefers to follow what planned record `d` holds (NeedRow::held):
    /// marks 2 in `needs` for each it does not already need, and counts them.
    /// `own`: `i` is d's own definition, which needs less when it builds
    /// nothing (NeedRow::stored).
    priv fn _prefer_held(self,
                         d:     *Decl?,
                         i:     usize,
                         n:     usize,
                         at_of: *llvm::DenseMap<u64, u64>,
                         needs: *[u8],
                         own:   bool = false) -> usize {
        if d == &null || at_of->find(self._spine_key(d)) == at_of->end() {
            return 0
        }

        var c:   usize = 0
        var *row       = &self._need_rows[self._need_row(d)]
        var *h         = &row->held
        if own && !row->builds {
            h = &row->stored
        }

        for var it = h->begin(); it != h->end(); ++it {
            var to = at_of->find(*it)
            if to == at_of->end() {
                continue
            }

            var at = i * n + to->second as usize
            if to->second as usize != i && (*needs)[at] == 0 {
                (*needs)[at] = 2
                c += 1
            }
        }

        return c
    }

    /// The entry _toposort takes when every untaken one waits: `vector<B>` in A
    /// beside a B that holds an A by value needs A first, whatever A prefers.
    /// Follows needs, a must before a preference, until an entry repeats; that
    /// cycle's lowest entry with no must left is the one, so a preference off
    /// the cycle is kept. usize::MAX when the cycle is of musts alone.
    priv fn _drop_preference(self,
                             needs:   *const [u8],
                             taken:   *const [u8],
                             pending: *const [usize]) -> usize {
        var n          = taken->size()
        var seen: [u8]
        seen.resize(n, 0 as u8)
        var at: usize = 0
        while (*taken)[at] != 0 {
            at += 1
        }

        // 1 on the way in, 2 on the second lap, which is the cycle alone.
        var picked = usize::MAX
        while seen[at] < 2 {
            seen[at] += 1
            if seen[at] == 2 && (*pending)[at] == 0 && at < picked {
                picked = at
            }

            var want: u8    = if ((*pending)[at] == 0) => 2 else => 1
            var next: usize = 0
            while next < n && ((*taken)[next] != 0 || (*needs)[at * n + next] != want) {
                next += 1
            }

            // `pending` out of step with `needs`: no pick, so the caller ICEs.
            if next == n {
                return usize::MAX
            }

            at = next
        }

        return picked
    }

    /// `e` is a record's or enum's own definition: no witness, scope or eval item.
    priv fn _is_record_entry(self, e: *PlanEntry) -> bool {
        return e->witness == &null && e->scope == &null && e->eval_item == &null && e->decl != &null
    }

    /// True when entry `who` must follow entry `dep`. A scope follows its
    /// deps; nothing waits on a scope (a friend line needs only tier 0).
    priv fn _entry_needs(self, who: *PlanEntry, dep: *PlanEntry) -> bool {
        if who->eval_item != &null || dep->eval_item != &null {
            if who->witness != &null
                || who->scope != &null
                || dep->witness != &null
                || dep->scope != &null {
                return false
            }

            return self._eo_has(who->decl, dep->decl)
        }

        if who->witness != &null {
            var *w? = who->witness
            if dep->witness != &null {
                // A std::hash adapter's operator calls its row's specialization.
                if unwrap!(w)->std_hash && !unwrap!(dep->witness)->std_hash && unwrap!(dep->witness)->row == unwrap!(w)->row {
                    return true
                }

                if unwrap!(dep->witness)->row != &null {
                    return self._row_needs_row(unwrap!(w), unwrap!(dep->witness))
                }

                for var i: usize = 0; i < unwrap!(w)->after.size(); ++i {
                    if unwrap!(w)->after[i] == unwrap!(dep->witness)->iface {
                        return true
                    }
                }

                return false
            }

            if dep->scope != &null {
                for var i: usize = 0; i < unwrap!(w)->scopes.size(); ++i {
                    var *sp = &self._scopes[unwrap!(w)->scopes[i]]
                    if sp == dep->scope {
                        return true
                    }
                }

                return false
            }

            for var i: usize = 0; i < unwrap!(w)->deps.size(); ++i {
                if unwrap!(w)->deps[i] == dep->decl {
                    return true
                }
            }

            return false
        }

        if dep->witness != &null {
            return false
        }

        if dep->scope != &null {
            return false
        }

        if who->scope != &null {
            for var i: usize = 0; i < unwrap!(who->scope)->deps.size(); ++i {
                if unwrap!(who->scope)->deps[i] == dep->decl {
                    return true
                }
            }

            return false
        }

        // A specialization's definition follows its primary's: a partial
        // whose pattern instantiates the primary (`Store<Store<P>*>`) needs it
        // defined, and keeping the pair in order costs nothing otherwise.
        if Speller::is_record_spec(who->decl)
            && Speller::rep(DeclFacts::decl_instantiated_from(who->decl)) == dep->decl {
            return true
        }

        return self._needs_complete(who->decl, dep->decl)
    }

    /// True when specialization `who` must follow specialization `dep`. A
    /// full specialization's inline forwarders call an extension's members
    /// at the conformer's arguments, and C++ checks that call's bounds where
    /// the forwarder is written: `Iterator_witness<Skip<Gen<i32>>>::next`
    /// needs `Gen<i32>` to meet Iterator there, so the specialization that
    /// makes it conform comes first. That one is the full specialization of
    /// a type among the conformer's arguments, or a partial one over such a
    /// type's template. A generic row waits on no row and an argument is a
    /// smaller type than the record naming it, so the edges close no cycle.
    priv fn _row_needs_row(self, who: *WitnessPiece, dep: *WitnessPiece) -> bool {
        if who->row == &null || who->std_hash || dep->std_hash {
            return false
        }

        if EmitWitness::is_generic_row(unwrap!(who->row)) {
            return false
        }

        return self._type_names_arg(
            unwrap!(who->row)->conformer,
            unwrap!(dep->row)->conformer,
            EmitWitness::is_generic_row(unwrap!(dep->row)),
            0,
        )
    }

    /// True when `part` is a generic argument of record `whole`, at any
    /// depth; with `by_template`, when an argument is an instance of
    /// `part`'s template (`Gen<i32>` for a generic row's `Gen<T>`).
    priv fn _type_names_arg(self,
                            whole:       *Type?,
                            part:        *Type?,
                            by_template: bool,
                            depth:       u32) -> bool {
        if whole == &null || part == &null || depth > 32 {
            return false
        }

        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(whole))
        if r == &null {
            return false
        }

        var *pr? = dyn_cast_if_present<RecordType>(canon_unqual(part))
        for var i: usize = 0; i < r->args.size(); ++i {
            var *a = r->args[i]
            if is_null_addr(a) {
                continue
            }

            var *c? = canon_unqual(a)
            if c == part {
                return true
            }

            var *ar? = dyn_cast_if_present<RecordType>(c)
            if by_template
                && ar != &null
                && pr != &null
                && Speller::template_of(ar->decl) == Speller::template_of(
                    pr->decl,
                ) {
                return true
            }

            if self._type_names_arg(a, part, by_template, depth + 1) {
                return true
            }
        }

        return false
    }

    /// Tier 0 is (fid, offset) order, which puts a specialization written
    /// above its primary, or in a file sorting before the primary's, ahead of
    /// the primary's declaration: C++ rejects a specialization of an
    /// undeclared template. The same goes for every record template its
    /// pattern names (`Box<(T, i32)>` names the builtin root's Tuple2,
    /// `Box<Pair<T>>` an imported module's Pair, both ranked after the
    /// TU's own file): the head's argument list is parsed against them.
    /// Each such entry moves to just after the last of those; everything
    /// else keeps its place.
    priv fn _specs_after_primary(self, @inout v: [PlanEntry]) {
        var moved        = true
        var guard: usize = 0
        while moved && guard < v.size() + 1 {
            moved = false
            guard += 1
            for var i: usize = 0; i < v.size(); ++i {
                var *d? = (v)[i].decl
                if (v)[i].scope != &null
                    || (v)[i].witness != &null
                    || !Speller::is_record_spec(d) && !Speller::is_fn_spec(d) {
                    continue
                }

                var *prim? = Speller::rep(DeclFacts::decl_instantiated_from(d))
                var named: [*Decl?]
                var sargs           = DeclFacts::decl_spec_args(d)
                for var k: usize = 0; k < sargs.size(); ++k {
                    if !is_null_addr(sargs[k]) {
                        Speller::templates_named(sargs[k]->canonical, &named, 0)
                    }
                }

                var at = usize::MAX
                for var j: usize = i + 1; j < v.size(); ++j {
                    if (v)[j].scope != &null || (v)[j].witness != &null {
                        continue
                    }

                    var *dj? = (v)[j].decl
                    if dj == prim {
                        at = j
                        continue
                    }

                    // Only a primary counts: a specialization needs the
                    // templates declared, never another specialization.
                    if named.size() == 0 || Speller::is_record_spec(dj) || Speller::is_fn_spec(dj) {
                        continue
                    }

                    var *tj? = Speller::template_of(dj)
                    for var k: usize = 0; k < named.size(); ++k {
                        if named[k] == tj {
                            at = j
                            break
                        }
                    }
                }

                if at == usize::MAX {
                    continue
                }

                var e = (v)[i]
                for var j: usize = i; j < at; ++j {
                    (v)[j] = (v)[j + 1]
                }

                (v)[at] = e
                moved   = true
                break
            }
        }
    }

    /// True when `who`'s definition requires `dep`'s definition first. An
    /// ADT's definition is its layout record's (adt_record); LayoutSpine sees
    /// through its anonymous union and payload structs.
    priv fn _needs_complete(self, who: *Decl?, dep: *Decl?) -> bool {
        if who == &null || dep == &null {
            return false
        }

        // Asked for every pair of tier-1 entries: the answer for one
        // `who` is two sets built by one walk (_need_row), so a pair is a lookup.
        var *r = &self._need_rows[self._need_row(who)]
        if r->direct.contains(dep as usize as u64) {
            return true
        }

        return r->layout.contains(self._spine_key(dep))
    }

    /// layout_decl(d) as the key LayoutSpine collects; 0 for none.
    priv fn _spine_key(self, d: *Decl?) -> u64 {
        var *ld? = self.layout_decl(d)
        return if (ld != null) => (unwrap!(ld) as usize as u64) else => 0
    }

    /// What `who`'s definition needs complete before it, for every dep at once:
    /// - direct: a value parameter of class or enum type (`<eval C: Config>`,
    ///   Compiler/Spec/Eval.md 7e), a specialization's primary's included
    ///   (value_param_records): C++ needs it complete wherever the template is declared,
    ///   and every class whose value-parameter template `who` names at all,
    ///   through a pointer too (its forward declaration follows the class),
    ///   or whose nested type it names.
    /// - layout: what `who` holds by value (LayoutSpine): its bases, fields
    ///   and C++ default arguments, an ADT's payloads.
    /// - held: the records `layout` leaves out that a body compiled inside the
    ///   definition (an ADT's members, a memberwise constructor, a default
    ///   argument's temporary) may need complete (LayoutSpine::held).
    /// A record nested in `who` is defined INSIDE its body (`struct Entry` in
    /// a class), so what it needs orders `who` exactly as `who`'s own fields
    /// do; an Entry reached only through a template argument (`vector<Entry>`)
    /// or not at all would otherwise leave the outer record ahead of a field
    /// type it needs complete. Its row is folded in.
    priv fn _need_row(self, who: *Decl?) -> usize {
        self._require_order_memos()
        var key = ((if (who != null) => (unwrap!(who) as usize) else => (0 as usize)) as u64)
        var hit = self._need_memo.find(key)
        if hit != self._need_memo.end() {
            return hit->second as usize
        }

        var row            = NeedRow()
        var vrecs: [*Decl]
        self.value_param_records(who, &vrecs)
        for var i: usize = 0; i < vrecs.size(); ++i {
            row.direct.insert(vrecs[i] as usize as u64)
        }

        {
            var vr  = self._vp_row(who)
            var *vn = &self._vp_rows[vr]
            for var it = vn->vp.begin(); it != vn->vp.end(); ++it {
                row.direct.insert(*it)
            }

            for var it = vn->nest.begin(); it != vn->nest.end(); ++it {
                row.direct.insert(*it)
            }
        }

        var *rec? = self.adt_record(who)
        var *ndc? = Speller::dc_of(rec)
        if ndc != &null {
            for var i: usize = 0; i < ndc->dc_decls.size(); ++i {
                var *nd = *ndc->dc_decls.get(i)
                if is_null_addr(nd) || !self._is_type_decl(nd) {
                    continue
                }

                if isa<Declarations::UnionDecl>(nd)
                    && cast<Declarations::UnionDecl>(nd)->is_anonymous {
                    continue
                }

                var *nr? = Speller::rep(nd)
                if nr == who {
                    continue
                }

                var ni  = self._need_row(nr)   // may grow _need_rows: index, not pointer.
                var *nn = &self._need_rows[ni]
                for var it = nn->direct.begin(); it != nn->direct.end(); ++it {
                    row.direct.insert(*it)
                }

                for var it = nn->layout.begin(); it != nn->layout.end(); ++it {
                    row.layout.insert(*it)
                }

                for var it = nn->held.begin(); it != nn->held.end(); ++it {
                    row.held.insert(*it)
                }

                for var it = nn->stored.begin(); it != nn->stored.end(); ++it {
                    row.stored.insert(*it)
                }

                row.builds = row.builds || nn->builds
            }
        }

        var probe = LayoutSpine(&self, who)
        probe.collect = unsafe &row.layout
        probe.parts(unwrap!(rec))
        // The default arguments' temporaries on their own first: a class that
        // has one builds in its definition, as every ADT and struct does.
        var temps: llvm::DenseSet<u64>
        var held                       = LayoutSpine(&self, who)
        held.collect = unsafe &temps
        held.held    = true
        var *cd? = dyn_cast_if_present<Declarations::ClassDecl>(rec)
        var *sd? = dyn_cast_if_present<Declarations::StructDecl>(rec)
        if cd != &null {
            probe.defaults(&cd->methods)
            held.defaults(&cd->methods)
        } else if sd != &null {
            probe.defaults(&sd->methods)
            held.defaults(&sd->methods)
        }

        row.builds = row.builds
            || cd == &null
            || temps.size() > 0
            || DeclFacts::record_keeps_unset(rec)

        for var it = temps.begin(); it != temps.end(); ++it {
            row.held.insert(*it)
        }

        held.collect = unsafe &row.held
        held.parts(unwrap!(rec))
        held.collect = unsafe &row.stored
        held.stored  = true
        held.parts(unwrap!(rec))

        var at = self._need_rows.size()
        self._need_rows.push(row)
        self._need_memo.try_emplace(key, at as u64)
        return at
    }
}
