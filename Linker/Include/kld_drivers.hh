//===-- Linker/Driver/kld_drivers.h - LLD driver decls --------------------===//
//
// Part of the Kairo Project, under the Apache License v2.0 with the
// Kairo Runtime Library Exception.
// SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
// Copyright (c) 2026 Dhruvan Kartik
//
//===----------------------------------------------------------------------===//
//
// Global-scope home for the LLD_HAS_DRIVER expansions. These declare
// ::lld::{coff,elf,mingw,macho,wasm}::link. They MUST sit at global scope so
// the symbols resolve to real LLD, not kairo::...::lld. kld.k can't host them:
// stage0 wraps the file body in namespace kairo, so the macro would declare the
// wrong symbols. Hence this header.
//
// The driver table (LLD_ALL_DRIVERS) is an expression and stays in kld.k.
//
//===----------------------------------------------------------------------===//

#ifndef KAIRO_LINKER_DRIVER_KLD_DRIVERS_H
#define KAIRO_LINKER_DRIVER_KLD_DRIVERS_H

#include "lld/Common/Driver.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/Support/Allocator.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/Error.h"
#include "llvm/Support/Path.h"
#include "llvm/Support/StringSaver.h"
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

LLD_HAS_DRIVER(coff)
LLD_HAS_DRIVER(elf)
LLD_HAS_DRIVER(mingw)
LLD_HAS_DRIVER(macho)
LLD_HAS_DRIVER(wasm)

static const lld::DriverDef kld_drivers[] = LLD_ALL_DRIVERS;

/// The drivers as the ArrayRef lld::lldMain takes (Kairo cannot build one from the array).
inline llvm::ArrayRef<lld::DriverDef> kld_driver_list() { return llvm::ArrayRef<lld::DriverDef>(kld_drivers); }

/// The lld flavor kld should add when the command line names none: argv[0] or a leading
/// -flavor already picks one (nullptr then); else the magic of the first readable input
/// file, else the host's linker.
inline const char *kld_pick_flavor(int argc, const char *const *argv) {
    if (argc > 1 && (!std::strcmp(argv[1], "-flavor") || !std::strcmp(argv[1], "--flavor")))
        return nullptr;
    llvm::StringRef prog = llvm::sys::path::filename(argv[0]);
    prog.consume_back(".exe");
    if (prog == "ld.lld" || prog == "ld64.lld" || prog == "lld-link" || prog == "wasm-ld" || prog == "ld" || prog == "ld64")
        return nullptr;
    for (int i = 1; i < argc; ++i) {
        if (argv[i][0] == '-')
            continue;
        FILE *f = std::fopen(argv[i], "rb");
        if (!f)
            continue;
        unsigned char m[4] = {0, 0, 0, 0};
        size_t n = std::fread(m, 1, 4, f);
        std::fclose(f);
        if (n < 4)
            continue;
        if (m[0] == 0x7f && m[1] == 'E' && m[2] == 'L' && m[3] == 'F')
            return "gnu";
        if (m[0] == 0 && m[1] == 'a' && m[2] == 's' && m[3] == 'm')
            return "wasm";
        if (m[0] == 'M' && m[1] == 'Z')
            return "link";
        if ((m[0] == 0x64 && m[1] == 0x86) || (m[0] == 0x4c && m[1] == 0x01) || (m[0] == 0x64 && m[1] == 0xaa))
            return "link";
        if ((m[0] == 0xcf && m[1] == 0xfa && m[2] == 0xed && m[3] == 0xfe)
            || (m[0] == 0xce && m[1] == 0xfa && m[2] == 0xed && m[3] == 0xfe))
            return "darwin";
    }
#if defined(_WIN32)
    return "link";
#elif defined(__APPLE__)
    return "darwin";
#else
    return "gnu";
#endif
}

/// argv with "-flavor <flavor>" inserted after argv[0]; the storage lives for the process.
inline char **kld_argv_with_flavor(int argc, char **argv, const char *flavor) {
    static std::vector<char *> v;
    v.assign(argv, argv + 1);
    v.push_back(const_cast<char *>("-flavor"));
    v.push_back(const_cast<char *>(flavor));
    v.insert(v.end(), argv + 1, argv + argc);
    v.push_back(nullptr);
    return v.data();
}

/// The linker's words from argv[first] on, with response files read as the lld named argv0
/// reads them; a file it cannot read keeps its word. The quoting is lld's own choice:
///   ld64.lld: GNU's.
///   lld-link: Windows', or what --rsp-quoting= says.
///   ld.lld, wasm-ld: the host's (Windows' on Windows, else GNU's), or what --rsp-quoting says.
///   ld.lld for MinGW: the host's; it refuses a line with --rsp-quoting.
inline std::vector<std::string> kld_words(int argc, const char *const *argv, int first, const char *argv0) {
    if (first >= argc)
        return {};
    llvm::SmallVector<const char *, 256> v(argv + first, argv + argc);
#if defined(_WIN32)
    bool windows = std::strcmp(argv0, "ld64.lld") != 0;
#else
    bool windows = !std::strcmp(argv0, "lld-link");
#endif
    for (size_t i = 0; i < v.size() && std::strcmp(argv0, "ld64.lld"); ++i) {
        llvm::StringRef s = v[i];
        if (!s.consume_front("-"))
            continue;
        s.consume_front("-");
        if (s.consume_front("rsp-quoting="))
            windows = s == "windows";
        else if (s == "rsp-quoting" && i + 1 < v.size() && std::strcmp(argv0, "lld-link"))
            windows = llvm::StringRef(v[i + 1]) == "windows";
    }
    llvm::BumpPtrAllocator alloc;
    llvm::cl::ExpansionContext files(
        alloc, windows ? llvm::cl::TokenizeWindowsCommandLine : llvm::cl::TokenizeGNUCommandLine);
    // lld reports the file when it meets the word
    llvm::consumeError(files.expandResponseFiles(v));
    return std::vector<std::string>(v.begin(), v.end());
}

#endif // KAIRO_LINKER_DRIVER_KLD_DRIVERS_H