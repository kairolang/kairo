/// --- The Kairo Project --------------------- Interop/Clang/Subtarget.k --- ///
///
///   What the backend's target description says about a feature set: which
///   features a CPU and a feature list turn on, which names a target has,
///   whether a function fuses a multiply and an add of a float type, and the
///   `arch=` levels of the function target attribute.
///
///   \detail
///     Every answer is asked of the backend (MCSubtargetInfo, made for the
///     triple, a CPU and `+name` feature words), so implication (`avx2` gives
///     `avx` and `sse4.2`) and validity are LLVM's. The one table Kairo keeps
///     is the `arch=` levels': each row is checked against the bundled LLVM by
///     check_target_levels, which --check-target-levels prints.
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
ffi "c++" import "llvm/MC/MCSubtargetInfo.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/TargetParser/LoongArchTargetParser.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/TargetParser/X86TargetParser.h"
ffi "c++" import "Native/LlvmCompat.hh" // feature_key
ffi "c++" import "Native/Subtarget.hh" // riscv_arch_features
ffi "c++" import "Native/Types.hh"
ffi "c++" import "string"
ffi "c++" import "vector"

import Support::Ascii::{
    split,
    string_from_ref,
}

/// The architecture families the target attribute and its levels tell apart.
pub enum TargetFamily derives u8 {
    X86,
    AArch64,
    Arm,
    RiscV64,
    RiscV32,
    Wasm,
    Ppc,
    S390x,
    Mips,
    LoongArch,
    Other,
}

/// `triple`'s family.
pub fn target_family(const triple: string) -> TargetFamily {
    var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
    if tt.isX86() {
        return TargetFamily::X86
    }

    if tt.isAArch64() {
        return TargetFamily::AArch64
    }

    if tt.isARM() || tt.isThumb() {
        return TargetFamily::Arm
    }

    if tt.isRISCV64() {
        return TargetFamily::RiscV64
    }

    if tt.isRISCV32() {
        return TargetFamily::RiscV32
    }

    if tt.isWasm() {
        return TargetFamily::Wasm
    }

    if tt.isPPC() {
        return TargetFamily::Ppc
    }

    if tt.isSystemZ() {
        return TargetFamily::S390x
    }

    if tt.isMIPS() {
        return TargetFamily::Mips
    }

    if tt.isLoongArch() {
        return TargetFamily::LoongArch
    }

    return TargetFamily::Other
}

/// `triple`'s architecture as a message names it (`x86-64`, `aarch64`).
pub fn target_arch_name(const triple: string) -> string {
    var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
    if tt.getArch() == llvm::Triple::ArchType::x86_64 {
        return "x86-64"
    }

    return string_from_ref(tt.getArchName())
}

/// The backend's subtarget for `triple`, `cpu` and the comma-separated
/// feature words `feats` (`+avx2,-sse4.1`), or null when the backend has no
/// target for the triple. The caller deletes it.
priv fn _make(const triple: string,
              const cpu:    string,
              const feats:  string) -> unsafe *llvm::MCSubtargetInfo {
    var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
    var err: cxx::std::string
    var unsafe *t = llvm::TargetRegistry::lookupTarget(tt, &err)
    if t == &null {
        return &null
    }

    // clang's ARM frontend reads +soft-float-abi and drops it before the
    // backend (ARMTargetInfo::initFeatureMap): no ARM subtarget defines it,
    // and createMCSubtargetInfo warns on stderr for a feature it does not
    // know.
    var kept = ""
    for var w in split(feats, ',' as u8, false) {
        if w != "+soft-float-abi" {
            kept = join_words(kept, w)
        }
    }

    return t->createMCSubtargetInfo(tt, kairo::sref(cpu), kairo::sref(kept))
}

/// Whether the backend has a target for `triple`: with none, nothing here
/// can answer, and a check that needs an answer stands down.
pub fn subtarget_available(const triple: string) -> bool {
    var unsafe *sti = _make(triple, "", "")
    if sti == &null {
        return false
    }

    @cxx::delete sti
    return true
}

/// Every feature name `sti`'s target defines.
priv fn _names(sti: unsafe *const llvm::MCSubtargetInfo) -> [string] {
    var out: [string]
    var all           = sti->getAllProcessorFeatures()
    for fi in 0..all.size() {
        var unsafe *fk = kairo::llvm_compat::feature_key(unsafe &all[fi])
        out.push(string(unsafe ((fk as unsafe *const u8) as *const u8)))
    }

    return out
}

/// Every feature name the backend's `triple` target defines; empty when
/// the backend has no target for it.
pub fn subtarget_feature_names(const triple: string) -> [string] {
    var unsafe *sti = _make(triple, "", "")
    if sti == &null {
        var none: [string]
        return none
    }

    finally {
        @cxx::delete sti
    }

    return _names(sti)
}

/// Whether the backend's `triple` target has a CPU named `cpu`.
pub fn subtarget_knows_cpu(const triple: string, const cpu: string) -> bool {
    var unsafe *sti = _make(triple, "", "")
    if sti == &null {
        return false
    }

    finally {
        @cxx::delete sti
    }

    return sti->isCPUStringValid(kairo::sref(cpu))
}

/// Every feature the subtarget of `triple`, `cpu` and `feats` has on, in
/// the backend's own names, sorted; empty when the backend has no target.
pub fn subtarget_features(const triple: string,
                          const cpu:    string,
                          const feats:  string) -> [string] {
    var        out: [string]
    var unsafe *sti          = _make(triple, cpu, feats)
    if sti == &null {
        return out
    }

    finally {
        @cxx::delete sti
    }

    for var n in _names(sti) {
        var on = "+" + n
        if sti->checkFeatures(kairo::sref(on)) {
            out.push(n.copy())
        }
    }

    out.sort()
    return out
}

/// The words to write after the feature words `feats` so that every reader
/// of the line reaches the subtarget reading `feats` in order gives, which
/// is what Sema asks (subtarget_features): later words win, and each word
/// brings its implications (`+vfp4` turns on `fp16`, `-fp16` turns `vfp4`
/// off). clang does not read them that way. It keeps each name's last word
/// and hands the backend the survivors sorted, every `+` before every `-`,
/// so a driver default `-fp16` or `-vfp4d16` ahead of the user's `+vfp4`
/// still clears vfp4 in the backend. One word per name whose last word
/// disagrees with the in-order result, and per unnamed feature the in-order
/// result moved off the CPU's own value. After them the line is closed
/// under implication, so any order of applying it gives the same set, and
/// reading the fixed line in order still gives that set too.
pub fn feature_fixups(const triple: string, const cpu: string, const feats: string) -> [string] {
    var out:   [string]
    var on              = subtarget_features(triple, cpu, feats)
    var base            = subtarget_features(triple, cpu, "")
    var known           = subtarget_feature_names(triple)
    var names: [string]
    var last:  [bool]
    for var w in split(feats, ',' as u8, false) {
        if w.size() < 2 || (w.data()[0] != ('+' as u8) && w.data()[0] != ('-' as u8)) {
            continue
        }

        var n     = w[1..w.size()].copy()
        var plus  = w.data()[0] == ('+' as u8)
        var found = false
        for i in 0..names.size() {
            if names[i] == n {
                last[i] = plus
                found   = true
            }
        }

        if !found {
            names.push(n.copy())
            last.push(plus)
        }
    }

    for const *n in known {
        var want  = *n in on
        var named = false
        for i in 0..names.size() {
            if names[i] == *n {
                named = true
                if last[i] != want {
                    out.push((if (want) => ("+") else => "-") + *n)
                }
            }
        }

        if !named && want != (*n in base) {
            out.push((if (want) => ("+") else => "-") + *n)
        }
    }

    return out
}

/// `names` as feature words: `+a,+b`.
pub fn feature_words(const names: [string]) -> string {
    var out = ""
    for const *n in names {
        if !out.is_empty() {
            out += ","
        }

        out += "+" + *n
    }

    return out
}

/// `a` and the words `b`, comma separated, either possibly empty.
pub fn join_words(const a: string, const b: string) -> string {
    if a.is_empty() {
        return b.copy()
    }

    if b.is_empty() {
        return a.copy()
    }

    return a.copy() + "," + b
}

/// The lane float unit is IEEE for `f64` lanes (`wide`, else `f32`) under the
/// features `fs`: x87, 32-bit ARM Advanced SIMD, PowerPC Altivec
/// and MIPS MSA are not.
pub fn ieee_lane_unit(fam: TargetFamily, fs: *[string], wide: bool) -> bool {
    match fam {
        case TargetFamily::X86 {
            return (if (wide) => ("sse2") else => "sse") in *fs
        } case TargetFamily::Arm {
            return wide || !("neon" in *fs)
        } case TargetFamily::Ppc {
            return wide || "vsx" in *fs || !("altivec" in *fs)
        } case TargetFamily::Mips {
            return wide || !("msa" in *fs)
        } default {
            return true
        }
    }
}

/// Whether a function the backend builds with `cpu` and `feats` on `triple`
/// fuses a multiply and an add of an `f32` (`is_f64` false) or `f64` value
/// into one instruction: what that target's
/// TargetLowering::isFMAFasterThanFMulAndFAdd answers for the type, a lane
/// vector of it when `is_vector`. False wherever the backend would split
/// the pair, which is every case not listed, so a pair kept fusible here
/// rounds once wherever it is evaluated, constant folding included.
pub fn subtarget_fuses(const triple: string,
                       const cpu:    string,
                       const feats:  string,
                       is_f64:       bool,
                       is_vector:    bool) -> bool {
    var        fam  = target_family(triple)
    var unsafe *sti = _make(triple, cpu, feats)
    if sti == &null {
        return false
    }

    finally {
        @cxx::delete sti
    }

    if _has(sti, "soft-float") {
        return false
    }

    match fam {
        case TargetFamily::X86 {
            return _has(sti, "fma") || _has(sti, "fma4")
        } case TargetFamily::AArch64 {
            return _has(sti, "fp-armv8")
        } case TargetFamily::Arm {
            // ARM asks the vector type itself: a 128-bit float vector
            // fuses with MVE only, which no A-profile target has.
            var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
            if is_vector || tt.isOSDarwin() || !_has(sti, "vfp4d16sp") || _has(sti, "slowfpvfmx") {
                return false
            }

            return !is_f64 || _has(sti, "fp64")
        } case TargetFamily::RiscV64, TargetFamily::RiscV32 {
            if is_f64 {
                return _has(sti, "d") || _has(sti, "zdinx")
            }

            return _has(sti, "f") || _has(sti, "zfinx")
        } case TargetFamily::LoongArch {
            return _has(sti, if (is_f64) => ("d") else => "f")
        } case TargetFamily::Ppc {
            return _has(sti, "hard-float") && !_has(sti, "spe")
        } case TargetFamily::S390x {
            return true
        } default {
            return false
        }
    }
}

/// Whether `sti` has `name` on; false for a name its target does not
/// define, which checkFeatures alone would report on stderr.
priv fn _has(sti: unsafe *const llvm::MCSubtargetInfo, const name: string) -> bool {
    if !(name in _names(sti)) {
        return false
    }

    var on = "+" + name
    return sti->checkFeatures(kairo::sref(on))
}

/// # The `arch=` levels

/// One `arch=` level: what a target attribute naming it adds (`adds`, the
/// backend feature names), the features the level comes to as the table
/// lists them (`lists`), and how the check makes the backend's subtarget
/// for the level (see check_target_levels).
pub class TargetLevel {
    pub var name:  string
    pub var adds:  [string]
    pub var lists: [string]

    pub fn copy(const self) -> TargetLevel {
        var r = TargetLevel { name: self.name.copy() }
        r.adds  = self.adds.copy()
        r.lists = self.lists.copy()
        return r
    }
}

priv fn _words(const s: string) -> [string] {
    return split(s, ' ' as u8, false)
}

/// Rows of one family, each listing only what it adds to the row before:
/// cumulative lists, in order.
priv fn _cumulative(const names: [string], const steps: [string]) -> [TargetLevel] {
    var out: [TargetLevel]
    var acc: [string]
    for var i: usize = 0; i < names.size(); ++i {
        for var w in _words(steps[i]) {
            if !(w in acc) {
                acc.push(w.copy())
            }
        }

        var r = TargetLevel { name: names[i].copy() }
        r.lists = acc.copy()
        r.adds  = acc.copy()
        out.push(r)
    }

    return out
}

/// The `arch=` levels of `fam`, lowest first; none where the family has no
/// levels (32-bit ARM, PowerPC, MIPS and every family not listed).
pub fn target_levels(fam: TargetFamily) -> [TargetLevel] {
    match fam {
        case TargetFamily::X86 {
            return _cumulative(
                ["x86-64", "x86-64-v2", "x86-64-v3", "x86-64-v4"],
                [
                    "",
                    "crc32 cx16 popcnt sahf sse3 ssse3 sse4.1 sse4.2",
                    "avx avx2 bmi bmi2 f16c fma lzcnt movbe xsave",
                    "avx512f avx512bw avx512cd avx512dq avx512vl",
                ],
            )
        } case TargetFamily::AArch64 {
            return _aarch64_levels()
        } case TargetFamily::RiscV64 {
            // Each profile in full: rva22u64 drops rva20u64's `za128rs`
            // for `za64rs`, and rvb23u64 drops rva22u64's `zfhmin`.
            var rva20 = "za128rs ziccamoa ziccif zicclsm ziccrse zicntr"
            var rva22 = "ziccamoa ziccif zicclsm ziccrse zicntr b zba zbb zbs za64rs zfhmin zic64b zicbom zicbop zicboz zihintpause zihpm zkt"
            var v23                 = "zawrs zcb zcmop zfa zicond zihintntl zimop"
            var rows: [TargetLevel]
            var full = [
                "",
                rva20.copy(),
                rva22.copy(),
                rva22 + " v zve32x zve32f zve64x zve64f zve64d zvl32b zvl64b zvl128b zvbb zvkb zvkt zvfhmin supm " + v23,
            ]

            var names = ["rvi20u64", "rva20u64", "rva22u64", "rva23u64"]
            for var i: usize = 0; i < names.size(); ++i {
                rows.push(
                    _cumulative([names[i].copy()], [full[i].copy()])[0].copy(),
                )
            }

            var b = "ziccamoa ziccif zicclsm ziccrse zicntr b zba zbb zbs za64rs zic64b zicbom zicbop zicboz zihintpause zihpm zkt " + v23
            rows.push(_cumulative(["rvb23u64"], [b])[0].copy())
            return rows
        } case TargetFamily::RiscV32 {
            return _cumulative(["rvi20u32"], [""])
        } case TargetFamily::Wasm {
            return _cumulative(
                ["mvp", "lime1"],
                [
                    "",
                    "bulk-memory-opt call-indirect-overlong extended-const multivalue mutable-globals nontrapping-fptoint sign-ext",
                ],
            )
        } case TargetFamily::LoongArch {
            return _cumulative(
                ["la64v1.0", "la64v1.1"],
                ["64bit d lsx ual", "div32 frecipe lam-bh lamcas ld-seq-sa scq"],
            )
        } case TargetFamily::S390x {
            return _cumulative(
                ["arch8", "arch9", "arch10", "arch11", "arch12", "arch13", "arch14", "arch15"],
                [
                    "",
                    "distinct-ops fast-serialization fp-extension high-word interlocked-access1 load-store-on-cond population-count message-security-assist-extension3 message-security-assist-extension4 reset-reference-bits-multiple",
                    "execution-hint load-and-trap miscellaneous-extensions processor-assist transactional-execution dfp-zoned-conversion enhanced-dat-2",
                    "load-and-zero-rightmost-byte load-store-on-cond-2 message-security-assist-extension5 dfp-packed-conversion vector",
                    "miscellaneous-extensions-2 guarded-storage message-security-assist-extension7 message-security-assist-extension8 vector-enhancements-1 vector-packed-decimal insert-reference-bits-multiple test-pending-external-interruption",
                    "miscellaneous-extensions-3 message-security-assist-extension9 vector-enhancements-2 vector-packed-decimal-enhancement enhanced-sort deflate-conversion",
                    "vector-packed-decimal-enhancement-2 nnp-assist bear-enhancement reset-dat-protection processor-activity-instrumentation",
                    "miscellaneous-extensions-4 vector-enhancements-3 vector-packed-decimal-enhancement-3 message-security-assist-extension12 concurrent-functions",
                ],
            )
        } default {
            var none: [TargetLevel]
            return none
        }
    }
}

/// The AArch64 levels. Each adds the backend architecture feature
/// (`v8.2a`) and `lists`: the architecture's mandatory features, which the
/// architecture feature implies, and the extensions `-march=<level>` turns
/// on by default. The table check compares `lists` alone as well.
priv fn _aarch64_levels() -> [TargetLevel] {
    var v8 = [
        "el2vmsa el3",
        "crc lse rdm CONTEXTIDREL2 lor pan vh",
        "ras ccpp pan-rwv uaops",
        "ccidx complxnum jsconv pauth rcpc",
        "dit dotprod flagm am lse2 mpam nv rcpc-immo sel2 tlb-rmi tracev8.4",
        "bti predres sb ssbs altnzcv ccdp fptoint specrestrict",
        "bf16 i8mm amvs ecv fgt",
        "spe-eef wfxt xs",
        "hbc mops nmi",
        "cssc rasv2 specres2 chk clrbhb prfm-slc-target",
    ]

    var out: [TargetLevel]
    var acc: [string]
    for var i: usize = 0; i < v8.size(); ++i {
        for var w in _words(v8[i]) {
            acc.push(w.copy())
        }

        var minor = if (i == 0) => ("") else => f".{i}"
        var r     = TargetLevel { name: f"armv8{minor}-a" }
        r.adds.push(f"v8{minor}a")
        r.lists = acc.copy()
        for const *w in acc {
            r.adds.push(w->copy())
        }

        out.push(r)
    }

    // armv9-a is armv8.5-a plus three; armv9.N-a adds armv8.(N+5)-a's own
    // features, then its own.
    var v9_own = [
        "fullfp16 sve sve2",
        "rme",
        "mec",
        "",
        "sve2p1",
        "cpa faminmax lut",
        "cmpbr hinte lsui occmo",
        "f16f32dot fprcvt sve2p2 sve2p3",
    ]

    var acc9 = out[5].lists.copy()
    for var i: usize = 0; i < v9_own.size(); ++i {
        if i >= 1 && i <= 4 {
            for var w in _words(v8[i + 5]) {
                acc9.push(w.copy())
            }
        }

        for var w in _words(v9_own[i]) {
            acc9.push(w.copy())
        }

        var minor = if (i == 0) => ("") else => f".{i}"
        var r     = TargetLevel { name: f"armv9{minor}-a" }
        r.adds.push(f"v9{minor}a")
        r.lists = acc9.copy()
        for const *w in acc9 {
            r.adds.push(w->copy())
        }

        out.push(r)
    }

    return out
}

/// The level of `fam` named `name`, or null.
pub fn find_target_level(fam: TargetFamily, const name: string) -> TargetLevel? {
    for var r in target_levels(fam) {
        if r.name == name {
            return r.copy()
        }
    }

    return null
}

/// `fam`'s level names as a message lists them: `x86-64, x86-64-v2,
/// x86-64-v3 and x86-64-v4`.
pub fn target_level_names(fam: TargetFamily) -> string {
    var rows = target_levels(fam)
    var out  = ""
    for var i: usize = 0; i < rows.size(); ++i {
        if i > 0 {
            out += if (i + 1 == rows.size()) => (" and ") else => ", "
        }

        out += rows[i].name
    }

    return out
}

/// A target string read by the target string grammar, before any feature name is
/// checked against the target.
pub class TargetParse {
    /// The feature elements, in order, each once.
    pub var names: [string]
    /// The `arch=` level, or "".
    pub var level: string
    /// The grammar's errors (the target-string texts), in order.
    pub var errors: [string]
    /// A second `arch=`.
    pub var twice_arch: bool = false
}

/// `text` by the target string grammar: elements separated by commas, each a feature
/// name or one `arch=<level>`. Spaces, `+` and anything else a name cannot
/// hold stay in the name, which the target then does not know.
pub fn parse_target_text(const text: string) -> TargetParse {
    var p = TargetParse{}
    if text.is_empty() {
        p.errors.push("'@target' has an empty feature name")
        return p
    }

    var parts = split(text, ',' as u8, true)
    if text.data()[text.size() - 1] == (',' as u8) {
        parts.push("")
    }

    for var e in parts {
        if e.is_empty() {
            if !("'@target' has an empty feature name" in p.errors) {
                p.errors.push("'@target' has an empty feature name")
            }

            continue
        }

        if e.starts_with("arch=") {
            if !p.level.is_empty() {
                p.twice_arch = true
                continue
            }

            p.level = e.subslice(5, e.size() - 5)
            if p.level.is_empty() {
                p.errors.push("'@target' has an empty feature name")
            }

            continue
        }

        if e.starts_with("cpu=") || e.starts_with("tune=") {
            p.errors.push("'@target' does not take 'cpu=' or 'tune='")
            continue
        }

        if e.starts_with("no-") {
            p.errors.push(
                f"'@target' only adds features: '{e}' is not accepted",
            )

            continue
        }

        if e in p.names {
            p.errors.push(f"target feature '{e}' is named twice")
            continue
        }

        p.names.push(e.copy())
    }

    return p
}

/// What the target string `text` adds on `triple`, by the grammar and the
/// levels table alone: its feature names, then its level's features. No
/// name is checked against the target (TargetCheck has done that).
pub fn expand_target_text(const text: string, const triple: string) -> [string] {
    var p   = parse_target_text(text)
    var out = p.names.copy()
    if p.level.is_empty() {
        return out
    }

    var fam = target_family(triple)
    var lv  = find_target_level(fam, p.level)
    if lv == null {
        return out
    }

    // The x86 levels count from the x86-64 baseline, which an x86-64 build
    // always has and a 32-bit x86 build may lack. Not cmov or cx8: clang's
    // target attribute refuses both and then drops the whole attribute, and
    // every level without them lacks sse too, so a call still needs unsafe.
    var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
    if fam == TargetFamily::X86 && tt.getArch() == llvm::Triple::ArchType::x86 {
        for var n in _words("fxsr mmx sse sse2 x87") {
            if !(n in out) {
                out.push(n.copy())
            }
        }
    }

    for const *n in unwrap!(lv).adds {
        if !(*n in out) {
            out.push(n->copy())
        }
    }

    return out
}

/// What a `@set_file_target` string `text` adds on `triple` that the
/// target knows, in the string's order.
pub fn line_feature_names(const text: string, const triple: string) -> [string] {
    var out: [string]
    if text.is_empty() {
        return out
    }

    var known = subtarget_feature_names(triple)
    for var n in expand_target_text(text, triple) {
        if n in known && !(n in out) {
            out.push(n.copy())
        }
    }

    return out
}

/// The feature words (`+avx2,+fma`) a TU built at the line `text` adds to
/// the compile line, sorted: one spelling per feature set, so it keys that
/// level's header parses and is what the TU's compile adds. "" for no line.
pub fn line_words(const text: string, const triple: string) -> string {
    var names = line_feature_names(text, triple)
    names.sort()
    return feature_words(names)
}

/// The backend's own spelling of a per-function target attribute adding
/// the features `names`: plain names, comma separated, except on RISC-V,
/// whose attribute adds an extension only in its `arch=+ext` form.
pub fn target_attr_text(fam: TargetFamily, const names: [string]) -> string {
    if fam == TargetFamily::RiscV64 || fam == TargetFamily::RiscV32 {
        return "arch=" + feature_words(names)
    }

    var out = ""
    for const *n in names {
        if !out.is_empty() {
            out += ","
        }

        out += *n
    }

    return out
}

/// # The table check

/// `a` without the features `drop` names, and without AArch64's own
/// architecture-version features (`v8.2a`), which a level adds and the
/// table lists as what they come to.
priv fn _cmp_set(const a: [string], fam: TargetFamily) -> [string] {
    var out: [string]
    for const *n in a {
        if fam == TargetFamily::AArch64
            && n->size() >= 3
            && n->data()[0] == ('v' as u8)
            && n->data()[1] >= ('8' as u8)
            && n->data()[1] <= ('9' as u8) {
            continue
        }

        out.push(n->copy())
    }

    return out
}

/// `a`'s names `b` lacks, each in quotes, comma separated.
priv fn _minus(const a: [string], const b: [string]) -> string {
    var out = ""
    for const *n in a {
        if !(*n in b) {
            if !out.is_empty() {
                out += " "
            }

            out += *n
        }
    }

    return out
}

/// The backend subtarget the table check makes for level `name` of `fam`
/// on `triple`, as the option the bundled clang takes for it would
/// (`-march=<level>`, `-mcpu=<level>` on wasm32): the enabled features.
priv fn _level_subtarget(fam: TargetFamily, const triple: string, const name: string) -> [string] {
    match fam {
        case TargetFamily::X86 {
            var fs = llvm::SmallVector<llvm::StringRef, 32>()
            llvm::X86::getFeaturesForCPU(kairo::sref(name), &fs, true)
            var w = ""
            for i in 0..fs.size() {
                w = join_words(w, string_from_ref(fs[i]))
            }

            return subtarget_features(triple, "x86-64", w)
        } case TargetFamily::AArch64 {
            var nm = name.copy()
            var w = kairo::std::from_std_string<string>(
                kairo::subtarget::aarch64_arch_features(nm.c_str()),
            )

            return subtarget_features(triple, "generic", w)
        } case TargetFamily::RiscV64, TargetFamily::RiscV32 {
            var nm = name.copy()
            var w = kairo::std::from_std_string<string>(
                kairo::subtarget::riscv_arch_features(nm.c_str()),
            )

            return subtarget_features(triple, "", w)
        } case TargetFamily::LoongArch {
            var fs: cxx::std::vector<llvm::StringRef>
            llvm::LoongArch::getArchFeatures(kairo::sref(name), &fs)
            var w = ""
            for i in 0..fs.size() {
                w = join_words(w, string_from_ref(fs[i]))
            }

            return subtarget_features(triple, "loongarch64", w)
        } default {
            return subtarget_features(triple, name, "")
        }
    }
}

/// One line per `arch=` level of `triple`'s family: `ok <level>` when the
/// backend's subtarget for the level has exactly the features of the
/// family's baseline plus the row's and what they imply, else `mismatch
/// <level>` with the differences. A row whose list is empty states that
/// the level adds nothing: its subtarget is within the baseline's.
///
/// `drop` (`<level>:<feature>`, or "") removes one feature from one row
/// first, so a test can show a wrong table is caught.
pub fn check_target_levels(const triple: string, const drop: string) -> [string] {
    var out: [string]
    var fam           = target_family(triple)
    if !subtarget_available(triple) {
        out.push(f"no backend target for {triple}")
        return out
    }

    var rows = target_levels(fam)
    if rows.size() == 0 {
        out.push(f"{target_arch_name(triple)} has no levels")
        return out
    }

    // Compared beyond the baseline: a level only adds, so what it
    // stands for is what it has that the baseline has not. (A RISC-V
    // profile leaves out parts of `rv64gc`, which the baseline keeps.)
    var base = _cmp_set(_baseline_of(fam, triple), fam)
    for var r in rows {
        var gives = _dropped(r.name, r.adds, drop)
        var got = _minus_set(
            _cmp_set(_level_subtarget(fam, triple, r.name), fam),
            base,
        )

        var want = _minus_set(
            _cmp_set(_baseline_with(fam, triple, gives), fam),
            base,
        )

        var line = _level_diff(got, want, "give")
        // An AArch64 row also adds the architecture feature (`v8.2a`), which
        // implies most of what it lists: the listed names alone must give
        // the level too, or a name missing from the list goes unseen.
        if fam == TargetFamily::AArch64 && line.is_empty() {
            var listed = _minus_set(
                _cmp_set(
                    _baseline_with(fam, triple, _dropped(r.name, r.lists, drop)),
                    fam,
                ),
                base,
            )

            var arch_free: [string]
            for const *n in got {
                if !_is_arch_version(*n) {
                    arch_free.push(n->copy())
                }
            }

            line = _level_diff(arch_free, listed, "list")
        }

        if line.is_empty() {
            out.push(f"ok {r.name}")
        } else {
            out.push(f"mismatch {r.name}:{line}")
        }
    }

    return out
}

/// `names` without the feature `drop` (`<level>:<feature>`) takes from the
/// row `level`.
priv fn _dropped(const level: string, const names: [string], const drop: string) -> [string] {
    var pr = split(drop, ':' as u8, false)
    if pr.size() != 2 || pr[0] != level {
        return names.copy()
    }

    var kept: [string]
    for const *w in names {
        if *w != pr[1] {
            kept.push(w->copy())
        }
    }

    return kept
}

/// What a level has that a row's features do not, and the reverse, as the
/// text after `mismatch <level>:`; "" when they agree. `verb` is what the
/// row does with them (`give`, `list`).
priv fn _level_diff(const got: [string], const want: [string], const verb: string) -> string {
    var more = _minus(got, want)
    var less = _minus(want, got)
    var line = ""
    if !more.is_empty() {
        line += f" the level has {more} that the row does not {verb};"
    }

    if !less.is_empty() {
        line += f" the row {verb}s {less} that the level lacks;"
    }

    return line
}

/// An AArch64 architecture version feature: `v8a`, `v8.2a`, `v9.4a`.
priv fn _is_arch_version(const n: string) -> bool {
    if n.size() < 3 || n.data()[0] != ('v' as u8) || n.data()[n.size() - 1] != ('a' as u8) {
        return false
    }

    for var i: usize = 1; i + 1 < n.size(); ++i {
        var c = n.data()[i]
        if c != ('.' as u8) && (c < ('0' as u8) || c > ('9' as u8)) {
            return false
        }
    }

    return true
}

/// The names of `a` not in `b`.
priv fn _minus_set(const a: [string], const b: [string]) -> [string] {
    var out: [string]
    for const *n in a {
        if !(*n in b) {
            out.push(n->copy())
        }
    }

    return out
}

/// The enabled features of `fam`'s baseline: what the check compares a
/// level that adds nothing against.
priv fn _baseline_of(fam: TargetFamily, const triple: string) -> [string] {
    var none: [string]
    return _baseline_with(fam, triple, none)
}

/// The enabled features of `fam`'s baseline with the features `names` on.
priv fn _baseline_with(fam: TargetFamily, const triple: string, const names: [string]) -> [string] {
    var w = feature_words(names)
    match fam {
        case TargetFamily::X86 {
            var fs = llvm::SmallVector<llvm::StringRef, 32>()
            llvm::X86::getFeaturesForCPU(kairo::sref("x86-64"), &fs, true)
            var bw = ""
            for i in 0..fs.size() {
                bw = join_words(bw, string_from_ref(fs[i]))
            }

            return subtarget_features(triple, "x86-64", join_words(bw, w))
        } case TargetFamily::AArch64 {
            return subtarget_features(
                triple,
                "generic",
                join_words("+neon,+fp-armv8", w),
            )
        } case TargetFamily::RiscV64 {
            var g = kairo::std::from_std_string<string>(
                kairo::subtarget::riscv_arch_features("rv64gc".c_str()),
            )

            return subtarget_features(triple, "", join_words(g, w))
        } case TargetFamily::RiscV32 {
            var g = kairo::std::from_std_string<string>(
                kairo::subtarget::riscv_arch_features("rv32gc".c_str()),
            )

            return subtarget_features(triple, "", join_words(g, w))
        } case TargetFamily::Wasm {
            return subtarget_features(triple, "mvp", w)
        } case TargetFamily::LoongArch {
            return subtarget_features(triple, "loongarch64", w)
        } case TargetFamily::S390x {
            return subtarget_features(triple, "arch8", w)
        } default {
            return subtarget_features(triple, "", w)
        }
    }
}
