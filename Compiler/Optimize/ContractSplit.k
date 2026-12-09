/// --- The Kairo Project --------------------- Optimize/ContractSplit.k --- ///
///
///   Kairo's contraction under its default: a multiply and an add written in
///   one expression may fuse into one rounding where the function's own
///   features fuse that type, and nowhere else.
///
///   \detail
///     clang marks such a pair `llvm.fmuladd`. The backend lowers one to a
///     fused instruction or to a multiply and an add per function and type,
///     but constant folding always evaluates it fused, so a pair the function
///     cannot fuse would round one way folded and another at run time. This
///     pass, first in the pipeline, splits every `llvm.fmuladd` whose
///     function does not fuse its type (subtarget_fuses, read from the
///     function's own `target-cpu` and `target-features`) into the multiply
///     and the add, fast-math flags kept. What is left fuses wherever it is
///     evaluated. Only under the default: an explicit --fp-contract or
///     --fp-model decides the whole compile, and the pass is not registered.
///
///     The split pair carries `contract`: the pass runs before inlining, and
///     a body inlined into a function that fuses the type is that
///     function's code (inlined bodies included), so the backend may
///     still fuse the pair there. Where it is not inlined its function has
///     no fused instruction and the flag changes nothing. A pair folded
///     after inlining into such a caller rounds twice; the run-time one
///     fuses.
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
ffi "c++" import "llvm/IR/Attributes.h"
ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/IntrinsicInst.h"
ffi "c++" import "llvm/IR/Intrinsics.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/IR/Type.h"
ffi "c++" import "Native/Types.hh"

import Interop::Clang::Subtarget::subtarget_fuses
import Support::Ascii::string_from_ref

/// The pass's run function, the form kairo_register_pass takes: splits the
/// non-fusing `llvm.fmuladd` of every function of `m`. True when one was.
pub fn contract_split(m:   unsafe *llvm::Module,
                      f:   unsafe *llvm::Function,
                      ctx: unsafe *void) -> bool {
    var triple  = string_from_ref(llvm::StringRef(m->getTargetTriple().str()))
    var changed = false
    for var fit = m->begin(); fit != m->end(); ++fit {
        var unsafe *fn_ = unsafe &*fit
        if fn_->isDeclaration() {
            continue
        }

        if _split_function(fn_, triple) {
            changed = true
        }
    }

    return changed
}

/// `f`'s `name` function attribute, "" without one.
priv fn _fn_attr(f: unsafe *llvm::Function, const name: string) -> string {
    var a = f->getFnAttribute(kairo::sref(name))
    if !a.isValid() {
        return ""
    }

    return string_from_ref(a.getValueAsString())
}

priv fn _split_function(f: unsafe *llvm::Function, const triple: string) -> bool {
    var calls: [unsafe *llvm::IntrinsicInst]
    for var bi = f->begin(); bi != f->end(); ++bi {
        var unsafe *bb                           = unsafe &*bi
        var        i:  unsafe *llvm::Instruction = unsafe &bb->front()
        while i != &null {
            var unsafe *ii = llvm::dyn_cast<llvm::IntrinsicInst>(i)
            if ii != &null && ii->getIntrinsicID() == (llvm::Intrinsic::fmuladd as u32) {
                calls.push(ii)
            }

            i = i->getNextNode()
        }
    }

    if calls.is_empty() {
        return false
    }

    var cpu   = _fn_attr(f, "target-cpu")
    var feats = _fn_attr(f, "target-features")
    // Four answers at most per function: f32 or f64, scalar or vector.
    var known:  [u8] = [0, 0, 0, 0]
    var changed      = false
    for *c in calls {
        var unsafe *ty   = (*c)->getType()
        var unsafe *st   = ty->getScalarType()
        var        fuses = false
        if st->isFloatTy() || st->isDoubleTy() {
            var is_f64 = st->isDoubleTy()
            var is_vec = ty->isVectorTy()
            var k = (if (is_f64) => (2 as usize) else => 0 as usize) + (if (is_vec) => (1 as usize)
                                                                        else => 0 as usize)
            if known[k] == 0 {
                known[k] = if (subtarget_fuses(
                               triple,
                               cpu,
                               feats,
                               is_f64,
                               is_vec,
                           )) => (1 as u8)
                           else => 2 as u8
            }

            fuses = known[k] == 1
        }

        if fuses {
            continue
        }

        var unsafe *call = *c
        var unsafe *mul = llvm::BinaryOperator::CreateWithCopiedFlags(
            llvm::Instruction::BinaryOps::FMul,
            call->getArgOperand(0),
            call->getArgOperand(1),
            call,
            llvm::Twine(kairo::sref(r"")),
            llvm::InsertPosition(call->getIterator()),
        )

        mul->setDebugLoc(call->getDebugLoc())
        var unsafe *add = llvm::BinaryOperator::CreateWithCopiedFlags(
            llvm::Instruction::BinaryOps::FAdd,
            mul,
            call->getArgOperand(2),
            call,
            llvm::Twine(kairo::sref(r"")),
            llvm::InsertPosition(call->getIterator()),
        )

        add->setDebugLoc(call->getDebugLoc())
        mul->setHasAllowContract(true)
        add->setHasAllowContract(true)
        call->replaceAllUsesWith(add)
        call->eraseFromParent()
        changed = true
    }

    return changed
}
