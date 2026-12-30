/// --- The Kairo Project ------------- Codegen/Backend/IncludeEmitter.k --- ///
///
/// The third consumer of a plan, beside CodegenBackend (an object)
/// and EmitCXXHeader (a header): the tokens `#include "foo.k"`
/// splices into a C++ TU. A Backend/ file because it imports
/// emitters (see CodegenBackend.k's import rule).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Frontend/CompilerInstance.h"
ffi "c++" import "clang/Frontend/FrontendOptions.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Lex/Token.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"
ffi "c++" import "utility"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::{
    InstanceEntry,
    InstantiationRegistry,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::Node::Base::Decl
import AST::Node::Casting::dyn_cast
import AST::Node::Declarations::{
    FunctionDecl,
    VariableDecl,
}
import AST::VisibilityFacts::{
    module_dir_of_path,
    tu_module_dir,
}
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
}
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Interface::InterfaceEmitter::{
    HelperBlock,
    InterfaceEmitter,
}
import Codegen::Plan::EmitPlan::{
    EmitPlan,
    PlanEntry,
    PlanLease,
    PlanMode,
    PlanTier,
}
import Codegen::Sink::TokenSink::{
    StreamPlaces,
    TokenSink,
}
import Codegen::Spell::Spell::Speller
import Config::ResourceLayout::ResourceLayout
import Interop::Clang::ClangLocMap::ClangLocMap
import Interop::Clang::HeaderSet::HeaderSet
import Location::SourceManager::FileID
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Support::FlagSet::FlagSet

/// What the earlier `#include "*.k"` lines of one C++ TU already
/// put in it, so a later one leaves that out. Each stream carries
/// every declaration its module's interface reaches, own and foreign,
/// so two modules that share a third, or the builtin root, would
/// otherwise define its records twice. A header guards those with
/// `#ifndef`; a token stream has no directive, so the guard is kept
/// here, one per host TU (Driver/KairoIncludes.k clears it at end_tu).
///
///        Keyed by decl: one build is one session, so geo::Point is the same
///        node whether geo.k or a module importing it is being emitted, and
///        so is a tuple record (one per arity) and an instance. Extension
///        scopes are the exception, built per plan; they are keyed by their
///        spelled name, which Pipeline.md invariant 24 makes the same text everywhere.
pub class IncludedDecls {
    pub var written:   FlagSet<HelperBlock, u64> ///< InterfaceEmitter::written
    pub var tid_seen:  [u64]                     ///< InterfaceEmitter::tid_seen
    pub var estr_seen: [u64]                     ///< InterfaceEmitter::estr_seen
    /// A decl or instance with its tier in the low bits (nodes are 8-aligned):
    /// `class X;` is not `class X { ... };`, and a Fwd entry must not keep
    /// a later include from defining X.
    priv var _keys: llvm::DenseSet<u64>
    /// Scope and witness keys (admit). A map, not a list: the interface PCH
    /// holds every scope of the build, and each TU probes it per entry.
    priv var _scopes: llvm::StringMap<u8>
    /// Template and inline bodies (EmitPlan::include_bodies), by defining
    /// FunctionDecl: two modules that use one builtin template carry its
    /// members' bodies both.
    priv var _bodies: llvm::DenseSet<u64>
    /// The headers already entered: a system header by its #include line, an
    /// ffi import by its linkage and the file it named.
    priv var _lines: [string]
    /// Whether the host TU has its ABI number record (EmitIR::abi_host_number).
    priv var _abi_number: bool = false

    fn IncludedDecls(self) { }

    pub fn clear(self) {
        // The next host TU has none of what this one was given.
        self.written = FlagSet<HelperBlock, u64>()
        self.tid_seen.clear()
        self.estr_seen.clear()
        self._keys.clear()
        self._scopes.clear()
        self._bodies.clear()
        self._lines.clear()
        self._abi_number = false
    }

    /// True the first time the ABI number record is offered.
    fn admit_abi_number(self) -> bool {
        var first = !self._abi_number
        self._abi_number = true
        return first
    }

    /// `e`'s key in `_keys`: its instance or decl, with its tier in the low
    /// bits. A null or unaligned node would share another entry's key, and
    /// that entry would be left out of the stream unsaid.
    priv static fn _node_key(e: *PlanEntry) -> u64 {
        var node: usize = 0
        if e->tier == PlanTier::Instantiations {
            if e->inst != &null {
                node = unwrap!(e->inst) as usize
            }
        } else if e->decl != &null {
            node = unwrap!(e->decl) as usize
        }

        if node == 0 || (node & 3) != 0 {
            kairo::std::ice_fail(
                "IncludedDecls: a plan entry with no node to key it by",
            )
        }

        return (node as u64) | (e->tier as u8 as u64)
    }

    /// True the first time `l`, a key of _lines, is offered.
    fn admit_line(self, const l: string) -> bool {
        for var i: usize = 0; i < self._lines.size(); ++i {
            if self._lines[i] == l {
                return false
            }
        }

        self._lines.push(l.copy())
        return true
    }

    /// True the first time body `f` is offered.
    fn admit_body(self, f: *FunctionDecl) -> bool {
        var key = (f as usize as u64)
        if self._bodies.contains(key) {
            return false
        }

        self._bodies.insert(key)
        return true
    }

    /// Whether body or eval binding `d` was already offered (admit_body,
    /// admit_eval_var), without offering it.
    fn has_body(self, d: *Decl?) -> bool {
        return self._bodies.contains((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64)
    }

    /// True the first time eval binding `v`'s definition is offered
    /// (EmitPlan::include_eval_vars). Keyed with the bodies: a decl's
    /// address is unique whatever its kind.
    fn admit_eval_var(self, v: *VariableDecl) -> bool {
        var key = (v as usize as u64)
        if self._bodies.contains(key) {
            return false
        }

        self._bodies.insert(key)
        return true
    }

    /// Whether `e` was already admitted, without offering it: the read-only
    /// probe a TU compiled against the interface PCH makes (InterfacePCH),
    /// from any worker. The keys are admit()'s.
    fn has(self, plan: *EmitPlan, e: *PlanEntry) -> bool {
        if e->witness != &null {
            var k = if (e->tier == PlanTier::Definitions) => ("wdef ")
                    else => (if (e->is_concept) => ("wcon ") else => "wfwd ")
            k += unwrap!(e->witness)->key
            return self._scopes.find(kairo::sref(k)) != self._scopes.end()
        }

        if e->scope != &null {
            var k = if (e->tier == PlanTier::Definitions) => ("def ") else => "fwd "
            k += plan->spell()->ns_join(unwrap!(e->scope)->ns)
            k += "::"
            k += unwrap!(e->scope)->name
            return self._scopes.find(kairo::sref(k)) != self._scopes.end()
        }

        return self._keys.contains(IncludedDecls::_node_key(e))
    }

    /// The bodies and eval bindings admitted so far (admit_body,
    /// admit_eval_var), by decl address: what EmitIR::pch_bodies skips.
    fn body_set(self) -> unsafe *llvm::DenseSet<u64> {
        return unsafe &self._bodies
    }

    /// What the host TU already has, handed to the emitter that writes the
    /// next stream: the helper blocks, the type-id specializations and the
    /// long compile-time strings it must not write again.
    fn give(self, ie: *InterfaceEmitter) {
        ie->written = self.written
        for var k: usize = 0; k < self.tid_seen.size(); ++k {
            ie->tid_seen.push(self.tid_seen[k])
        }

        for var k: usize = 0; k < self.estr_seen.size(); ++k {
            ie->estr_seen.push(self.estr_seen[k])
        }
    }

    /// The other direction: what `ie` wrote is the host TU's now.
    fn take(self, ie: *InterfaceEmitter) {
        self.written = ie->written
        self.tid_seen.clear()
        for var k: usize = 0; k < ie->tid_seen.size(); ++k {
            self.tid_seen.push(ie->tid_seen[k])
        }

        self.estr_seen.clear()
        for var k: usize = 0; k < ie->estr_seen.size(); ++k {
            self.estr_seen.push(ie->estr_seen[k])
        }
    }

    /// True the first time `e` is offered: it is new to the host TU.
    fn admit(self, plan: *EmitPlan, e: *PlanEntry) -> bool {
        if e->witness != &null {
            // One primary or specialization per key, whichever include wrote it.
            var k = if (e->tier == PlanTier::Definitions) => ("wdef ")
                    else => (if (e->is_concept) => ("wcon ") else => "wfwd ")
            k += unwrap!(e->witness)->key
            return self._scopes.try_emplace(kairo::sref(k), 1 as u8).second
        }

        if e->scope != &null {
            // Tiers 0 and 1 only: the declaration and the definition.
            var k = if (e->tier == PlanTier::Definitions) => ("def ") else => "fwd "
            k += plan->spell()->ns_join(unwrap!(e->scope)->ns)
            k += "::"
            k += unwrap!(e->scope)->name
            return self._scopes.try_emplace(kairo::sref(k), 1 as u8).second
        }

        var key = IncludedDecls::_node_key(e)
        if self._keys.contains(key) {
            return false
        }

        self._keys.insert(key)
        return true
    }
}

/// `tu`'s ffi header set into `sets`, once.
priv fn _add_set(tu: *TranslationUnit?, @inout sets: [unsafe *HeaderSet]) {
    if tu == &null || tu->header_set == &null {
        return
    }

    var unsafe *hs = unsafe (tu->header_set as unsafe *HeaderSet)
    if !hs->ok {
        return
    }

    for var i: usize = 0; i < sets.size(); ++i {
        if (sets)[i] == hs {
            return
        }
    }

    sets.push(hs)
}

/// The tokens a C++ TU gets for `#include "foo.k"`
/// (Interop/Clang/KairoInclude.k): foo.k's interface, an Include plan:
/// its pub declarations and what they reach, own and foreign,
/// emitted into a TokenSink bound to the HOST's preprocessor, then
/// the template and inline bodies the host compiles itself
/// (EmitPlan::include_bodies). No other body (they are foo.o's and
/// the other modules' objects'), no tok::eof (it would end the host
/// TU).
pub class IncludeEmitter {
    /// Why the last emit() failed.
    pub var error: string
    /// Set for a parse the Sema agreement pass walks: the sink records each
    /// call Sema bound (EmitSink::agree_call), and this is where the parse's
    /// streams so far have their punctuators (TokenSink::separate)
    pub var agree: *StreamPlaces? = null

    /// The C++ TU being compiled (clang's main file) is under the module
    /// directory of the Kairo file `ctx`: the same nearest module.k.
    priv fn _host_in_module(self, csm: unsafe *clang::SourceManager, ctx: *ASTContext) -> bool {
        var dir = tu_module_dir(ctx->tu)
        if dir.is_empty() {
            return false
        }

        var fe = csm->getFileEntryRefForID(csm->getMainFileID())
        if !fe.has_value() {
            return false
        }

        var name = fe->getName()
        var host = string(
            unsafe ((name.data() as unsafe *const u8) as *const u8),
            name.size(),
        )

        return module_dir_of_path(host, ctx->resolver) == dir
    }

    /// appends foo.k's interface to `out`.
    ///
    /// ### Parameters
    /// - `out`: null for a caller that reads the tokens from `keep`'s sink.
    /// - `locmap`: bound to `ci` (ClangLocMap::rebind), so every Kairo fid
    ///   is a FileID in the host's SourceManager.
    /// - `keep`: receives the sink: it owns state the tokens' locations
    ///   were built from, and lives as long as the host TU.
    /// - `lines`: receives the `#include` lines the tokens need, for the
    ///   hook to enter ahead of them (a token stream has no line
    ///   for a directive): the system headers
    ///   (TokenSink::system_header), then the ffi header set of
    ///   every module a declaration or body here comes from,
    ///   as a Kairo TU replays it (HeaderSet::replay_include). Each
    ///   once per host TU.
    /// - `seen`: what the host TU's earlier includes emitted; left out
    ///   here, and this include's entries added.
    /// - `program`: the interface PCH's stream (InterfacePCH) instead of a
    ///   kcc include: a Preamble plan, so every declaration of
    ///   the module is there, priv ones too (its own object's
    ///   bodies name them), and no ffi header set lines (the
    ///   merged header PCH below it holds every set).
    /// - `pre`: the TU's Preamble plan, already run (program mode), or
    ///   null to plan here.
    pub fn emit(self,
                ci:        unsafe *clang::CompilerInstance,
                locmap:    unsafe *ClangLocMap,
                ctx:       *ASTContext,
                kfid:      FileID,
                ksize:     u32,
                psym:      *PreprocessorSymbolTable?,
                instances: *InstantiationRegistry?,
                out:       unsafe *[clang::Token],
                keep:      unsafe *[*TokenSink],
                lines:     unsafe *[string],
                seen:      *IncludedDecls,
                program:   bool = false,
                pre:       *EmitPlan? = null) -> bool {
        var unsafe *pp  = unsafe &ci->getPreprocessor()
        var unsafe *csm = unsafe &ci->getSourceManager()
        var        live = locmap->clang_fid_of(kfid)
        if !live.isValid() {
            self.error = "it has no location in this translation unit"
            return false
        }

        var *sink = @create TokenSink(
            pp,
            csm,
            locmap,
            live,
            kfid,
            ksize,
            &ctx->codegen_alloc,
        )

        keep->push(sink)
        sink->agree_on = self.agree != &null
        sink->keep_lines(ci)
        // -E prints each token's bytes, which a borrowed punctuator does not
        // have (TokenSink::arena_puncts), and decides on spaces by reading
        // them too: every token gets one instead.
        var printing = ci->getFrontendOpts().ProgramAction == clang::frontend::PrintPreprocessedInput
        sink->arena_puncts = printing

        // A plan made ahead (InterfacePCH::plan_all, on the pool) is the
        // one the TU's own compile will prune again: bound to this sink for
        // the emission, and its entries put back after.
        var cg_own = CodegenContext(ctx, sink, psym, instances)
        var plan_own = EmitPlan(
            &cg_own,
            if (program) => (PlanMode::Preamble) else => PlanMode::Include,
        )

        var *cgp  = &cg_own
        var *plan = &plan_own
        var lease = PlanLease(pre, sink, ctx)
        if pre != &null {
            cgp  = pre->cg()
            plan = pre
        } else {
            // A C++ TU of this file's module sees its `prot` declarations
            // too (AST/VisibilityFacts.k); any other sees its `pub` ones.
            if !program {
                plan_own.host_in_module = self._host_in_module(csm, ctx)
            }

            plan_own.run()
            cg_own.advance_phase(CodegenPhase::Planned)
            cg_own.for_cxx    = !program
            cg_own.opts.cxx23 = ci->getLangOpts().CPlusPlus23 != 0
        }

        // Pruned before the emitter runs, which reads the entries to decide
        // what else to write (<new>, the const-field helpers): a record an
        // earlier include defined must not ask for them again.
        //
        // No explicit instantiations at all, not even `extern template`:
        // the host may be compiled by a different run than foo.o (kcc -c
        // x.cc; kcc -c foo.k), and which TU homes an instance is decided per
        // run. The host instantiates what it uses implicitly (linkonce_odr),
        // the homes' explicit definitions are weak_odr, and the linker keeps
        // one.
        var fresh:  [PlanEntry]
        var pruned: [*InstanceEntry]
        for var i: usize = 0; i < plan->entries.size(); ++i {
            if plan->entries[i].tier == PlanTier::Instantiations {
                if plan->entries[i].inst != &null {
                    pruned.push(unwrap!(plan->entries[i].inst))
                }

                continue
            }

            // An early item (EmitPlan::early) an earlier include already
            // defined, as an early item or among its bodies: defined once.
            var *ei? = plan->entries[i].eval_item
            if ei != &null && seen->has_body(ei) {
                continue
            }

            if seen->admit(plan, &plan->entries[i]) {
                fresh.push(plan->entries[i])
            }
        }

        plan->entries = fresh

        var ir = EmitIR(cgp)
        var ie = InterfaceEmitter(cgp, plan)
        ie.ir = &ir
        seen->give(&ie)
        // The C++ view's throwing half needs the host's exceptions on: clang
        // rejects a `throw` in a template it only defines.
        // Not the interface PCH's: it is spelled as a Kairo TU's own stream
        // is, which never gets that half.
        ie.cxx_exceptions = !program && ci->getLangOpts().CXXExceptions != 0
        ie.pch_stream     = program
        for var k: usize = 0; k < pruned.size(); ++k {
            ie.pruned_insts.push(pruned[k])
        }

        ie.run()
        // The early items it defined are bodies this host TU has now: the
        // body list below, and a later include, leave them out.
        for var i: usize = 0; i < plan->entries.size(); ++i {
            var *ei? = plan->entries[i].eval_item
            if ei == &null {
                continue
            }

            var *ef? = dyn_cast<FunctionDecl>(ei)
            if ef != &null {
                seen->admit_body(ef)
                continue
            }

            var *ev? = dyn_cast<VariableDecl>(ei)
            if ev != &null {
                seen->admit_eval_var(ev)
            }
        }

        seen->take(&ie)

        var bodies = llvm::SmallVector<*FunctionDecl, 2>()
        var all    = plan->include_bodies()
        for var i: usize = 0; i < all.size(); ++i {
            if seen->admit_body(all[i]) {
                bodies.push_back(all[i])
            }
        }

        var vars: [*VariableDecl]
        var allv                  = plan->include_eval_vars()
        for var i: usize = 0; i < allv.size(); ++i {
            if seen->admit_eval_var(allv[i]) {
                vars.push(allv[i])
            }
        }

        ir.emit_bodies(
            Slice<const *FunctionDecl>(bodies.data(), bodies.size()),
            vars,
        )

        // The host's object lays foo.k's types out and calls its functions, so
        // it names the ABI it is built for as foo.o does. A Kairo TU compiled
        // against the interface PCH writes its own (EmitIR::emit_tu).
        if !program && seen->admit_abi_number() {
            ir.abi_host_number(unwrap!(ctx->tu))
        }

        for var i: usize = 0; i < sink->system_headers.size(); ++i {
            var l = "#include <" + sink->system_headers[i] + ">"
            if seen->admit_line(l) {
                lines->push(l)
            }
        }

        if !program { // no set lines (see `program`).
            var sets: [unsafe *HeaderSet]
            for var i: usize = 0; i < plan->entries.size(); ++i {
                _add_set(Speller::tu_of(plan->entries[i].decl), &sets)
            }

            for var i: usize = 0; i < bodies.size(); ++i {
                _add_set(Speller::tu_of(bodies[i]), &sets)
            }

            for var i: usize = 0; i < sets.size(); ++i {
                for *e in sets[i]->includes {
                    // By the file, not the text: one .k can name by path
                    // what another finds by name, and a header without a
                    // guard must not be entered twice.
                    if e->from_path.size() == 0
                        && seen->admit_line(f"{e->c_linkage} {e->to_path}") {
                        // Kairo's own headers are not the host's, so its
                        // warning flags are not about them
                        var line = sets[i]->replay_include(e)
                        lines->push(
                            if ResourceLayout::is_library_file(
                                ctx->ci,
                                e->to_path,
                            )
                                || ResourceLayout::is_runtime_file(
                                    ctx->ci,
                                    e->to_path,
                                ) => ("#pragma clang diagnostic push\n#pragma clang diagnostic ignored \"-Weverything\"\n" + line + "\n#pragma clang diagnostic pop")
                            else => line,
                        )
                    }
                }
            }
        }

        if pre == &null {
            cg_own.advance_phase(CodegenPhase::Emitted)
        }

        sink->finish()
        if self.agree != &null {
            sink->separate(unwrap!(self.agree))
        }

        for var i: usize = 0; out != &null && i < sink->token_count(); ++i {
            out->push(*sink->get_token(i))
            if printing {
                (*out)[out->size() - 1].setFlag(clang::Token::LeadingSpace)
            }
        }

        return true
    }
}
