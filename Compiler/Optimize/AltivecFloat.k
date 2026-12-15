/// --- The Kairo Project ---------------------- Optimize/AltivecFloat.k --- ///
///
///   Keeps f32 arithmetic off the PowerPC Altivec unit where nobody asked for
///   fast math: a subnormal is a number there as everywhere else.
///
///   \detail
///     Altivec float instructions flush subnormal operands and results to
///     zero while VSCR.NJ is set, and Linux starts every thread with it set
///     (start_thread, arch/powerpc/kernel/process.c: "Java mode disabled").
///     The scalar unit and VSX are IEEE. LLVM's vectorizers ask the target
///     whether its vector floats are unsafe, and the PowerPC target has no
///     answer, so a scalar f32 loop built for a G4 would change its results
///     with the optimization level.
///
///     So ahead of the vectorizers a function whose own features have
///     Altivec and not VSX, and which computes on an f32 without the full set
///     of fast-math flags, is marked `noimplicitfloat`: the loop and SLP
///     vectorizers leave it alone, at link time too, since a caller it is
///     inlined into takes the mark. A function with no such arithmetic, an
///     integer loop's, vectorizes as before. The mark is per function, an
///     integer loop beside f32 arithmetic stays scalar with it.
///
///     Outside the registry: the results are semantics, so no
///     --disable-kairo-pass turns it off.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/IR/Attributes.h"
ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/IR/Type.h"
ffi "c++" import "Native/Types.hh"

import Interop::Clang::Subtarget::{
    ieee_lane_unit,
    subtarget_features,
    target_family,
}
import Optimize::ContractSplit::fn_attr
import Support::Ascii::string_from_ref

/// The pass's run function, the form kairo_register_pass takes: marks `f`
/// when its f32 arithmetic must stay off Altivec. True when it did.
pub fn altivec_float(m:   unsafe *llvm::Module,
                     f:   unsafe *llvm::Function,
                     ctx: unsafe *void) -> bool {
    if f == &null
        || f->isDeclaration()
        || f->hasFnAttribute(llvm::Attribute::NoImplicitFloat)
        || !_exact_f32(f) {
        return false
    }

    var triple = string_from_ref(llvm::StringRef(m->getTargetTriple().str()))
    var feats = subtarget_features(
        triple,
        fn_attr(f, "target-cpu"),
        fn_attr(f, "target-features"),
    )

    if ieee_lane_unit(target_family(triple), &feats, false) {
        return false
    }

    f->addFnAttr(llvm::Attribute::NoImplicitFloat)
    return true
}

/// `f` computes on an f32 (an operator, a compare or a call that gives one)
/// with fewer than all the fast-math flags. A load, a store and a conversion
/// give one answer on either unit.
priv fn _exact_f32(f: unsafe *llvm::Function) -> bool {
    for var bi = f->begin(); bi != f->end(); ++bi {
        var unsafe *bb                           = unsafe &*bi
        var        i:  unsafe *llvm::Instruction = unsafe &bb->front()
        while i != &null {
            var computes = i->isBinaryOp() || i->isUnaryOp() || llvm::isa<llvm::CallBase>(i)
            var unsafe *ty = i->getType()
            if llvm::isa<llvm::FCmpInst>(i) {
                computes = true
                ty       = i->getOperand(0)->getType()
            }

            if computes && ty->getScalarType()->isFloatTy() && !i->isFast() {
                return true
            }

            i = i->getNextNode()
        }
    }

    return false
}
