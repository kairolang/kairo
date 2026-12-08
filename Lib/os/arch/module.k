/// --- The Kairo Project ----------------------- Lib/os/arch/module.k --- ///
///
///   os::arch: the processor's own instructions, one module per area. cpu
///   holds the counters and random sources every architecture spells its own
///   way; x86 and arm hold what one architecture has, generated from the
///   compiler's intrinsic headers. The module itself holds nothing; a program
///   imports the area it uses. Nothing here needs an operating system.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
