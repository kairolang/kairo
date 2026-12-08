/* --- The Kairo Project ----------------- Lib/os/include/arch_arm.hh --- *
 *
 *   The aarch64 instructions os::arch::arm binds, each a function in
 *   namespace os::arch::arm: the compiler's intrinsic headers spell them as
 *   macros or always_inline functions, which an import cannot call.
 *   Scripts/os_gen.py writes os::arch::arm from this file: a function
 *   added here is a Kairo function after the next generation.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__aarch64__)

#include <arm_acle.h>

namespace os {
namespace arch {
namespace arm {

/* The ID registers are named by encoding: the assembler takes a register's
 * name only with the feature that adds it (ID_AA64ZFR0_EL1 needs SVE). At
 * EL0 a read traps; Linux, FreeBSD and macOS emulate it, so the tiers with
 * no OS (EL1 or higher) are the ones that read them directly. */

/// ID_AA64ISAR0_EL1: AES and PMULL (bits 4-7), SHA1 (8-11), SHA2 (12-15),
/// CRC32 (16-19), the LSE atomics (20-23), RNDR (60-63).
inline unsigned long long id_aa64isar0() { return __arm_rsr64("S3_0_C0_C6_0"); }

/// ID_AA64PFR0_EL1: FP (bits 16-19), AdvSIMD (20-23; 15 is none), SVE (32-35).
inline unsigned long long id_aa64pfr0() { return __arm_rsr64("S3_0_C0_C4_0"); }

/// ID_AA64ZFR0_EL1: the SVE version (bits 0-3; 1 is SVE2). Zero without SVE.
inline unsigned long long id_aa64zfr0() { return __arm_rsr64("S3_0_C0_C4_4"); }

} // namespace arm
} // namespace arch
} // namespace os

#endif
