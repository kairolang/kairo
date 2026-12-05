/// --- The Kairo Project ------------------------- Optimize/StripMine.k --- ///
///
///   Strip-mines a loop that indexes a small local array with i % N, N a
///   constant from 2 to 16, so each lane's index is a constant.
///
///       for var i: usize = 0; i < n; i += 1 {
///           var h = lanes[i % 8]
///           ...
///           lanes[i % 8] = h
///       }
///
///   As written, the lane an iteration touches depends on i, so the lanes
///   stay in memory and every iteration computes the remainder. The pass
///   unrolls the loop by N with LLVM's unroller (UnrollLoop with a runtime
///   remainder): the unrolled loop runs N iterations a trip, and a
///   remainder loop runs the last n % N. In the unrolled loop i steps by N
///   from a constant start, so copy k of `x % N` takes one value on every
///   trip, and the pass replaces it with that constant. Each lane is then
///   one fixed slot of the array: LICM keeps it in a register across the
///   loop, and SLP, which runs after this point, can put the lanes in one
///   vector.
///
///   Why the result is the same program:
///   - The unrolling is LLVM's, and it refuses a loop it cannot rewrite
///     exactly: a trip count it cannot compute at the latch, a count whose
///     +1 may overflow (it counts BECount % N instead), a latch that does
///     not exit, a body it cannot clone. The pass asks for no forcing, so a
///     refusal leaves the loop as it was.
///   - The fold replaces `x % D` (urem, srem, or `x & (D - 1)` for a power
///     of two) by c % D only where ScalarEvolution gives x over the unrolled
///     loop as {c, +, s} with c and s constants and s a multiple of D. Then
///     x takes c, c + s, c + 2s, ..., all equal to c modulo D provided the
///     arithmetic is exact or wraps at a multiple of D. A power-of-two D
///     divides 2^w, so wrapping is harmless. For any other D the remainder
///     is folded only when, before unrolling, x was {c0, +, 1} without
///     unsigned wrap (urem) or known non-negative (srem); each unrolled
///     copy computes the value the original x had in some iteration, so
///     those facts carry over. Candidates are tagged with
///     !kairo.strip.lane before unrolling, the unroller copies the tag to
///     each clone, and only tagged instructions are folded; the tags are
///     removed before the pass returns.
///
///   Where it runs, and where not: at the start of the vectorizer passes,
///   ahead of the loop and SLP vectorizers, the unroller, SROA and LICM,
///   which turn the constant lanes into registers and vectors. A loop is
///   strip-mined only when it is innermost, its latch is its only exit, a
///   header phi starts at a constant (so the remainder loop goes after the
///   unrolled one and i starts the unrolled loop at that constant), it has
///   no unroll metadata (a remainder loop and an unrolled loop carry
///   llvm.loop.unroll.disable), its trip count is not a small constant
///   (LLVM's full unroll owns those), and it holds no convergent call. A
///   remainder qualifies the loop only when it is used, directly or
///   through a zext or sext, as a GEP index into a static local array of
///   at most 128 bytes: the gain is a lane kept in a register, and only a
///   small local array can be. The unrolled body is capped at 320
///   instructions. From -O2, not under -Os or -Oz, with -fno-unroll-loops
///   or in an optsize function: the loop grows by N copies of its body.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/Analysis/AssumptionCache.h"
ffi "c++" import "llvm/Analysis/LoopInfo.h"
ffi "c++" import "llvm/Analysis/ScalarEvolution.h"
ffi "c++" import "llvm/Analysis/ScalarEvolutionExpressions.h"
ffi "c++" import "llvm/Analysis/TargetLibraryInfo.h"
ffi "c++" import "llvm/Analysis/TargetTransformInfo.h"
ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Constants.h"
ffi "c++" import "llvm/IR/DataLayout.h"
ffi "c++" import "llvm/IR/Dominators.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Metadata.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/Transforms/Utils/LoopUtils.h"
ffi "c++" import "llvm/Transforms/Utils/ScalarEvolutionExpander.h"
ffi "c++" import "llvm/Transforms/Utils/UnrollLoop.h"
ffi "c++" import "Native/Types.hh"

import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
    RewriteCheck,
}

/// The largest N. The loop grows by N copies of its body, and N lanes
/// must fit in registers for the rewrite to pay.
eval STRIP_MINE_MAX_LANES: u64 = 16

/// The largest local array, in bytes, a remainder may index: 16 lanes of
/// 8 bytes, what the register file can hold.
eval STRIP_MINE_MAX_ARRAY_BYTES: u64 = 128

/// The most instructions the unrolled body may hold (N times the loop's).
eval STRIP_MINE_MAX_INSTRS: u64 = 320

/// The pass. One instance per function run (Optimize/PassRegistry.k).
pub class StripMine impl KairoPass {
    /// The empty node every !kairo.strip.lane tag uses, and the kind.
    priv var _node:  unsafe *llvm::MDNode = &null
    priv var _tag:   u32                  = 0
    priv var _check: RewriteCheck

    pub fn StripMine(self) { }

    pub static fn pass_name() -> string {
        return "strip-mine"
    }

    /// Ahead of the vectorizers and the unroller: SLP must see the
    /// constant lanes, and the loop vectorizer must not see the remainder
    /// it cannot vectorize.
    pub static fn pass_point() -> PassPoint {
        return PassPoint::VectorizerStart
    }

    /// From -O2, where the backend unrolls loops, and not when optimising
    /// for size: the loop grows by N copies of its body. The registry
    /// entry also turns it off with -fno-unroll-loops.
    pub static fn enabled(opt_level: i32, size_level: i32) -> bool {
        return opt_level > 1 && size_level == 0
    }

    /// Strip-mines every eligible loop of `f`; true when the IR changed.
    pub fn run(self,
               m:   unsafe *llvm::Module,
               f:   unsafe *llvm::Function,
               ctx: unsafe *void) -> bool {
        if f == &null || f->isDeclaration() || f->isPresplitCoroutine() || f->hasOptSize() {
            return false
        }

        // Most functions hold no remainder into a local array: they pay
        // one walk and build no analysis.
        if !self._has_lane_index(f) {
            return false
        }

        var dt    = llvm::DominatorTree(&*f)
        var li    = llvm::LoopInfo(dt)
        var tlii  = llvm::TargetLibraryInfoImpl(m->getTargetTriple())
        var tli   = llvm::TargetLibraryInfo(tlii)
        var ac    = llvm::AssumptionCache(&*f)
        var se    = llvm::ScalarEvolution(&*f, &tli, &ac, &dt, &li)
        var tti   = llvm::TargetTransformInfo(m->getDataLayout())
        var loops = li.getLoopsInPreorder()

        var unsafe *sep = unsafe &se
        var unsafe *lip = unsafe &li

        self._tag = f->getContext().getMDKindID(
            kairo::sref(r"kairo.strip.lane"),
        )

        self._node = llvm::MDNode::get(
            &f->getContext(),
            llvm::ArrayRef<unsafe *llvm::Metadata>(),
        )

        // The loops are listed before any is unrolled: an unrolled loop's
        // remainder is new and is never strip-mined.
        var changed = false
        for var k: usize = 0; k < loops.size(); ++k {
            var unsafe *l = loops[k]
            var        n  = self._lanes(l, sep)
            if n == 0 {
                continue
            }

            self._check.before(f)
            changed = true
            self._tag_lanes(l, sep)

            // The unroller keeps every loop around `l` in LCSSA form and
            // expects them in it, as LLVM's loop pass manager has them.
            var unsafe *top = l
            while top->getParentLoop() != &null {
                top = top->getParentLoop()
            }

            if !top->isRecursivelyLCSSAForm(dt, li) {
                llvm::formLCSSARecursively(&*top, dt, lip, sep)
            }

            var ulo: llvm::UnrollLoopOptions
            ulo.Count                   = n as u32
            ulo.Force                   = false
            ulo.Runtime                 = true
            ulo.AllowExpensiveTripCount = false
            ulo.UnrollRemainder         = false
            ulo.ForgetAllSCEV           = false
            ulo.SCEVExpansionBudget = llvm::SCEVCheapExpansionBudget.getValue()
            ulo.RuntimeUnrollMultiExit    = false
            ulo.AddAdditionalAccumulators = false

            var rest: unsafe *llvm::Loop = &null
            var res = llvm::UnrollLoop(
                l,
                ulo,
                lip,
                sep,
                unsafe &dt,
                unsafe &ac,
                unsafe &tti,
                &null,
                true,
                unsafe &rest,
                &null,
            )

            if res == llvm::LoopUnrollResult::PartiallyUnrolled {
                l->setLoopAlreadyUnrolled()
                self._fold_lanes(l, sep)
            }
        }

        if changed {
            self._untag(f)
        }

        self._check.after(StripMine::pass_name(), f)
        return changed
    }

    /// D when `i` is `x urem D`, `x srem D` or `x & (D - 1)`, D a constant
    /// from 2 to STRIP_MINE_MAX_LANES (a power of two for the mask); 0 for
    /// anything else.
    priv fn _divisor(self, i: unsafe *llvm::Instruction) -> u64 {
        var unsafe *bo = llvm::dyn_cast<llvm::BinaryOperator>(i)
        if bo == &null {
            return 0
        }

        var unsafe *k = llvm::dyn_cast<llvm::ConstantInt>(bo->getOperand(1))
        if k == &null || k->getValue().getActiveBits() > 8 {
            return 0
        }

        var d   = k->getZExtValue()
        var opc = bo->getOpcode()
        if opc == llvm::Instruction::And {
            d += 1
            if (d & (d - 1)) != 0 {
                return 0
            }
        } else if opc != llvm::Instruction::URem && opc != llvm::Instruction::SRem {
            return 0
        }

        if d < 2 || d > STRIP_MINE_MAX_LANES {
            return 0
        }

        return d
    }

    /// Whether `v` is a GEP index into a static local array of at most
    /// STRIP_MINE_MAX_ARRAY_BYTES, directly or through zexts and sexts.
    priv fn _indexes_local_array(self, v: unsafe *llvm::Value, depth: u32) -> bool {
        for u in v->users() {
            if llvm::isa<llvm::ZExtInst>(u) || llvm::isa<llvm::SExtInst>(u) {
                var uv: unsafe *llvm::Value = llvm::cast<llvm::Instruction>(u)
                if depth < 2 && self._indexes_local_array(uv, depth + 1) {
                    return true
                }

                continue
            }

            var unsafe *gep = llvm::dyn_cast<llvm::GetElementPtrInst>(u)
            if gep == &null || gep->getPointerOperand() == v {
                continue
            }

            var unsafe *ai = llvm::dyn_cast<llvm::AllocaInst>(
                gep->getPointerOperand()->stripPointerCasts(),
            )

            if ai == &null || !ai->isStaticAlloca() || ai->isArrayAllocation() {
                continue
            }

            var unsafe *ty = ai->getAllocatedType()
            if !ty->isArrayTy() || ty->isScalableTy() {
                continue
            }

            var bytes = ai->getDataLayout().getTypeAllocSize(ty).getKnownMinValue()
            if bytes <= STRIP_MINE_MAX_ARRAY_BYTES {
                return true
            }
        }

        return false
    }

    /// Whether `f` holds a remainder that indexes a small local array.
    priv fn _has_lane_index(self, f: unsafe *llvm::Function) -> bool {
        for var bi = f->begin(); bi != f->end(); ++bi {
            var i: unsafe *llvm::Instruction = unsafe &(*bi).front()
            while i != &null {
                if self._divisor(i) != 0 && self._indexes_local_array(i, 0) {
                    return true
                }

                i = i->getNextNode()
            }
        }

        return false
    }

    /// `x`'s recurrence over `l`: {c, +, step} with c and step constants;
    /// null when x is anything else.
    priv fn _recurrence(self,
                        x:  unsafe *llvm::Value,
                        l:  unsafe *llvm::Loop,
                        se: unsafe *llvm::ScalarEvolution) -> unsafe *const llvm::SCEVAddRecExpr {
        if !se->isSCEVable(x->getType()) {
            return &null
        }

        var unsafe *ar = llvm::dyn_cast<llvm::SCEVAddRecExpr>(se->getSCEV(x))
        if ar == &null || ar->getLoop() != l || !ar->isAffine() {
            return &null
        }

        if !llvm::isa<llvm::SCEVConstant>(ar->getStart())
            || !llvm::isa<llvm::SCEVConstant>(ar->getStepRecurrence(&*se)) {
            return &null
        }

        return ar
    }

    /// Whether `i`, a remainder by `d` (_divisor) in loop `l`, takes the
    /// value of x % d for x = {c, +, 1} over `l`, and keeps it exactly when
    /// x steps by any multiple of d: the header's argument for each opcode.
    priv fn _lane_candidate(self,
                            i:  unsafe *llvm::Instruction,
                            d:  u64,
                            l:  unsafe *llvm::Loop,
                            se: unsafe *llvm::ScalarEvolution) -> bool {
        var unsafe *x  = i->getOperand(0)
        var unsafe *ar = self._recurrence(x, l, se)
        if ar == &null {
            return false
        }

        var unsafe *step = llvm::cast<llvm::SCEVConstant>(
            ar->getStepRecurrence(&*se),
        )

        if !step->getValue()->isOne() {
            return false
        }

        var pow2 = (d & (d - 1)) == 0
        var opc  = i->getOpcode()
        if opc == llvm::Instruction::SRem as u32 {
            return se->isKnownNonNegative(ar)
        }

        if opc == llvm::Instruction::URem as u32 && !pow2 {
            return ar->hasNoUnsignedWrap()
        }

        return true
    }

    /// N when `l` should be strip-mined by N (see the header); 0 when not.
    priv fn _lanes(self, l: unsafe *llvm::Loop, se: unsafe *llvm::ScalarEvolution) -> u64 {
        if !l->isInnermost() || !l->isLoopSimplifyForm() || !l->isSafeToClone() {
            return 0
        }

        var unsafe *latch  = l->getLoopLatch()
        var unsafe *header = l->getHeader()
        var unsafe *pre    = l->getLoopPreheader()
        if l->getExitingBlock() != latch || header->hasAddressTaken() {
            return 0
        }

        if llvm::hasUnrollTransformation(l) != llvm::TM_Unspecified {
            return 0
        }

        if se->getSmallConstantTripCount(l) != 0 {
            return 0
        }

        // A header phi that starts at a constant puts the remainder loop
        // after the unrolled one (LLVM's isEpilogProfitable), so i enters
        // the unrolled loop at its constant start.
        var const_start                           = false
        var p:          unsafe *llvm::Instruction = unsafe &header->front()
        while p != &null {
            var unsafe *pn = llvm::dyn_cast<llvm::PHINode>(p)
            if pn == &null {
                break
            }

            if llvm::isa<llvm::ConstantInt>(pn->getIncomingValueForBlock(pre)) {
                const_start = true
            }

            p = p->getNextNode()
        }

        if !const_start {
            return 0
        }

        var n:     u64 = 0
        var count: u64 = 0
        for bb in l->blocks() {
            count += bb->size() as u64
            var i: unsafe *llvm::Instruction = unsafe &bb->front()
            while i != &null {
                var unsafe *cb = llvm::dyn_cast<llvm::CallBase>(i)
                if cb != &null && cb->isConvergent() {
                    return 0
                }

                var d = self._divisor(i)
                if n == 0
                    && d != 0
                    && self._indexes_local_array(i, 0)
                    && self._lane_candidate(i, d, l, se) {
                    n = d
                }

                i = i->getNextNode()
            }
        }

        if n == 0 || count * n > STRIP_MINE_MAX_INSTRS {
            return 0
        }

        return n
    }

    /// Tags every remainder in `l` that _lane_candidate accepts.
    priv fn _tag_lanes(self, l: unsafe *llvm::Loop, se: unsafe *llvm::ScalarEvolution) {
        for bb in l->blocks() {
            var i: unsafe *llvm::Instruction = unsafe &bb->front()
            while i != &null {
                var d = self._divisor(i)
                if d != 0 && self._lane_candidate(i, d, l, se) {
                    i->setMetadata(self._tag, self._node)
                }

                i = i->getNextNode()
            }
        }
    }

    /// Replaces each tagged remainder in the unrolled loop `l` whose
    /// operand is {c, +, s} over `l`, s a multiple of the divisor, with c
    /// modulo the divisor (see the header).
    priv fn _fold_lanes(self, l: unsafe *llvm::Loop, se: unsafe *llvm::ScalarEvolution) {
        var folds: llvm::SmallVector<unsafe *llvm::Instruction, 16>
        for bb in l->blocks() {
            var i: unsafe *llvm::Instruction = unsafe &bb->front()
            while i != &null {
                if i->getMetadata(self._tag) != &null {
                    folds.push_back(i)
                }

                i = i->getNextNode()
            }
        }

        for var k: usize = 0; k < folds.size(); ++k {
            var unsafe *i  = folds[k]
            var        d   = self._divisor(i)
            var unsafe *ar = self._recurrence(i->getOperand(0), l, se)
            if d == 0 || ar == &null {
                continue
            }

            var unsafe *c = llvm::cast<llvm::SCEVConstant>(ar->getStart())
            var unsafe *step = llvm::cast<llvm::SCEVConstant>(
                ar->getStepRecurrence(&*se),
            )

            if step->getAPInt().urem(d) != 0 {
                continue
            }

            // An srem candidate was non-negative in every iteration, so its
            // first value is too; urem of it is its srem.
            if i->getOpcode() == llvm::Instruction::SRem as u32 && c->getAPInt().isNegative() {
                continue
            }

            var lane = c->getAPInt().urem(d)
            i->replaceAllUsesWith(llvm::ConstantInt::get(i->getType(), lane))
            se->forgetValue(i)
            i->eraseFromParent()
        }
    }

    /// Drops every !kairo.strip.lane tag in `f`.
    priv fn _untag(self, f: unsafe *llvm::Function) {
        for var bi = f->begin(); bi != f->end(); ++bi {
            var i: unsafe *llvm::Instruction = unsafe &(*bi).front()
            while i != &null {
                if i->getMetadata(self._tag) != &null {
                    i->setMetadata(self._tag, &null)
                }

                i = i->getNextNode()
            }
        }
    }
}
