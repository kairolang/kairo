/// --- The Kairo Project --------------------- Command/FlagTranslator.k --- ///
///
///   Translates flags between kairo, clang cc1 and the clang driver.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
///
///   No other file spells a clang flag for a kairo option, so the
///   mapping has one home. The forms:
///
///     cc1     what kairo's own TUs (the hand-built invocation in
///             ClangBackend::_cc1_common) and the ffi header sets compile with.
///     Driver  the same decisions as clang DRIVER words, for C/C++ inputs
///             handed to clang's driver, and for the target probe.
///     reverse from_driver: a clang driver command line as kairo CLI words,
///             which then go through the ordinary kairo parser. kcc is
///             kairo fed a clang command line; it has no parser of its own.
///
///   Shape. Each concern is one function that decides ONCE what the user
///   asked for and writes it in the requested spelling, the two spellings
///   side by side. Order is part of the contract: cc1 takes the last of a
///   repeated option, so the broad switch comes before the specific one
///   (-ffast-math before --fp-contract) and --mllvm words come last. The cc1
///   output must stay byte-identical; a golden
///   --print-clang-args corpus guards that.
///
///   What is NOT spelled here: the header-search roots model (it is a
///   property of the sysroot, not of a flag; ClangBackend::_cc1_common owns
///   it) and the per-TU plumbing (-emit-obj, the placeholder input).
///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/Options/Options.h"
ffi "c++" import "llvm/Option/Arg.h"
ffi "c++" import "llvm/Option/ArgList.h"
ffi "c++" import "llvm/Option/Option.h"
ffi "c++" import "llvm/Option/OptTable.h"
ffi "c++" import "llvm/TargetParser/Host.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/TargetParser/X86TargetParser.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "vector"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"

import Config::CodeGen::CodeGenOptions
import Config::Diagnostic::DiagnosticOptions
import Config::Invocation::CompilerInvocation
import Config::Target::{
    ObjectFormat,
    TargetOptions,
}
import Diagnostic::ClangDiagLookup::{
    clang_diag_group,
    clang_diag_number,
}
import Native::ClangDiag::clang_group_options
import Support::Ascii::split
import std::c_char

/// Which clang command line a word is for.
pub enum ClangSpelling derives u8 {
    CC1,    ///< clang -cc1: the frontend's own option names
    Driver, ///< clang / clang++: the user-facing names
}

/// # small helpers

priv fn _fx_push(@inout o: [string], const a: string) {
    o.push(a.copy())
}

priv fn _fx_push2(@inout o: [string], const a: string, const b: string) {
    o.push(a.copy())
    o.push(b.copy())
}

/// A cc1-only word reaching cc1 through the driver: `-Xclang <w>`.
priv fn _fx_xclang(@inout o: [string], const w: string) {
    o.push("-Xclang")
    o.push(w.copy())
}

/// false for a CPU LLVM takes as -target-cpu but refuses as -tune-cpu:
/// X86TargetParser's NoTuneList (x86-64-v2..v4), a feature level with no
/// scheduling model. Every other CPU name, x86 or not, is a tune CPU too.
priv fn _fx_is_tune_cpu(const cpu: string) -> bool {
    var s = kairo::sref(cpu)
    return llvm::X86::parseArchX86(s) == llvm::X86::CK_None
        || llvm::X86::parseTuneCPU(s) != llvm::X86::CK_None
}

/// extracts the numeric part of a diagnostic code: "S025W" -> 25,
/// "C889" -> 889, 0 when there is no digit.
priv fn _fx_code_number(const code: string) -> u32 {
    var n           = code.size()
    var i:    usize = 0
    var val:  u32   = 0
    var seen: bool  = false
    while i < n {
        var c = code.data()[i]
        if c >= ('0' as u8) && c <= ('9' as u8) {
            seen = true
            val  = val * 10 + ((c - ('0' as u8)) as u32)
        } else if seen {
            break // digit run ended; ignore any trailing severity letter
        }

        i += 1
    }

    return val
}

/// True for a clang-sourced C-code (C followed by a digit: C889, C889W);
/// CL... (Lowering) and the native categories have no clang warning group.
priv fn _fx_is_clang_code(const code: string) -> bool {
    var n        = code.size()
    var i: usize = 0
    while i < n && (code.data()[i] == (' ' as u8) || code.data()[i] == ('\t' as u8)) {
        i += 1
    }

    if i >= n {
        return false
    }

    if !(code.data()[i] == ('C' as u8) || code.data()[i] == ('c' as u8)) {
        return false
    }

    i += 1
    if i >= n {
        return false
    }

    return code.data()[i] >= ('0' as u8) && code.data()[i] <= ('9' as u8)
}

/// a clang driver word that picks the relocation model.
priv fn _fx_is_pic_word(const w: string) -> bool {
    return w == "-fPIE"
        || w == "-fpie"
        || w == "-fPIC"
        || w == "-fpic"
        || w == "-fno-PIE"
        || w == "-fno-pie"
        || w == "-fno-PIC"
        || w == "-fno-pic"
}

/// The standards kairo's --cxx-std / --c-std accept (FlagRegistry's
/// _cxx_std_choices / _c_std_choices); anything else stays a clang word.
priv fn _fx_known_cxx_std(const v: string) -> bool {
    return v == "c++20"
        || v == "c++23"
        || v == "c++26"
        || v == "gnu++20"
        || v == "gnu++23"
        || v == "gnu++26"
}

priv fn _fx_known_c_std(const v: string) -> bool {
    return v == "c89"
        || v == "c99"
        || v == "c11"
        || v == "c17"
        || v == "c23"
        || v == "gnu89"
        || v == "gnu99"
        || v == "gnu11"
        || v == "gnu17"
        || v == "gnu23"
}

/// # reverse table

/// How a clang driver option becomes kairo words.
pub enum RevShape derives u8 {
    Flag,     ///< no value: kairo words verbatim
    Value,    ///< one value: kairo prefix + value (prefix ending in '=' joins)
    ValueSep, ///< one value: kairo flag, then the value as its own word
    Commas,   ///< -Wl,a,b: one kairo word per comma piece; /link a b: one per word
    LdPair,   ///< a linker option and its value (-framework X): both to the link, as two words
}

pub class RevRow {
    pub var clang: string ///< the option's prefixed name as clang's OptTable reports it
    pub var kairo: string ///< the kairo spelling (a prefix for valued rows)
    pub var shape: RevShape = RevShape::Flag
}

priv fn _fx_row(@inout rows:   [RevRow],
                const clang:   string,
                const kairo_v: string,
                shape:         RevShape) {
    var r = RevRow()
    r.clang = clang.copy()
    r.kairo = kairo_v.copy()
    r.shape = shape
    rows.push(r)
}

/// every clang driver option kairo has a flag for.
///
/// The left column is clang's prefixed option name (what
/// Option::getPrefixedName returns: `-O`, `--target=`, `-I`), so
/// joined and separate spellings (-Ifoo, -I foo) are one row. A
/// clang option with no row is not lost: from_driver returns it as
/// clang-only, and it reaches the C/C++ compiles verbatim.
///
///          Same decisions as the forward functions below, in the other
///          direction. A kairo flag that gains a clang spelling gets its row
///          here and its forward spelling in the matching function, in the
///          same commit.
priv fn _fx_reverse_rows() -> [RevRow] {
    var r: [RevRow]
    /// ### action / output
    _fx_row(&r, "-c", "-c", RevShape::Flag)
    _fx_row(&r, "-S", "-S", RevShape::Flag)
    _fx_row(&r, "-E", "--preprocess", RevShape::Flag) // kairo -E is --error
    _fx_row(&r, "-fsyntax-only", "--syntax-only", RevShape::Flag)
    _fx_row(&r, "-o", "-o", RevShape::ValueSep)
    _fx_row(&r, "-x", "-x", RevShape::ValueSep)
    _fx_row(&r, "-v", "-v", RevShape::Flag)
    _fx_row(&r, "-save-temps", "--save-temps", RevShape::Flag)
    /// ### target
    _fx_row(&r, "--target=", "--target=", RevShape::Value)
    _fx_row(&r, "-target", "--target=", RevShape::Value)
    _fx_row(&r, "-m32", "--m32", RevShape::Flag)
    _fx_row(&r, "-m64", "--m64", RevShape::Flag)
    _fx_row(&r, "-march=", "--march=", RevShape::Value)
    _fx_row(&r, "-mcpu=", "--mcpu=", RevShape::Value)
    _fx_row(&r, "-mtune=", "--mtune=", RevShape::Value)
    _fx_row(&r, "-mabi=", "--mabi=", RevShape::Value)
    _fx_row(&r, "--sysroot=", "--sysroot=", RevShape::Value)
    _fx_row(&r, "--sysroot", "--sysroot=", RevShape::Value)
    _fx_row(&r, "-resource-dir", "--resource-dir=", RevShape::Value)
    _fx_row(&r, "-resource-dir=", "--resource-dir=", RevShape::Value)
    /// ### optimization / debug
    _fx_row(&r, "-O", "-O", RevShape::Value)
    _fx_row(&r, "-O0", "-O0", RevShape::Flag)
    _fx_row(&r, "-O4", "-O3", RevShape::Flag) // clang: -O4 is -O3
    _fx_row(&r, "-g", "-g", RevShape::Flag)
    _fx_row(&r, "-g0", "--g0", RevShape::Flag)
    _fx_row(&r, "-gdwarf-2", "-g --dwarf-version=2", RevShape::Flag)
    _fx_row(&r, "-gdwarf-3", "-g --dwarf-version=3", RevShape::Flag)
    _fx_row(&r, "-gdwarf-4", "-g --dwarf-version=4", RevShape::Flag)
    _fx_row(&r, "-gdwarf-5", "-g --dwarf-version=5", RevShape::Flag)
    _fx_row(&r, "-fdebug-macro", "--debug-macros", RevShape::Flag)
    _fx_row(&r, "-gembed-source", "--embed-source", RevShape::Flag)
    /// ### language
    _fx_row(&r, "-std=", "-std=", RevShape::Value) // split into c/cxx below
    _fx_row(&r, "-I", "-I", RevShape::ValueSep) // kairo -I is clang's too, AND a .k search dir
    _fx_row(&r, "-D", "--cxx-define=", RevShape::Value) // kairo -D is a Kairo macro
    _fx_row(&r, "-U", "--cxx-undefine=", RevShape::Value)
    _fx_row(&r, "-fexceptions", "-fexceptions", RevShape::Flag)
    _fx_row(&r, "-fno-exceptions", "-fno-exceptions", RevShape::Flag)
    _fx_row(&r, "-frtti", "-frtti", RevShape::Flag)
    _fx_row(&r, "-fno-rtti", "-fno-rtti", RevShape::Flag)
    /// ### codegen toggles
    _fx_row(&r, "-fno-inline", "-fno-inline", RevShape::Flag)
    _fx_row(&r, "-funroll-loops", "-funroll-loops", RevShape::Flag)
    _fx_row(&r, "-fno-unroll-loops", "-fno-unroll-loops", RevShape::Flag)
    _fx_row(&r, "-ffunction-sections", "-ffunction-sections", RevShape::Flag)
    _fx_row(
        &r,
        "-fno-function-sections",
        "-fno-function-sections",
        RevShape::Flag,
    )

    _fx_row(&r, "-fdata-sections", "-fdata-sections", RevShape::Flag)
    _fx_row(&r, "-fno-data-sections", "-fno-data-sections", RevShape::Flag)
    _fx_row(&r, "-fomit-frame-pointer", "-fomit-frame-pointer", RevShape::Flag)
    _fx_row(
        &r,
        "-fno-omit-frame-pointer",
        "-fno-omit-frame-pointer",
        RevShape::Flag,
    )

    _fx_row(&r, "-ffast-math", "-ffast-math", RevShape::Flag)
    _fx_row(&r, "-fno-fast-math", "-fno-fast-math", RevShape::Flag)
    _fx_row(&r, "-fvectorize", "-fvectorize", RevShape::Flag)
    _fx_row(&r, "-fno-vectorize", "-fno-vectorize", RevShape::Flag)
    _fx_row(&r, "-fsplit-stack", "-fsplit-stack", RevShape::Flag)
    _fx_row(&r, "-fstack-protector", "-fstack-protector", RevShape::Flag)
    _fx_row(&r, "-fno-stack-protector", "-fno-stack-protector", RevShape::Flag)
    _fx_row(
        &r,
        "-fstack-protector-strong",
        "--stack-protector=strong",
        RevShape::Flag,
    )

    _fx_row(
        &r,
        "-fstack-protector-all",
        "--stack-protector=all",
        RevShape::Flag,
    )

    _fx_row(&r, "-fstack-clash-protection", "--stack-clash", RevShape::Flag)
    _fx_row(&r, "-fcf-protection=", "--cf-protection=", RevShape::Value)
    _fx_row(&r, "-fcf-protection", "--cf-protection=full", RevShape::Flag)
    _fx_row(
        &r,
        "-fzero-call-used-regs=",
        "--zero-call-used-regs=",
        RevShape::Value,
    )

    _fx_row(
        &r,
        "-ftrivial-auto-var-init=",
        "--trivial-auto-var-init=",
        RevShape::Value,
    )

    _fx_row(
        &r,
        "-fdelete-null-pointer-checks",
        "-fdelete-null-pointer-checks",
        RevShape::Flag,
    )

    _fx_row(
        &r,
        "-fno-delete-null-pointer-checks",
        "-fno-delete-null-pointer-checks",
        RevShape::Flag,
    )

    _fx_row(&r, "-ftls-model=", "--tls-model=", RevShape::Value)
    _fx_row(&r, "-fvisibility=", "--visibility=", RevShape::Value)
    _fx_row(
        &r,
        "-fvisibility-inlines-hidden",
        "-fvisibility-inlines-hidden",
        RevShape::Flag,
    )

    _fx_row(
        &r,
        "-fno-visibility-inlines-hidden",
        "-fno-visibility-inlines-hidden",
        RevShape::Flag,
    )

    _fx_row(&r, "-fplt", "-fplt", RevShape::Flag)
    _fx_row(&r, "-fno-plt", "-fno-plt", RevShape::Flag)
    _fx_row(&r, "-mred-zone", "-fred-zone", RevShape::Flag)
    _fx_row(&r, "-mno-red-zone", "-fno-red-zone", RevShape::Flag)
    _fx_row(&r, "-mcmodel=", "--mcmodel=", RevShape::Value)
    _fx_row(&r, "-fPIC", "--pic-level=2", RevShape::Flag)
    _fx_row(&r, "-fpic", "--pic-level=1", RevShape::Flag) // small-GOT PIC, not -fPIC
    _fx_row(&r, "-fno-PIC", "-fno-pic", RevShape::Flag)
    _fx_row(&r, "-fno-pic", "-fno-pic", RevShape::Flag)
    _fx_row(&r, "-fwrapv", "--signed-wrap", RevShape::Flag)
    _fx_row(
        &r,
        "-finstrument-functions",
        "--instrument-functions",
        RevShape::Flag,
    )

    _fx_row(&r, "-mno-implicit-float", "--no-implicit-float", RevShape::Flag)
    _fx_row(&r, "-msoft-float", "-fsoft-float", RevShape::Flag)
    _fx_row(&r, "-ffp-model=", "--fp-model=", RevShape::Value)
    _fx_row(&r, "-ffp-contract=", "--fp-contract=", RevShape::Value)
    _fx_row(&r, "-mthread-model", "--thread-model=", RevShape::Value)
    _fx_row(&r, "-fpass-plugin=", "--pass-plugin=", RevShape::Value)
    _fx_row(&r, "-ffile-prefix-map=", "--remap-path-prefix=", RevShape::Value)
    _fx_row(&r, "-fdebug-prefix-map=", "--debug-prefix-map=", RevShape::Value)
    _fx_row(
        &r,
        "-fcoverage-prefix-map=",
        "--coverage-prefix-map=",
        RevShape::Value,
    )

    _fx_row(&r, "-mllvm", "--mllvm=", RevShape::Value)
    /// ### warnings
    _fx_row(&r, "-w", "-w", RevShape::Flag)
    _fx_row(&r, "-Wall", "--Wall", RevShape::Flag) // kairo -W<x> enables a code
    _fx_row(&r, "-Wextra", "--Wextra", RevShape::Flag)
    _fx_row(&r, "-Wpedantic", "--Wpedantic", RevShape::Flag)
    _fx_row(&r, "-pedantic", "--Wpedantic", RevShape::Flag)
    _fx_row(&r, "-Werror", "--Werror", RevShape::Flag)
    /// ### link
    _fx_row(&r, "-L", "-L", RevShape::ValueSep)
    _fx_row(&r, "-l", "-l", RevShape::ValueSep)
    _fx_row(&r, "-shared", "--shared", RevShape::Flag)
    _fx_row(&r, "-dynamiclib", "--shared", RevShape::Flag) // Apple's spelling
    _fx_row(&r, "-s", "--strip", RevShape::Flag)
    // kairo's own --export-dynamic, which each linker flavor spells (-export_dynamic for
    // ld64, --export-all-symbols for MinGW); a raw ELF --export-dynamic broke ld64.
    _fx_row(&r, "-rdynamic", "--export-dynamic", RevShape::Flag)
    _fx_row(&r, "-nostdlib", "--no-crt --no-default-libs", RevShape::Flag)
    _fx_row(&r, "-nostartfiles", "--no-crt", RevShape::Flag)
    _fx_row(&r, "-e", "--entry=", RevShape::Value) // clang's -e <sym>; --entry is its alias
    _fx_row(&r, "-nodefaultlibs", "--no-default-libs", RevShape::Flag)
    _fx_row(&r, "-static", "--static", RevShape::Flag)
    // kairo's pie feature is the link's choice alone, as clang's -pie is;
    // clang's -fPIE / -fpie are codegen words and stay clang's.
    _fx_row(&r, "-pie", "-fpie", RevShape::Flag)
    _fx_row(&r, "-no-pie", "-fno-pie", RevShape::Flag)
    _fx_row(&r, "-static-pie", "--static -fpie", RevShape::Flag)
    _fx_row(&r, "-rtlib=", "--rtlib=", RevShape::Value)
    _fx_row(&r, "-unwindlib=", "--unwindlib=", RevShape::Value)
    _fx_row(&r, "-Wl,", "--ld-flags=", RevShape::Commas)
    _fx_row(&r, "-Xlinker", "--ld-flags=", RevShape::Value)
    _fx_row(&r, "-rpath", "--ld-flags=", RevShape::LdPair)
    _fx_row(&r, "-u", "--ld-flags=", RevShape::LdPair)
    // clang-cl's /link holds every word after it as a linker option; only
    // clang-cl's table has it, so a plain clang line never matches.
    _fx_row(&r, "/link", "--ld-flags=", RevShape::Commas)
    // Apple frameworks: clang hands them to ld64; as unknown words they would
    // reach only the compile, and a link needing CoreServices (clang's DirectoryWatcher)
    // would fail on every FSEvents symbol.
    _fx_row(&r, "-framework", "--ld-flags=", RevShape::LdPair)
    _fx_row(&r, "-weak_framework", "--ld-flags=", RevShape::LdPair)
    return r
}

/// clang link words kairo has no flag for whose request kcc's own link
/// already meets: -fuse-ld=lld (it links with lld), -static-libgcc and
/// -shared-libgcc (a sysroot's manifest names its unwinder, which ksys
/// builds as an archive only, so either request links the same library).
/// clang claims these on its link job, so a compile line of a run that
/// links must not carry them or clang warns them unused. A link word kcc
/// does not honour (another -fuse-ld=, --ld-path=) is not here: link_words
/// refuses it on a run that links. -stdlib=libc++ and -static-libstdc++
/// are met too: the toolchain's C++ library is its own libc++, linked from
/// an archive, so there is no libstdc++ to make static (link_words refuses
/// the other -stdlib= values).
priv fn _fx_link_met(const w: string) -> bool {
    return w == "-fuse-ld=lld"
        || w == "-static-libgcc"
        || w == "-shared-libgcc"
        || w == "-static-libstdc++"
        || w == "-stdlib=libc++"
}

pub class FlagTranslator {
    /// ## forward: one function per concern

    /// the -ffast-math bundle as cc1 spells it (the driver has the
    /// single word -ffast-math, and expands it to exactly this).
    static fn fast_math_cc1(const complex_range: string) -> [string] {
        var o: [string]
        o.push("-menable-no-infs")
        o.push("-menable-no-nans")
        o.push("-fapprox-func")
        o.push("-funsafe-math-optimizations")
        o.push("-fno-signed-zeros")
        o.push("-mreassociate")
        o.push("-freciprocal-math")
        o.push("-ffp-contract=fast")
        o.push("-ffast-math")
        o.push("-ffinite-math-only")
        o.push(f"-complex-range={complex_range}")
        return o
    }

    /// the floating-point semantics Kairo's own code has whatever the
    /// target's C++ defaults are (IEEE 754, precise model): contraction
    /// within one expression (a multiply and an add may fuse into one
    /// FMA, never across statements) where the target has the fused
    /// instruction, no fast-math, no errno from the math functions.
    ///
    /// `contract` is that target decision, `on` or `off`
    /// (ClangBackend::_decide_contract): on a target with no fused
    /// multiply-add, `on` would fuse only where a constant is folded, so
    /// `off` keeps compile-time and run-time results alike.
    ///
    /// For Kairo's compile line only, ahead of the user's own
    /// codegen() words so an explicit --fp-contract / --fp-model /
    /// -ffast-math still wins. cc1 spells two of the four by absence:
    /// it has no -ffp-model (precise is its default) and no
    /// -fno-math-errno (errno is off unless -fmath-errno is given,
    /// and probe_filter never keeps that one). Contraction is the
    /// one cc1 default the driver changes for C++ (-ffp-contract=on),
    /// and probe_filter drops the driver's word, so it is always written
    /// here rather than left to cc1's default.
    ///
    ///          C/C++ inputs never see these (they take the driver line), and
    ///          the ffi headers compiled in the same clang TU get their C++
    ///          defaults back through header_fp_pragmas: an imported header
    ///          keeps C++ semantics, and the same expression written in Kairo
    ///          keeps Kairo's.
    pub static fn kairo_fp_cc1(const contract: string) -> [string] {
        var o: [string]
        o.push(f"-ffp-contract={contract}")
        return o
    }

    /// the pragma lines that open and close an ffi header region,
    /// restoring for it the FP semantics clang++ would give C++ on
    /// this target, where kairo_fp_cc1 changed them.
    ///
    /// Pragmas, not flags: the headers and Kairo's code are one
    /// clang TU, and only the header text goes through the
    /// preprocessor. clang records the FP state each body was
    /// parsed under, and instantiates a template under its pattern's
    /// state, so header code keeps it wherever Kairo uses it.
    ///
    ///          The values are the driver's C++ defaults (`cxx_contract`,
    ///          `cxx_math_errno`, read from the target probe before
    ///          probe_filter drops them), except where the user asked for
    ///          something: then the header follows the user's flag as a
    ///          C/C++ input would. `user_cc1` is the user's codegen() words.
    ///
    ///          Only what differs from Kairo's state is written: a header
    ///          region whose C++ defaults match Kairo's line (contraction on,
    ///          no errno, as on musl for a CPU with a fused multiply-add)
    ///          gets no pragma at all. `kairo_default` is Kairo's
    ///          contraction on this target, kairo_fp_cc1's word.
    ///          float_control(precise, on) is the only pragma that turns errno
    ///          back on; it also sets contraction on, so a contract pragma
    ///          after it is needed whenever the header's contraction is not
    ///          on, even where it equals Kairo's. The push/pop pair puts
    ///          Kairo's state back for everything after the headers.
    ///
    ///          `float_control`: the target honours `#pragma float_control`
    ///          (clang's TargetInfo::hasStrictFP). Where it does not (wasm),
    ///          clang ignores the pragma with a warning per header region,
    ///          so none is written: errno cannot be restored there anyway,
    ///          and with no push/pop the close line puts Kairo's contraction
    ///          back by hand.
    pub static fn header_fp_pragmas(const cxx_contract:  string,
                                    cxx_math_errno:      bool,
                                    const kairo_default: string,
                                    const user_cc1:      [string],
                                    float_control:       bool,
                                    @inout open:         [string],
                                    @inout close:        [string]) {
        var contract       = cxx_contract.copy()
        var kairo_contract = kairo_default.copy()
        var fast           = false
        for const *w in user_cc1 {
            if w->starts_with("-ffp-contract=") {
                contract = string(
                    unsafe (((w->data() as unsafe *const u8) + 14) as *const u8),
                    w->size() - 14,
                )

                kairo_contract = contract.copy()
            }

            if *w == "-ffast-math" {
                fast = true
            }
        }

        // `#pragma clang fp contract` takes on|off|fast; the honor-pragmas
        // variant only differs in how it treats pragmas like this one.
        if contract == "fast-honor-pragmas" {
            contract = "fast"
        }

        if kairo_contract == "fast-honor-pragmas" {
            kairo_contract = "fast"
        }

        if kairo_contract.is_empty() {
            kairo_contract = kairo_default.copy()
        }

        // No driver word (the probe failed): C++'s default is not known,
        // and the header keeps Kairo's contraction.
        if contract.is_empty() {
            contract = kairo_contract.copy()
        }

        if !float_control {
            if contract != kairo_contract {
                open.push(f"#pragma clang fp contract({contract})")
                close.push(f"#pragma clang fp contract({kairo_contract})")
            }

            return
        }

        var body  = llvm::SmallVector<string, 2>()
        var state = kairo_contract.copy()
        if cxx_math_errno && !fast {
            body.push_back("#pragma float_control(precise, on)")
            state = "on"
        }

        if contract != state {
            body.push_back(f"#pragma clang fp contract({contract})")
        }

        if body.empty() {
            return
        }

        open.push("#pragma float_control(push)")
        for *l in body {
            open.push(l->copy())
        }

        close.push("#pragma float_control(pop)")
    }

    /// the triple as clang is handed it, which is not always the
    /// spelling Kairo accepts and keys its sysroots on.
    ///
    /// clang 22 deprecates `wasm32-wasi` for `wasm32-wasip1` (the
    /// same target, a warning on every driver run). The user's
    /// spelling stays the build's triple, so `--target=wasm32-wasi`
    /// still finds the `wasm32-wasi` sysroot; only the words that
    /// reach clang (the -triple, the driver probe, C/C++ inputs'
    /// driver line) say wasip1.
    pub static fn clang_triple(triple: string) -> string {
        if triple.ends_with("-wasi") {
            return triple.copy() + "p1"
        }

        // 32-bit Windows on ARM is Thumb-2 only. clang's driver turns arm*-windows
        // into thumb* itself, but the -cc1 -triple here is ours: armv7-windows-gnu
        // would reach codegen as ARM, and debug info fails with "target architecture
        // doesn't map to a CodeView CPUType". The sysroot keeps its armv7 name.
        if triple.starts_with("arm") && !triple.starts_with("arm64") && "-windows" in triple {
            return "thumb" + string(
                unsafe (((triple.data() as unsafe *const u8) + 3) as *const u8),
                triple.size() - 3,
            )
        }

        return triple
    }

    /// the code-generation flags: target ISA tuning, -f[no-] toggles,
    /// floating-point model, hardening and code model, the C++
    /// language switches, the runtime model, reproducible-build maps,
    /// pass plugins and -mllvm words.
    ///
    /// Only what the user asked for is written: anything cc1 (or
    /// the driver) does by default is left out, so a plain build's
    /// line, and every header-set PCH keyed on it, does not
    /// change. That is also the "kairo flags override only when
    /// given" rule C/C++ inputs follow under the driver spelling.
    ///
    ///          Each spelling was verified against clang -### / clang -cc1
    ///          -help; a flag with no direct spelling is not here.
    ///
    /// ### Parameters
    /// - `missing_plugins`: receives each --pass-plugin path that is not a
    ///   file; the caller reports them (this file reports nothing).
    /// What a UEFI target adds to a clang line whose triple is `triple`
    /// (Toolchain::backend_triple), which does not say UEFI to clang.
    ///
    /// - `__UEFI__`, and none of the Windows macros a windows-gnu triple
    ///   predefines: the code is for firmware, and a header that tests
    ///   _WIN32 must not take its Windows branch.
    /// - no stack probes: nothing defines __chkstk, and firmware commits its
    ///   whole stack.
    /// - on the ELF arches, position-independent code for a self-relocating
    ///   image, and the 16-bit wchar_t of UEFI's CHAR16.
    /// - C and C++ inputs are freestanding (their <stdint.h> is clang's own).
    ///   A Kairo TU's line is not: its lowered form relies on the builtins
    ///   -ffreestanding turns off.
    pub static fn uefi(const triple: string, cc1: bool) -> [string] {
        var o: [string]
        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        if !cc1 {
            _fx_push(&o, "-ffreestanding")
        }

        if tr.isOSBinFormatCOFF() {
            _fx_push(&o, "-mno-stack-arg-probe")
        } else if cc1 {
            _fx_push2(&o, "-mrelocation-model", "pic")
            _fx_push2(&o, "-pic-level", "2")
            _fx_push(&o, "-pic-is-pie")
            _fx_push(&o, "-fwchar-type=short")
            _fx_push(&o, "-fno-signed-wchar")
        } else {
            _fx_push(&o, "-fpie")
            _fx_push(&o, "-fshort-wchar")
        }

        if tr.isOSWindows() {
            var win: [string] = [
                "_WIN32",      "_WIN64",  "WIN32",     "WIN64",   "WINNT",     "__WIN32",
                "__WIN32__",   "__WIN64", "__WIN64__", "__WINNT", "__WINNT__", "__MINGW32__",
                "__MINGW64__",
            ]

            for *m in win {
                _fx_push(&o, f"-U{*m}")
            }
        }

        _fx_push(&o, "-D__UEFI__=1")

        return o
    }

    pub static fn codegen(@inout inv:      CompilerInvocation,
                          const triple:    string,
                          sp:              ClangSpelling,
                          missing_plugins: *[string]) -> [string] {
        var o:   [string]
        var *cgo          = &inv.codegen
        var *tgt          = &inv.target
        var *lg           = &inv.lang
        var cc1           = sp == ClangSpelling::CC1

        /// ### target ISA
        /// (--march rides the driver probe; --mcpu is in target(), which the
        /// caller places so a cpu given there wins over a march's.)
        if !tgt->mtune.is_empty() {
            if cc1 {
                _fx_push2(&o, "-tune-cpu", tgt->mtune)
            } else {
                _fx_push(&o, f"-mtune={tgt->mtune}")
            }
        }

        if !tgt->mabi.is_empty() {
            if cc1 {
                _fx_push2(&o, "-target-abi", tgt->mabi)
            } else {
                _fx_push(&o, f"-mabi={tgt->mabi}")
            }
        }

        for var ft in tgt->feature_list() {
            // The driver has one -m<feature> per feature, not a generic one.
            if cc1 {
                _fx_push2(&o, "-target-feature", ft)
            } else {
                _fx_xclang(&o, "-target-feature")
                _fx_xclang(&o, ft)
            }
        }

        /// ### optimization toggles
        if cgo->f_inline == 0 {
            _fx_push(&o, "-fno-inline")
        }

        if cgo->f_unroll_loops == 1 {
            _fx_push(&o, "-funroll-loops")
        }

        if cgo->f_unroll_loops == 0 {
            _fx_push(&o, "-fno-unroll-loops")
        }

        if cgo->f_merge_functions == 1 {
            // cc1-only: the driver has no spelling for it.
            if cc1 {
                _fx_push(&o, "-fmerge-functions")
            } else {
                _fx_xclang(&o, "-fmerge-functions")
            }
        }

        // cc1 is the Kairo TUs' spelling; their split follows the link's gc
        // unless -f[no-]function-sections / -f[no-]data-sections was given.
        var split = cc1 && inv.splits_kairo_sections()
        if cgo->f_function_sections == 1 || cgo->f_function_sections == -1 && split {
            _fx_push(&o, "-ffunction-sections")
        }

        if cgo->f_data_sections == 1 || cgo->f_data_sections == -1 && split {
            _fx_push(&o, "-fdata-sections")
        }

        if !cc1 {
            // cc1 has no "off" for these; the driver does, and a C/C++ input
            // given -fno-... must not keep clang's default.
            if cgo->f_function_sections == 0 {
                _fx_push(&o, "-fno-function-sections")
            }

            if cgo->f_data_sections == 0 {
                _fx_push(&o, "-fno-data-sections")
            }
        }

        /// ### link-time optimization
        // On every line, the runtime's and the C/C++ inputs' too: each object
        // of an LTO link is bitcode (lto_bitcode), or the runtime would be a
        // native object from the pre-link pipeline, which leaves out the late
        // loop passes. -flto-unit as clang's driver adds it beside -flto.
        var lto = inv.lto_mode()
        if lto != "off" {
            _fx_push(&o, f"-flto={lto}")
            if cc1 {
                _fx_push(&o, "-flto-unit")
            }
        }

        // -O4, full LTO: devirtualization over the whole program and dead
        // virtual-function removal. These only add type metadata; which
        // classes count as whole-program is the link's call (LinkJob::
        // whole_program_vtables), so a class a shared library or another
        // native object can derive from keeps its virtual calls.
        if cgo->opt_max && lto == "full" {
            _fx_push(&o, "-fwhole-program-vtables")
            _fx_push(&o, "-fvirtual-function-elimination")
        }

        // -O4: a vptr loaded once holds until the object's storage is reused.
        // Kairo builds a polymorphic object only by constructor or placement
        // new, reads an ADT payload through its union member (clang launders
        // each such access), and a container relocates bytes of a T only onto
        // a slot that held a T, so the vptr there never changes. On every
        // line: clang does not support an LTO link mixing modules built with
        // and without it.
        if cgo->opt_max {
            _fx_push(&o, "-fstrict-vtable-pointers")
        }

        // cc1 keeps no frame pointer unless told (the driver adds =all on
        // most Linux targets), so both directions are spelled out.
        if cgo->f_omit_frame_pointer == 1 {
            if cc1 {
                _fx_push(&o, "-mframe-pointer=none")
            } else {
                _fx_push(&o, "-fomit-frame-pointer")
            }
        }

        if cgo->f_omit_frame_pointer == 0 {
            if cc1 {
                _fx_push(&o, "-mframe-pointer=all")
            } else {
                _fx_push(&o, "-fno-omit-frame-pointer")
            }
        }

        /// ### floating point
        if cgo->f_fast_math == 1 {
            if cc1 {
                for var t in FlagTranslator::fast_math_cc1("basic") {
                    _fx_push(&o, t)
                }
            } else {
                _fx_push(&o, "-ffast-math")
            }
        }

        if !cc1 && cgo->f_fast_math == 0 {
            _fx_push(&o, "-fno-fast-math")
        }

        if cgo->fp_model == "fast" {
            if cc1 {
                for var t in FlagTranslator::fast_math_cc1("promoted") {
                    _fx_push(&o, t)
                }
            } else {
                _fx_push(&o, "-ffp-model=fast")
            }
        } else if cgo->fp_model == "strict" {
            if cc1 {
                _fx_push(&o, "-ffp-contract=off")
                _fx_push(&o, "-frounding-math")
                _fx_push(&o, "-ffp-exception-behavior=strict")
                _fx_push(&o, "-complex-range=full")
            } else {
                _fx_push(&o, "-ffp-model=strict")
            }
        }

        if cgo->fp_contract_set {
            _fx_push(&o, f"-ffp-contract={cgo->fp_contract}")
        }

        if cgo->signed_wrap {
            _fx_push(&o, "-fwrapv")
        }

        if cgo->f_soft_float == 1 {
            if cc1 {
                _fx_push(&o, "-msoft-float")
                _fx_push2(&o, "-mfloat-abi", "soft")
            } // -msoft-float, not -mfloat-abi=soft: the latter is ARM's, unused
            // on x86 (hard float would stay) and an error on SystemZ.
            else {
                _fx_push(&o, "-msoft-float")
            }
        }

        if cgo->no_implicit_float {
            if cc1 {
                _fx_push(&o, "-no-implicit-float")
            } else {
                _fx_push(&o, "-mno-implicit-float")
            }
        }

        /// ### hardening / code model
        /// --stack-protector is the one setting behind clang's three
        /// spellings (-fstack-protector, -strong, -all); -f[no-]stack-
        /// protector is its basic|none shorthand, and the explicit level wins.
        var sp_level = cgo->stack_protector.copy()
        if sp_level.is_empty() {
            if cgo->f_stack_protector == 1 {
                sp_level = "basic"
            }

            if cgo->f_stack_protector == 0 {
                sp_level = "none"
            }
        }

        if sp_level == "basic" {
            if cc1 {
                _fx_push2(&o, "-stack-protector", "1")
            } else {
                _fx_push(&o, "-fstack-protector")
            }
        } else if sp_level == "strong" {
            if cc1 {
                _fx_push2(&o, "-stack-protector", "2")
            } else {
                _fx_push(&o, "-fstack-protector-strong")
            }
        } else if sp_level == "all" {
            if cc1 {
                _fx_push2(&o, "-stack-protector", "3")
            } else {
                _fx_push(&o, "-fstack-protector-all")
            }
        } else if !cc1 && sp_level == "none" {
            // cc1 has none unless told; the driver may default it on.
            _fx_push(&o, "-fno-stack-protector")
        }

        if !cgo->cf_protection.is_empty() {
            _fx_push(&o, f"-fcf-protection={cgo->cf_protection}")
        }

        if !cgo->zero_call_used_regs.is_empty() {
            _fx_push(&o, f"-fzero-call-used-regs={cgo->zero_call_used_regs}")
        }

        if !cgo->auto_var_init.is_empty() {
            _fx_push(&o, f"-ftrivial-auto-var-init={cgo->auto_var_init}")
        }

        // Kept unless asked for: a safe pointer is non-null by rule, not by
        // proof, and one that came from C++ or an unsafe cast must still
        // trap at its dereference instead of having the load folded away.
        if cgo->f_delete_null_checks != 1 {
            _fx_push(&o, "-fno-delete-null-pointer-checks")
        }

        // cc1 deletes them unless told; only the driver has the "on" word.
        if !cc1 && cgo->f_delete_null_checks == 1 {
            _fx_push(&o, "-fdelete-null-pointer-checks")
        }

        /// ### symbols / code model
        /// A `thread` global also carries its model as an attribute
        /// (Speller::tls_model), which follows --tls-model; the flag is for
        /// the C++ thread_locals the ffi headers bring.
        if !cgo->tls_model.is_empty() {
            _fx_push(&o, f"-ftls-model={cgo->tls_model}")
        }

        if !cgo->visibility.is_empty() {
            _fx_push(&o, f"-fvisibility={cgo->visibility}")
        }

        if cgo->f_vis_inlines_hidden == 1 {
            _fx_push(&o, "-fvisibility-inlines-hidden")
        }

        if !cc1 && cgo->f_vis_inlines_hidden == 0 {
            _fx_push(&o, "-fno-visibility-inlines-hidden")
        }

        // -O4 on ELF calls a shared-library function through its GOT slot,
        // not a PLT stub; -fplt keeps the stubs.
        var elf_o4 = cgo->opt_max && tgt->object_format_kind == ObjectFormat::Elf
        if cgo->f_plt == 0 || cgo->f_plt == -1 && elf_o4 {
            _fx_push(&o, "-fno-plt")
        }

        if !cc1 && cgo->f_plt == 1 {
            _fx_push(&o, "-fplt")
        }

        if cgo->f_red_zone == 0 {
            if cc1 {
                _fx_push(&o, "-disable-red-zone")
            } else {
                _fx_push(&o, "-mno-red-zone")
            }
        }

        if !cc1 && cgo->f_red_zone == 1 {
            _fx_push(&o, "-mred-zone")
        }

        if cgo->stack_clash || cgo->f_stack_clash == 1 {
            _fx_push(&o, "-fstack-clash-protection")
        }

        if cgo->f_split_stack == 1 {
            _fx_push(&o, "-fsplit-stack")
        }

        // --pic-level is the explicit spelling and wins; -f[no-]pic only
        // speaks when it was not given (target() spells --pic-level).
        if tgt->pic_level == 0 {
            if cgo->f_pic == 1 {
                if cc1 {
                    _fx_push2(&o, "-mrelocation-model", "pic")
                    _fx_push2(&o, "-pic-level", "2")
                } else {
                    _fx_push(&o, "-fPIC")
                }
            } else if cgo->f_pic == 0 {
                if cc1 {
                    _fx_push2(&o, "-mrelocation-model", "static")
                } else {
                    _fx_push(&o, "-fno-pic")
                }
            }
        }

        if cgo->kernel_mode {
            // Same set the driver makes of -mkernel, minus the hosted-library
            // bits (-fapple-kext, -fno-builtin, -ffreestanding) that would
            // break Kairo's own lowered C++. SSE is only taken away on x86,
            // where the kernel cannot save FP state; elsewhere there is no
            // single feature name for it.
            var tri = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
            // the kernel code model is x86_64's only: the driver refuses it on
            // i686, and LLVM aborts on it for aarch64
            var kernel_model = tri.getArch() == llvm::Triple::x86_64
            if cc1 {
                if kernel_model {
                    _fx_push(&o, "-mcmodel=kernel")
                }

                _fx_push2(&o, "-mrelocation-model", "static")
                _fx_push(&o, "-disable-red-zone")
                _fx_push(&o, "-no-implicit-float")
            } else {
                if kernel_model {
                    _fx_push(&o, "-mcmodel=kernel")
                }

                _fx_push(&o, "-fno-pic")
                _fx_push(&o, "-mno-red-zone")
                _fx_push(&o, "-mno-implicit-float")
            }
        }

        if inv.no_vector_code()
            && llvm::Triple(llvm::Triple::normalize(kairo::sref(triple))).isX86() {
            if cc1 {
                _fx_push2(&o, "-target-feature", "-sse")
            } else {
                _fx_push(&o, "-mno-sse")
            }
        }

        if inv.soft_float() {
            // clang's driver drops its own -msoft-float on x86, so the cc1
            // word. Not -mno-x87, the driver's way to the same code: clang
            // then refuses every inline long double function, which libc++'s
            // <cmath> has.
            if cc1 {
                _fx_push(&o, "-msoft-float")
            } else {
                _fx_xclang(&o, "-msoft-float")
            }

            _fx_push(&o, "-D" + CompilerInvocation::soft_float_macro())
            // Without SSE clang says x87 evaluates every expression, and
            // <math.h> then makes float_t and double_t long double, which
            // has no code here. Not -ffp-eval-method=source: clang warns on
            // it at every brace and refuses it beside fast math.
            _fx_push(&o, "-Wno-builtin-macro-redefined")
            _fx_push(&o, "-D__FLT_EVAL_METHOD__=0")
        }

        if tgt->is_uefi() {
            for *w in FlagTranslator::uefi(triple, cc1) {
                _fx_push(&o, *w)
            }
        }

        // After --kernel-mode's own -mcmodel=kernel: the last one wins.
        if !cgo->mcmodel.is_empty() {
            _fx_push(&o, f"-mcmodel={cgo->mcmodel}")
        }

        /// ### language-level C++ switches (Config::Language)
        /// Exceptions are ON by default on a hosted target: a Kairo TU's C++
        /// includes C++ headers that throw, and a C++ exception must reach
        /// a Kairo frame to be stopped there (noexcept, the default) or
        /// passed on (@unwind / -funwind). A freestanding target (no OS in
        /// the triple, --freestanding, kernel mode) keeps them off unless
        /// -fexceptions asks: it has no unwinder, and on ARM EHABI every
        /// function would reference a personality routine. A bare cc1 line
        /// has them off, so it needs both switches when they are on; RTTI
        /// is on by default, so only -fno-rtti does. The driver turns
        /// exceptions on for C++ by itself, so it needs both directions.
        var hosted = !(lg->freestanding || cgo->kernel_mode || tgt->is_uefi())
        if hosted && triple.size() > 0 {
            var etri = llvm::Triple(
                llvm::Triple::normalize(kairo::sref(triple)),
            )

            if etri.getOS() == llvm::Triple::UnknownOS {
                hosted = false
            }
        }

        if lg->cxx_exceptions(hosted) {
            if cc1 {
                _fx_push(&o, "-fcxx-exceptions")
                _fx_push(&o, "-fexceptions")
            } else if lg->exceptions == 1 {
                _fx_push(&o, "-fexceptions")
            }
        }

        if !cc1 && lg->exceptions == 0 {
            _fx_push(&o, "-fno-exceptions")
        }

        if lg->rtti == 0 {
            _fx_push(&o, "-fno-rtti")
        }

        /// ### runtime model
        if cgo->thread_model != "posix" {
            _fx_push2(&o, "-mthread-model", cgo->thread_model)
        }

        if cgo->unwind_tables_set {
            if cc1 {
                if cgo->unwind_tables == "none" {
                    _fx_push(&o, "-funwind-tables=0")
                } else if cgo->unwind_tables == "sync" {
                    _fx_push(&o, "-funwind-tables=1")
                } else if cgo->unwind_tables == "async" {
                    _fx_push(&o, "-funwind-tables=2")
                }
            } else {
                if cgo->unwind_tables == "none" {
                    _fx_push(&o, "-fno-unwind-tables")
                    _fx_push(&o, "-fno-asynchronous-unwind-tables")
                } else if cgo->unwind_tables == "sync" {
                    _fx_push(&o, "-funwind-tables")
                    _fx_push(&o, "-fno-asynchronous-unwind-tables")
                } else if cgo->unwind_tables == "async" {
                    _fx_push(&o, "-fasynchronous-unwind-tables")
                }
            }
        }

        if cgo->instrument_functions {
            _fx_push(&o, "-finstrument-functions")
        }

        // Coverage and PGO (-fcoverage, -fprofile-generate, --profile-use) are
        // deliberately NOT forwarded: the instrumented objects need
        // libclang_rt.profile on the link line, which no bundled sysroot
        // ships, so a wiring would only move the failure to the linker. They
        // stay marked unimplemented in the registry.

        /// ### reproducible builds
        /// --remap-path-prefix is clang's -ffile-prefix-map, which cc1 only
        /// knows as its three halves.
        for *m in cgo->remap_path_prefix {
            if cc1 {
                _fx_push(&o, f"-fdebug-prefix-map={(*m)}")
                _fx_push(&o, f"-fmacro-prefix-map={(*m)}")
                _fx_push(&o, f"-fcoverage-prefix-map={(*m)}")
            } else {
                _fx_push(&o, f"-ffile-prefix-map={(*m)}")
            }
        }

        for *m in cgo->debug_prefix_map {
            _fx_push(&o, f"-fdebug-prefix-map={(*m)}")
        }

        for *m in cgo->coverage_prefix_map {
            _fx_push(&o, f"-fcoverage-prefix-map={(*m)}")
        }

        // Only __DATE__/__TIME__/__TIMESTAMP__ in C and C++ sources read it:
        // Kairo objects carry no other timestamp. The driver has no flag
        // for it (it reads SOURCE_DATE_EPOCH from the environment).
        var epoch = ""
        if !cgo->source_date_epoch.is_empty() {
            epoch = cgo->source_date_epoch.copy()
        } else if cgo->no_timestamps {
            epoch = "0"
        }

        if !epoch.is_empty() {
            if cc1 {
                _fx_push2(&o, "-source-date-epoch", epoch)
            } else {
                _fx_xclang(&o, "-source-date-epoch")
                _fx_xclang(&o, epoch)
            }
        }

        /// ### LLVM pass control
        for *pl in cgo->pass_plugins {
            if !llvm::sys::fs::is_regular_file(llvm::Twine(kairo::sref(*pl))) {
                missing_plugins->push(pl->copy())
            } else {
                _fx_push(&o, f"-fpass-plugin={(*pl)}")
            }
        }

        // -mllvm (applied once per process by ClangBackend::_apply_llvm_args)
        if cgo->hot_cold_split {
            _fx_push2(&o, "-mllvm", "-hot-cold-split=true")
        }

        if cgo->f_trap_unreachable == 1 {
            _fx_push2(&o, "-mllvm", "-trap-unreachable")
        }

        // Both thresholds differ per level in LLVM itself, so a default value
        // must not be forwarded: only what the user set.
        if cgo->inline_cost_set {
            var thr: i32 = (cgo->inline_cost as i32)
            _fx_push2(&o, "-mllvm", f"-inline-threshold={thr}")
        }

        if cgo->max_unroll_count > 0 {
            _fx_push2(&o, "-mllvm", f"-unroll-count={cgo->max_unroll_count}")
        }

        for *w in cgo->mllvm_flags {
            _fx_push2(&o, "-mllvm", (*w))
        }

        // Sanitizers: the same word in cc1 and driver spelling. The link adds
        // each one's runtime (Toolchain::_find_sanitizer_rt).
        if cgo->f_sanitize_address == 1 {
            _fx_push(&o, "-fsanitize=address")
            _fx_push(&o, "-fsanitize-address-use-after-scope")
        }

        if cgo->f_sanitize_thread == 1 {
            _fx_push(&o, "-fsanitize=thread")
        }

        return o
    }

    /// --mcpu and --pic-level. Separate from codegen() because the
    /// backend places them first: cc1 takes the last -target-cpu, and
    /// --mcpu must beat the cpu the driver probe derived from --march.
    pub static fn target(const tgt: TargetOptions, sp: ClangSpelling) -> [string] {
        var o:  [string]
        var cc1          = sp == ClangSpelling::CC1
        if !tgt.mcpu.is_empty() {
            // Not the driver's -mcpu=: x86 rejects it (its CPU is -march=),
            // and elsewhere it also turns features on. kairo's --mcpu is the
            // CPU alone, over the features the target or --march implies,
            // and C/C++ inputs get exactly that.
            if cc1 {
                _fx_push2(&o, "-target-cpu", tgt.mcpu)
            } else {
                _fx_xclang(&o, "-target-cpu")
                _fx_xclang(&o, tgt.mcpu)
            }

            // A CPU is tuned for as well as targeted, as clang's own
            // -march= (x86) and -mcpu= do: the driver's default line carries
            // `-tune-cpu generic`, which would otherwise stay in force over
            // the named CPU's features (no unrolling to its micro-op
            // buffer, no vector width of its own). --mtune still decides
            // when it is given (codegen()). A CPU that can't be a tune CPU
            // (x86-64-v2..v4) keeps the line's tuning: cc1 rejects it as
            // -tune-cpu, and clang's own -march=x86-64-v3 never tunes for it.
            if tgt.mtune.is_empty() && _fx_is_tune_cpu(tgt.mcpu) {
                if cc1 {
                    _fx_push2(&o, "-tune-cpu", tgt.mcpu)
                } else {
                    _fx_xclang(&o, "-tune-cpu")
                    _fx_xclang(&o, tgt.mcpu)
                }
            }
        }

        if tgt.pic_level > 0 {
            if cc1 {
                _fx_push2(&o, "-mrelocation-model", "pic")
                _fx_push2(&o, "-pic-level", f"{tgt.pic_level}")
            } else {
                _fx_push(
                    &o,
                    if (tgt.pic_level == 1) => ("-fpic") else => "-fPIC",
                )
            }
        }

        return o
    }

    /// --march, which only the DRIVER spells (cc1 has no -march:
    /// the driver turns it into -target-cpu plus one -target-feature
    /// per implied extension, which is right only per architecture).
    /// For kairo's own TUs it rides the target probe. The host CPU
    /// default's `-mcpu=native` (TargetOptions::driver_mcpu) is the
    /// driver's too: it reads the host's features, which cc1's
    /// -target-cpu does not.
    pub static fn march_driver(const tgt: TargetOptions) -> [string] {
        var o: [string]
        if !tgt.march.is_empty() {
            _fx_push(&o, f"-march={tgt.march}")
        } else if tgt.is_uefi() && tgt.triple.starts_with("riscv64") {
            // clang's bare-metal default is rv64imac; UEFI's RISC-V binding
            // is RV64GC, with the integer calling convention (lp64).
            _fx_push(&o, "-march=rv64gc")
            _fx_push(&o, "-mabi=lp64")
        }

        if !tgt.driver_mcpu.is_empty() {
            _fx_push(&o, f"-mcpu={tgt.driver_mcpu}")
        }

        return o
    }

    /// the instruction-set word a `thumb*` clang triple needs on a driver
    /// line: `-mthumb`. clang's driver compiles a thumbv7 Linux (or any
    /// other ELF) triple as A32 unless told -mthumb, since its Thumb
    /// default covers only M-profile, Mach-O and Windows; Kairo's own cc1
    /// line takes the triple as written, so without this word the C and
    /// C++ code of C/C++ inputs and of every sysroot stage ksys builds
    /// through kcc would be A32 while the Kairo objects are Thumb-2.
    /// Assembly is not covered: for a `.s` the driver reads only
    /// -Wa,-mthumb, so it assembles as A32 unless it says `.thumb`.
    /// Windows and Mach-O are left out because the driver already chooses
    /// Thumb there. It precedes the user's words, so a `-marm` in
    /// --cxx-flags still wins.
    pub static fn isa_driver(const clang_tri: string) -> [string] {
        var o: [string]
        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(clang_tri)))
        if tr.isThumb() && !tr.isOSWindows() && !tr.isOSBinFormatMachO() {
            _fx_push(&o, "-mthumb")
        }

        return o
    }

    /// the language standard for a C/C++ input of kind `lang`
    /// (clang's -x name). cc1 always gets one (it has no default
    /// worth having for kairo's interop). Through the driver a C++
    /// input always gets --cxx-std too: clang's own default
    /// (gnu++17) predates the C++20 an interface needs, and a .cc
    /// and the Kairo TUs it links with agree on one standard. A C
    /// input gets --c-std only when the user named one, so it
    /// compiles under clang's default otherwise. IR, OpenCL and the
    /// rest take none.
    static fn language_std(const tgt:  TargetOptions,
                           const lang: string,
                           sp:         ClangSpelling) -> [string] {
        var o:  [string]
        var cc1          = sp == ClangSpelling::CC1
        // Headers too: a PCH built under another standard than the TUs that
        // include it does not load.
        var c_like = lang == "c"
            || lang == "cpp-output"
            || lang == "objective-c"
            || lang == "objective-c-cpp-output"
            || lang == "c-header"
            || lang == "objective-c-header"
        var cxx_like = lang == "c++"
            || lang == "c++-cpp-output"
            || lang == "objective-c++"
            || lang == "objective-c++-cpp-output"
            || lang == "c++-header"
            || lang == "objective-c++-header"
        if c_like && (cc1 || tgt.c_std_set) {
            _fx_push(&o, f"-std={tgt.c_std}")
        }

        if cxx_like {
            _fx_push(&o, f"-std={tgt.cxx_std}")
        }

        return o
    }

    /// header directories the user names for clang (-I, which is
    /// also a Kairo search dir, then --ffi-include and --cxx-include)
    /// and user macros for clang (--cxx-define / --cxx-undefine).
    /// Identical in both spellings.
    pub static fn preprocessor(@inout inv: CompilerInvocation) -> [string] {
        var o: [string]
        for var d in inv.clang_include_dirs() {
            _fx_push2(&o, "-I", d)
        }

        for *m in inv.cxx_macros {
            _fx_push(&o, *m)
        }

        return o
    }

    /// the optimization level and the vectorizers.
    ///
    /// cc1: the level as -O<n> (cc1's own parsing then sets
    /// everything that hangs off it in step), plus both vectorizers
    /// at every level above -O0 unless -fno-vectorize: cc1 leaves
    /// them off and the driver is what normally asks, and Kairo asks
    /// at every level, Oz included, unlike clang's
    /// shouldEnableVectorizerAtOLevel.
    ///
    ///          Driver: the level, and the vectorizers only when the user
    ///          said so; otherwise the driver's own per-level rule applies to
    ///          C/C++ inputs, as under clang.
    ///
    /// ### Parameters
    /// - `opt_size`: 0 none, 1 -Os, 2 -Oz.
    /// - `f_vectorize`: -1 unset, 0 -fno-vectorize, 1 -fvectorize.
    pub static fn optimization(opt_level:   i32,
                               opt_size:    i32,
                               f_vectorize: i32,
                               sp:          ClangSpelling) -> [string] {
        var o: [string]
        if opt_size == 2 {
            _fx_push(&o, "-Oz")
        } else if opt_size == 1 {
            _fx_push(&o, "-Os")
        } else {
            _fx_push(&o, f"-O{opt_level}")
        }

        if sp == ClangSpelling::CC1 {
            if f_vectorize != 0 && (opt_level > 0 || opt_size > 0) {
                _fx_push(&o, "-vectorize-loops")
                _fx_push(&o, "-vectorize-slp")
            }
        } else {
            if f_vectorize == 1 {
                _fx_push(&o, "-fvectorize")
                _fx_push(&o, "-fslp-vectorize")
            }

            if f_vectorize == 0 {
                _fx_push(&o, "-fno-vectorize")
                _fx_push(&o, "-fno-slp-vectorize")
            }
        }

        return o
    }

    /// -g and its modifiers, as DRIVER words. cc1 never gets these
    /// spelled by kairo: the driver picks CodeView or DWARF, the
    /// debugger tuning and the info kind per target, and the probe
    /// (probe_filter) carries its choice into cc1.
    pub static fn debug_driver(debug_info:    bool,
                               dwarf_version: i32,
                               macros:        bool,
                               embed:         bool) -> [string] {
        var o: [string]
        if !debug_info {
            return o
        }

        _fx_push(&o, "-g")
        if dwarf_version > 0 {
            _fx_push(&o, f"-gdwarf-{dwarf_version}")
        }

        if macros {
            _fx_push(&o, "-fdebug-macro")
        }

        if embed {
            _fx_push(&o, "-gembed-source")
        }

        return o
    }

    /// whether this build emits debug info: -g0 wins over -g
    /// wherever it sits.
    pub static fn debug_on(const cgo: CodeGenOptions) -> bool {
        return cgo.debug_info && !cgo.no_debug_info
    }

    /// the DWARF version to ask for, 0 for "the target's default".
    /// --dwarf-version always has a value (default 5), so it cannot say
    /// whether DWARF was asked for; on MSVC it is left out and the
    /// driver emits CodeView, which is what link.exe-style PDBs need.
    pub static fn dwarf_for(const cgo: CodeGenOptions, const triple: string) -> i32 {
        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        if tr.isWindowsMSVCEnvironment() {
            return 0
        }

        return cgo.dwarf_version
    }

    /// Whether -fdebug-macro goes to clang for `triple`. LLVM crashes emitting
    /// macro debug info for a Mach-O target (a null MCExpr fragment in
    /// DwarfDebug::endModule), so a Mach-O build keeps -g without the macro
    /// info instead of aborting. Linux, Windows and BSD targets are unaffected.
    pub static fn macros_for(const macros: bool, const triple: string) -> bool {
        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        return macros && !tr.isOSBinFormatMachO()
    }

    /// the whole clang DRIVER line for one C/C++ input of language
    /// `lang` (clang's -x name), minus the roots (the backend's
    /// sysroot_words), the action, the input and the output.
    ///
    /// The "clang's defaults, kairo flags override only when given"
    /// rule: every word here is something the user asked for, except
    /// --target, which is always the build's effective triple. The
    /// driver must never pick its own: it would choose the host's
    /// (glibc, msvc), and the C/C++ objects would not match the
    /// Kairo objects in the same link. --cxx-flags words go last, so
    /// they win.
    ///
    /// ### Parameters
    /// - `clang_tri`: the sysroot's own clang_triple (SYSROOT.toml), or ""
    ///   to derive it from `triple`.
    pub static fn to_driver(@inout inv:      CompilerInvocation,
                            const triple:    string,
                            const clang_tri: string,
                            const lang:      string,
                            missing_plugins: *[string]) -> [string] {
        var o:   [string]
        var *cgo          = &inv.codegen
        var *tgt          = &inv.target
        if clang_tri.is_empty() {
            _fx_push(
                &o,
                "--target=" + FlagTranslator::clang_triple(triple.copy()),
            )
        } else {
            _fx_push(
                &o,
                "--target=" + FlagTranslator::clang_triple(clang_tri.copy()),
            )
        }

        var line_tri = if (clang_tri.is_empty()) => (triple.copy()) else => clang_tri.copy()
        var line_elf = llvm::Triple(
            llvm::Triple::normalize(
                kairo::sref(FlagTranslator::clang_triple(line_tri.copy())),
            ),
        ).isOSBinFormatELF()
        for var a in FlagTranslator::isa_driver(FlagTranslator::clang_triple(line_tri)) {
            _fx_push(&o, a)
        }

        for var a in FlagTranslator::march_driver(*tgt) {
            _fx_push(&o, a)
        }

        for var a in FlagTranslator::target(*tgt, ClangSpelling::Driver) {
            _fx_push(&o, a)
        }

        for var a in FlagTranslator::language_std(*tgt, lang, ClangSpelling::Driver) {
            _fx_push(&o, a)
        }

        // A preprocessed .s goes straight to the assembler, which uses none of
        // the codegen / optimization words: kairo's own defaults (-O0,
        // -fno-stack-protector) would draw clang's "argument unused" warning on
        // every .s, which a plain clang line never prints. The user's
        // --cxx-flags still follow below, warned about exactly as clang would.
        var asm_only = lang == "assembler"
        if !asm_only {
            for var a in FlagTranslator::codegen(&inv, triple, ClangSpelling::Driver, missing_plugins) {
                _fx_push(&o, a)
            }

            // clang then refuses a long double in a C input, where
            // -msoft-float alone stops the backend: LLVM has no soft x87
            // format. With no OS only: a C library's <math.h> has inline
            // functions that take one.
            if inv.soft_float() && lang == "c" && tgt->no_os() {
                _fx_push(&o, "-mno-x87")
            }

            // Kairo's own objects are always PIC (cc1's default relocation
            // model, no PIE), the driver's default for a C/C++ input on ELF
            // is PIE: in a --shared link its globals then take PC32
            // relocations a shared object can't hold. Only when the user
            // chose no PIC model; --cxx-flags below still wins. Mach-O is
            // always PIC and clang rejects -fPIC for COFF.
            if inv.linker.shared && line_elf && tgt->pic_level == 0 && cgo->f_pic == -1 {
                _fx_push(&o, "-fPIC")
            }

            // A C/C++ input that includes Kairo (a `.k`, or a header
            // --emit-headers wrote) declares i256 / u512 as _BitInt(256) /
            // unsigned _BitInt(512), the types the Kairo objects were
            // compiled with: no other spelling keeps their mangled names, the
            // inline bodies' arithmetic, or 32-bit Arm's calling convention,
            // which passes a 64-byte struct in registers and the _BitInt by
            // reference. Where clang's default cap is below 512 (AArch64,
            // 32-bit Arm, WebAssembly) it is raised to Kairo's; a wider
            // default stays, so no C/C++ input loses a width clang accepts.
            if tgt->bitint_max_width != 0 && tgt->bitint_max_width < 512 {
                _fx_xclang(&o, "-fexperimental-max-bitint-width=512")
            }

            var osz: i32 = 0
            if cgo->opt_size_z {
                osz = 2
            } else if cgo->opt_size {
                osz = 1
            }

            for var a in FlagTranslator::optimization(cgo->opt_level, osz, cgo->f_vectorize, ClangSpelling::Driver) {
                _fx_push(&o, a)
            }
        }

        for var a in FlagTranslator::debug_driver(FlagTranslator::debug_on(*cgo), FlagTranslator::dwarf_for(*cgo, triple),
                                                      FlagTranslator::macros_for(cgo->debug_macros, triple), cgo->embed_source) {
            _fx_push(&o, a)
        }

        for var a in FlagTranslator::warnings(inv.diag, ClangSpelling::Driver) {
            _fx_push(&o, a)
        }

        for var a in FlagTranslator::preprocessor(&inv) {
            _fx_push(&o, a)
        }

        // clang claims a link word on its link job. kcc compiles each input
        // with -c and links through its own lld, so on a run that links the
        // words that link already meets (_fx_link_met) stay off the compile
        // line: clang would warn them unused there. A run that stops before
        // the link keeps them, warned about as `clang -c` does.
        var links           = inv.plans_link()
        var given: [string]
        for *a in cgo->cxx_flags {
            if links && _fx_link_met(*a) {
                continue
            }

            given.push(a->copy())
        }

        if cgo->clang_cl() {
            return FlagTranslator::cl_line(o, given)
        }

        for *a in given {
            _fx_push(&o, (*a))
        }

        return o
    }

    /// ends a /Tc or /Tp input's language before the next input, back to
    /// /TC's or /TP's (`lang`) or the extension's; nothing when no input
    /// follows it, so no -x is left trailing.
    static fn _cl_end_tc(@inout out: [string], @inout pending: bool, const lang: string) {
        if !pending {
            return
        }

        out.push("-x")
        out.push(if (lang.is_empty()) => ("none") else => lang.copy())
        pending = false
    }

    /// `w` as a clang-cl word: clang-cl reads a /clang: word with clang's
    /// own options, so kairo's words keep the one spelling on both lines.
    pub static fn cl_word(const w: string) -> string {
        return "/clang:" + w
    }

    /// a clang-cl line: kairo's words `mine` through /clang:, then the
    /// user's clang-cl words `user` as given.
    ///
    /// clang-cl appends every /clang: word after the line's own words, so
    /// a kairo word the user's words also decide would win over them: the
    /// level (-O, against /O1 /O2 /Od /Ox ...) and the standard (-std=,
    /// against /std:) are left to the user's words when there are any.
    pub static fn cl_line(mine: [const string;], const user: [string]) -> [string] {
        var user_opt = false
        var user_std = false
        for const *u in user {
            if u->size() < 2 || (u->data()[0] != ('/' as u8) && u->data()[0] != ('-' as u8)) {
                continue
            }

            if u->data()[1] == ('O' as u8) {
                user_opt = true
            }

            if (*u)[1..].starts_with("std:") {
                user_std = true
            }
        }

        var o: [string]
        for const *w in mine {
            if user_opt && w->starts_with("-O") {
                continue
            }

            if user_std && w->starts_with("-std=") {
                continue
            }

            o.push(FlagTranslator::cl_word(*w))
        }

        for const *u in user {
            o.push(u->copy())
        }

        return o
    }

    /// the diagnostic policy for clang-sourced diagnostics: the bulk
    /// switches by their clang names, and each C-code the user
    /// allowed, enabled, denied or forbade, as its clang warning group.
    /// cc1 and the driver spell these the same.
    ///   allow  -> -Wno-<grp>   deny/forbid -> -Werror=<grp> (cc1: -W<grp>)
    ///   warn   -> -W<grp>
    /// Native (non-C) codes are skipped; the emit layer governs them.
    /// On kairo's own line a denied code is only turned on: the emit layer makes
    /// the error, after ClangDiagAdapter has dropped what is not the user's
    pub static fn warnings(const d: DiagnosticOptions, sp: ClangSpelling) -> [string] {
        var out: [string]
        if d.suppress_warnings {
            out.push("-w")
        }

        if d.wall {
            out.push("-Wall")
        }

        if d.wextra {
            out.push("-Wextra")
        }

        if d.wpedantic {
            out.push("-Wpedantic")
        }

        // --Werror makes a C/C++ input's warnings errors, as clang's -Werror
        // would. Not on kairo's own line: clang's warnings about Kairo's
        // lowered C++ are not the user's to fix, and that line never had it.
        if sp == ClangSpelling::Driver && d.warnings_as_errors {
            out.push("-Werror")
        }

        // Kairo's own lowered C++ needs _BitInt wider than clang's default
        // cap; a C/C++ input gets it only where that default is lower
        // (to_driver).
        if sp == ClangSpelling::CC1 {
            out.push("-fexperimental-max-bitint-width=512")
        }

        for const *c in d.allow_list {
            if _fx_is_clang_code(*c) {
                var g = clang_diag_group(_fx_code_number(*c))
                if !g.is_empty() {
                    out.push(f"-Wno-{g}")
                }
            }
        }

        for const *c in d.warn_list {
            if _fx_is_clang_code(*c) {
                var g = clang_diag_group(_fx_code_number(*c))
                if !g.is_empty() {
                    out.push(f"-W{g}")
                }
            }
        }

        var deny = if (sp == ClangSpelling::CC1) => ("-W") else => "-Werror="
        for const *c in d.deny_list {
            if _fx_is_clang_code(*c) {
                var g = clang_diag_group(_fx_code_number(*c))
                if !g.is_empty() {
                    out.push(f"{deny}{g}")
                }
            }
        }

        for const *c in d.forbid_list {
            if _fx_is_clang_code(*c) {
                var g = clang_diag_group(_fx_code_number(*c))
                if !g.is_empty() {
                    out.push(f"{deny}{g}")
                }
            }
        }

        return out
    }

    /// The codes of the warnings in the clang group a denied or forbidden
    /// `code` names. A diagnostic has the code of its own group, so C1098
    /// (unused) alone would match no unused variable (C1120)
    pub static fn group_codes(const code: string) -> [string] {
        var out: [string]
        if !_fx_is_clang_code(code) {
            return out
        }

        for *g in clang_group_options(clang_diag_group(_fx_code_number(code))) {
            var num = clang_diag_number(g->copy())
            if num != 0 {
                out.push(f"C{num}")
            }
        }

        return out
    }

    /// true for a cc1 word of the debug-info format the probe keeps
    /// (kind, DWARF version, debugger tuning, CodeView, macros, embedded
    /// source, compilation dir); a compile that must carry no debug info
    /// drops exactly these.
    pub static fn is_debug_info_word(const a: string) -> bool {
        return a == "-gcodeview"
            || a == "-debug-info-macro"
            || a == "-gembed-source"
            || a.starts_with("-debug-info-kind=")
            || a.starts_with("-dwarf-version=")
            || a.starts_with("-debugger-tuning=")
            || a.starts_with("-fdebug-compilation-dir=")
    }

    /// ## the target probe

    /// the clang driver words a Kairo TU compiles with, for the target
    /// probe: the user's own (--cxx-flags, kcc's clang-only words) that
    /// change how code is generated, and -fno-builtin when `no_libc` says
    /// the build has no C library to call. clang's driver turns them into
    /// cc1 words there, so no spelling is copied here, and probe_filter
    /// keeps what they became.
    ///
    /// - the relocation model (-fPIE, -fpic, -fno-pic, ...), sanitizers
    ///   (-fsanitize=, -fno-sanitize=, -fsanitize-*), OpenMP (-fopenmp*),
    ///   -fno-builtin and -fno-builtin-<name>.
    /// - -ffreestanding as -fno-builtin: no call to a C library function is
    ///   formed from a loop or folded away, as in a freestanding C TU. Not
    ///   -ffreestanding itself: it also makes __STDC_HOSTED__ 0, which
    ///   switches the C and C++ library headers a Kairo TU includes to their
    ///   freestanding halves.
    /// - -f[no-]standalone-debug (and its -flimit-debug-info spelling): whether
    ///   every unit describes each type it names in full, the default of
    ///   Apple's targets, or leaves a class to the object that holds its
    ///   constructor.
    /// - -mmcu: on AVR the probe's -target-cpu is the MCU, and without it
    ///   the driver warns that no microcontroller was named.
    ///
    /// Every other clang word stays the C/C++ inputs' alone.
    pub static fn tu_driver_words(const user: [string], no_libc: bool) -> [string] {
        var o:        [string]
        var nobuiltin          = no_libc
        var mmcu_next          = false
        for const *w in user {
            if mmcu_next || w->starts_with("-mmcu=") || *w == "-mmcu" {
                _fx_push(&o, *w)
            } else if *w == "-ffreestanding" {
                nobuiltin = true
            } else if _fx_is_pic_word(*w)
                || w->starts_with("-fsanitize")
                || w->starts_with("-fno-sanitize")
                || w->starts_with("-fopenmp")
                || w->starts_with("-fno-openmp")
                || w->starts_with("-fno-builtin")
                || *w == "-fstandalone-debug"
                || *w == "-fno-standalone-debug"
                || *w == "-flimit-debug-info"
                || *w == "-fno-limit-debug-info" {
                _fx_push(&o, *w)
            }

            mmcu_next = *w == "-mmcu"
        }

        if nobuiltin && !("-fno-builtin" in o) {
            _fx_push(&o, "-fno-builtin")
        }

        return o
    }

    /// Whether a word of `words` that reaches the Kairo TUs (tu_driver_words)
    /// can put the line of a token into an object without -g, as a sanitizer
    /// does whose checks report their place. Every word not known to hold none
    /// counts: the relocation model, the -fno- words and -mmcu are known
    pub static fn tu_words_hold_lines(const words: [string]) -> bool {
        for const *w in FlagTranslator::tu_driver_words(words, false) {
            if w->starts_with("-f") && !w->starts_with("-fno-") && !_fx_is_pic_word(*w) {
                return true
            }
        }

        return false
    }

    /// ## link words

    /// the words of `user` whose request kcc's link meets as it is
    /// (_fx_link_met).
    pub static fn link_met_words(const user: [string]) -> [string] {
        var o: [string]
        for const *w in user {
            if _fx_link_met(*w) {
                o.push(w->copy())
            }
        }

        return o
    }

    /// What kcc's clang-only words (`user`) ask of the link, as kairo words
    /// appended to `out`; they stay clang's for the C/C++ compiles too.
    ///
    /// - -fsanitize=address and =thread: -fsanitize-address and
    ///   -fsanitize-thread, so the link adds that runtime
    ///   (Toolchain::_find_sanitizer_rt) and names it when the toolchain has
    ///   none. A link cannot honour any other sanitizer (no runtime of its
    ///   own), except those that need none: cfi, kcfi, shadow-call-stack,
    ///   fuzzer-no-link, and any sanitizer under -fsanitize-trap.
    /// - -flto, -flto=thin|full|auto|jobserver, -fno-lto: --lto=, with
    ///   auto and jobserver as full, as clang reads them.
    /// - -pthread: -l pthread, unless the link names no default libraries
    ///   (a word of `out` says so) or the target has its threads in the C
    ///   library (_links_pthread), as clang adds -lpthread.
    /// - -stdlib=: the toolchain links its own libc++ only, so any other
    ///   library is refused, on a run that links or not.
    /// - -fuse-ld= with any value but lld, a path included, and --ld-path=:
    ///   the link is the bundled lld alone, so a request for another linker is
    ///   refused on a run that links; a run that stops before the link keeps
    ///   clang's behaviour, as does an empty -fuse-ld=.
    ///
    /// `links` is whether the run links.
    ///
    /// ### Returns
    /// false with `error` set when a word cannot be honoured.
    pub static fn link_words(const user:   [string],
                             links:        bool,
                             @inout out:   [string],
                             @inout error: string) -> bool {
        var asan             = false
        var tsan             = false
        var trap             = false
        var pthread          = false
        var lto              = ""
        var others: [string]
        for const *w in user {
            var s = w->copy()
            if s.starts_with("-fsanitize=") || s.starts_with("-fno-sanitize=") {
                var on          = s.starts_with("-fsanitize=")
                var skip: usize = if on => (11) else => 14
                for const *n in split(s[skip..].copy(), (',' as u8), false) {
                    if *n == "address" {
                        asan = on
                    } else if *n == "thread" {
                        tsan = on
                    } else {
                        var kept: [string]
                        for const *o in others {
                            if *o != *n {
                                kept.push(o->copy())
                            }
                        }

                        if on {
                            kept.push(n->copy())
                        }

                        others = kept
                    }
                }
            } else if s.starts_with("-fsanitize-trap")
                || s == "-fsanitize-undefined-trap-on-error" {
                trap = true
            } else if s == "-pthread" {
                pthread = true
            } else if s == "-fno-lto" {
                lto = "off"
            } else if s.starts_with("-flto=") {
                var v = s[6..].copy()
                if v == "auto" || v == "jobserver" {
                    v = "full"
                }

                if v != "full" && v != "thin" {
                    (error) = f"unsupported argument '{v}' to option '-flto='"
                    return false
                }

                lto = v.copy()
            } else if links
                && (s.starts_with("-fuse-ld=") && s != "-fuse-ld=" && s != "-fuse-ld=lld"
                    || s.starts_with("--ld-path=")) {
                (error) = f"{s}: the toolchain links only with its bundled lld, so a request for another linker cannot be honoured; remove {s} (-fuse-ld=lld is accepted)"
                return false
            } else if s.starts_with("-stdlib=") {
                var v = s[8..].copy()
                if v != "libc++" {
                    (error) = f"-stdlib={v}: the toolchain's C++ library is its own libc++, so a C++ library built against {v} cannot be linked with it; build that library with kcc or use its C API"
                    return false
                }
            }
        }

        if links && !trap {
            for const *n in others {
                if n->starts_with("cfi")
                    || *n == "kcfi"
                    || *n == "shadow-call-stack"
                    || *n == "fuzzer-no-link" {
                    continue
                }

                var nm = n->copy()
                (error) = f"-fsanitize={nm}: the link has the runtimes of address and thread only, and {nm} needs one it does not have; link without it, or add -fsanitize-trap so it needs none"
                return false
            }
        }

        if asan {
            out.push("-fsanitize-address")
        }

        if tsan {
            out.push("-fsanitize-thread")
        }

        if !lto.is_empty() {
            out.push("--lto=" + lto)
        }

        if pthread && !("--no-default-libs" in out) && FlagTranslator::_links_pthread(out) {
            out.push("-l")
            out.push("pthread")
        }

        return true
    }

    /// Whether clang's link for the target of kairo words `kw` (the host's
    /// without a --target=) names -lpthread for -pthread. macOS, MSVC and
    /// Android have threads in the C library, and the last two no such
    /// library to find.
    priv static fn _links_pthread(const kw: [string]) -> bool {
        var triple = kairo::std::from_std_string<string>(
            llvm::sys::getProcessTriple(),
        )

        for const *w in kw {
            if w->starts_with("--target=") {
                var s = w->copy()
                triple = s[9..].copy()
            }
        }

        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        return (tr.isOSLinux() && !tr.isAndroid())
            || tr.isWindowsGNUEnvironment()
            || tr.isOSFreeBSD()
            || tr.isOSNetBSD()
            || tr.isWasm()
    }

    /// whether tu_driver_words chose a relocation model (probe_filter's `pic`).
    pub static fn names_pic(const words: [string]) -> bool {
        for const *w in words {
            if _fx_is_pic_word(*w) {
                return true
            }
        }

        return false
    }

    /// the cc1 words the driver probe line is filtered down to: the
    /// ones that decide the TARGET (CPU, features, ABI, float ABI,
    /// char signedness, exception and unwind model, MSVC language
    /// mode, debug format), never the rest of the driver's choices.
    ///
    /// The probe runs clang's driver once per triple because cc1 has
    /// no defaults of its own for any of these, and a table here
    /// would drift from clang. See ClangBackend::_driver_target_args
    /// for why each group is taken.
    ///
    /// The probe also carries the user's compile-time clang words
    /// (tu_driver_words), and their cc1 words are kept: the sanitizer,
    /// OpenMP and no-builtin families, which a probe without them never
    /// has, and the relocation model when `pic` says one of those words
    /// chose it. The driver puts its own PIE default on every Linux line,
    /// so that one is only the user's when they named a PIC model.
    pub static fn probe_filter(cc1: [const string;], pic: bool) -> [string] {
        var out: [string]
        // Flags taking their value as the next word.
        var paired = llvm::SmallVector<string, 8>()
        paired.push_back("-target-cpu")
        paired.push_back("-tune-cpu")
        paired.push_back("-target-feature")
        paired.push_back("-target-abi")
        paired.push_back("-mfloat-abi")
        var exact = llvm::SmallVector<string, 16>()
        exact.push_back("-msoft-float")
        exact.push_back("-fno-signed-char")
        exact.push_back("-fno-use-cxa-atexit")
        exact.push_back("-fno-use-init-array")
        exact.push_back("-fms-extensions")
        exact.push_back("-fms-compatibility")
        exact.push_back("-fms-volatile")
        exact.push_back("-fdelayed-template-parsing")
        // Flags with their value joined by `=`.
        var joined = llvm::SmallVector<string, 8>()
        joined.push_back("-exception-model=")
        joined.push_back("-funwind-tables=")
        joined.push_back("-fms-compatibility-version=")
        joined.push_back("-fgnuc-version=")
        // what the user's clang words become (tu_driver_words)
        joined.push_back("-fsanitize")
        joined.push_back("-fno-sanitize")
        joined.push_back("-fopenmp")
        joined.push_back("-fno-builtin")
        if pic {
            paired.push_back("-mrelocation-model")
            paired.push_back("-pic-level")
            exact.push_back("-pic-is-pie")
        }

        for var i: usize = 0; i < cc1.size(); ++i {
            var a    = cc1[i].copy()
            var took = false
            if FlagTranslator::is_debug_info_word(a) {
                out.push(a.copy())
                continue
            }

            for *p in paired {
                if a == *p && i + 1 < cc1.size() {
                    out.push(a.copy())
                    out.push(cc1[i + 1].copy())
                    i += 1
                    took = true
                    break
                }
            }

            if took {
                continue
            }

            for *p in exact {
                if a == *p {
                    out.push(a.copy())
                    took = true
                    break
                }
            }

            if took {
                continue
            }

            for *p in joined {
                if a.starts_with(*p) {
                    out.push(a.copy())
                    break
                }
            }
        }

        return out
    }

    /// ## reverse: a clang driver command line as kairo words

    /// splits a clang driver command line into kairo CLI words and the
    /// clang words kairo has no flag for.
    ///
    /// Tokenized by clang's own option table, so every clang
    /// spelling of an option (-Ifoo, -I foo, -I=foo, --target x,
    /// --target=x) is one Arg; matched on the option's prefixed
    /// name against _fx_reverse_rows. Positional inputs pass
    /// through as kairo words in place, so -x keeps applying to the
    /// inputs after it. The kairo words are meant for the ordinary
    /// kairo parser (Command); the clang-only words reach C/C++
    /// compiles verbatim, and the code-generation ones among them
    /// Kairo's own compiles too (tu_driver_words).
    ///
    /// ### Parameters
    /// - `argv`: the clang command line WITHOUT argv[0].
    /// - `cl`: the line is clang-cl's (`--driver-mode=cl`). It is
    ///   tokenized by clang-cl's options, both spellings (`/c`, `-c`),
    ///   and a clang-cl option that is an alias of a clang one (`/c`,
    ///   `/I`, `/D`) translates as that option. The clang-cl options
    ///   that name what kairo decides itself become kairo words: `/Fo`
    ///   and `/Fe` the output (`/Fo<dir>/` the directory objects are kept
    ///   in, named <stem>.obj as clang-cl names them), `/Tc` `/Tp` `/TC` `/TP`
    ///   an input's language, `/link` and the words after it the link's.
    ///   The rest stay clang words, in the user's spelling.
    /// - `every_std`: every -std= word stays in `clang_only` too, in its
    ///   place, so the C/C++ compiles read the line's standards as clang
    ///   does: the last one (-std= or -ansi) wins, and one of the wrong
    ///   language for an input is clang's error.
    ///
    /// ### Returns
    /// false when clang's table reports a missing value, or a clang-cl
    /// form kcc cannot honour; `error` says which.
    pub static fn from_driver(@inout argv:       [string],
                              @inout kairo_out:  [string],
                              @inout clang_only: [string],
                              @inout error:      string,
                              cl:                bool = false,
                              every_std:         bool = false) -> bool {
        var rows = _fx_reverse_rows()
        // A view's bytes are copied into its CString; keep holds the copies while
        // cargv points into them.
        var keep:  [CString]
        var cargv: llvm::SmallVector<kairo::std::ConstPtr<c_char>, 8>
        for var i: usize = 0; i < argv.size(); ++i {
            keep.push(argv[i].c_str())
            cargv.push_back(keep[i])
        }

        var missing_idx: u32 = 0
        var missing_cnt: u32 = 0
        var *table           = &clang::getDriverOptTable()
        // The plain driver's options only: without the mask, clang-cl's
        // spellings (/O, which also answers to -O) match too. A clang-cl
        // line takes clang-cl's options alone, as clang-cl reads it.
        var vis = llvm::opt::Visibility((clang::options::ClangOption as u32))
        if cl {
            vis = llvm::opt::Visibility((clang::options::CLOption as u32))
        }

        var args = table->ParseArgs(
            llvm::ArrayRef<unsafe *const c_char>(cargv),
            &missing_idx,
            &missing_cnt,
            vis,
        )

        if missing_cnt > 0 {
            var w = argv[missing_idx as usize].copy()
            (error) = f"clang option '{w}' is missing its value"
            return false
        }

        // /TC and /TP name the language of every input, wherever they sit;
        // kairo's -x names it for the inputs after it, so it goes first.
        var cl_lang  = ""
        var cl_reset = false
        if cl {
            var lit  = args.begin()
            var lend = args.end()
            while lit != lend {
                var lps = (*lit)->getOption().getPrefixedName()
                var ln = string(
                    unsafe ((lps.data() as unsafe *const u8) as *const u8),
                    lps.size(),
                )

                if ln == "/TC" {
                    cl_lang = "c"
                } else if ln == "/TP" {
                    cl_lang = "c++"
                }

                ++lit
            }

            if !cl_lang.is_empty() {
                kairo_out.push("-x")
                kairo_out.push(cl_lang.copy())
            }
        }

        var it  = args.begin()
        var end = args.end()
        while it != end {
            var unsafe *a  = *it
            var        opt = a->getOption()
            var        psr = opt.getPrefixedName()
            var pname = string(
                unsafe ((psr.data() as unsafe *const u8) as *const u8),
                psr.size(),
            )

            var nval = a->getNumValues()

            // `--` (the table's one remaining-args option) holds the words
            // after it as its values, every one an input even if it reads as
            // an option: under clang-cl a macOS home path is otherwise /U.
            var kind = opt.getKind()
            if kind == llvm::opt::Option::InputClass
                || kind == llvm::opt::Option::RemainingArgsClass {
                for var k: u32 = 0; k < nval; ++k {
                    FlagTranslator::_cl_end_tc(&kairo_out, &cl_reset, cl_lang)
                    kairo_out.push(
                        string(
                            unsafe ((a->getValue(k) as unsafe *const u8) as *const u8),
                        ),
                    )
                }

                ++it
                continue
            }

            if cl {
                var v = ""
                if nval > 0 {
                    v = string(
                        unsafe ((a->getValue(0) as unsafe *const u8) as *const u8),
                    )
                }

                if pname == "/TC" || pname == "/TP" {
                    ++it
                    continue
                }

                // The object (/Fo) and the executable (/Fe) are kairo's -o.
                if pname == "/Fo" || pname == "/Fe" {
                    var last = if (v.is_empty()) => (0 as u8) else => v.data()[v.size() - 1]
                    var dir = last == ('/' as u8) || last == ('\\' as u8)
                    // /Fo<dir>/ puts each object at <dir>/<stem>.obj: kairo's
                    // directory for kept objects, which it creates.
                    if pname == "/Fo" && dir {
                        kairo_out.push("--cache-dir=" + v)
                        ++it
                        continue
                    }

                    if v.is_empty() || dir {
                        (error) = f"clang-cl option '{pname}' names a directory; kcc needs the output file's name"
                        return false
                    }

                    kairo_out.push("-o")
                    kairo_out.push(v)
                    ++it
                    continue
                }

                // One input in a named language; the inputs after it keep
                // /TC's or /TP's, or their extension's.
                if pname == "/Tc" || pname == "/Tp" {
                    kairo_out.push("-x")
                    kairo_out.push(if (pname == "/Tc") => ("c") else => "c++")

                    kairo_out.push(v)
                    cl_reset = true
                    ++it
                    continue
                }
            }

            // -std= is the one row that splits on its value: kairo keeps a C
            // and a C++ standard apart, clang has one flag for both.
            // A standard kairo has no choice for (c++17, c18, iso9899:1999)
            // stays clang's: the C/C++ inputs still get it, kairo's own code
            // keeps its own.
            if pname == "-std=" {
                var v = string(
                    unsafe ((a->getValue(0) as unsafe *const u8) as *const u8),
                )

                var is_cxx = "++" in v
                var known  = true
                if is_cxx && _fx_known_cxx_std(v) {
                    kairo_out.push(f"--cxx-std={v}")
                } else if !is_cxx && _fx_known_c_std(v) {
                    kairo_out.push(f"--c-std={v}")
                } else {
                    known = false
                }

                if every_std || !known {
                    clang_only.push(f"-std={v}")
                }

                ++it
                continue
            }

            // -W<x> is one clang option for every warning name; only the
            // bulk switches kairo spells (--Wall ...) are kairo's, the rest
            // name clang warning groups and stay clang's.
            if pname == "-W" && nval > 0 {
                var w = string(
                    unsafe ((a->getValue(0) as unsafe *const u8) as *const u8),
                )

                if w == "all" || w == "extra" || w == "pedantic" || w == "error" {
                    kairo_out.push(f"--W{w}")
                    ++it
                    continue
                }

                // Undoes the -Werror before it, which clang never sees
                if w == "no-error" {
                    var kept: [string]
                    for *k in kairo_out {
                        if *k != "--Werror" {
                            kept.push(k->copy())
                        }
                    }

                    kairo_out = kept
                }
            }

            // -ferror-limit= caps clang's errors on a C/C++ input and kairo's
            // own error budget on every diagnostic that reaches the engine
            // (clang's included): both get it, or `=0` still stops at
            // --cmax-errors' default.
            if pname == "-ferror-limit=" && nval > 0 {
                var v = string(
                    unsafe ((a->getValue(0) as unsafe *const u8) as *const u8),
                )

                kairo_out.push(f"--cmax-errors={v}")
                clang_only.push(f"-ferror-limit={v}")
                ++it
                continue
            }

            var hit = false
            for *row in rows {
                if row->clang != pname {
                    continue
                }

                hit = true
                if row->shape == RevShape::Flag {
                    // A row may stand for more than one kairo word (-gdwarf-4).
                    var cur        = ""
                    var run: usize = 0
                    for var k: usize = 0; k < row->kairo.size(); ++k {
                        if row->kairo.data()[k] == (' ' as u8) {
                            cur += row->kairo[run..k]
                            kairo_out.push(cur)
                            cur = ""
                            run = k + 1
                        }
                    }

                    cur += row->kairo[run..]
                    if !cur.is_empty() {
                        kairo_out.push(cur)
                    }
                } else if row->shape == RevShape::LdPair {
                    kairo_out.push(row->kairo.copy() + pname)
                    if nval > 0 {
                        kairo_out.push(
                            row->kairo.copy() + string(
                                unsafe ((a->getValue(0) as unsafe *const u8) as *const u8),
                            ),
                        )
                    }
                } else if row->shape == RevShape::Commas {
                    for var k: u32 = 0; k < nval; ++k {
                        kairo_out.push(
                            row->kairo.copy() + string(
                                unsafe ((a->getValue(k) as unsafe *const u8) as *const u8),
                            ),
                        )
                    }
                } else {
                    var v = ""
                    if nval > 0 {
                        v = string(
                            unsafe ((a->getValue(0) as unsafe *const u8) as *const u8),
                        )
                    }

                    if row->shape == RevShape::ValueSep {
                        kairo_out.push(row->kairo.copy())
                        kairo_out.push(v)
                    } else {
                        kairo_out.push(row->kairo.copy() + v)
                    }
                }

                break
            }

            if !hit {
                // Rendered back exactly as clang would hand it to itself.
                // An alias renders as the option it stands for, which may
                // be a spelling the driver does not take (clang-cl's
                // options, and -Xmicrosoft-* as /winsysroot): the user's
                // own word goes back instead.
                var        rendered: llvm::opt::ArgStringList
                var unsafe *orig                              = a->getAlias()
                var        plain                              = (clang::options::ClangOption as u32)
                if orig != &null && (cl || !opt.hasVisibilityFlag(plain)) {
                    orig->render(args, &rendered)
                } else {
                    a->render(args, &rendered)
                }

                for var k: usize = 0; k < rendered.size(); ++k {
                    clang_only.push(
                        string(
                            unsafe ((rendered[k] as unsafe *const u8) as *const u8),
                        ),
                    )
                }
            }

            ++it
        }

        return true
    }
}
