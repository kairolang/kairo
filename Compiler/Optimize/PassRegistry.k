/// --- The Kairo Project ---------------------- Optimize/PassRegistry.k --- ///
///
///   The one list of every Kairo pass LLVM runs on each Kairo TU's IR
///   (each a KairoPass, Optimize/KairoPass.k). The passes are compiled into
///   the compiler with the list; no plugin is loaded. CodegenBackend::run
///   hands each entry that runs at the TU's level to
///   Optimize/PassBridge.hh, which registers it with clang's
///   PassBuilder; --print-kairo-passes lists them and --disable-kairo-pass
///   turns one off by name. A kcc host compile of a C++ file that includes
///   .k files registers debug-names alone (debug_names_pass).
///
///   A new pass is a class meeting KairoPass under Optimize/ and one
///   info_of<P>() entry in kairo_passes() (unrolling_info_of<P>() for a
///   pass that unrolls loops).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/IR/Function.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import Optimize::AllocModel::AllocModel
import Optimize::AllocSplit::AllocSplit
import Optimize::DebugNames::DebugNames
import Optimize::GuardHoist::GuardHoist
import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
}
import Optimize::RetForward::RetForward
import Optimize::SpecDevirt::SpecDevirt
import Optimize::StripMine::StripMine
import Optimize::VecStack::VecStack

/// One pass as the registry lists it: a KairoPass's static answers, and
/// the plain function PassBridge.hh calls to run it.
pub struct KairoPassInfo {
    pub var name: string
    pub var point: PassPoint = PassPoint::PipelineStart
    pub var enabled: unsafe fn(i32, i32) -> bool
    pub var run:     unsafe fn(unsafe *llvm::Module, unsafe *llvm::Function, unsafe *void) -> bool
    /// The pass unrolls loops, so it is off where loop unrolling is
    /// (-fno-unroll-loops).
    pub var unrolls: bool = false
}

/// Runs a fresh `P` once.
fn <P impl KairoPass> run_fresh(m:   unsafe *llvm::Module,
                                f:   unsafe *llvm::Function,
                                ctx: unsafe *void) -> bool {
    var p = P()
    return p.run(m, f, ctx)
}

/// `P`'s registry entry.
fn <P impl KairoPass> info_of() -> KairoPassInfo {
    return KairoPassInfo {
        name:    P::pass_name(),
        point:   P::pass_point(),
        enabled: P::enabled,
        run:     run_fresh<P>,
    }
}

/// `P`'s registry entry, for a pass that unrolls loops.
fn <P impl KairoPass> unrolling_info_of() -> KairoPassInfo {
    var info = info_of<P>()
    info.unrolls = true
    return info
}

/// Every Kairo pass. Passes at one point run in this order.
pub fn kairo_passes() -> [KairoPassInfo] {
    return [
        info_of<SpecDevirt>(),
        info_of<AllocModel>(),
        info_of<AllocSplit>(),
        info_of<GuardHoist>(),
        info_of<RetForward>(),
        info_of<DebugNames>(),
        info_of<VecStack>(),
        unrolling_info_of<StripMine>(),
    ]
}

/// The debug-info pass's entry, for a compile that registers it alone.
pub fn debug_names_pass() -> KairoPassInfo {
    return info_of<DebugNames>()
}

/// Whether some pass is named `name`.
pub fn kairo_pass_known(const name: string) -> bool {
    var passes = kairo_passes()
    for *p in passes {
        if (*p).name == name {
            return true
        }
    }

    return false
}

/// Every pass's name, comma separated, for a message.
pub fn kairo_pass_names() -> string {
    var passes = kairo_passes()
    var out    = ""
    for *p in passes {
        if !out.is_empty() {
            out += ", "
        }

        out += (*p).name
    }

    return out
}

/// Whether `p` runs at -O`opt_level` / `size_level` (KairoPass::enabled)
/// when the passes named in `off` are turned off, and with loop
/// unrolling on (`unroll`) or off.
pub fn kairo_pass_runs(const p:    KairoPassInfo,
                       opt_level:  i32,
                       size_level: i32,
                       const off:  [string],
                       unroll:     bool = true) -> bool {
    for const *s in off {
        if *s == p.name {
            return false
        }
    }

    if p.unrolls && !unroll {
        return false
    }

    return p.enabled(opt_level, size_level)
}
