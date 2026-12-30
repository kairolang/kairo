/// --- The Kairo Project ------------------------- Optimize/EagerBind.k --- ///
///
///   Calls a function that has a calling convention of its own through the
///   GOT, never through a lazily bound PLT entry.
///
///   \detail
///     The first call through a lazy PLT entry runs the loader's resolver,
///     which saves the registers the C convention passes arguments in and no
///     others. preserve_most and preserve_all promise the caller more than
///     that (r10 on x86-64, x10 to x15 on AArch64), and preserve_none passes
///     arguments in such registers. `nonlazybind` makes the call load its
///     target from the GOT, which the loader fills before any code runs.
///
///     A function known to be in the same image (`dso_local`: internal,
///     hidden, or defined in a file for a program) has no PLT entry and is
///     not marked: on AArch64 at -O0 the mark alone would turn its direct
///     call into an indirect one. In a non-PIC file clang writes `dso_local`
///     on every declaration too, as an assumption: the linker makes a PLT
///     entry where a shared library defines the function. A declaration of
///     default visibility loses it, since LLVM ignores the mark beside it.
///
///     A function of the builtin library is in every image that holds Kairo
///     code: the library's objects are never a shared object of their own. It
///     is protected, declaration and definition alike: the call is direct, the
///     linker binds it inside the image, and an image that lacks the function
///     does not link. The mark would do too, but a load of the address would be
///     moved out of a loop, and every call in it would be an indirect one.
///     Protected and not hidden, since a C++ program that has only a shared
///     library's written header calls the library's copy: the declaration in a
///     C++ file keeps its visibility and is marked.
///
///     Mach-O is alike: below macOS 13.0 a stub's first call runs
///     dyld_stub_binder, and lld ignores -bind_at_load. There a strong
///     definition is known to be in the same image, and on arm64 LLVM
///     follows the mark only with an option of its own. It has no protected
///     symbol: a function of the library is marked as any other. The option is
///     the process's, not the bitcode's: PassBridge.hh kairo_macho_got_calls
///     sets it here, and the link of bitcode gives it to lld (Linker/API/
///     Flavor/MachO.k).
///
///     Nothing changes where nothing is bound lazily: for musl, whose loader
///     resolves every symbol when it loads an image, with no OS, and in x86's
///     kernel code model, whose image may have no GOT.
///
///     A constructor of a C++ file may be an alias of another one
///     (-mconstructor-aliases), and an alias carries no mark: a call of one
///     names the function itself.
///
///     Runs at the start of the pipeline, so the bitcode of an LTO compile
///     carries the mark: the link's own pipeline has no Kairo passes.
///     Outside the registry: the registers are semantics, so no
///     --disable-kairo-pass or -O level turns it off.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/IR/Attributes.h"
ffi "c++" import "llvm/IR/CallingConv.h"
ffi "c++" import "llvm/IR/DataLayout.h"
ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/GlobalAlias.h"
ffi "c++" import "llvm/IR/InstrTypes.h"
ffi "c++" import "llvm/IR/Instructions.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "llvm/IR/Type.h"
ffi "c++" import "llvm/Support/CodeGen.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Optimize/PassBridge.hh"

/// How many argument words preserve_none passes in registers on x86-64. That
/// many leave no register to hold the target of a tail call: LLVM ends the
/// compile of one through a function value too, marked or not.
eval FULL_WORDS: u64 = 12

/// The pass's run function, the form kairo_register_pass takes: marks every
/// function of the three conventions that another image may define. True when
/// the IR changed. ELF and Mach-O: no other format has a lazy entry. Not on
/// x32, where the backend cannot select a call through the GOT. `ctx` is null
/// for a Kairo file and not null for a C or C++ one
pub fn eager_bind(m: unsafe *llvm::Module, f: unsafe *llvm::Function, ctx: unsafe *void) -> bool {
    var tt    = llvm::Triple(m->getTargetTriple().str())
    var macho = tt.isOSBinFormatMachO()
    if !tt.isOSBinFormatELF() && !macho
        || tt.isX32()
        || tt.isMusl()
        || tt.getOS() == llvm::Triple::UnknownOS {
        return false
    }

    var model = m->getCodeModel()
    if model.has_value() && model.value() == llvm::CodeModel::Kernel {
        return false
    }

    if macho && tt.isAArch64() {
        kairo_macho_got_calls()
    }

    var kairo_file = ctx == unsafe &null
    var x86 = tt.getArch() == llvm::Triple::x86_64
    var full:   llvm::SmallVector<unsafe *llvm::Function, 4>
    var fills                                                = false
    var changed                                              = _name_aliasees(m)
    for var fit = m->begin(); fit != m->end(); ++fit {
        var unsafe *fn_ = unsafe &*fit
        var        cc   = fn_->getCallingConv()
        var        none = cc == (llvm::CallingConv::PreserveNone as u32)
        if !_own_convention(cc) {
            continue
        }

        // Only a preserve_none function makes a tail call of that convention.
        fills = fills || none && x86
        if fn_->isDeclarationForLinker() && fn_->hasDefaultVisibility() {
            fn_->setDSOLocal(false)
            changed = true
        }

        if !macho && _of_library(fn_) && (kairo_file || !fn_->isDeclarationForLinker()) {
            if fn_->hasDefaultVisibility() {
                fn_->setVisibility(llvm::GlobalValue::ProtectedVisibility)
                changed = true
            }

            continue
        }

        if _same_image(fn_, macho) {
            continue
        }

        if none
            && x86
            && (fn_->isVarArg() || _type_words(m, fn_->getFunctionType()) >= FULL_WORDS) {
            full.push_back(fn_)
            continue
        }

        fn_->addFnAttr(llvm::Attribute::NonLazyBind)
        changed = true
    }

    if !fills {
        return changed
    }

    if _spare_register(m, macho) {
        for fn_ in full {
            fn_->addFnAttr(llvm::Attribute::NonLazyBind)
        }
    }

    return true
}

priv fn _own_convention(cc: u32) -> bool {
    return cc == (llvm::CallingConv::PreserveMost as u32)
        || cc == (llvm::CallingConv::PreserveAll as u32)
        || cc == (llvm::CallingConv::PreserveNone as u32)
}

/// Whether `f` is a function, or an instance of a generic, of the builtin library.
priv fn _of_library(f: unsafe *llvm::Function) -> bool {
    var name = f->getName()
    return name.starts_with(kairo::sref(r"_ZN7builtin"))
        || name.starts_with(kairo::sref(r"_ZNK7builtin"))
}

/// Whether `f` is known to be in the image of the code that calls it here.
priv fn _same_image(f: unsafe *llvm::Function, macho: bool) -> bool {
    return f->isDSOLocal() || macho && f->isStrongDefinitionForLinker()
}

/// Makes every call of an alias of a function of the three conventions call
/// the function. True when there was one.
priv fn _name_aliasees(m: unsafe *llvm::Module) -> bool {
    var changed = false
    for var ai = m->alias_begin(); ai != m->alias_end(); ++ai {
        var unsafe *alias = unsafe &*ai
        var unsafe *to    = llvm::dyn_cast<llvm::Function>(alias->getAliasee())
        if to == &null || alias->isInterposable() || !_own_convention(to->getCallingConv()) {
            continue
        }

        var calls: llvm::SmallVector<unsafe *llvm::CallBase, 4>
        for u in alias->users() {
            var unsafe *call = llvm::dyn_cast<llvm::CallBase>(u)
            if call != &null && call->getCalledOperand() == alias {
                calls.push_back(call)
            }
        }

        for call in calls {
            call->setCalledOperand(to)
            changed = true
        }
    }

    return changed
}

/// The 8-byte words a value of type `ty` fills, at least: a float counts,
/// though it takes no integer register.
priv fn _words(m: unsafe *llvm::Module, ty: unsafe *llvm::Type) -> u64 {
    return (m->getDataLayout().getTypeAllocSize(ty).getKnownMinValue() + 7) / 8
}

/// The words the parameters of `ty` fill.
priv fn _type_words(m: unsafe *llvm::Module, ty: unsafe *llvm::FunctionType) -> u64 {
    var words: u64 = 0
    for var i: u32 = 0; i < ty->getNumParams(); ++i {
        words += _words(m, ty->getParamType(i))
    }

    return words
}

/// The words the arguments of `call` fill: a variadic function's go in
/// registers too, past the ones its type names.
priv fn _call_words(m: unsafe *llvm::Module, call: unsafe *llvm::CallInst) -> u64 {
    var words: u64 = 0
    for var i: u32 = 0; i < call->arg_size(); ++i {
        words += _words(m, call->getArgOperand(i)->getType())
    }

    return words
}

/// Leaves every preserve_none call of FULL_WORDS or more a register to hold
/// its target, which a tail call through the GOT needs and does not have:
/// it becomes an ordinary call. A call through a function value counts, as
/// the optimizer may find its target later; one of a function in the same
/// image stays a tail call. False when one is `musttail`, which cannot be an
/// ordinary call: with its target marked the backend refuses it.
priv fn _spare_register(m: unsafe *llvm::Module, macho: bool) -> bool {
    var spare = true
    for var fit = m->begin(); fit != m->end(); ++fit {
        for var bi = fit->begin(); bi != fit->end(); ++bi {
            var unsafe *bb = unsafe &*bi
            var i: unsafe *llvm::Instruction = if (bb->empty()) => &null else => unsafe &bb->front()
            while i != &null {
                var unsafe *call = llvm::dyn_cast<llvm::CallInst>(i)
                i = i->getNextNode()
                if call == &null
                    || call->getCallingConv() != (llvm::CallingConv::PreserveNone as u32)
                    || _call_words(m, call) < FULL_WORDS {
                    continue
                }

                var unsafe *to = call->getCalledFunction()
                if to != &null && _same_image(to, macho) {
                    continue
                }

                if call->isMustTailCall() {
                    spare = false
                } else {
                    call->setTailCallKind(llvm::CallInst::TCK_NoTail)
                }
            }
        }
    }

    return spare
}
