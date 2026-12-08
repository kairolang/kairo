/// --- The Kairo Project ------------------------- Driver/BatchResult.k --- ///
///
///   Aggregate result for a multi-file compilation batch.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

import Driver::TUResult::TUResult

/// Aggregate result returned by `CompilerInstance::execute()`.
///
/// Collects per-file `TUResult` records and accumulates totals across all
/// input files. `aborted` is set when any file emits a fatal diagnostic,
/// causing `execute()` to skip remaining files.
pub class BatchResult {
    pub var tu_results:     [TUResult]         ///< One entry per input file, in order.
    pub var elapsed_ms:     f64        = 0.0   ///< Total wall time for the batch.
    pub var total_errors:   u32        = 0
    pub var total_warnings: u32        = 0
    pub var aborted:        bool       = false ///< True if a fatal triggered early exit.

    fn BatchResult(self) {
        self.tu_results.reserve(8)
    }

    /// Every TU's objects in initialization order: every library object,
    /// then the rest, each part input by input in the order each action
    /// placed them (FrontendAction::_init_order). Mach-O runs static
    /// constructors in link order whatever their priority, so there this
    /// order is the only one; elsewhere it orders the initializers of one
    /// priority (CompilerInstance::_link reverses it for MinGW).
    pub fn link_objects(self) -> [string] {
        var out: [string]
        for *tr in self.tu_results {
            for var i: usize = 0; i < tr->library_objects; ++i {
                out.push(tr->objects[i].copy())
            }
        }

        for *tr in self.tu_results {
            for var i: usize = tr->library_objects; i < tr->objects.size(); ++i {
                out.push(tr->objects[i].copy())
            }
        }

        return out
    }

    /// Returns true if the batch completed without errors or abort.
    fn ok(self) -> bool {
        return !self.aborted && self.total_errors == 0
    }

    /// Returns a one-line human-readable summary of the batch result.
    fn summary(self) -> string {
        var s = f"{self.tu_results.size()} file(s): "
        s += f"{self.total_errors} error(s), {self.total_warnings} warning(s)"
        if self.aborted {
            s += " [ABORTED - fatal error]"
        }

        s += f" ({self.elapsed_ms:.1}ms)"
        return s
    }
}
