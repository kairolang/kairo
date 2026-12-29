/// --- The Kairo Project ------------- Support/FileIO/RecordedPaths.k --- ///
///
/// The path an object records for a file: what the path becomes after the
/// prefix maps of its cc1 words. An object key holds a path in this form
/// (Compiler/Spec/Incremental.md#validity-on-another-machine), so two
/// checkouts that map their folder to one name make one key.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import Support::FileIO::Path::Path

pub class RecordedPaths {
    priv var _debug:    [string]
    priv var _macro:    [string]
    priv var _coverage: [string]

    fn RecordedPaths(self) = default

    /// Takes `word` if it is one of cc1's three prefix maps. False for any
    /// other word
    pub fn take(self, const word: string) -> bool {
        return RecordedPaths::_take(word, "-fdebug-prefix-map=", &self._debug)
            || RecordedPaths::_take(word, "-fmacro-prefix-map=", &self._macro)
            || RecordedPaths::_take(
                word,
                "-fcoverage-prefix-map=",
                &self._coverage,
            )
    }

    /// Whether any map was taken
    pub fn maps(self) -> bool {
        return !self._debug.is_empty() || !self._macro.is_empty() || !self._coverage.is_empty()
    }

    /// `p` as the object records it. The maps can differ, and then each form
    /// is named: which of them an object holds is not known here
    pub fn of(self, const p: string) -> string {
        if !self.maps() {
            return p.copy()
        }

        var out  = Path::remap_prefix(p, self._debug, true)
        var text = Path::remap_prefix(p, self._macro)
        var cov  = Path::remap_prefix(p, self._coverage, true)
        if text != out || cov != out {
            out += "|" + text + "|" + cov
        }

        return out
    }

    priv static fn _take(const word: string, const flag: string, @inout to: [string]) -> bool {
        if !word.starts_with(flag) {
            return false
        }

        to.push(word[flag.size()..].copy())
        return true
    }
}
