/// --- The Kairo Project ------------------------ Optimize/GuardHoist.k --- ///
///
///   Tests once, ahead of a branch, a guard that both of the branch's arms
///   open with. A checked store written in both arms of an `if`
///
///       if a <= b { arr[k] = a; i += 1 } else { arr[k] = b; j += 1 }
///
///   reaches this pass, once `op []=` is inlined, as two copies of one
///   bounds check, each with a failure block of its own:
///
///       br c, A, B
///       A: br k < len, A2, FailA      FailA: index_fail(k, len); unreachable
///       B: br k < len, B2, FailB      FailB: index_fail(k, len); unreachable
///
///   Neither LLVM's hoisting nor its sinking merges the two: the checks
///   branch to different blocks. So the arms keep a store each, the branch
///   on `c` is never turned into a select, and on data that does not
///   predict it mispredicts about half the time. The pass rewrites it to
///
///       br k < len, H2, FailA
///       H2: br c, A, B
///       A: br A2
///       B: br B2
///
///   after which LLVM sinks the two stores into one and selects the value.
///
///   What makes two guards one. Each arm has the branch's block as its only
///   predecessor and holds nothing but the guard: a conditional branch, and
///   at most the compare it tests (used by nothing else). The two test one
///   value, or two compares identical operand for operand, whose operands
///   are defined ahead of the branch. Their failing successors sit at the
///   same index and fail identically: each ends in `unreachable`, has no
///   phi, and runs the same instructions on the same operands. Then both
///   paths through the branch fail the same way under the same condition,
///   and nothing with an effect runs between the branch and either test,
///   so testing first is the same program. The failure block kept for both
///   arms gets the two arms' merged debug location, as LLVM merges an
///   instruction it hoists; a line from one arm would be wrong for the
///   other. The panic message names the index and the length, which both
///   arms share.
///
///   Where: after each instruction combining of the function
///   simplification pipeline, the first of which follows the inlining of
///   `op []` and `op []=`; the simplifications after it sink the arms'
///   common code. Runs above -O0 at every size level: the rewrite removes a
///   compare, a branch and a block and adds nothing.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Constants.h"
ffi "c++" import "llvm/IR/DebugLoc.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/IR/Verifier.h"
ffi "c++" import "llvm/Transforms/Utils/BasicBlockUtils.h"
ffi "c++" import "llvm/Transforms/Utils/Local.h"
ffi "c++" import "Native/Types.hh"

import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
}

/// The pass. One instance per function run (Optimize/PassRegistry.k).
pub class GuardHoist impl KairoPass {
    pub fn GuardHoist(self) { }

    pub static fn pass_name() -> string {
        return "guard-hoist"
    }

    /// After the inliner has put a checked access's guard in each arm, and
    /// ahead of the simplifications that merge the arms.
    pub static fn pass_point() -> PassPoint {
        return PassPoint::Peephole
    }

    /// Above -O0. The rewrite only removes code, so size levels keep it.
    pub static fn enabled(opt_level: i32, size_level: i32) -> bool {
        return opt_level > 0
    }

    /// Hoists every shared guard of `f`; true when one was hoisted.
    pub fn run(self,
               m:   unsafe *llvm::Module,
               f:   unsafe *llvm::Function,
               ctx: unsafe *void) -> bool {
        if f == &null || f->isDeclaration() {
            return false
        }

        // The candidates are taken before any rewrite: a rewrite deletes a
        // failure block, which ends in `unreachable` and so is never one.
        var heads: [unsafe *llvm::BasicBlock]
        for var bi = f->begin(); bi != f->end(); ++bi {
            var unsafe *bb = unsafe &*bi
            if llvm::isa<llvm::CondBrInst>(bb->getTerminator()) {
                heads.push(bb)
            }
        }

        var changed = false
        for *h in heads {
            if self._hoist(*h) {
                changed = true
            }
        }

        if changed && llvm::verifyFunction(*f, &null) {
            kairo::std::ice_fail(
                r"guard-hoist left a function the verifier rejects",
            )
        }

        return changed
    }

    /// The guard arm `x` of `h`'s branch opens with, or null when `x` holds
    /// anything else (see the header) or is reached from elsewhere.
    priv fn _guard_of(self,
                      h: unsafe *llvm::BasicBlock,
                      x: unsafe *llvm::BasicBlock) -> unsafe *llvm::CondBrInst {
        if x == h || x->getSinglePredecessor() != h || x->hasAddressTaken() {
            return &null
        }

        var unsafe *br = llvm::dyn_cast<llvm::CondBrInst>(x->getTerminator())
        if br == &null {
            return &null
        }

        if x->size() == 1 {
            return br
        }

        var unsafe *cmp = llvm::dyn_cast<llvm::CmpInst>(br->getCondition())
        if x->size() != 2 || cmp == &null || cmp->getParent() != x || !cmp->hasOneUse() {
            return &null
        }

        return br
    }

    /// Whether `x` is a failure block: it ends in `unreachable`, and only
    /// branches reach it.
    priv fn _fails(self, x: unsafe *llvm::BasicBlock) -> bool {
        var first: unsafe *llvm::Instruction = unsafe &x->front()
        return llvm::isa<llvm::UnreachableInst>(x->getTerminator())
            && !llvm::isa<llvm::PHINode>(first)
            && !x->isEHPad()
            && !x->hasAddressTaken()
    }

    /// Whether failure blocks `a` and `b` run the same instructions on the
    /// same operands. A value one of them defines and uses makes them differ.
    priv fn _same_fail(self, a: unsafe *llvm::BasicBlock, b: unsafe *llvm::BasicBlock) -> bool {
        if a == b {
            return true
        }

        if a->size() != b->size() {
            return false
        }

        var i: unsafe *llvm::Instruction = unsafe &a->front()
        var j: unsafe *llvm::Instruction = unsafe &b->front()
        while i != &null {
            if !i->isIdenticalTo(j) {
                return false
            }

            i = i->getNextNode()
            j = j->getNextNode()
        }

        return true
    }

    /// Tests ahead of `h`'s branch the guard both its arms open with, when
    /// they share one; true when it did.
    priv fn _hoist(self, h: unsafe *llvm::BasicBlock) -> bool {
        var unsafe *top = llvm::dyn_cast<llvm::CondBrInst>(h->getTerminator())
        if top == &null {
            return false
        }

        var unsafe *a = top->getSuccessor(0)
        var unsafe *b = top->getSuccessor(1)
        if a == b {
            return false
        }

        var unsafe *ga = self._guard_of(h, a)
        var unsafe *gb = self._guard_of(h, b)
        if ga == &null || gb == &null {
            return false
        }

        // One tested value, or one compare written in each arm.
        var unsafe *ia = llvm::dyn_cast<llvm::Instruction>(ga->getCondition())
        var unsafe *ib = llvm::dyn_cast<llvm::Instruction>(gb->getCondition())
        var a_owns = ia != &null && ia->getParent() == a
        var b_owns = ib != &null && ib->getParent() == b
        if a_owns != b_owns {
            return false
        }

        if a_owns {
            if !ia->isIdenticalTo(ib) {
                return false
            }
        } else if ga->getCondition() != gb->getCondition() {
            return false
        }

        // The failing successor: the same index in both guards.
        var side: u32 = 2
        for var d: u32 = 0; d < 2; ++d {
            var unsafe *fa = ga->getSuccessor(d)
            var unsafe *fb = gb->getSuccessor(d)
            if fa != ga->getSuccessor(1 - d)
                && fb != gb->getSuccessor(1 - d)
                && self._fails(fa)
                && self._fails(fb)
                && self._same_fail(fa, fb) {
                side = d
                break
            }
        }

        if side == 2 {
            return false
        }

        var unsafe *fail = ga->getSuccessor(side)
        var unsafe *dup  = gb->getSuccessor(side)

        // h tests the guard; the rest block takes h's old branch.
        var unsafe *rest = h->splitBasicBlock(
            top,
            llvm::Twine(kairo::sref(r"guarded")),
        )

        h->getTerminator()->eraseFromParent()

        var unsafe *g = llvm::cast<llvm::CondBrInst>(ga->clone())
        g->insertInto(h, h->end())
        g->setSuccessor(1 - side, rest)
        g->setMetadata(llvm::LLVMContext::MD_loop as u32, &null)
        g->applyMergedLocation(ga->getDebugLoc(), gb->getDebugLoc())
        if a_owns {
            ia->moveBefore(g->getIterator())
            ia->applyMergedLocation(ia->getDebugLoc(), ib->getDebugLoc())
        }

        // In each arm the guard has passed: its branch folds to the arm's
        // continuation, which drops the arm's edge to its failure block.
        var pass: unsafe *llvm::Value = llvm::ConstantInt::getBool(
            &h->getContext(),
            side == 1,
        )

        ga->setCondition(pass)
        gb->setCondition(pass)
        if b_owns {
            ib->eraseFromParent()
        }

        llvm::ConstantFoldTerminator(a, false, &null, &null)
        llvm::ConstantFoldTerminator(b, false, &null, &null)

        if fail != dup {
            var i: unsafe *llvm::Instruction = unsafe &fail->front()
            var j: unsafe *llvm::Instruction = unsafe &dup->front()
            while i != &null {
                i->applyMergedLocation(i->getDebugLoc(), j->getDebugLoc())
                i = i->getNextNode()
                j = j->getNextNode()
            }

            if dup->hasNPredecessors(0) {
                llvm::DeleteDeadBlock(dup, &null, false)
            }
        }

        return true
    }
}
