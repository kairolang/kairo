/// --- The Kairo Project -------------------- Optimize/SoftFloatCheck.k --- ///
///
///   Refuses, where floats are soft on x86, the code the backend would crash
///   on or give a wrong value.
///
///   \detail
///     An f32 or f64 travels in integer registers there
///     (CompilerInvocation::soft_float), and clang does not know it. Four
///     forms go wrong, each an error at its function:
///
///     - a `long double` value. Nothing computes x87's format in integer
///       registers: the backend aborts, or calls a helper no library has. A
///       load and a store only copy one, and stay.
///     - `va_arg` of a float in a System V x86-64 function. clang reads it
///       from the SSE part of the register save area (X86_64ABIInfo's
///       fp_offset), which such a function does not save; the caller passed
///       it in an integer register.
///     - a float passed to the `...` of one. The callee is either code of
///       this build, refused above, or a library's, which reads SSE registers.
///     - a C library function that takes or returns an f32 or f64, where
///       there is a C library: it was compiled with hard floats. Known by
///       LLVM's list of library functions, so one not in it passes.
///
///     On the IR, so an inline header function nothing calls is no error, nor
///     is code no branch reaches.
///     First in the pipeline: the access to fp_offset is still spelled as a
///     member of clang's va_list.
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
ffi "c++" import "llvm/Analysis/TargetLibraryInfo.h"
ffi "c++" import "llvm/IR/BasicBlock.h"
ffi "c++" import "llvm/IR/Constants.h"
ffi "c++" import "llvm/IR/DerivedTypes.h"
ffi "c++" import "llvm/IR/DiagnosticInfo.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/IRBuilder.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/Intrinsics.h"
ffi "c++" import "llvm/IR/LLVMContext.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/IR/Type.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/Transforms/Utils/BasicBlockUtils.h"
ffi "c++" import "llvm/Transforms/Utils/Local.h"
ffi "c++" import "Native/Types.hh"

import Support::Ascii::string_from_ref

/// The pass's run function, the form kairo_register_pass takes. After an
/// error every body is empty: code generation still runs, and would abort on
/// a long double.
pub fn soft_float_check(m:   unsafe *llvm::Module,
                        f:   unsafe *llvm::Function,
                        ctx: unsafe *void) -> bool {
    var tt = llvm::Triple(m->getTargetTriple().str())
    if !tt.isX86() {
        return false
    }

    var sysv = tt.getArch() == llvm::Triple::x86_64 && !tt.isOSWindows() && !tt.isUEFI()
    // no C library with no OS: the functions are the program's, or the
    // runtime's, compiled as the rest is
    var hosted = tt.getOS() != llvm::Triple::UnknownOS && !tt.isUEFI()
    var tlii   = llvm::TargetLibraryInfoImpl(tt)
    var tli    = llvm::TargetLibraryInfo(tlii)
    var bad    = false
    var cut    = false
    for var fit = m->begin(); fit != m->end(); ++fit {
        var unsafe *fn_ = unsafe &*fit
        if fn_->isDeclaration() {
            continue
        }

        // clang emits both arms of <math.h>'s `sizeof(x) == sizeof(double) ?`
        // and branches on a constant: the dead one passes a long double
        for var bi = fn_->begin(); bi != fn_->end(); ++bi {
            cut = llvm::ConstantFoldTerminator(unsafe &*bi) || cut
        }

        cut = llvm::EliminateUnreachableBlocks(&*fn_) || cut
        bad = _check_function(fn_, sysv, hosted, &tli) || bad
    }

    if !bad {
        return cut
    }

    for var fit = m->begin(); fit != m->end(); ++fit {
        var unsafe *fn_ = unsafe &*fit
        if fn_->isDeclaration() {
            continue
        }

        var linkage = fn_->getLinkage()
        fn_->deleteBody()
        fn_->setLinkage(linkage)
        var unsafe *bb = llvm::BasicBlock::Create(
            &fn_->getContext(),
            llvm::Twine(kairo::sref(r"")),
            fn_,
        )

        var b = llvm::IRBuilder<llvm::ConstantFolder, llvm::IRBuilderDefaultInserter>(
            bb,
        )

        b.CreateUnreachable()
    }

    return true
}

/// Reports each of the four forms once for `f`.
priv fn _check_function(f:      unsafe *llvm::Function,
                        sysv:   bool,
                        hosted: bool,
                        tli:    *llvm::TargetLibraryInfo) -> bool {
    var wide = _holds_x87(f->getReturnType())
    for var i: u32 = 0; i < f->getFunctionType()->getNumParams(); ++i {
        wide = wide || _holds_x87(f->getFunctionType()->getParamType(i))
    }

    var reads  = false
    var passes = false
    var lib    = ""
    for var bi = f->begin(); bi != f->end(); ++bi {
        var unsafe *bb                           = unsafe &*bi
        var        i:  unsafe *llvm::Instruction = unsafe &bb->front()
        while i != &null {
            if !llvm::isa<llvm::LoadInst>(i) && !llvm::isa<llvm::StoreInst>(i) {
                wide = wide || _holds_x87(i->getType())
                for var k: u32 = 0; k < i->getNumOperands(); ++k {
                    wide = wide || _holds_x87(i->getOperand(k)->getType())
                }
            }

            if sysv {
                reads  = reads || _reads_fp_offset(i)
                passes = passes || _passes_variadic_float(i)
            }

            if hosted && lib.is_empty() {
                lib = _library_float_call(i, tli)
            }

            i = i->getNextNode()
        }
    }

    if wide {
        _refuse(
            f,
            "a 'long double' value needs x87, which soft float turns off; use 'double'",
        )
    }

    if reads {
        _refuse(
            f,
            "va_arg of a floating-point type is not supported with soft float on x86-64; pass a pointer to the value, or its bits in an integer",
        )
    }

    if passes {
        _refuse(
            f,
            "a floating-point argument to a variadic function is not supported with soft float on x86-64; pass a pointer to the value, or its bits in an integer",
        )
    }

    if !lib.is_empty() {
        _refuse(
            f,
            f"'{lib}' is the C library's, compiled with hard floats; with soft float the call would compute a wrong value",
        )
    }

    return wide || reads || passes || !lib.is_empty()
}

/// The C library function `i` calls, or becomes a call of, with an f32 or f64
/// in its signature; "" for anything else.
priv fn _library_float_call(i: unsafe *llvm::Instruction, tli: *llvm::TargetLibraryInfo) -> string {
    if i->getOpcode() == (llvm::Instruction::BinaryOps::FRem as u32) {
        return if (_holds_f32_f64(i->getType())) => ("fmod") else => ""
    }

    var unsafe *call = llvm::dyn_cast<llvm::CallBase>(i)
    if call == &null || !_holds_f32_f64(call->getFunctionType()) {
        return ""
    }

    var unsafe *callee = call->getCalledFunction()
    if callee == &null || !callee->isDeclaration() {
        return ""
    }

    var ref  = callee->getName()
    var name = string_from_ref(ref)
    if callee->isIntrinsic() {
        // llvm.sqrt.f64 is sqrt; fabs and copysign are done on the bits
        ref = llvm::Intrinsic::getBaseName(callee->getIntrinsicID()).drop_front(
            5,
        )

        name = string_from_ref(ref)
        if name == "fabs" || name == "copysign" {
            return ""
        }

        if name == "minnum" || name == "maxnum" || name == "powi" {
            return name
        }
    }

    var lf: llvm::LibFunc = llvm::LibFunc::NotLibFunc
    return if (tli->getLibFunc(ref, &lf)) => (name) else => ""
}

priv fn _holds_f32_f64(t: unsafe *llvm::Type) -> bool {
    var unsafe *s = t->getScalarType()
    if s->isFloatTy() || s->isDoubleTy() {
        return true
    }

    for var i: u32 = 0; i < t->getNumContainedTypes(); ++i {
        if _holds_f32_f64(t->getContainedType(i)) {
            return true
        }
    }

    return false
}

priv fn _refuse(f: unsafe *llvm::Function, const text: string) {
    var ref = kairo::sref(text)
    var tw  = llvm::Twine(ref)
    f->getContext().diagnose(llvm::DiagnosticInfoUnsupported(unsafe *f, tw))
}

priv fn _holds_x87(t: unsafe *llvm::Type) -> bool {
    if t->getScalarType()->isX86_FP80Ty() {
        return true
    }

    for var i: u32 = 0; i < t->getNumContainedTypes(); ++i {
        if _holds_x87(t->getContainedType(i)) {
            return true
        }
    }

    return false
}

priv fn _holds_float(t: unsafe *llvm::Type) -> bool {
    if t->isFPOrFPVectorTy() {
        return true
    }

    for var i: u32 = 0; i < t->getNumContainedTypes(); ++i {
        if _holds_float(t->getContainedType(i)) {
            return true
        }
    }

    return false
}

/// Whether `i` is the address of `fp_offset`, the second field of the
/// {i32, i32, ptr, ptr} clang's va_list is.
priv fn _reads_fp_offset(i: unsafe *llvm::Instruction) -> bool {
    var unsafe *gep = llvm::dyn_cast<llvm::GetElementPtrInst>(i)
    if gep == &null || gep->getNumIndices() != 2 {
        return false
    }

    var unsafe *st = llvm::dyn_cast<llvm::StructType>(
        gep->getSourceElementType(),
    )

    if st == &null || !st->hasName() || st->getName() != kairo::sref("struct.__va_list_tag") {
        return false
    }

    var unsafe *ix = llvm::dyn_cast<llvm::ConstantInt>(gep->getOperand(2))
    return ix != &null && ix->getZExtValue() == 1
}

priv fn _passes_variadic_float(i: unsafe *llvm::Instruction) -> bool {
    var unsafe *call = llvm::dyn_cast<llvm::CallBase>(i)
    if call == &null || !call->getFunctionType()->isVarArg() {
        return false
    }

    for var k = call->getFunctionType()->getNumParams(); k < call->arg_size(); ++k {
        if _holds_float(call->getArgOperand(k)->getType()) {
            return true
        }
    }

    return false
}
