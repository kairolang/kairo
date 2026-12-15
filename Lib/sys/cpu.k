/// --- The Kairo Project ------------------------------ Lib/sys/cpu.k --- ///
///
///   sys::cpu: what the processor running the program can do, as a CPU level
///   (the steps code is built for) and as single features. What the build
///   targets (--march, --mcpu) is a compile-time constant. What the running
///   CPU has on top is read once before `main`, from the CPU itself or from
///   the OS where only the OS knows: macOS enables AVX-512 state on first
///   use, and an aarch64 ID register is the kernel's to read. A target with
///   no run-time source (wasm, riscv64 without Linux, aarch64 NetBSD)
///   reports what the build targets.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::ctypes::c_char

eval if defined!(__linux__) {
    import os::linux::elf_misc as linux_elf
    import os::linux::hwcap as hwcap
    import os::linux::libc as linux_libc
    import os::linux::sys as linux_sys
}

eval if defined!(__APPLE__) {
    import os::darwin::libc as darwin_libc
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as hwcap
}

eval if defined!(_WIN32) {
    import os::windows::sys as win
    import os::windows::winnt_misc as win_pf
}

eval if defined!(__x86_64__) || defined!(__i386__) {
    import os::arch::x86 as x86
}

eval if defined!(__aarch64__) {
    import os::arch::arm as arm
}

/// A processor feature. One set for every architecture, so a test for a
/// feature is written the same everywhere; an architecture that lacks one
/// never has it.
/// - Sse2 to Avx512vl: what x86-64's levels are made of.
/// - Neon, Sve, Sve2 (aarch64), V (riscv64's vector extension), Simd128
///   (wasm's).
/// - Aes, Pclmul (carry-less multiply: PCLMULQDQ, aarch64's PMULL), Sha
///   (SHA-256: SHA-NI, aarch64's SHA2), Crc32 (SSE4.2's crc32, aarch64's
///   CRC32).
/// - Rdrand and Rdseed (x86) and Rndr (aarch64): the hardware random
///   sources. Lse: aarch64's atomic instructions. InvariantTsc: x86's
///   time-stamp counter runs at one rate in every power state.
pub enum Feature derives u8 {
    /// SSE2: 128-bit integer and double-precision vectors (x86-64 baseline).
    Sse2,
    /// SSE3: horizontal adds and other 128-bit vector additions.
    Sse3,
    /// SSSE3: byte shuffles and absolute values on 128-bit vectors.
    Ssse3,
    /// SSE4.1: blends, packed min and max, 128-bit integer multiply and
    /// rounding.
    Sse41,
    /// SSE4.2: string comparison and the CRC-32C instruction.
    Sse42,
    /// Population count: the number of set bits in a word, in one instruction.
    Popcnt,
    /// AVX: 256-bit floating-point vectors.
    Avx,
    /// AVX2: 256-bit integer vectors and gathers.
    Avx2,
    /// BMI1: bit-field extract, isolate lowest set bit, and-not and
    /// trailing-zero count.
    Bmi1,
    /// BMI2: parallel bit deposit and extract, flagless shifts and multiply.
    Bmi2,
    /// FMA: fused multiply-add on vectors, with one rounding.
    Fma,
    /// LZCNT: leading-zero count as an instruction.
    Lzcnt,
    /// MOVBE: loads and stores that swap the byte order.
    Movbe,
    /// AVX-512 Foundation: 512-bit vectors and mask registers.
    Avx512f,
    /// AVX-512 BW: byte and word lanes in 512-bit vectors.
    Avx512bw,
    /// AVX-512 CD: conflict detection between lanes.
    Avx512cd,
    /// AVX-512 DQ: doubleword and quadword extras, 64-bit integer multiply.
    Avx512dq,
    /// AVX-512 VL: the AVX-512 instructions on 128-bit and 256-bit vectors.
    Avx512vl,
    /// NEON: 128-bit vectors on aarch64 (Advanced SIMD).
    Neon,
    /// SVE: aarch64 scalable vectors.
    Sve,
    /// SVE2: aarch64 scalable vectors, second generation.
    Sve2,
    /// The RISC-V vector extension.
    V,
    /// WebAssembly 128-bit SIMD.
    Simd128,
    /// AES rounds as instructions.
    Aes,
    /// Carry-less multiply (PCLMULQDQ on x86, PMULL on aarch64).
    Pclmul,
    /// SHA-256 instructions (SHA-NI on x86, SHA2 on aarch64).
    Sha,
    /// CRC-32 instructions (SSE4.2 on x86, CRC32 on aarch64).
    Crc32,
    /// RDRAND: random numbers from the processor (x86).
    Rdrand,
    /// RDSEED: seed-quality entropy from the processor (x86).
    Rdseed,
    /// RNDR: random numbers from the processor (aarch64).
    Rndr,
    /// LSE: single-instruction atomics (aarch64).
    Lse,
    /// The time-stamp counter (x86) runs at one rate in every power state.
    InvariantTsc,
}

priv eval fn bit(f: Feature) -> u64 {
    return 1 << ((f as u8) as u64)
}

priv eval fn bit_if(on: bool, f: Feature) -> u64 {
    if on {
        return bit(f)
    }

    return 0
}

// A level is its features and every lower level's: LEVEL_SETS[i] is what
// level i + 1 needs, ABOVE how many levels sit above the lowest.
eval if defined!(__x86_64__) {
    /// x86-64's levels. V1: SSE2. V2 adds SSE3, SSSE3, SSE4.1, SSE4.2 and
    /// POPCNT; V3 AVX, AVX2, BMI1, BMI2, FMA, LZCNT and MOVBE; V4 AVX-512 F,
    /// BW, CD, DQ and VL.
    pub enum Level derives u8 { V1, V2, V3, V4 }

    priv eval V2_SET: u64 = bit(.Sse2) | bit(.Sse3) | bit(.Ssse3) | bit(.Sse41) | bit(
        .Sse42,
    ) | bit(.Popcnt)
    priv eval V3_SET: u64 = V2_SET | bit(.Avx) | bit(.Avx2) | bit(.Bmi1) | bit(
        .Bmi2,
    ) | bit(.Fma) | bit(.Lzcnt) | bit(.Movbe)
    priv eval V4_SET: u64 = V3_SET | bit(.Avx512f) | bit(.Avx512bw) | bit(
        .Avx512cd,
    ) | bit(.Avx512dq) | bit(.Avx512vl)
    priv eval ABOVE:      usize    = 3
    priv eval LEVEL_SETS: [u64; 3] = [V2_SET, V3_SET, V4_SET]
} else if defined!(__aarch64__) {
    /// aarch64's levels: Neon (every aarch64 CPU), then Sve and Sve2.
    pub enum Level derives u8 { Neon, Sve, Sve2 }

    priv eval ABOVE:      usize    = 2
    priv eval LEVEL_SETS: [u64; 2] = [bit(.Sve), bit(.Sve) | bit(.Sve2)]
} else if defined!(__riscv) {
    /// riscv64's levels: Base, then V (the vector extension 1.0).
    pub enum Level derives u8 { Base, V }

    priv eval ABOVE:      usize    = 1
    priv eval LEVEL_SETS: [u64; 1] = [bit(.V)]
} else if defined!(__wasm32__) {
    /// wasm32's levels: Base, then Simd128.
    pub enum Level derives u8 { Base, Simd128 }

    priv eval ABOVE:      usize    = 1
    priv eval LEVEL_SETS: [u64; 1] = [bit(.Simd128)]
} else {
    /// One level: what the architecture has.
    pub enum Level derives u8 { Base }

    priv eval ABOVE:      usize    = 0
    priv eval LEVEL_SETS: [u64; 1] = [0]
}

/// The features every CPU the build targets has, a bit per Feature: the
/// target's predefined macros, which follow --march and --mcpu.
pub eval BASELINE_FEATURES: u64 = bit_if(defined!(__SSE2__), .Sse2) | bit_if(defined!(__SSE3__), .Sse3)
    | bit_if(defined!(__SSSE3__), .Ssse3) | bit_if(defined!(__SSE4_1__), .Sse41) | bit_if(defined!(__SSE4_2__), .Sse42)
    | bit_if(defined!(__POPCNT__), .Popcnt) | bit_if(defined!(__AVX__), .Avx) | bit_if(defined!(__AVX2__), .Avx2)
    | bit_if(defined!(__BMI__), .Bmi1) | bit_if(defined!(__BMI2__), .Bmi2) | bit_if(defined!(__FMA__), .Fma)
    | bit_if(defined!(__LZCNT__), .Lzcnt) | bit_if(defined!(__MOVBE__), .Movbe)
    | bit_if(defined!(__AVX512F__), .Avx512f) | bit_if(defined!(__AVX512BW__), .Avx512bw)
    | bit_if(defined!(__AVX512CD__), .Avx512cd) | bit_if(defined!(__AVX512DQ__), .Avx512dq)
    | bit_if(defined!(__AVX512VL__), .Avx512vl)
    | bit_if(defined!(__AES__) || defined!(__ARM_FEATURE_AES), .Aes)
    | bit_if(defined!(__PCLMUL__) || defined!(__ARM_FEATURE_AES), .Pclmul)
    | bit_if(defined!(__SHA__) || defined!(__ARM_FEATURE_SHA2), .Sha)
    | bit_if(defined!(__CRC32__) || defined!(__ARM_FEATURE_CRC32), .Crc32)
    | bit_if(defined!(__RDRND__), .Rdrand) | bit_if(defined!(__RDSEED__), .Rdseed)
    | bit_if(defined!(__ARM_FEATURE_RNG), .Rndr) | bit_if(defined!(__ARM_FEATURE_ATOMICS), .Lse)
    | bit_if(defined!(__ARM_NEON), .Neon) | bit_if(defined!(__ARM_FEATURE_SVE), .Sve)
    | bit_if(defined!(__ARM_FEATURE_SVE2), .Sve2) | bit_if(defined!(__riscv_vector), .V)
    | bit_if(defined!(__wasm_simd128__), .Simd128)

priv eval fn level_at(f: u64) -> u8 {
    var n: u8 = 0
    for var i: usize = 0; i < ABOVE; ++i {
        if (f & LEVEL_SETS[i]) != LEVEL_SETS[i] {
            break
        }

        n += 1
    }

    return n
}

// all ones over the stored level: with as many values as Level has (a power
// of two), the conversion to Level folds its range test away
priv eval fn ones_over(n: usize) -> u64 {
    var m: u64 = 0
    while m < n as u64 {
        m = m * 2 + 1
    }

    return m
}

priv eval LEVEL_MASK: u64 = ones_over(ABOVE)

/// The build's level as a number, the lowest 0: what the code every
/// generated `cpu` selection compiles in is chosen by.
pub eval BASELINE_LEVEL: u8 = level_at(BASELINE_FEATURES)

/// Whether a function with variants above the build's level reaches them
/// through a dispatch slot filled from the running CPU's level: the
/// compiler's --cpu-dispatch (by default, wherever the build does not
/// target the host's own CPU). Without it, the build's best variant is
/// called directly.
pub eval DISPATCH: bool = defined!(__kairo_cpu_dispatch__)

/// The level every CPU the build targets has.
pub inline fn baseline() -> Level {
    return BASELINE_LEVEL as Level
}

/// Whether the running CPU has `f`. A constant where the build's target
/// already has it, else one load.
pub inline fn has(f: Feature) -> bool {
    return (BASELINE_FEATURES & bit_of(f)) != 0 || (detected() & bit_of(f)) != 0
}

/// The running CPU's level: the highest whose features it has.
pub inline fn level() -> Level {
    eval if BASELINE_LEVEL as usize == ABOVE {
        return BASELINE_LEVEL as Level
    } else {
        return ((detected() >> 56) & LEVEL_MASK) as u8 as Level
    }
}

/// The running CPU's features, a bit per Feature, with its level in the top
/// byte. Read before `main`; a target with no source gives the baseline.
//@ linux, darwin, freebsd, windows: hand
//@ else:    hand
//@ once
priv inline fn detected() -> u64

// --- by hand ----------------------------------------------------------------

priv inline fn bit_of(f: Feature) -> u64 {
    return 1 << ((f as u8) as u64)
}

// The detected features with the baseline's (a CPU running the program has
// them, even where the OS reports less) and the level in the top byte.
priv fn pack(f: u64) -> u64 {
    const all     = f | BASELINE_FEATURES
    var   n:  u64 = 0
    for var i: usize = 0; i < ABOVE; ++i {
        if (all & LEVEL_SETS[i]) != LEVEL_SETS[i] {
            break
        }

        n += 1
    }

    return all | (n << 56)
}

priv fn bit_at(word: u64, at: u64, f: Feature) -> u64 {
    if ((word >> at) & 1) != 0 {
        return bit_of(f)
    }

    return 0
}

eval if defined!(__x86_64__) || defined!(__i386__) {
    // AVX-512's three state components (XCR0 bits 5, 6 and 7)
    priv eval AVX512_MASK: u64 = bit(.Avx512f) | bit(.Avx512bw) | bit(.Avx512cd) | bit(
        .Avx512dq,
    ) | bit(.Avx512vl)

    // CPUID leaves 1, 7, 80000001h and 80000007h. A VEX or EVEX feature
    // counts only where the OS saves its registers (XCR0 bits 1 and 2, and 5
    // to 7 for AVX-512): CPUID reports the CPU, and the first use of state
    // the OS does not save faults.
    priv fn x86_features() -> u64 {
        var r: [u32; 4]
        unsafe x86::cpuid(0, 0, unsafe &r[0])
        const top        = r[0]
        var   f:     u64 = 0
        var   avx        = false
        var   avx512     = false
        if top >= 1 {
            unsafe x86::cpuid(1, 0, unsafe &r[0])
            const c: u64 = r[2]
            const d: u64 = r[3]
            f = f | bit_at(d, 26, .Sse2) | bit_at(c, 0, .Sse3) | bit_at(
                c,
                1,
                .Pclmul,
            ) | bit_at(c, 9, .Ssse3) | bit_at(c, 19, .Sse41) | bit_at(
                c,
                20,
                .Sse42,
            ) | bit_at(c, 20, .Crc32) | bit_at(c, 22, .Movbe) | bit_at(
                c,
                23,
                .Popcnt,
            ) | bit_at(c, 25, .Aes) | bit_at(c, 30, .Rdrand)
            // OSXSAVE: the OS turned XSAVE on, so XGETBV exists; the unsafe
            // call is that check, xgetbv is built for xsave and this is not
            if ((c >> 27) & 1) != 0 {
                const xcr0 = unsafe x86::xgetbv(0)
                avx    = (xcr0 & 0x6) == 0x6
                avx512 = avx && (xcr0 & 0xE0) == 0xE0
            }

            if avx {
                f = f | bit_at(c, 28, .Avx) | bit_at(c, 12, .Fma)
            }
        }

        if top >= 7 {
            unsafe x86::cpuid(7, 0, unsafe &r[0])
            const b: u64 = r[1]
            f = f | bit_at(b, 3, .Bmi1) | bit_at(b, 8, .Bmi2) | bit_at(
                b,
                18,
                .Rdseed,
            ) | bit_at(b, 29, .Sha)
            if avx {
                f = f | bit_at(b, 5, .Avx2)
            }

            if avx512 {
                f = f | bit_at(b, 16, .Avx512f) | bit_at(b, 17, .Avx512dq) | bit_at(
                    b,
                    28,
                    .Avx512cd,
                ) | bit_at(b, 30, .Avx512bw) | bit_at(b, 31, .Avx512vl)
            }
        }

        unsafe x86::cpuid(0x80000000, 0, unsafe &r[0])
        const ext = r[0]
        if ext >= 0x80000001 {
            unsafe x86::cpuid(0x80000001, 0, unsafe &r[0])
            f = f | bit_at(r[2], 5, .Lzcnt)
        }

        if ext >= 0x80000007 {
            unsafe x86::cpuid(0x80000007, 0, unsafe &r[0])
            f = f | bit_at(r[3], 8, .InvariantTsc)
        }

        return f
    }
}

eval if defined!(__aarch64__) {
    // one 4-bit field of an ID register
    priv fn id_field(reg: u64, at: u64) -> u64 {
        return (reg >> at) & 0xF
    }

    // The ID registers (Arm ARM, ID_AA64ISAR0_EL1, ID_AA64PFR0_EL1 and
    // ID_AA64ZFR0_EL1). Only code at EL1 or higher may read them: the tiers
    // with no OS.
    priv fn arm_id_features() -> u64 {
        const isar0     = arm::id_aa64isar0()
        const pfr0      = arm::id_aa64pfr0()
        var   f:    u64 = 0
        if id_field(pfr0, 20) != 0xF {
            f = f | bit_of(.Neon)
        }

        if id_field(isar0, 4) >= 1 {
            f = f | bit_of(.Aes)
        }

        if id_field(isar0, 4) >= 2 {
            f = f | bit_of(.Pclmul)
        }

        if id_field(isar0, 12) >= 1 {
            f = f | bit_of(.Sha)
        }

        if id_field(isar0, 16) >= 1 {
            f = f | bit_of(.Crc32)
        }

        if id_field(isar0, 20) >= 2 {
            f = f | bit_of(.Lse)
        }

        if id_field(isar0, 60) >= 1 {
            f = f | bit_of(.Rndr)
        }

        if id_field(pfr0, 32) >= 1 {
            f = f | bit_of(.Sve)
            if id_field(arm::id_aa64zfr0(), 0) >= 1 {
                f = f | bit_of(.Sve2)
            }
        }

        return f
    }

    eval if defined!(__linux__) || defined!(__FreeBSD__) {
        // AT_HWCAP and AT_HWCAP2, whose arm64 bits Linux and FreeBSD share
        // kernel ABI values, same on Linux and FreeBSD. glibc before 2.32 names neither,
        // so the header constants cannot be used on the glibc floor
        priv eval HWCAP2_SVE2: u64 = 1 << 1
        priv eval HWCAP2_RNG:  u64 = 1 << 16

        priv fn arm_hwcap_features(hw: u64, hw2: u64) -> u64 {
            var f: u64 = 0
            if (hw & (hwcap::HWCAP_ASIMD as u64)) != 0 {
                f = f | bit_of(.Neon)
            }

            if (hw & (hwcap::HWCAP_AES as u64)) != 0 {
                f = f | bit_of(.Aes)
            }

            if (hw & (hwcap::HWCAP_PMULL as u64)) != 0 {
                f = f | bit_of(.Pclmul)
            }

            if (hw & (hwcap::HWCAP_SHA2 as u64)) != 0 {
                f = f | bit_of(.Sha)
            }

            if (hw & (hwcap::HWCAP_CRC32 as u64)) != 0 {
                f = f | bit_of(.Crc32)
            }

            if (hw & (hwcap::HWCAP_ATOMICS as u64)) != 0 {
                f = f | bit_of(.Lse)
            }

            if (hw & (hwcap::HWCAP_SVE as u64)) != 0 {
                f = f | bit_of(.Sve)
            }

            if (hw2 & HWCAP2_SVE2) != 0 {
                f = f | bit_of(.Sve2)
            }

            if (hw2 & HWCAP2_RNG) != 0 {
                f = f | bit_of(.Rndr)
            }

            return f
        }
    }
}

eval if defined!(__linux__) {
    priv fn detected_linux() -> u64 {
        eval if defined!(__x86_64__) || defined!(__i386__) {
            return pack(x86_features())
        } else if defined!(__aarch64__) {
            const hw  = linux_libc::getauxval(linux_elf::AT_HWCAP) as u64
            const hw2 = linux_libc::getauxval(linux_elf::AT_HWCAP2) as u64
            return pack(arm_hwcap_features(hw, hw2))
        } else if defined!(__riscv) {
            // riscv_hwprobe (6.4) first: AT_HWCAP has one bit per letter
            // extension and no room for the ones after V
            var pair: [u64; 2] = [linux_sys::RISCV_HWPROBE_KEY_IMA_EXT_0 as u64, 0]
            const r = unsafe linux_sys::riscv_hwprobe(
                unsafe (&pair[0] as unsafe *void),
                1,
                0,
                &null,
                0,
            )

            // a key the kernel does not know comes back as -1
            if r == 0 && pair[0] as i64 != -1 {
                if (pair[1] & linux_sys::RISCV_HWPROBE_IMA_V) != 0 {
                    return pack(bit_of(.V))
                }

                return pack(0)
            }

            const hw = linux_libc::getauxval(linux_elf::AT_HWCAP) as u64
            if (hw & linux_sys::COMPAT_HWCAP_ISA_V) != 0 {
                return pack(bit_of(.V))
            }

            return pack(0)
        } else {
            return pack(0)
        }
    }
}

eval if defined!(__APPLE__) {
    // a hw.optional sysctl: 1 when the CPU has the feature; a name this
    // macOS does not know is a feature it does not report
    priv fn darwin_on(name: unsafe *const c_char) -> bool {
        var v:    i32   = 0
        var size: usize = sizeof i32
        return unsafe darwin_libc::sysctlbyname(
            name,
            unsafe (&v as unsafe *void),
            unsafe &size,
            &null,
            0,
        ) == 0
            && v != 0
    }

    priv fn darwin_bit(name: unsafe *const c_char, f: Feature) -> u64 {
        if darwin_on(name) {
            return bit_of(f)
        }

        return 0
    }

    priv fn detected_darwin() -> u64 {
        eval if defined!(__x86_64__) {
            // macOS turns the AVX-512 state on at a thread's first use, so XCR0
            // reads it as off until then: the kernel's flags say what is there
            const avx512 = darwin_bit("hw.optional.avx512f".c_str(), .Avx512f) | darwin_bit(
                "hw.optional.avx512bw".c_str(),
                .Avx512bw,
            ) | darwin_bit("hw.optional.avx512cd".c_str(), .Avx512cd) | darwin_bit(
                "hw.optional.avx512dq".c_str(),
                .Avx512dq,
            ) | darwin_bit("hw.optional.avx512vl".c_str(), .Avx512vl)
            return pack((x86_features() & ~AVX512_MASK) | avx512)
        } else if defined!(__aarch64__) {
            return pack(
                bit_of(.Neon) | darwin_bit(
                    "hw.optional.arm.FEAT_AES".c_str(),
                    .Aes,
                ) | darwin_bit("hw.optional.arm.FEAT_PMULL".c_str(), .Pclmul) | darwin_bit(
                    "hw.optional.arm.FEAT_SHA256".c_str(),
                    .Sha,
                ) | darwin_bit("hw.optional.armv8_crc32".c_str(), .Crc32) | darwin_bit(
                    "hw.optional.arm.FEAT_LSE".c_str(),
                    .Lse,
                ) | darwin_bit("hw.optional.arm.FEAT_RNG".c_str(), .Rndr) | darwin_bit(
                    "hw.optional.arm.FEAT_SVE".c_str(),
                    .Sve,
                ) | darwin_bit("hw.optional.arm.FEAT_SVE2".c_str(), .Sve2),
            )
        } else {
            return pack(0)
        }
    }
}

eval if defined!(__FreeBSD__) {
    priv fn detected_freebsd() -> u64 {
        eval if defined!(__x86_64__) || defined!(__i386__) {
            return pack(x86_features())
        } else if defined!(__aarch64__) {
            var hw:  u64 = 0
            var hw2: u64 = 0
            unsafe hwcap::elf_aux_info(
                hwcap::AT_HWCAP,
                unsafe (&hw as unsafe *void),
                sizeof u64 as i32,
            )

            unsafe hwcap::elf_aux_info(
                hwcap::AT_HWCAP2,
                unsafe (&hw2 as unsafe *void),
                sizeof u64 as i32,
            )

            return pack(arm_hwcap_features(hw, hw2))
        } else {
            return pack(0)
        }
    }
}

eval if defined!(_WIN32) {
    priv fn win_bit(pf: i32, f: Feature) -> u64 {
        if win::IsProcessorFeaturePresent(pf as u32) != 0 {
            return bit_of(f)
        }

        return 0
    }

    priv fn detected_windows() -> u64 {
        eval if defined!(__x86_64__) || defined!(__i386__) {
            return pack(x86_features())
        } else if defined!(__aarch64__) {
            // one flag covers AES, PMULL, SHA1 and SHA2
            const crypto = win_pf::PF_ARM_V8_CRYPTO_INSTRUCTIONS_AVAILABLE
            return pack(
                bit_of(.Neon) | win_bit(crypto, .Aes) | win_bit(crypto, .Pclmul) | win_bit(
                    crypto,
                    .Sha,
                ) | win_bit(
                    win_pf::PF_ARM_V8_CRC32_INSTRUCTIONS_AVAILABLE,
                    .Crc32,
                ) | win_bit(
                    win_pf::PF_ARM_V81_ATOMIC_INSTRUCTIONS_AVAILABLE,
                    .Lse,
                ) | win_bit(win_pf::PF_ARM_SVE_INSTRUCTIONS_AVAILABLE, .Sve) | win_bit(
                    win_pf::PF_ARM_SVE2_INSTRUCTIONS_AVAILABLE,
                    .Sve2,
                ),
            )
        } else {
            return pack(0)
        }
    }
}

// NetBSD, WASI, UEFI, legacy BIOS and bare machines: x86 asks the CPU, as
// does aarch64 with no OS (it runs at EL1 or higher). aarch64 NetBSD and
// every other architecture report the baseline.
priv fn detected_else() -> u64 {
    eval if defined!(__x86_64__) || defined!(__i386__) {
        return pack(x86_features())
    } else if defined!(__aarch64__) && !defined!(__NetBSD__) {
        return pack(arm_id_features())
    } else {
        return pack(0)
    }
}
