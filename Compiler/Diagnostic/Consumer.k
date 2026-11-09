/// --- The Kairo Project ------------------------ Diagnostic/Consumer.k --- ///
///
///   Diagnostic output sink interface.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Diagnostic::Diagnostic::Diagnostic

/// Abstract sink that receives fully-formed \c Diagnostic objects from
/// \c DiagEngine.
///
/// Concrete implementations format and route diagnostics to stderr, stdout,
/// a file, or an in-memory string buffer. The \c finalize_* methods flush
/// any buffered output to the chosen destination; only one should be called
/// per consumer lifetime.
///
/// All methods are no-ops by default; subclasses override only what they need.
pub class DiagConsumer {
    fn DiagConsumer(self) = default

    // Polymorphic base whose destructor owns nothing; moving it is memberwise.
    @move fn DiagConsumer(self, other: Self) = default

    virtual fn op finally(self) { }
    /// Called once per diagnostic in emission order.
    virtual fn handle(self, diag: unsafe *Diagnostic) {
        0
    }

    /// Flush buffered diagnostics to stderr.
    virtual fn finalize_to_stderr(self) {
        0
    }

    /// Flush buffered diagnostics to stdout.
    virtual fn finalize_to_stdout(self) {
        0
    }

    /// Flush buffered diagnostics to \p path, overwriting any existing file.
    virtual fn finalize_to_file(self, const path: string) {
        0
    }

    /// Flush buffered diagnostics into a returned string.
    virtual fn finalize_to_string(self) -> string {
        return ""
    }
}
