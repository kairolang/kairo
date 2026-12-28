/* --- The Kairo Project ---------------- Compiler/Optimize/PassBridge.hh --- */
/*
 *   Puts a Kairo-written LLVM pass into the optimisation pipeline of a
 *   clang codegen run. clang takes extra passes as PassBuilder callbacks
 *   (CodeGenOptions::PassBuilderCallbacks), and a pass as a type the pass
 *   manager wraps in a template model; neither a std::function with a
 *   reference parameter nor a CRTP base can be spelled in Kairo, so this
 *   header holds that glue and the passes themselves stay in Kairo.
 *
 *   A pass reaches this header as its registry entry's run function
 *   (Optimize/PassRegistry.k): a plain function that builds a fresh pass,
 *   runs it, and says whether the IR changed. At a module point it gets
 *   the module and a null function; at a function point, the function's
 *   module and the function. Every call also gets the context pointer the
 *   registration was given, unchanged: what the registering code knows
 *   about the unit (Optimize/DebugContext.k), or null. It must outlive the
 *   clang action whose pipeline runs the pass. Which passes run, and at
 *   which -O, is decided in Kairo before kairo_register_pass is called:
 *   this header registers what it is given.
 *
 *   kairo_init_order is a module edit a Kairo pass calls: LLVM rewrites
 *   llvm.global_ctors through a function_ref callback, which Kairo cannot
 *   spell. On Mach-O it also moves every constructor into a table that one
 *   runner walks in priority order (kairo_macho_init_table).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 */
#pragma once

#include <clang/Basic/CodeGenOptions.h>
#include <llvm/ADT/DenseMap.h>
#include <llvm/IR/Constants.h>
#include <llvm/IR/Function.h>
#include <llvm/IR/GlobalVariable.h>
#include <llvm/IR/IRBuilder.h>
#include <llvm/IR/Instructions.h>
#include <llvm/IR/Module.h>
#include <llvm/IR/PassManager.h>
#include <llvm/Passes/OptimizationLevel.h>
#include <llvm/Passes/PassBuilder.h>
#include <llvm/Support/CommandLine.h>
#include <llvm/Transforms/Utils/ModuleUtils.h>

#include <cstdint>
#include <utility>

/// The global `F` builds: the last one it stores to or passes as a call's
/// first argument (a constructor's `this`, an sret slot, a memcpy's
/// destination). clang's per-variable initializer evaluates the
/// initializer first and builds the variable last; what may follow is
/// the destructor's registration, whose first argument is a function.
/// Constants (string literals) are never built.
inline llvm::GlobalVariable *kairo_built_global(llvm::Function &F) {
    llvm::GlobalVariable *last = nullptr;
    auto note = [&](llvm::Value *V) {
        auto *G = llvm::dyn_cast<llvm::GlobalVariable>(V->stripInBoundsOffsets());
        if (G && !G->isConstant())
            last = G;
    };
    for (auto &BB : F)
        for (auto &I : BB) {
            if (auto *St = llvm::dyn_cast<llvm::StoreInst>(&I))
                note(St->getPointerOperand());
            else if (auto *CB = llvm::dyn_cast<llvm::CallBase>(&I); CB && CB->arg_size() > 0)
                note(CB->getArgOperand(0));
        }
    return last;
}

/// Mach-O runs `__mod_init_func` entries in link order and keeps no priority
/// across objects, so a priority is lost at the first object boundary. On
/// Mach-O `M`'s llvm.global_ctors entries become rows {priority, function}
/// of one table section, and one function, `__kairo_run_inits`, takes the
/// place of all of them. Every object of the link has the runner (hidden,
/// linkonce_odr, so the linker keeps one) and a guard it shares: the first
/// object's initializer to run does the whole job, the others return. The
/// runner reads every object's rows as one array (the linker concatenates
/// the section in link order, and lld defines the section's bounds as
/// `section$start$` / `section$end$`), and calls the rows lowest priority
/// first, rows of one priority in link order, then the order clang wrote
/// them in. True when `M` changed.
inline bool kairo_macho_init_table(llvm::Module *M) {
    auto *L = M->getNamedGlobal("llvm.global_ctors");
    if (!L || !L->hasInitializer())
        return false;
    auto *Arr = llvm::dyn_cast<llvm::ConstantArray>(L->getInitializer());
    if (!Arr)
        return false;

    llvm::LLVMContext &C = M->getContext();
    auto *I8 = llvm::Type::getInt8Ty(C);
    auto *I32 = llvm::Type::getInt32Ty(C);
    auto *I64 = llvm::Type::getInt64Ty(C);
    auto *Ptr = llvm::PointerType::getUnqual(C);
    auto *Row = llvm::StructType::get(C, {I32, Ptr});

    llvm::SmallVector<llvm::Constant *, 8> rows;
    for (auto &Op : Arr->operands()) {
        auto *S = llvm::dyn_cast<llvm::ConstantStruct>(Op.get());
        if (S && !S->getOperand(1)->isNullValue())
            rows.push_back(llvm::ConstantStruct::get(Row, {S->getOperand(0), S->getOperand(1)}));
    }

    L->eraseFromParent();
    if (rows.empty())
        return true;

    auto *Table = new llvm::GlobalVariable(
        *M, llvm::ArrayType::get(Row, rows.size()), false, llvm::GlobalValue::InternalLinkage,
        llvm::ConstantArray::get(llvm::ArrayType::get(Row, rows.size()), rows), "__kairo_init_table");
    Table->setSection("__DATA,__kairo_init,regular,no_dead_strip");
    Table->setAlignment(llvm::Align(8));
    llvm::appendToUsed(*M, {Table});

    auto hidden = [](llvm::GlobalValue *G) {
        G->setVisibility(llvm::GlobalValue::HiddenVisibility);
        return G;
    };
    auto *Done = new llvm::GlobalVariable(*M, I8, false, llvm::GlobalValue::LinkOnceODRLinkage,
                                          llvm::ConstantInt::get(I8, 0), "__kairo_inits_done");
    hidden(Done);
    auto *Beg = new llvm::GlobalVariable(*M, Row, false, llvm::GlobalValue::ExternalLinkage, nullptr,
                                         "\01section$start$__DATA$__kairo_init");
    auto *End = new llvm::GlobalVariable(*M, Row, false, llvm::GlobalValue::ExternalLinkage, nullptr,
                                         "\01section$end$__DATA$__kairo_init");

    auto *VoidFn = llvm::FunctionType::get(llvm::Type::getVoidTy(C), false);
    auto *Run = llvm::Function::Create(VoidFn, llvm::GlobalValue::LinkOnceODRLinkage, "__kairo_run_inits", M);
    hidden(Run);

    // cur: the last priority run (-1: none yet); best: the lowest priority above it.
    auto *Entry = llvm::BasicBlock::Create(C, "entry", Run);
    auto *Go = llvm::BasicBlock::Create(C, "go", Run);
    auto *Pick = llvm::BasicBlock::Create(C, "pick", Run);
    auto *PickStep = llvm::BasicBlock::Create(C, "pick.step", Run);
    auto *PickTest = llvm::BasicBlock::Create(C, "pick.test", Run);
    auto *PickTake = llvm::BasicBlock::Create(C, "pick.take", Run);
    auto *PickNext = llvm::BasicBlock::Create(C, "pick.next", Run);
    auto *Fire = llvm::BasicBlock::Create(C, "fire", Run);
    auto *FireStep = llvm::BasicBlock::Create(C, "fire.step", Run);
    auto *FireTest = llvm::BasicBlock::Create(C, "fire.test", Run);
    auto *FireCall = llvm::BasicBlock::Create(C, "fire.call", Run);
    auto *FireNext = llvm::BasicBlock::Create(C, "fire.next", Run);
    auto *Next = llvm::BasicBlock::Create(C, "next", Run);
    auto *Exit = llvm::BasicBlock::Create(C, "exit", Run);

    const std::int64_t None = std::int64_t(1) << 32;
    llvm::IRBuilder<> B(Entry);
    auto *Cur = B.CreateAlloca(I64, nullptr, "cur");
    auto *Best = B.CreateAlloca(I64, nullptr, "best");
    auto *At = B.CreateAlloca(Ptr, nullptr, "at");
    B.CreateCondBr(B.CreateICmpNE(B.CreateLoad(I8, Done), llvm::ConstantInt::get(I8, 0)), Exit, Go);

    B.SetInsertPoint(Go);
    B.CreateStore(llvm::ConstantInt::get(I8, 1), Done);
    B.CreateStore(llvm::ConstantInt::getSigned(I64, -1), Cur);
    B.CreateBr(Pick);

    // Pick: the lowest priority above cur among every row.
    B.SetInsertPoint(Pick);
    B.CreateStore(llvm::ConstantInt::getSigned(I64, None), Best);
    B.CreateStore(Beg, At);
    B.CreateBr(PickStep);

    B.SetInsertPoint(PickStep);
    auto *P = B.CreateLoad(Ptr, At);
    B.CreateCondBr(B.CreateICmpEQ(P, End), Fire, PickTest);

    B.SetInsertPoint(PickTest);
    auto *Prio = B.CreateZExt(B.CreateLoad(I32, B.CreateStructGEP(Row, P, 0)), I64);
    B.CreateCondBr(B.CreateAnd(B.CreateICmpSGT(Prio, B.CreateLoad(I64, Cur)),
                               B.CreateICmpSLT(Prio, B.CreateLoad(I64, Best))),
                   PickTake, PickNext);

    B.SetInsertPoint(PickTake);
    B.CreateStore(Prio, Best);
    B.CreateBr(PickNext);

    B.SetInsertPoint(PickNext);
    B.CreateStore(B.CreateConstGEP1_32(Row, P, 1), At);
    B.CreateBr(PickStep);

    // Fire: every row at that priority, in table order.
    B.SetInsertPoint(Fire);
    B.CreateCondBr(B.CreateICmpEQ(B.CreateLoad(I64, Best), llvm::ConstantInt::getSigned(I64, None)), Exit,
                   FireStep);

    B.SetInsertPoint(FireStep);
    B.CreateStore(Beg, At);
    B.CreateBr(FireTest);

    B.SetInsertPoint(FireTest);
    auto *Q = B.CreateLoad(Ptr, At);
    B.CreateCondBr(B.CreateICmpEQ(Q, End), Next, FireCall);

    B.SetInsertPoint(FireCall);
    auto *QPrio = B.CreateZExt(B.CreateLoad(I32, B.CreateStructGEP(Row, Q, 0)), I64);
    auto *Hit = B.CreateICmpEQ(QPrio, B.CreateLoad(I64, Best));
    auto *Call = llvm::BasicBlock::Create(C, "fire.hit", Run);
    B.CreateCondBr(Hit, Call, FireNext);

    B.SetInsertPoint(Call);
    B.CreateCall(VoidFn, B.CreateLoad(Ptr, B.CreateStructGEP(Row, Q, 1)));
    B.CreateBr(FireNext);

    B.SetInsertPoint(FireNext);
    B.CreateStore(B.CreateConstGEP1_32(Row, Q, 1), At);
    B.CreateBr(FireTest);

    B.SetInsertPoint(Next);
    B.CreateStore(B.CreateLoad(I64, Best), Cur);
    B.CreateBr(Pick);

    B.SetInsertPoint(Exit);
    B.CreateRetVoid();

    llvm::appendToGlobalCtors(*M, Run, 65535);
    return true;
}

/// The init order of one TU's module `M`, after clang wrote it.
///
/// A global tagged `annotate("<tag>N")` (AttrFacts::init_priority_attr,
/// `@init_priority(N)`) gets its initializer out of the TU's default
/// constructor and into an llvm.global_ctors entry of its own at N, so
/// every target's priority mechanism orders it. Then, when
/// `library_priority` is not 0 (a toolchain library's TU), every entry
/// still at the default 65535 moves to it. True when the module changed.
inline bool kairo_init_order(llvm::Module *M, std::uint32_t library_priority, llvm::StringRef tag) {
    llvm::SmallDenseMap<llvm::GlobalVariable *, unsigned, 4> want;
    if (auto *A = M->getNamedGlobal("llvm.global.annotations"); A && A->hasInitializer()) {
        if (auto *Arr = llvm::dyn_cast<llvm::ConstantArray>(A->getInitializer())) {
            for (auto &Op : Arr->operands()) {
                auto *S = llvm::dyn_cast<llvm::ConstantStruct>(Op.get());
                if (!S || S->getNumOperands() < 2)
                    continue;
                auto *G = llvm::dyn_cast<llvm::GlobalVariable>(S->getOperand(0)->stripPointerCasts());
                auto *Str = llvm::dyn_cast<llvm::GlobalVariable>(S->getOperand(1)->stripPointerCasts());
                if (!G || !Str || !Str->hasInitializer())
                    continue;
                auto *CDA = llvm::dyn_cast<llvm::ConstantDataSequential>(Str->getInitializer());
                if (!CDA || !CDA->isCString())
                    continue;
                llvm::StringRef text = CDA->getAsCString();
                unsigned n = 0;
                if (text.consume_front(tag) && !text.getAsInteger(10, n))
                    want[G] = n;
            }
        }
    }

    bool changed = false;
    if (!want.empty()) {
        // Taken out of every default constructor first, appended after:
        // appending rewrites llvm.global_ctors under the walk.
        llvm::SmallVector<llvm::Function *, 4> ctors;
        if (auto *L = M->getNamedGlobal("llvm.global_ctors"); L && L->hasInitializer())
            if (auto *Arr = llvm::dyn_cast<llvm::ConstantArray>(L->getInitializer()))
                for (auto &Op : Arr->operands()) {
                    auto *S = llvm::dyn_cast<llvm::ConstantStruct>(Op.get());
                    if (!S)
                        continue;
                    auto *P = llvm::dyn_cast<llvm::ConstantInt>(S->getOperand(0));
                    auto *C = llvm::dyn_cast<llvm::Function>(S->getOperand(1)->stripPointerCasts());
                    if (P && C && P->getZExtValue() == 65535 && !C->isDeclaration())
                        ctors.push_back(C);
                }

        llvm::SmallVector<std::pair<unsigned, llvm::Function *>, 4> moved;
        for (auto *C : ctors)
            for (auto &BB : *C)
                for (auto &I : llvm::make_early_inc_range(BB)) {
                    auto *Call = llvm::dyn_cast<llvm::CallInst>(&I);
                    auto *F = Call ? Call->getCalledFunction() : nullptr;
                    if (!F || F->isDeclaration() || !Call->use_empty())
                        continue;
                    auto it = want.find(kairo_built_global(*F));
                    if (it == want.end())
                        continue;
                    moved.push_back({it->second, F});
                    Call->eraseFromParent();
                }

        // Source order among equal N: appended in the order clang called them.
        for (auto &[n, F] : moved)
            llvm::appendToGlobalCtors(*M, F, static_cast<int>(n));
        changed = !moved.empty();
    }

    if (library_priority != 0)
        llvm::transformGlobalCtors(*M, [&](llvm::Constant *C) -> llvm::Constant * {
            auto *S = llvm::cast<llvm::ConstantStruct>(C);
            auto *P = llvm::cast<llvm::ConstantInt>(S->getOperand(0));
            if (P->getZExtValue() != 65535)
                return C;
            llvm::SmallVector<llvm::Constant *, 3> ops;
            ops.push_back(llvm::ConstantInt::get(P->getType(), library_priority));
            for (unsigned i = 1; i < S->getNumOperands(); ++i)
                ops.push_back(S->getOperand(i));
            changed = true;
            return llvm::ConstantStruct::get(S->getType(), ops);
        });

    if (M->getTargetTriple().isOSBinFormatMachO())
        changed |= kairo_macho_init_table(M);
    return changed;
}

/// Turns on the option LLVM's arm64 backend follows `nonlazybind` under on
/// Mach-O. As its default, so a later parse of -mllvm words keeps it; a word
/// of the user's that names it was parsed before any pass ran, and stands.
/// Once: codegen threads call this side by side, and each reads the option
/// only after its own call returned.
inline void kairo_macho_got_calls() {
    static const bool Set = [] {
        auto &All = llvm::cl::getRegisteredOptions();
        auto It = All.find("aarch64-macho-enable-nonlazybind");
        if (It == All.end() || It->second->getNumOccurrences() != 0)
            return false;
        static_cast<llvm::cl::opt<bool> *>(It->second)->setInitialValue(true);
        return true;
    }();
    (void)Set;
}

/// A registry entry's run function (KairoPassInfo::run).
using KairoPassRunFn = bool (*)(llvm::Module *, llvm::Function *, void *);

struct KairoModulePass : llvm::PassInfoMixin<KairoModulePass> {
    KairoPassRunFn Run;
    void *Ctx;

    KairoModulePass(KairoPassRunFn R, void *C) : Run(R), Ctx(C) {}

    llvm::PreservedAnalyses run(llvm::Module &M, llvm::ModuleAnalysisManager &) {
        return Run(&M, nullptr, Ctx) ? llvm::PreservedAnalyses::none() : llvm::PreservedAnalyses::all();
    }
};

struct KairoFunctionPass : llvm::PassInfoMixin<KairoFunctionPass> {
    KairoPassRunFn Run;
    void *Ctx;

    KairoFunctionPass(KairoPassRunFn R, void *C) : Run(R), Ctx(C) {}

    llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &) {
        return Run(F.getParent(), &F, Ctx) ? llvm::PreservedAnalyses::none() : llvm::PreservedAnalyses::all();
    }
};

/// Registers `run` at `point`, a PassPoint value (Optimize/PassRegistry.k):
/// 0 pipeline start, 1 peephole, 2 scalar optimizer late, 3 vectorizer
/// start, 4 optimizer last. Each is the PassBuilder extension point of the
/// same name, the same in LLVM 22 and 23; a vectorizer-start pass also runs
/// at the end of ThinLTO pre-link, which has no such point. `ctx` reaches
/// every run as is.
inline void kairo_register_pass(clang::CodeGenOptions &Opts, std::uint8_t point, KairoPassRunFn run,
                                void *ctx) {
    Opts.PassBuilderCallbacks.push_back([point, run, ctx](llvm::PassBuilder &PB) {
        switch (point) {
        case 0:
            PB.registerPipelineStartEPCallback(
                [run, ctx](llvm::ModulePassManager &MPM, llvm::OptimizationLevel) {
                    MPM.addPass(KairoModulePass(run, ctx));
                });
            return;
        case 1:
            PB.registerPeepholeEPCallback(
                [run, ctx](llvm::FunctionPassManager &FPM, llvm::OptimizationLevel) {
                    FPM.addPass(KairoFunctionPass(run, ctx));
                });
            return;
        case 2:
            PB.registerScalarOptimizerLateEPCallback(
                [run, ctx](llvm::FunctionPassManager &FPM, llvm::OptimizationLevel) {
                    FPM.addPass(KairoFunctionPass(run, ctx));
                });
            return;
        case 3:
            PB.registerVectorizerStartEPCallback(
                [run, ctx](llvm::FunctionPassManager &FPM, llvm::OptimizationLevel) {
                    FPM.addPass(KairoFunctionPass(run, ctx));
                });
            // ThinLTO pre-link stops before the vectorizer passes and lld's
            // post-link pipeline has no Kairo passes, so there the pass runs
            // at the end of pre-link instead: optimizer-early, still ahead of
            // the optimizer-last passes as it is without LTO. The post-link
            // unroller and vectorizers run after it. The -O0 pipeline calls
            // the vectorizer-start point itself, so it is left out.
            PB.registerOptimizerEarlyEPCallback(
                [run, ctx](llvm::ModulePassManager &MPM, llvm::OptimizationLevel Level,
                           llvm::ThinOrFullLTOPhase Phase) {
                    if (Phase == llvm::ThinOrFullLTOPhase::ThinLTOPreLink &&
                        Level != llvm::OptimizationLevel::O0)
                        MPM.addPass(llvm::createModuleToFunctionPassAdaptor(KairoFunctionPass(run, ctx)));
                });
            return;
        case 4:
            PB.registerOptimizerLastEPCallback(
                [run, ctx](llvm::ModulePassManager &MPM, llvm::OptimizationLevel, llvm::ThinOrFullLTOPhase) {
                    MPM.addPass(KairoModulePass(run, ctx));
                });
            return;
        default:
            return;
        }
    });
}
