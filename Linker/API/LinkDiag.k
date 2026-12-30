/// --- The Kairo Project ------------------------------- API/LinkDiag.k --- ///
///
///   LinkMessage records, and the parser that turns lld's stderr into them.
///
///   The API never touches DiagEngine. Callers get LinkMessage records and
///   map them onto their own diagnostic codes; the compiler driver is the
///   only place L001* exists. That keeps this layer usable from kld and from
///   tooling that has no engine.
///
///   lld's format (lld/Common/ErrorHandler.cpp, reportDiagnostic):
///
///       <logName>: error: <first line>
///       >>> <continuation>           (referenced by, defined in, ...)
///
///   logName is argv[0]'s basename, so "ld.lld" in-process and "kld" out of
///   process. Parsing keys on the ": error: " / ": warning: " marker, never
///   on the program name. Colors are off (--color-diagnostics=never), so no
///   escape codes reach this.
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

import API::Text::LinkText

pub enum LinkSeverity { Fatal, Error, Warning, Note, Remark, Info, Verbose, Debug }

pub struct LinkMessage {
    pub var severity: LinkSeverity = LinkSeverity::Note
    pub var text:     string ///< may span lines: lld's ">>>" block stays attached
    /// LinkABI found it, not lld: two inputs were built for different ABIs
    pub var abi: bool = false
}

pub class LinkDiag {
    pub static fn make(sev: LinkSeverity, const text: string) -> LinkMessage {
        var m = LinkMessage{}
        m.severity = sev
        m.text     = text.copy()
        return m
    }

    /// An error of LinkABI::check.
    static fn abi(const text: string) -> LinkMessage {
        var m = LinkDiag::make(LinkSeverity::Error, text)
        m.abi = true
        return m
    }

    /// Fatal + Error. Every "did this step fail" check compares this before
    /// and after, so a step never has to track its own failure flag.
    pub static fn error_count(const msgs: [LinkMessage]) -> usize {
        var n: usize = 0
        for const *m in msgs {
            if m->severity == LinkSeverity::Fatal || m->severity == LinkSeverity::Error {
                n += 1
            }
        }

        return n
    }

    /// lld stderr -> messages, appended to `out` in order.
    static fn parse(const text: string, @inout out: [LinkMessage]) {
        var have = false
        var cur  = LinkMessage{}
        for *line in LinkText::split_lines(text.copy()) {
            if LinkText::trim(*line).is_empty() {
                continue
            }

            if LinkText::starts_with(line->copy(), ">>>")
                || LinkText::starts_with(line->copy(), " ") {
                if have {
                    cur.text += "\n"
                    cur.text += *line
                } else {
                    out.push(LinkDiag::make(LinkSeverity::Note, *line))
                }

                continue
            }

            if have {
                out.push(cur)
            }

            cur  = LinkDiag::_classify(*line)
            have = true
        }

        if have {
            out.push(cur)
        }
    }

    /// The inputs a "duplicate symbol" message says define the symbol, in
    /// its order: each `>>> defined at|in X` entry, X replaced by the object
    /// path of the continuation line after it (`>>>   /tmp/a.o:(sym)`) when
    /// lld names a source location first (an object with debug info).
    /// Mach-O's lld names the object directly. Empty when the text has no
    /// such entries (COFF's one-line form).
    pub static fn definers(const text: string) -> [string] {
        var out: [string]
        for *line in LinkText::split_lines(text.copy()) {
            if !LinkText::starts_with(line->copy(), ">>>") {
                continue
            }

            var rest  = LinkText::trim(LinkText::slice(*line, 3, line->size()))
            var fresh = false
            if LinkText::starts_with(rest.copy(), "defined at ")
                || LinkText::starts_with(rest.copy(), "defined in ") {
                rest  = LinkText::trim(LinkText::slice(rest, 11, rest.size()))
                fresh = true
            }

            var obj      = LinkText::find(rest, ":(", 0)
            var have_obj = obj < rest.size()
            if have_obj {
                rest = LinkText::slice(rest, 0, obj)
            }

            if fresh {
                out.push(rest)
                continue
            }

            if have_obj && out.size() > 0 {
                out[out.size() - 1] = rest.copy()
            }
        }

        return out
    }

    /// Whether `line` is one of those lld-link writes to stderr under -verbose: its
    /// name ahead, as an error has, and no severity.
    static fn is_log(const line: string) -> bool {
        return ": " in line
            && !line.starts_with(">>>")
            && !line.starts_with(" ")
            && LinkDiag::_classify(line).text == line
    }

    /// The earliest marker wins, so a warning whose text quotes ": error: "
    /// stays a warning.
    priv static fn _classify(const line: string) -> LinkMessage {
        var n  = line.size()
        var pe = LinkText::find(line, ": error: ", 0)
        var pw = LinkText::find(line, ": warning: ", 0)
        var pn = LinkText::find(line, ": note: ", 0)

        if pe < n && pe <= pw && pe <= pn {
            return LinkDiag::make(
                LinkSeverity::Error,
                LinkText::slice(line, pe + 9, n),
            )
        }

        if pw < n && pw <= pn {
            return LinkDiag::make(
                LinkSeverity::Warning,
                LinkText::slice(line, pw + 11, n),
            )
        }

        if pn < n {
            return LinkDiag::make(
                LinkSeverity::Note,
                LinkText::slice(line, pn + 8, n),
            )
        }

        // The dispatcher's own errors (bad -flavor) carry no program prefix.
        if LinkText::starts_with(line.copy(), "error: ") {
            return LinkDiag::make(
                LinkSeverity::Error,
                LinkText::slice(line, 7, n),
            )
        }

        if LinkText::starts_with(line.copy(), "warning: ") {
            return LinkDiag::make(
                LinkSeverity::Warning,
                LinkText::slice(line, 9, n),
            )
        }

        return LinkDiag::make(LinkSeverity::Note, line)
    }
}
