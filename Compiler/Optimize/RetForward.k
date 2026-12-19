/// --- The Kairo Project ------------------------ Optimize/RetForward.k --- ///
///
///   Returns a call's result from the arm that made the call. A function
///   that returns a result of two or more words (a panic result) merges its
///   arms before the return: the hot arm builds the result from its parts,
///   the arm that ends in `return g()` takes the call's result apart, and
///   the merge puts the parts back together through one phi per word:
///
///       call:  %r = call { i64, i64 } @g()
///              %a = extractvalue %r, 0
///              %b = extractvalue %r, 1
///              br ret
///       ret:   %x = phi i64 [ %a, call ], [ 0, hot ]
///              %y = phi i64 [ %b, call ], [ %v, hot ]
///              %p = insertvalue { i64, i64 } poison, %x, 0
///              %q = insertvalue %p, %y, 1
///              ret %q
///
///   The call is no longer the last thing its arm does, so the backend
///   cannot jump to it: it calls, moves the two words through the phis and
///   returns, and every value the arm still needs after the call stays
///   live across it. LLVM folds a return into the arms that reach it only
///   when the returned value is one phi, which this one has been split out
///   of. The pass returns the call's result where the call is:
///
///       call:  %r = call { i64, i64 } @g()
///              ret %r
///
///   What makes an arm one. Its block ends in an unconditional branch to a
///   block that holds nothing but phis, the insertvalues that build the
///   returned aggregate from nothing, and the return. In the arm, every word
///   of the aggregate is the matching extractvalue of one call's result, and
///   that call is in the arm and returns the aggregate's type. Then the
///   aggregate is the call's result as it is, and the arm returns it. An arm
///   that builds its words any other way keeps the merge, and so does a
///   block left with no arm reaching it: it is deleted.
///
///   Where: after each instruction combining of the function simplification
///   pipeline, the first of which follows the inlining of an
///   always-inline function that returns the call. Runs above -O0 at every
///   size level: a return replaces the branch it follows, and the merge
///   loses a phi, a pair of moves or both.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Constants.h"
ffi "c++" import "llvm/IR/DerivedTypes.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/Transforms/Utils/BasicBlockUtils.h"
ffi "c++" import "Native/Types.hh"

import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
    RewriteCheck,
}

/// The pass. One instance per function run (Optimize/PassRegistry.k).
pub class RetForward impl KairoPass {
    priv var _check: RewriteCheck

    pub fn RetForward(self) { }

    pub static fn pass_name() -> string {
        return "ret-forward"
    }

    /// After the inliner has merged the returns of an inlined function, and
    /// ahead of the simplifications that fold the extractvalues away.
    pub static fn pass_point() -> PassPoint {
        return PassPoint::Peephole
    }

    /// Above -O0. The rewrite only removes code, so size levels keep it.
    pub static fn enabled(opt_level: i32, size_level: i32) -> bool {
        return opt_level > 0
    }

    /// Forwards every call result `f` returns through a merge; true when
    /// one was forwarded.
    pub fn run(self,
               m:   unsafe *llvm::Module,
               f:   unsafe *llvm::Function,
               ctx: unsafe *void) -> bool {
        if f == &null || f->isDeclaration() {
            return false
        }

        // The merges are taken before any rewrite: a rewrite may delete one.
        var merges: [unsafe *llvm::BasicBlock]
        for var bi = f->begin(); bi != f->end(); ++bi {
            var unsafe *bb = unsafe &*bi
            var unsafe *ret = llvm::dyn_cast<llvm::ReturnInst>(
                bb->getTerminator(),
            )

            if ret != &null && ret->getReturnValue() != &null {
                merges.push(bb)
            }
        }

        var changed = false
        for *b in merges {
            if self._forward(*b) {
                changed = true
            }
        }

        self._check.after(RetForward::pass_name(), f)
        return changed
    }

    /// The call whose result is the whole aggregate `ret` returns when it is
    /// reached from `arm`, or null when it is not (see the header).
    priv fn _call_of(self,
                     rv:  unsafe *llvm::Value,
                     bb:  unsafe *llvm::BasicBlock,
                     arm: unsafe *llvm::BasicBlock,
                     st:  unsafe *llvm::StructType) -> unsafe *llvm::CallInst {
        var n                            = st->getNumElements() as usize
        var words: [unsafe *llvm::Value]
        for var k: usize = 0; k < n; ++k {
            words.push(&null)
        }

        // The outermost insertvalue of a word is the one that counts.
        var unsafe *cur = rv
        while true {
            var unsafe *iv = llvm::dyn_cast<llvm::InsertValueInst>(cur)
            if iv == &null || iv->getParent() != bb {
                break
            }

            if iv->getNumIndices() != 1 {
                return &null
            }

            var at = iv->getIndices()[0] as usize
            if at >= n {
                return &null
            }

            if words[at] == &null {
                words[at] = iv->getInsertedValueOperand()
            }

            cur = iv->getAggregateOperand()
        }

        if !llvm::isa<llvm::UndefValue>(cur) {
            return &null
        }

        var whole: unsafe *llvm::Value = &null
        for var k: usize = 0; k < n; ++k {
            var unsafe *w = words[k]
            if w == &null {
                return &null
            }

            var unsafe *ph = llvm::dyn_cast<llvm::PHINode>(w)
            if ph != &null && ph->getParent() == bb {
                w = ph->getIncomingValueForBlock(arm)
            }

            var unsafe *ev = llvm::dyn_cast<llvm::ExtractValueInst>(w)
            if ev == &null || ev->getNumIndices() != 1 || ev->getIndices()[0] as usize != k {
                return &null
            }

            var unsafe *from = ev->getAggregateOperand()
            if whole == &null {
                whole = from
            } else if whole != from {
                return &null
            }
        }

        var unsafe *call = llvm::dyn_cast<llvm::CallInst>(whole)
        if call == &null || call->getParent() != arm || call->getType() != rv->getType() {
            return &null
        }

        return call
    }

    /// Returns the call result from each arm of merge `bb` that makes the
    /// call; true when one did.
    priv fn _forward(self, bb: unsafe *llvm::BasicBlock) -> bool {
        var unsafe *ret = llvm::cast<llvm::ReturnInst>(bb->getTerminator())
        var unsafe *rv  = ret->getReturnValue()
        var unsafe *st  = llvm::dyn_cast<llvm::StructType>(rv->getType())
        if st == &null || bb->hasAddressTaken() {
            return false
        }

        // Nothing but phis and the insertvalues of the result.
        var i: unsafe *llvm::Instruction = unsafe &bb->front()
        while i != ret {
            if !llvm::isa<llvm::PHINode>(i) && !llvm::isa<llvm::InsertValueInst>(i) {
                return false
            }

            i = i->getNextNode()
        }

        var arms: [unsafe *llvm::UncondBrInst]
        for u in bb->users() {
            var unsafe *br = llvm::dyn_cast<llvm::UncondBrInst>(u)
            if br != &null && br->getParent() != bb {
                arms.push(br)
            }
        }

        var changed = false
        for *a in arms {
            var unsafe *arm  = (*a)->getParent()
            var unsafe *call = self._call_of(rv, bb, arm, st)
            if call == &null {
                continue
            }

            self._check.before(bb->getParent())

            // The phis drop the arm's words before its branch goes.
            bb->removePredecessor(arm, false)
            (*a)->eraseFromParent()

            var unsafe *own = llvm::cast<llvm::ReturnInst>(ret->clone())
            own->setOperand(0, call)
            own->insertInto(arm, arm->end())

            // The words of the call that only the merge read.
            var spent: [unsafe *llvm::Instruction]
            for u in call->users() {
                var unsafe *ev = llvm::dyn_cast<llvm::ExtractValueInst>(u)
                if ev != &null && ev->use_empty() {
                    spent.push(ev)
                }
            }

            for *s in spent {
                (*s)->eraseFromParent()
            }

            changed = true
        }

        if changed && bb->hasNPredecessors(0) {
            llvm::DeleteDeadBlock(bb, &null, false)
        }

        return changed
    }
}
