/// --- The Kairo Project ------------------------- Optimize/DebugHide.k --- ///
///
///   What a debugger is not shown of a Kairo TU's backend form, decided by
///   name alone (no table): the names below are reserved, so a user's own
///   declaration never matches. Only nodes whose file is a .k file are
///   touched (DebugInfo::is_kairo_file); C++ code in the same unit keeps
///   its shape.
///
///     dropped     the compiler's temporaries: locals and labels named
///                 `__kairo_<hint><N>` (lowering), `__ka` `__kb` `__kt` (the
///                 operator lambdas of generic bodies), `__promise` (clang's
///                 coroutine promise), `__coro_*` (LLVM's coroutine frame
///                 and resume labels) and `__k_h_*` (a union-stored
///                 local's cleanup hook). Not a local of the source under
///                 a lowered spelling (LowerTargets::source_local): the
///                 renaming names that one back. Their debug records,
///                 their entries in a subprogram's retained nodes, the
///                 `__kairo_*` static flag members of a type, and
///                 `__kairo_*` globals.
///     artificial  helper subprograms: a `__kairo_*` function (the user's
///                 operators, spelled `__kairo_op_*` and the like, are not
///                 helpers), every member of a `__kairo_*` type (but an
///                 extension's, `__kairo_ext_<T>`, holds user code) or of
///                 a witness struct (the per-TU helpers are such members),
///                 assignment operators (Kairo has none to write), constructors and
///                 destructors whose signature names a `__kairo_*` type or
///                 flag, the operator lambdas, and the coroutine clones
///                 (`.resume`, `.destroy`, `.cleanup`).
///     self        a Kairo method's `this` parameter is `self`, without the
///                 artificial and object-pointer flags: with them a
///                 debugger leaves it out of a frame's variables. A
///                 closure's call operator keeps its hidden `this`.
///
///   Collected before the names are rewritten (Optimize/DebugRename.k), on
///   clang's spellings; the flag changes are applied by the DebugRemap walk
///   after it.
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
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/IR/DebugInfo.h"
ffi "c++" import "llvm/IR/DebugInfoMetadata.h"
ffi "c++" import "llvm/IR/DebugProgramInstruction.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/GlobalVariable.h"
ffi "c++" import "llvm/IR/Instruction.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Metadata.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "Native/Types.hh"

import AST::LangItems::LowerTargets
import Optimize::DebugInfo::{
    DebugRemap,
    is_kairo_file,
    is_kairo_local,
}
import Support::Ascii::string_from_ref

/// The index of `target` among `n`'s operands, or u32::MAX. A field setter some
/// node classes have checks what a hiding rule removes on purpose (a lost
/// member), so the operand is replaced by its index.
fn operand_index(n: unsafe *llvm::MDNode, target: unsafe *llvm::Metadata) -> u32 {
    for var i: u32 = 0; i < n->getNumOperands(); ++i {
        if n->getOperand(i).get() == target {
            return i
        }
    }

    return u32::MAX
}

pub class DebugHide {
    /// The subprograms a dropped temporary was a formal parameter of, and
    /// that parameter's name: what tells a loop body's lambda and a
    /// lowering's own from a closure the source wrote. Read by the
    /// renaming, which runs once the records are gone.
    pub var temp_param_fns:   [unsafe *llvm::DISubprogram]
    pub var temp_param_names: [string]
    /// Whether the renaming runs on this module (it has the build's names):
    /// a local of the source under a lowered spelling is then kept for it
    /// to name back. Set before collect().
    pub var named: bool = false

    priv var _reserved:  string                          ///< `__kairo_`
    priv var _ext:       string                          ///< `__kairo_ext_`
    priv var _witness:   string                          ///< `_witness`
    priv var _store:     string                          ///< `__k_s_`
    priv var _hook:      string                          ///< `__k_h_`
    priv var _lambda:    [string]                        ///< `__ka`, `__kb`, `__kt`
    priv var _helpers:   [unsafe *llvm::DISubprogram]    ///< to mark artificial
    priv var _selves:    [unsafe *llvm::DILocalVariable] ///< `this` parameters
    priv var _helper_at: llvm::DenseMap<u64, u32>
    priv var _self_at:   llvm::DenseMap<u64, u32>

    pub fn DebugHide(self) {
        self._reserved = LowerTargets::reserved_prefix()
        self._ext      = LowerTargets::ext_scope_prefix()
        self._witness  = LowerTargets::witness_suffix()
        self._store    = LowerTargets::union_local_store("")
        self._hook     = LowerTargets::union_local_hook_var("")
        self._lambda = [
            LowerTargets::op_lambda_lhs(),
            LowerTargets::op_lambda_rhs(),
            LowerTargets::op_lambda_tmp(),
        ]
    }

    /// Step 1 of DebugNames::run: drops the temporaries and the static flag
    /// members, and records the helpers and the `this` parameters. True when
    /// it changed `m`.
    pub fn collect(self, m: unsafe *llvm::Module) -> bool {
        var changed                       = self._drop_records(m)
        var finder: llvm::DebugInfoFinder
        finder.processModule(*m)
        var sps = finder.subprograms()
        for var it = sps.begin(); it != sps.end(); ++it {
            var unsafe *sp = *it
            if !is_kairo_file(sp->getFile()) {
                continue
            }

            if self._filter_retained(m, sp) {
                changed = true
            }

            if self._is_helper(sp) {
                self._add_helper(sp)
                // A member function's DIE takes its flags from its
                // declaration, which the finder may not reach (a type whose
                // only use was optimised away). Not a coroutine clone's: that
                // is the user's own method.
                var unsafe *decl = sp->getDeclaration()
                if decl != &null && self._is_helper(decl) {
                    self._add_helper(decl)
                }
            }
        }

        var dropped: llvm::DenseMap<u64, u32>
        var tys                               = finder.types()
        for var it = tys.begin(); it != tys.end(); ++it {
            var unsafe *ct = llvm::dyn_cast<llvm::DICompositeType>(*it)
            if ct != &null
                && is_kairo_file(ct->getFile())
                && self._drop_flag_members(m, ct, &dropped) {
                changed = true
            }
        }

        var cus = finder.compile_units()
        for var it = cus.begin(); it != cus.end(); ++it {
            if self._drop_globals(m, *it, &dropped) {
                changed = true
            }
        }

        return changed
    }

    /// Step 3 of DebugNames::run: seeds `remap` with the helpers marked
    /// artificial and the `this` parameters as `self`. A `this` of a helper
    /// keeps its name: its variable's scope is the subprogram being
    /// replaced, and a helper is not shown anyway.
    pub fn seed(self, m: unsafe *llvm::Module, remap: *DebugRemap) {
        var art = llvm::DINode::FlagArtificial as u32
        for *sp in self._helpers {
            // From the renamed node when the renaming replaced it too.
            var unsafe *cur = llvm::cast<llvm::DISubprogram>(
                remap->current(*sp),
            )

            if ((cur->getFlags() as u32) & art) != 0 {
                continue
            }

            var flags = ((cur->getFlags() as u32) | art) as llvm::DINode::DIFlags
            // Distinct even for a declaration (DebugRemap::seed).
            var repl: unsafe *llvm::DISubprogram = llvm::MDNode::replaceWithDistinct(
                cur->cloneWithFlags(flags),
            )

            remap->seed(*sp, repl)
        }

        var objptr = llvm::DINode::FlagObjectPointer as u32
        var *ctx   = &m->getContext()
        for *v in self._selves {
            var unsafe *cur = llvm::cast<llvm::DILocalVariable>(
                remap->current(*v),
            )

            var unsafe *scope = cur->getScope()
            if scope != &null
                && self._helper_at.lookup(
                    ((scope->getSubprogram() as usize) as u64),
                ) != 0 {
                continue
            }

            var flags = ((cur->getFlags() as u32) & ~(art | objptr)) as llvm::DINode::DIFlags
            var unsafe *repl = llvm::DILocalVariable::get(
                &*ctx,
                scope,
                kairo::sref(r"self"),
                cur->getFile(),
                cur->getLine(),
                cur->getType(),
                cur->getArg(),
                flags,
                cur->getAlignInBits(),
                cur->getAnnotations(),
            )

            remap->seed(*v, repl)
        }
    }

    /// Whether `name` is a compiler temporary's (see the header). A local
    /// of the source under a lowered spelling (a rebound or hoisted one, an
    /// extension member's receiver) is not when the renaming runs, which
    /// names it back; without the renaming a reserved name is dropped and a
    /// union-stored local keeps its storage's name.
    priv fn _is_temporary(self, name: llvm::StringRef) -> bool {
        if name.starts_with(kairo::sref(self._reserved)) {
            return !self.named || LowerTargets::source_local(string_from_ref(name)).is_empty()
        }

        if name.starts_with(kairo::sref(self._store)) {
            return self.named && LowerTargets::source_local(string_from_ref(name)).is_empty()
        }

        if name.starts_with(kairo::sref(r"__coro_")) || name.starts_with(kairo::sref(self._hook)) {
            return true
        }

        if name == kairo::sref(r"__promise") {
            return true
        }

        for *l in self._lambda {
            if name == kairo::sref(*l) {
                return true
            }
        }

        return false
    }

    /// Whether `v` is a temporary of Kairo code.
    priv fn _temporary_var(self, v: unsafe *llvm::DILocalVariable) -> bool {
        return v != &null
            && is_kairo_local(v->getFile(), v->getScope())
            && self._is_temporary(v->getName())
    }

    priv fn _temporary_label(self, l: unsafe *llvm::DILabel) -> bool {
        if l == &null || !self._is_temporary(l->getName()) {
            return false
        }

        return is_kairo_local(l->getFile(), l->getScope())
    }

    /// Erases the debug records of every temporary, and notes the `this`
    /// parameters and the operator lambdas (the subprograms whose
    /// parameters are `__ka` and `__kb`) on the way.
    priv fn _drop_records(self, m: unsafe *llvm::Module) -> bool {
        var doomed: [unsafe *llvm::DbgRecord]
        for var fit = m->begin(); fit != m->end(); ++fit {
            var unsafe *f = unsafe &*fit
            for var bi = f->begin(); bi != f->end(); ++bi {
                var unsafe *bb = unsafe &*bi
                for var ii = bb->begin(); ii != bb->end(); ++ii {
                    var unsafe *inst = unsafe &*ii
                    if !inst->hasDbgRecords() {
                        continue
                    }

                    var rng = inst->getDbgRecordRange()
                    for var ri = rng.begin(); ri != rng.end(); ++ri {
                        var unsafe *dr = unsafe &*ri
                        var unsafe *dvr = llvm::dyn_cast<llvm::DbgVariableRecord>(
                            dr,
                        )

                        if dvr != &null {
                            var unsafe *v = dvr->getVariable()
                            if self._temporary_var(v) {
                                self._note_lambda(v)
                                doomed.push(dr)
                            } else {
                                self._note_this(v)
                            }

                            continue
                        }

                        var unsafe *dlr = llvm::dyn_cast<llvm::DbgLabelRecord>(
                            dr,
                        )

                        if dlr != &null && self._temporary_label(dlr->getLabel()) {
                            doomed.push(dr)
                        }
                    }
                }
            }
        }

        for *dr in doomed {
            (*dr)->eraseFromParent()
        }

        return doomed.size() > 0
    }

    /// `v`, a temporary: when it is an operator lambda's operand, the
    /// lambda's call operator is a helper.
    priv fn _note_lambda(self, v: unsafe *llvm::DILocalVariable) {
        if v->getArg() == 0 || v->getScope() == &null {
            return
        }

        var        name   = v->getName()
        var unsafe *owner = v->getScope()->getSubprogram()
        if owner != &null {
            self.temp_param_fns.push(owner)
            self.temp_param_names.push(string_from_ref(name))
        }

        if name == kairo::sref(self._lambda[0]) || name == kairo::sref(self._lambda[1]) {
            var unsafe *sp = v->getScope()->getSubprogram()
            if sp != &null {
                self._add_helper(sp)
            }
        }
    }

    /// `v`, when it is the `this` parameter of a Kairo method.
    priv fn _note_this(self, v: unsafe *llvm::DILocalVariable) {
        if v == &null
            || v->getArg() == 0
            || v->getName() != kairo::sref(r"this")
            || !is_kairo_local(v->getFile(), v->getScope()) {
            return
        }

        // A lambda's call operator: its `this` is the closure's captures,
        // not a receiver, and stays hidden as clang marks it.
        var unsafe *sp = v->getScope()->getSubprogram()
        if sp != &null {
            var unsafe *owner = llvm::dyn_cast_or_null<llvm::DICompositeType>(
                sp->getScope(),
            )

            if owner != &null && owner->getName().empty() {
                return
            }
        }

        var key = (v as usize) as u64
        if self._self_at.lookup(key) == 0 {
            self._selves.push(v)
            self._self_at[key] = self._selves.size() as u32
        }
    }

    priv fn _add_helper(self, sp: unsafe *llvm::DISubprogram) {
        var key = (sp as usize) as u64
        if self._helper_at.lookup(key) == 0 {
            self._helpers.push(sp)
            self._helper_at[key] = self._helpers.size() as u32
        }
    }

    /// Drops the temporaries from `sp`'s retained nodes (they are listed
    /// there above -O0, and would be emitted from there with no record
    /// left), noting the `this` parameters there.
    priv fn _filter_retained(self,
                             m:  unsafe *llvm::Module,
                             sp: unsafe *llvm::DISubprogram) -> bool {
        var unsafe *tup = llvm::dyn_cast_or_null<llvm::MDTuple>(
            sp->getRawRetainedNodes(),
        )

        if tup == &null {
            return false
        }

        var kept: llvm::SmallVector<unsafe *llvm::Metadata, 8>
        var cut                                                = false
        for var i: u32 = 0; i < tup->getNumOperands(); ++i {
            var unsafe *n = tup->getOperand(i).get()
            var unsafe *v = llvm::dyn_cast_or_null<llvm::DILocalVariable>(n)
            if self._temporary_var(v) {
                // An optimised function keeps its parameters here and may
                // have no record left for one.
                self._note_lambda(v)
                cut = true
                continue
            }

            if self._temporary_label(llvm::dyn_cast_or_null<llvm::DILabel>(n)) {
                cut = true
                continue
            }

            self._note_this(v)
            kept.push_back(n)
        }

        if cut {
            sp->replaceRetainedNodes(
                llvm::MDNodeArray(
                    llvm::MDTuple::get(
                        &m->getContext(),
                        llvm::ArrayRef<unsafe *llvm::Metadata>(kept),
                    ),
                ),
            )
        }

        return cut
    }

    /// Whether `sp` is a helper (see the header).
    priv fn _is_helper(self, sp: unsafe *llvm::DISubprogram) -> bool {
        var name = sp->getName()
        if name.starts_with(kairo::sref(self._reserved))
            && !LowerTargets::is_operator_name(string_from_ref(name)) {
            return true
        }

        if name == kairo::sref(r"operator=") {
            return true
        }

        var link = sp->getLinkageName()
        if link.ends_with(kairo::sref(r".resume"))
            || link.ends_with(kairo::sref(r".destroy"))
            || link.ends_with(kairo::sref(r".cleanup")) {
            return true
        }

        // A constructor or destructor the compiler wrote: its signature
        // names a reserved type (a variant tag) or its constraint a
        // reserved flag, which a user's own never does.
        var unsafe *owner = llvm::dyn_cast_or_null<llvm::DICompositeType>(
            sp->getScope(),
        )

        if owner != &null
            && link.contains(kairo::sref(LowerTargets::reserved_stem()))
            && self._special_member(name, owner->getName()) {
            return true
        }

        var unsafe *s = sp->getScope()
        while s != &null {
            if llvm::isa<llvm::DIFile>(s) || llvm::isa<llvm::DICompileUnit>(s) {
                break
            }

            var sname = s->getName()
            var bare  = sname.substr(0, sname.find(kairo::sref(r"<")))
            if sname.starts_with(kairo::sref(self._reserved))
                && !sname.starts_with(kairo::sref(self._ext)) {
                return true
            }

            if bare.ends_with(kairo::sref(self._witness)) {
                return true
            }

            s = s->getScope()
        }

        return false
    }

    /// Whether `name` is a constructor or destructor of the class `owner`
    /// (its name without template arguments).
    priv fn _special_member(self, name: llvm::StringRef, owner: llvm::StringRef) -> bool {
        var bare = owner.substr(0, owner.find(kairo::sref(r"<")))
        if name == bare {
            return true
        }

        return name.starts_with(kairo::sref(r"~")) && name.drop_front(1) == bare
    }

    /// Drops the reserved static flag members of `ct` from its elements,
    /// recording each in `dropped`.
    priv fn _drop_flag_members(self,
                               m:       unsafe *llvm::Module,
                               ct:      unsafe *llvm::DICompositeType,
                               dropped: *llvm::DenseMap<u64, u32>) -> bool {
        var unsafe *raw = ct->getRawElements()
        var unsafe *tup = llvm::dyn_cast_or_null<llvm::MDTuple>(raw)
        if tup == &null {
            return false
        }

        var kept: llvm::SmallVector<unsafe *llvm::Metadata, 16>
        var cut                                                 = false
        for var i: u32 = 0; i < tup->getNumOperands(); ++i {
            var unsafe *n  = tup->getOperand(i).get()
            var unsafe *dt = llvm::dyn_cast_or_null<llvm::DIDerivedType>(n)
            if dt != &null
                && dt->isStaticMember()
                && dt->getName().starts_with(kairo::sref(self._reserved)) {
                (*dropped)[(dt as usize) as u64] = 1
                cut                              = true
                continue
            }

            kept.push_back(n)
        }

        if !cut {
            return false
        }

        var at = operand_index(ct, raw)
        if at != u32::MAX {
            ct->replaceOperandWith(
                at,
                llvm::MDTuple::get(
                    &m->getContext(),
                    llvm::ArrayRef<unsafe *llvm::Metadata>(kept),
                ),
            )
        }

        return true
    }

    /// Drops from `cu`'s globals the reserved ones of Kairo code and the
    /// definitions of the static members in `dropped`, and their
    /// attachments: a global's !dbg alone would bring the member back.
    priv fn _drop_globals(self,
                          m:       unsafe *llvm::Module,
                          cu:      unsafe *llvm::DICompileUnit,
                          dropped: *llvm::DenseMap<u64, u32>) -> bool {
        var unsafe *tup = llvm::dyn_cast_or_null<llvm::MDTuple>(
            cu->getRawGlobalVariables(),
        )

        if tup == &null {
            return false
        }

        var gone: llvm::DenseMap<u64, u32>
        var kept: llvm::SmallVector<unsafe *llvm::Metadata, 16>
        for var i: u32 = 0; i < tup->getNumOperands(); ++i {
            var unsafe *n = tup->getOperand(i).get()
            var unsafe *gve = llvm::dyn_cast_or_null<llvm::DIGlobalVariableExpression>(
                n,
            )

            if gve != &null && self._hidden_global(gve->getVariable(), dropped) {
                gone[(gve as usize) as u64] = 1
                continue
            }

            kept.push_back(n)
        }

        if gone.size() == 0 {
            return false
        }

        cu->replaceGlobalVariables(
            llvm::DIGlobalVariableExpressionArray(
                llvm::MDTuple::get(
                    &m->getContext(),
                    llvm::ArrayRef<unsafe *llvm::Metadata>(kept),
                ),
            ),
        )

        var gves: llvm::SmallVector<unsafe *llvm::DIGlobalVariableExpression, 2>
        for var it = m->global_begin(); it != m->global_end(); ++it {
            var unsafe *gv = unsafe &*it
            gves.clear()
            gv->getDebugInfo(&gves)
            var hit = false
            for var k: usize = 0; k < gves.size(); ++k {
                if gone.lookup((gves[k] as usize) as u64) != 0 {
                    hit = true
                }
            }

            if hit {
                gv->eraseMetadata(llvm::LLVMContext::MD_dbg as u32)
                for var k: usize = 0; k < gves.size(); ++k {
                    if gone.lookup((gves[k] as usize) as u64) == 0 {
                        gv->addDebugInfo(gves[k])
                    }
                }
            }
        }

        return true
    }

    priv fn _hidden_global(self,
                           v:       unsafe *llvm::DIGlobalVariable,
                           dropped: *llvm::DenseMap<u64, u32>) -> bool {
        if v == &null || !is_kairo_file(v->getFile()) {
            return false
        }

        var unsafe *decl = v->getStaticDataMemberDeclaration()
        if decl != &null && dropped->lookup((decl as usize) as u64) != 0 {
            return true
        }

        return v->getName().starts_with(kairo::sref(self._reserved))
    }
}
