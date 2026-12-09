/// --- The Kairo Project ------------------------- Native/Subtarget.hh --- ///
///
///   The target-description queries Kairo cannot spell itself: the backend
///   feature words of a RISC-V ISA or profile string (LLVM answers through
///   an llvm::Expected, which has no Kairo form) and of an AArch64
///   architecture (through a template member).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#ifndef __KAIRO_NATIVE_SUBTARGET_HH__
#define __KAIRO_NATIVE_SUBTARGET_HH__

#include <llvm/Support/Error.h>
#include <llvm/TargetParser/AArch64TargetParser.h>
#include <llvm/TargetParser/RISCVISAInfo.h>

#include <string>
#include <vector>

namespace kairo::subtarget {

/// The `+ext` words of the RISC-V ISA or profile string `arch`
/// (`rv64gc`, `rva23u64`), comma separated; "" when LLVM rejects it.
/// Experimental extensions are refused, so an experimental profile is "".
inline ::std::string riscv_arch_features(const char *arch) {
    auto info = llvm::RISCVISAInfo::parseArchString(arch, false);
    if (!info) {
        llvm::consumeError(info.takeError());
        return "";
    }

    ::std::string out;
    for (const ::std::string &f : (*info)->toFeatures(false, true)) {
        if (!out.empty())
            out += ',';
        out += f;
    }

    return out;
}

/// The feature words clang's `-march=<arch>` gives the AArch64 backend
/// (`armv8.2-a`: the architecture feature and its default extensions),
/// comma separated; "" for a name LLVM does not know.
inline ::std::string aarch64_arch_features(const char *arch) {
    const llvm::AArch64::ArchInfo *ai = llvm::AArch64::parseArch(arch);
    if (!ai)
        return "";

    llvm::AArch64::ExtensionSet es;
    es.addArchDefaults(*ai);
    ::std::vector<::std::string> fs;
    es.toLLVMFeatureList(fs);
    ::std::string out;
    for (const ::std::string &f : fs) {
        if (!out.empty())
            out += ',';
        out += f;
    }

    return out;
}

} // namespace kairo::subtarget

#endif // __KAIRO_NATIVE_SUBTARGET_HH__
