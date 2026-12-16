/// --- The Kairo Project -------------------------- Location/LineMark.k --- ///
///
///   The line directives of a file: `@line(N)` and `@file("path")`.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// What a directive's own text is.
pub enum LineMarkForm derives u8 {
    Good,
    BadValue, ///< not one argument of the right kind
    NotAlone, ///< something else is on its line
}

/// One directive and the region it opens: every line from the one after it
/// to the next directive. `next` and `path` are the whole answer for the
/// region, what an earlier directive still says included; a malformed
/// directive opens one that changes nothing.
pub struct LineMark {
    pub var at:   u32          = 0 ///< offset of the `@`
    pub var from: u32          = 0 ///< offset of the region's first byte
    pub var line: usize        = 0 ///< the directive's own line, 1-based
    pub var next: usize        = 0 ///< the number reported for the line after it
    pub var path: string       = "" ///< the reported file as written; "" for the file itself
    pub var form: LineMarkForm = LineMarkForm::Good
}

/// Where a location is reported (SourceManager::reported).
pub struct ReportedLoc {
    pub var path:   string = ""
    pub var line:   usize  = 0
    pub var column: usize  = 0
    pub var actual: usize  = 0     ///< the line in the file itself
    pub var first:  usize  = 1     ///< the number reported for the region's first line
    pub var named:  bool   = false ///< `path` is a `@file` path
}
