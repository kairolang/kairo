/// --- The Kairo Project --------------------- Native/ClangFloat128.hh --- ///
///
///   Gives an x86 target the float types clang leaves out of it.
///
///   __float128, the type f128 is, with no OS:
///
///
///   clang turns the type on per OS, so `x86_64-unknown-none-elf` has none
///   and refuses the word, while the code generator handles fp128 the same
///   on every x86 target and the runtime brings the helpers it calls
///   (CompilerInstance::_builtins_sources). clang has no option for it.
///
///   _Float16 and __bf16 without SSE2: under soft float the code generator
///   computes both in f32 and passes them as 16-bit integers. So it does
///   _Float16 in 32-bit x87 code, but there it passes a __bf16 as a float
///   that the callee reads as 16 bits at -O0, and returns it in st0 where a
///   conversion's caller reads ax. x86-64 code with hard floats returns
///   either in an SSE2 register.
///
///   WHY C++: the switches are protected members, and an action's template
///   base is not something Kairo can write.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#pragma once

#include "clang/Basic/TargetInfo.h"
#include "clang/Frontend/CompilerInstance.h"

namespace kairo {

/// Turns on the types `ti`'s code can have and clang left off; `soft` is the
/// compile's -msoft-float. Before the preprocessor is made:
/// __SIZEOF_FLOAT128__ and __FLT16_MAX__ follow them.
inline void supply_floats(clang::TargetInfo &ti, bool soft) {
    struct Open : clang::TargetInfo {
        static bool clang::TargetInfo::*quad() { return &Open::HasFloat128; }
        static bool clang::TargetInfo::*half() { return &Open::HasFloat16; }
        static bool clang::TargetInfo::*brain() { return &Open::HasBFloat16; }
    };

    if (!ti.getTriple().isX86()) {
        return;
    }

    ti.*Open::quad() = true;
    if (soft || ti.getTriple().isX86_32()) {
        ti.*Open::half() = true;
    }

    if (soft) {
        ti.*Open::brain() = true;
    }
}

/// `Action` run by ExecuteAction, which makes the target itself: the first
/// hook after that, ahead of the preprocessor.
template <class Action>
class Float128Action : public Action {
  protected:
    bool BeginInvocation(clang::CompilerInstance &ci) override {
        supply_floats(ci.getTarget(), ci.getCodeGenOpts().SoftFloat);
        return Action::BeginInvocation(ci);
    }
};

} // namespace kairo
