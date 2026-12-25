/// --- The Kairo Project ----------------- Sema/Incremental/Retract.k --- ///
///
/// Taking a set of files back out of the instantiation registry
/// before a live check re-checks them (Tooling/LiveCheck.k,
/// Compiler/Spec/IncrementalSema.md phase 4).
///
///   The registry is build-wide and its entries outlive the files that
///   caused them. Two things are true of an entry once a set of files is
///   re-read:
///
///     - It NAMES a declaration of the set (its primary, its pattern, an
///       explicit specialization, or a record in its arguments, directly or
///       through another such instance). No kept file can name that
///       declaration, so no kept file names the entry: it is DROPPED. Left
///       in, the discovery walk would read a tree that is gone.
///     - It names kept declarations only, and a kept file may hold its node
///       (a second namer), so it stays, at the same address. But what the
///       registry did ONCE for it on behalf of a file of the set is taken
///       back: if the use that made it live is in the set, it is no longer
///       live nor walked, and its once-only reports are armed again, so the
///       set's re-check makes it live from the new text and reports what a
///       fresh run reports there.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "stdlib.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/AddrRanges.hh"
ffi "c++" import "vector"
ffi "c++" import "chrono"

import AST::Context::ASTContext::ASTContext
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::InstantiationRegistry::{
    InstLiveness,
    InstanceEntry,
    InstantiationRegistry,
}
import AST::DeclFacts::decl_is_imported
import AST::Node::Base::Decl
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Sema::Foreign::ForeignRegistry::ForeignRegistry
import Sema::Incremental::Facts::incr_type_records
import Sema::Resolve::NameLookup::NameLookup
import Support::NullAddr::is_null_addr
import std::io

pub class RetractStats {
    pub var entries: usize = 0 ///< in the registry before
    pub var dropped: usize = 0
    pub var rearmed: usize = 0
    pub var foreign: usize = 0 ///< USRs forgotten
    /// Kept C++ template shells whose one fill was demanded by the set.
    pub var fills_owned: usize = 0
    /// The re-armed entries: a re-check that does not make one live again
    /// has lost its first use to a kept file.
    pub var rearmed_list: [*InstanceEntry]
    pub var rearmed_was:  [string]         ///< parallel: depth, and whether it was reached
    /// The dropped entries (they stay allocated: a list of re-armed ones
    /// from an earlier retraction may hold one).
    pub var dropped_list: [*InstanceEntry]
    /// Whose each retracted Kairo instance's first use was, before: the
    /// primary's address (what a file's dependency log names when it asks
    /// for any instance of it), the file of the use, and the entry when it
    /// was re-armed (null: dropped). A re-check that leaves Sema's order
    /// (LiveCheck::drain's prefer) reads it to keep first uses first.
    pub var first_prim:  [u64]
    pub var first_fid:   [u32]
    pub var first_entry: [*InstanceEntry?]

    pub fn RetractStats(self) = default
}

/// The declarations `e` names, into `out`: its primary, its pattern, an
/// explicit specialization, and the records in its arguments. An entry
/// that names a declaration of a tree goes with that tree.
priv fn _entry_names(e: *InstanceEntry, out: *[*Decl?]) {
    out->push(e->primary)
    out->push(e->pattern)
    if e->is_explicit {
        out->push(e->decl)
    }

    var recs: [*Decl]
    for var k: usize = 0; k < e->args.size(); ++k {
        incr_type_records(e->args[k], 0, &recs)
    }

    for var k: usize = 0; k < e->pattern_args.size(); ++k {
        incr_type_records(e->pattern_args[k], 0, &recs)
    }

    for var k: usize = 0; k < recs.size(); ++k {
        out->push(recs[k])
    }
}

/// takes the files `fids` (their contexts still in `gs`: call
/// before they are detached) out of the registry.
pub fn retract_instances(gs:         *GlobalDisambigTable,
                         sm:         *SourceManager,
                         freg:       *ForeignRegistry?,
                         const fids: [u32]) -> RetractStats {
    var st   = RetractStats()
    var ctxs = llvm::DenseSet<u64>()
    var in_f = llvm::DenseSet<u64>()
    for var f: u32 in fids {
        in_f.insert(f as u64)
        var *c? = gs->get_context(f)
        if c != &null {
            ctxs.insert(c as usize as u64)
        }
    }

    var tdbg                  = getenv(r"KAIRO_LIVE_DEBUG") != &null
    var tm0                   = cxx::std::chrono::steady_clock::now()
    var *reg                  = gs->instances()
    var all: [*InstanceEntry]
    reg->collect(&all)
    st.entries = all.size()

    // The declarations each entry names, once: the loop below asks again
    // on every pass.
    var names: [[*Decl?]]
    for var i: usize = 0; i < all.size(); ++i {
        var own: [*Decl?]
        _entry_names(all[i], &own)
        names.push(own)
    }

    // Dead: names a declaration of the set, or an instance that does.
    var dead_nodes      = llvm::DenseSet<u64>()
    var dead:      [u8]
    for var i: usize = 0; i < all.size(); ++i {
        dead.push(0 as u8)
    }

    var grew = true
    while grew {
        grew = false
        for var i: usize = 0; i < all.size(); ++i {
            if dead[i] != 0 {
                continue
            }

            var *e  = all[i]
            var hit = false
            for var k: usize = 0; k < names[i].size() && !hit; ++k {
                var *d? = names[i][k]
                if d == &null {
                    continue
                }

                if dead_nodes.contains(d as usize as u64) {
                    hit = true
                    break
                }

                var *dc? = NameLookup::ctx_of(d)
                if dc != &null && ctxs.contains(dc as usize as u64) {
                    hit = true
                }
            }

            if hit {
                dead[i] = (1 as u8)
                grew    = true
                // The node minted for THIS instance is dead with it. Not
                // every entry has one of its own: a function template's
                // entry holds the template's declaration itself, which
                // every other instance of the template and the foreign
                // registry share, and an explicit specialization's is the
                // user's declaration, judged by its own file.
                if e->decl != &null && e->decl != e->primary && !e->is_explicit {
                    dead_nodes.insert((if (e->decl != null) => (unwrap!(e->decl) as usize) else => (0 as usize)) as u64)
                }
            }
        }
    }

    var drop:   [*InstanceEntry]
    var rewalk: [*InstanceEntry] // MixinObjectCheck walks them from the start
    for var i: usize = 0; i < all.size(); ++i {
        var *e = all[i]
        if e->use_at.is_valid() && e->primary != &null && !decl_is_imported(e->primary) {
            st.first_prim.push((if (e->primary != null) => (unwrap!(e->primary) as usize) else => (0 as usize)) as u64)
            st.first_fid.push(sm->resolve(e->use_at.start).fid as u32)
            var first: *InstanceEntry? = null
            if dead[i] == 0 {
                first = e
            }

            st.first_entry.push(first)
        }

        if dead[i] != 0 {
            drop.push(e)
            continue
        }

        // Kept. What was done once for a file of the set is undone.
        // A member template's per-receiver walks run again at the next use:
        // what one made live may be re-armed below, or dropped.
        e->on_owners.clear()
        if e->mixin_walks > 1 {
            rewalk.push(e)
        }

        var rearm = false
        if e->use_at.is_valid() && in_f.contains((sm->resolve(e->use_at.start).fid as u32) as u64) {
            rearm = true
        }

        if e->via_at.is_valid() && in_f.contains((sm->resolve(e->via_at.start).fid as u32) as u64) {
            rearm = true
        }

        // An imported C++ template's shell is made live by the fill that
        // demanded it (ForeignInstantiate::fill), which runs once and is
        // not run again by a re-check; it has no bounds to report and no
        // Kairo body to walk, so it is left as it is.
        if rearm && e->primary != &null && decl_is_imported(e->primary) {
            rearm = false
        }

        // A kept shell that was FILLED on behalf of a file of the set: the
        // fill ran once, for that file (its requests, clang's reports for
        // the instantiation), and a re-check of the file does not run it
        // again. Counted; the caller does not re-check in place over one.
        if e->fill_fid >= 0 && in_f.contains((e->fill_fid as u32) as u64) {
            st.fills_owned += 1
        }

        if rearm {
            st.rearmed_was.push(
                f"depth {e->depth}" + (if (e->via != &null) => (", reached")
                                       else => "") + (if (e->failed) => (", failed")
                                                      else => "") + (if (e->liveness == InstLiveness::Walked) => (", walked")
                                                                     else => ""),
            )

            // What the first use decided goes with it; what any use
            // would have found the same stays:
            //  - `failed` is the verdict of the bounds check where the
            //    entry became live. The re-check makes it live again and
            //    asks again (ConformanceChecking::_check_bounds), which
            //    sets it if a bound still fails; left set over a fixed
            //    cause it would silence every later file's own check of
            //    the instance (_recheck returns on it), which a fresh run
            //    makes.
            //  - `rows` / `rows_done` are the union of what EVERY file
            //    that checked the instance found: the kept files' part
            //    stands, the set's is added again by its re-check (the
            //    same rows, by identity), and a row that named the set is
            //    out already (retract_rows).
            //  - `panic_done`, `panic_result`, `panic_types`, `fmt_types`,
            //    `fmt_names` are computed
            //    from the primary and the arguments alone (PanicInstances,
            //    by substitution, no report): both are kept declarations,
            //    or the entry would have been dropped.
            e->failed             = false
            e->depth              = 0
            e->use_at             = SourceRange::invalid()
            e->via                = &null
            e->via_at             = SourceRange::invalid()
            e->liveness           = InstLiveness::Minted
            e->ambiguity_reported = false
            e->undecided_reported = false
            e->panic_checked      = false
            e->extent_checked     = false
            e->layout_swept       = false
            st.rearmed += 1
            st.rearmed_list.push(e)
            if e->mixin_walks == 1 {
                rewalk.push(e)
            }
        }

        if e->formed_fid != u32::MAX && in_f.contains(e->formed_fid as u64) {
            e->formed_fid  = u32::MAX
            e->formed_at   = SourceRange::invalid()
            e->formed_rank = u64::MAX
            e->formed_seq  = u64::MAX
        }
    }

    st.dropped      = drop.size()
    st.dropped_list = drop.copy()
    reg->forget_owner_uses()
    reg->drop_entries(&drop)
    reg->drop_mixin_sites(&rewalk)
    for var i: usize = 0; i < rewalk.size(); ++i {
        rewalk[i]->mixin_walks = 0
    }

    var tm1 = cxx::std::chrono::steady_clock::now()

    // The foreign registry: a USR that stands for a declaration of the set
    // (the C++ stand-in of a Kairo record) or for something imported into a
    // dropped shell would hand the next fill the old declaration.
    if freg != &null {
        var usrs:  [llvm::StringRef]
        var decls: [*Decl]
        freg->entries(&usrs, &decls)
        var dbg                        = getenv(r"KAIRO_LIVE_DEBUG") != &null
        var gone:    [llvm::StringRef]
        var orphans: [llvm::StringRef]
        // The verdict of every declaration a walk passed: the registry
        // holds a USR for each member of each imported class (hundreds of
        // thousands on a graph that uses C++ containers), and they share
        // their owners.
        var memo = llvm::DenseMap<u64, u8>()
        for var i: usize = 0; i < usrs.size(); ++i {
            var *cur          = decls[i]
            var is_dead       = false
            var path:   [u64]
            for var hop: usize = 0; hop < 16 && !is_null_addr(cur) && !is_dead; ++hop {
                var seen = memo.find(cur as usize as u64)
                if seen != memo.end() {
                    is_dead = seen->second == (1 as u8)
                    break
                }

                path.push(cur as usize as u64)
                if dead_nodes.contains(cur as usize as u64) {
                    is_dead = true
                    break
                }

                var *dc? = NameLookup::ctx_of(cur)
                if dc != &null && ctxs.contains(dc as usize as u64) {
                    is_dead = true
                    break
                }

                var *up? = cur->semantic_dc
                if up == &null {
                    up = cur->lexical_dc
                }

                if up == &null {
                    break
                }

                var *owner? = up->dc_owner
                if owner == &null {
                    break
                }

                cur = unwrap!(owner)
            }

            for var k: usize = 0; k < path.size(); ++k {
                memo[path[k]] = if (is_dead) => (1 as u8) else => (2 as u8)
            }

            if is_dead {
                // The stand-in of a declaration of the set itself, against
                // something imported into a dropped shell.
                var *own? = NameLookup::ctx_of(decls[i])
                if own != &null
                    && ctxs.contains(own as usize as u64)
                    && !dead_nodes.contains(decls[i] as usize as u64) {
                    orphans.push(usrs[i])
                    if dbg {
                        var us = kairo::std::from_std_string<string>(
                            usrs[i].str(),
                        )

                        io::eprintln(f"[retract] orphan {us}")
                    }
                } else {
                    gone.push(usrs[i])
                    if dbg {
                        var *oc? = NameLookup::ctx_of(decls[i])
                        var where_ = if (oc != &null
                                         && !is_null_addr(oc->sm)) => (oc->sm->get_filename(
                                         oc->fid,
                                     ))
                                     else => "?"
                        var dn = if (dead_nodes.contains(
                                     decls[i] as usize as u64,
                                 )) => (" dead-node")
                                 else => ""
                        var us = kairo::std::from_std_string<string>(
                            usrs[i].str(),
                        )

                        io::eprintln(
                            f"[retract] gone {us} kind={(decls[i]->kind as u8) as u32} ctx={where_}{dn}",
                        )
                    }
                }
            }
        }

        var shells: [*Decl]
        for var i: usize = 0; i < drop.size(); ++i {
            if drop[i]->decl != &null && dead_nodes.contains((if (drop[i]->decl != null) => (unwrap!(drop[i]->decl) as usize) else => (0 as usize)) as u64) {
                shells.push(unwrap!(drop[i]->decl))
            }
        }

        st.foreign = gone.size() + orphans.size()
        freg->adopted.clear()
        var tm2 = cxx::std::chrono::steady_clock::now()
        freg->forget(&gone, &orphans, &shells)
        if tdbg {
            var a = cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
                tm1 - tm0,
            ).count() as i64
            var b = cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
                tm2 - tm1,
            ).count() as i64
            var c = cxx::std::chrono::duration_cast<cxx::std::chrono::microseconds>(
                cxx::std::chrono::steady_clock::now() - tm2,
            ).count() as i64
            io::eprintln(
                f"[retract] {all.size()} entries {a} us, {usrs.size()} usrs {b} us, forget {gone.size()}+{orphans.size()}+{shells.size()} {c} us",
            )
        }
    }

    return st
}


/// a retraction's part of the stores' sweep: the conformance rows
/// that name a declaration of `fids` (a witness, the declaring
/// `impl`, a conformer that is one of its records) leave the
/// tables NOW, while the files' trees are still allocated.
///
/// A row is found by (conformer, interface), and `extend i32
/// impl I` in a file of the set is found by every later
/// question about i32: left in, a re-check is answered from
/// the old text (a witness that was renamed away still
/// conforms), and the file's own re-check adds nothing, the
/// row being there.
pub fn retract_rows(gs: *GlobalDisambigTable, const fids: [u32]) {
    var dead = kairo::AddrRanges()
    dead.label(kairo::std::to_std_string("a file being re-read"))
    for var f: u32 in fids {
        var *c? = gs->get_context(f)
        if c != &null {
            c->ranges_into(&dead, 0)
        }
    }

    dead.seal()
    var shells = llvm::DenseSet<u64>()
    var types  = llvm::DenseSet<u64>()
    var *reg   = gs->instances()
    reg->dead_shells(&shells)
    gs->types()->sweep(&dead, &shells, &types, true)

    reg->sweep_dead(&dead, &types, true)
}

/// before `fids` are re-read or released: they are taken out of
/// the build-wide stores that outlive a tree and are read by a
/// later check (the instantiation registry, the foreign registry,
/// the conformance rows). Their contexts are still in `gs`, and
/// every file that imports one of them is in `fids` or has gone
/// the same way.
///
/// What is keyed by an address of theirs and merely unreachable
/// while they stay allocated (a canonical record type, a dropped
/// entry) is left: the trees are kept, or swept before they are
/// freed (CompilerInstance::release, FrontendAction::sweep_retired).
pub fn retract_files(gs:         *GlobalDisambigTable,
                     sm:         *SourceManager,
                     freg:       *ForeignRegistry?,
                     const fids: [u32]) -> RetractStats {
    var st = retract_instances(gs, sm, freg, fids)
    retract_rows(gs, fids)
    return st
}


/// How many entries of the instantiation registry name a declaration
/// whose address is in `where_` (the arena blocks of some trees). By
/// address alone: nothing in `where_` is read, so the trees may be gone.
pub fn instances_naming(gs: *GlobalDisambigTable, where_: *kairo::AddrRanges) -> usize {
    var n:   usize            = 0
    var all: [*InstanceEntry]
    gs->instances()->collect(&all)
    for var i: usize = 0; i < all.size(); ++i {
        var own: [*Decl?]
        _entry_names(all[i], &own)
        for var k: usize = 0; k < own.size(); ++k {
            var *d? = own[k]
            if d != &null && where_->has(unsafe (d as unsafe *const void)) {
                n += 1
                break
            }
        }
    }

    return n
}


/// the self-check of a live check (KAIRO_LIVE_DEBUG): once a
/// re-check is done, nothing the purged stores still hold may name a
/// declaration of a REPLACED tree (`retired`: the contexts
/// detach_for_refresh kept). Walks the instantiation registry (each
/// entry's primary, pattern, explicit declaration, and the records
/// in its arguments) and the foreign registry (each USR's
/// declaration and its owners), prints what it finds and returns how
/// many.
///
/// What this does NOT walk: the canonical type table, the
/// conformance rows, tuple records, nullable layouts and
/// default-argument thunks. A hit here is a retraction that
/// missed something; no hit says nothing about those.
pub fn verify_retired(gs:            *GlobalDisambigTable,
                      freg:          *ForeignRegistry?,
                      const retired: [unsafe *void]) -> usize {
    var dead = llvm::DenseSet<u64>()
    for var i: usize = 0; i < retired.size(); ++i {
        if retired[i] != &null {
            dead.insert(retired[i] as usize as u64)
        }
    }

    var bad: usize = 0
    if dead.empty() {
        return 0
    }

    var all: [*InstanceEntry]
    gs->instances()->collect(&all)
    for var i: usize = 0; i < all.size(); ++i {
        var *e            = all[i]
        var own: [*Decl?]
        _entry_names(e, &own)
        for var k: usize = 0; k < own.size(); ++k {
            if own[k] == &null {
                continue
            }

            var *dc? = NameLookup::ctx_of(own[k])
            if dc != &null && dead.contains(dc as usize as u64) {
                bad += 1
                if bad <= 20 {
                    var where_ = if (!is_null_addr(dc->sm)) => (dc->sm->get_filename(
                                     dc->fid,
                                 ))
                                 else => "?"
                    io::eprintln(
                        f"[live] self-check: a kept instance (depth {e->depth}) names a declaration of a replaced tree of {where_}",
                    )
                }

                break
            }
        }
    }

    if freg != &null {
        var usrs:  [llvm::StringRef]
        var decls: [*Decl]
        freg->entries(&usrs, &decls)
        for var i: usize = 0; i < usrs.size(); ++i {
            var *cur = decls[i]
            for var hop: usize = 0; hop < 16 && !is_null_addr(cur); ++hop {
                var *dc? = NameLookup::ctx_of(cur)
                if dc != &null && dead.contains(dc as usize as u64) {
                    bad += 1
                    if bad <= 20 {
                        var us = kairo::std::from_std_string<string>(
                            usrs[i].str(),
                        )

                        io::eprintln(
                            f"[live] self-check: the foreign registry holds {us} for a declaration of a replaced tree",
                        )
                    }

                    break
                }

                var *up? = cur->semantic_dc
                if up == &null {
                    up = cur->lexical_dc
                }

                if up == &null {
                    break
                }

                var *owner? = up->dc_owner
                if owner == &null {
                    break
                }

                cur = unwrap!(owner)
            }
        }
    }

    return bad
}
