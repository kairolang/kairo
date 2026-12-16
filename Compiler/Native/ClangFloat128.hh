/// --- The Kairo Project --------------------- Native/ClangFloat128.hh --- ///
///
///   Gives an x86 target with no OS its __float128, the type f128 is.
///
///   clang turns the type on per OS, so `x86_64-unknown-none-elf` has none
///   and refuses the word, while the code generator handles fp128 the same
///   on every x86 target and the runtime brings the helpers it calls
///   (CompilerInstance::_builtins_sources). clang has no option for it.
///
///   WHY C++: the switch is a protected member, and an action's template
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

/// Turns __float128 on in `ti` where the architecture has it and clang left
/// it off. Before the preprocessor is made: __SIZEOF_FLOAT128__ follows it.
inline void supply_float128(clang::TargetInfo &ti) {
    struct Open : clang::TargetInfo {
        static bool clang::TargetInfo::*flag() { return &Open::HasFloat128; }
    };

    if (ti.getTriple().isX86()) {
        ti.*Open::flag() = true;
    }
}

/// `Action` run by ExecuteAction, which makes the target itself: the first
/// hook after that, ahead of the preprocessor.
template <class Action>
class Float128Action : public Action {
  protected:
    bool BeginInvocation(clang::CompilerInstance &ci) override {
        supply_float128(ci.getTarget());
        return Action::BeginInvocation(ci);
    }
};

} // namespace kairo
