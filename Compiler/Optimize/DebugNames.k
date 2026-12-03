/// --- The Kairo Project ------------------------ Optimize/DebugNames.k --- ///
///
///   The debug-info pass: makes the debug info of a Kairo TU describe the
///   Kairo program, so a stock debugger shows Kairo frames, names and
///   types. Runs last in LLVM's pipeline (OptimizerLast), at every -O
///   level: by then every debug-info node exists, the coroutine frames
///   CoroSplit adds included, and nothing after it creates more.
///
///   A module without a compile unit that carries debug info is left
///   alone, so the pass costs nothing without -g.
///
///   Order (Optimize/DebugRename.k states the contract):
///     1. hiding (Optimize/DebugHide.k): compiler temporaries dropped,
///        helpers marked artificial, on clang's spellings;
///     2. renaming (Optimize/DebugRename.k);
///     3. one DebugRemap walk applying every node replacement.
///
///   Registered by CodegenBackend::run for a Kairo TU and by the kcc host
///   compile of a C++ file that includes .k files; DebugPassContext says
///   which. --disable-kairo-pass=debug-names turns it off.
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

import Optimize::DebugContext::DebugPassContext
import Optimize::DebugInfo::{
    DebugRemap,
    debug_units,
}
import Optimize::DebugRename::debug_rename
import Optimize::KairoPass::{
    KairoPass,
    PassPoint,
}

/// The pass. One instance per module run (Optimize/PassRegistry.k).
pub class DebugNames impl KairoPass {
    pub fn DebugNames(self) { }

    pub static fn pass_name() -> string {
        return "debug-names"
    }

    /// Last: see the header.
    pub static fn pass_point() -> PassPoint {
        return PassPoint::OptimizerLast
    }

    /// Every level: the debug info a debugger reads is the same at -O0 and
    /// above. Without -g the run finds no compile unit and returns.
    pub static fn enabled(opt_level: i32, size_level: i32) -> bool {
        return true
    }

    /// Rewrites `m`'s debug info; `ctx` is a DebugPassContext or null (a
    /// Kairo TU). True when anything changed.
    pub fn run(self,
               m:   unsafe *llvm::Module,
               f:   unsafe *llvm::Function,
               ctx: unsafe *void) -> bool {
        var units = debug_units(m)
        if units.size() == 0 {
            return false
        }

        var        own  = DebugPassContext()
        var unsafe *raw = unsafe (ctx as unsafe *DebugPassContext)
        var dctx: *DebugPassContext = if raw != &null => unsafe (raw as *DebugPassContext)
                                      else => &own
        var remap   = DebugRemap()
        var changed = debug_rename(m, dctx, &remap)
        if remap.run(m) {
            changed = true
        }

        return changed
    }
}
