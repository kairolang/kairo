/// --- The Kairo Project -------------------- Analyzer/Server/TextUtil.k --- ///
///
///   Text helpers the server needs that are not Kairo-aware: search, case, top-level names, keywords.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///


ffi "c++" import "Native/Types.hh"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "optional"
ffi "c++" import "string"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "chrono"

import API::FS::LinkFS
import DocComment::rfind_from
import DocumentStore::{
    DocumentStore,
    fnv1a,
    path_to_uri,
    uri_to_path,
}
import Index::Legend::*
import Index::Snapshot::*
import Json::{
    JSON_NONE,
    JsonDoc,
    JsonWriter,
}
import JsonRpc::Transport
import Protocol::*
import Resolution::ModulePath::*
import Server::ClangdBridge::*
import Server::CodeActions::*
import Server::Completion::*
import Server::Diagnostics::*
import Server::Features::*
import Server::Formatting::*
import Server::Lifecycle::*
import Server::Lookup::*
import Server::Navigation::*
import Server::Output::*
import Server::Scheduling::*
import Server::Server::*
import Server::SignatureHelp::*
import Server::Structure::*
import Server::Tokens::*
import Server::Workers::*
import Support::Ascii::has_at
import Support::FileIO::Path::Path
import TextScan::{
    InterfacePlan,
    Span,
    call_at,
    interface_for,
    spans,
}
import Tuning::*
import Workspace::CompileCommandsLoader::{
    Project,
    project_file_name,
}
import std::io

/// Offset of `needle` in `hay` at or after `from`, or usize::MAX.
pub fn find_from(const hay: string, const needle: string, from: usize) -> usize {
    if needle.is_empty() || (needle.size() > hay.size()) {
        return usize::MAX
    }

    var last = hay.size() - needle.size()
    for var i: usize = from; i <= last; ++i {
        var m: usize = 0
        while (m < needle.size()) && (hay.data()[i + m] == needle.data()[m]) {
            m += 1
        }

        if m == needle.size() {
            return i
        }
    }

    return usize::MAX
}

/// A C or C++ source or header, by its extension.
pub fn is_cxx_source(const path: string) -> bool {
    var dot = rfind_from(path, ".", path.size())
    var sl  = rfind_from(path, "/", path.size())
    if (dot == usize::MAX) || ((sl != usize::MAX) && (dot < sl)) {
        return false
    }

    var ext = lower(path.subslice(dot + 1, path.size() - dot - 1))
    return (ext == "c")
        || (ext == "cc")
        || (ext == "cpp")
        || (ext == "cxx")
        || (ext == "c++")
        || (ext == "h")
        || (ext == "hh")
        || (ext == "hpp")
        || (ext == "hxx")
        || (ext == "ipp")
        || (ext == "m")
        || (ext == "mm")
}

/// The quoted `#include "x.k"` names of a C or C++ text, as written.
pub fn kairo_file_includes(const text: string) -> [string] {
    var out: [string]
    var all           = quoted_includes(text)
    for var i: usize = 0; i < all.size(); ++i {
        if all[i].ends_with(kairo_dot_ext()) {
            out.push(all[i].copy())
        }
    }

    return out
}

/// Every quoted `#include "x"` name of a C or C++ text, as written, in
/// order (the bridge follows headers to the `.k` files they include).
/// Textual: a conditional block (`#ifdef __cplusplus`) is not evaluated.
pub fn quoted_includes(const text: string) -> [string] {
    var out: [string]
    var i:   usize    = 0
    var n             = text.size()
    while i < n {
        var p = i
        while (p < n) && ((text.data()[p] == (' ' as u8)) || (text.data()[p] == ('\t' as u8))) {
            p += 1
        }

        var le = p
        while (le < n) && (text.data()[le] != ('\n' as u8)) {
            le += 1
        }

        if (p < le) && (text.data()[p] == ('#' as u8)) {
            p += 1
            while (p < le)
                && ((text.data()[p] == (' ' as u8)) || (text.data()[p] == ('\t' as u8))) {
                p += 1
            }

            if ((p + 7) <= le) && has_at(text, p, "include") {
                p += 7
                while (p < le)
                    && ((text.data()[p] == (' ' as u8)) || (text.data()[p] == ('\t' as u8))) {
                    p += 1
                }

                if (p < le) && (text.data()[p] == ('"' as u8)) {
                    var q = p + 1
                    while (q < le) && (text.data()[q] != ('"' as u8)) {
                        q += 1
                    }

                    var name = text.subslice(p + 1, q - p - 1)
                    if (q < le) && (!name.is_empty()) {
                        out.push(name.copy())
                    }
                }
            }
        }

        i = le + 1
    }

    return out
}

/// ASCII lower-casing: symbol search ignores case.
pub fn lower(const s: string) -> string {
    var out        = string()
    var run: usize = 0
    for var i: usize = 0; i < s.size(); ++i {
        var c = s.data()[i]
        if (c >= ('A' as u8)) && (c <= ('Z' as u8)) {
            out += s[run..i]
            out.push((c + 32) as char)
            run = i + 1
        }
    }

    out += s[run..]
    return out
}

/// Names a file declares at its top level, read from its text: a line that
/// starts (after an optional visibility keyword) with a declaring keyword and
/// a name. Private-looking names (a leading or trailing underscore) and
/// `priv` declarations are left out: an import cannot name them.
pub fn top_level_names(const src: string) -> [string] {
    var out: [string]
    var kws = keyword_list(
        "fn class struct enum union interface type const var static eval macro module",
    )

    var i: usize = 0
    var n        = src.size()
    while i < n {
        // one line, which must start in column 0 to be top level
        var le = i
        while (le < n) && (src.data()[le] != ('\n' as u8)) {
            le += 1
        }

        var p      = i
        var line   = src.subslice(i, le - i)
        var hidden = line.starts_with("priv ")
        if line.starts_with("pub ") || line.starts_with("prot ") || line.starts_with("priv ") {
            while (p < le) && (src.data()[p] != (' ' as u8)) {
                p += 1
            }

            p += 1
        }

        // skip modifiers before the declaring keyword (`inline fn`, `unsafe fn`)
        for var m: usize = 0; m < 3; ++m {
            var rest = src.subslice(p, le - p)
            if rest.starts_with("inline ")
                || rest.starts_with("unsafe ")
                || rest.starts_with("async ")
                || rest.starts_with("final ")
                || rest.starts_with("virtual ") {
                while (p < le) && (src.data()[p] != (' ' as u8)) {
                    p += 1
                }

                p += 1
            }
        }

        var we = p
        while (we < le) && is_ident_byte(src.data()[we]) {
            we += 1
        }

        var word     = src.subslice(p, we - p)
        var declares = false
        for var k: usize = 0; k < kws.size(); ++k {
            if kws[k] == word {
                declares = true
            }
        }

        if declares && (!hidden) && (we < le) && (src.data()[we] == (' ' as u8)) {
            var ns = we + 1
            // `fn <T> name(` : skip a generic list before the name
            if (ns < le) && (src.data()[ns] == ('<' as u8)) {
                while (ns < le) && (src.data()[ns] != ('>' as u8)) {
                    ns += 1
                }

                ns += 1
                while (ns < le) && (src.data()[ns] == (' ' as u8)) {
                    ns += 1
                }
            }

            var ne = ns
            while (ne < le) && is_ident_byte(src.data()[ne]) {
                ne += 1
            }

            var name = src.subslice(ns, ne - ns)
            if (ne > ns) && (name != "op") && (!name.starts_with("_")) && (!name.ends_with("_")) {
                var dup = false
                for var z: usize = 0; z < out.size(); ++z {
                    if out[z] == name {
                        dup = true
                    }
                }

                if !dup {
                    out.push(name.copy())
                }
            }
        }

        i = le + 1
    }

    return out
}

pub fn keyword_list(const all: string) -> [string] {
    var k:  [string]
    var cur          = string()
    for var i: usize = 0; i < all.size(); ++i {
        if all.data()[i] == (' ' as u8) {
            if !cur.is_empty() {
                k.push(cur.copy())
            }

            cur = string()
        } else {
            cur.push(all.data()[i])
        }
    }

    if !cur.is_empty() {
        k.push(cur.copy())
    }

    return k
}

pub fn is_ident_byte(c: u8) -> bool {
    return ((c >= ('a' as u8)) && (c <= ('z' as u8)))
        || ((c >= ('A' as u8)) && (c <= ('Z' as u8)))
        || ((c >= ('0' as u8)) && (c <= ('9' as u8)))
        || (c == ('_' as u8))
        || (c >= 128)
}

/// `s` cut to at most `max` characters (code points), the last of them an
/// ellipsis when something was dropped; `max` 0 keeps it whole. `cut` says
/// whether anything was dropped. Never splits a UTF-8 sequence.
pub fn truncate_chars(const s: string, max: usize, cut: *bool) -> string {
    (*cut) = false
    if max == 0 {
        return s.copy()
    }

    // The byte offset of the `max`-th character, and whether more follows.
    var n:        usize = 0
    var at:       usize = 0
    var keep_end: usize = 0
    while at < s.size() {
        if (s.data()[at] & 0xC0) != 0x80 {
            // A character starts here: the ellipsis replaces the last one
            // that fits, so the shown text is `max` characters in all.
            if n == (max - 1) {
                keep_end = at
            }

            n += 1
        }

        at += 1
    }

    if n <= max {
        return s.copy()
    }

    (*cut) = true
    return s.subslice(0, keep_end) + "…"
}

/// The text a type hint's tooltip shows: the type, without the `: ` the hint
/// puts before it. Any other hint is shown as it is.
pub fn inlay_tooltip_text(const label: string, kind: i64) -> string {
    if (kind == IHK_TYPE)
        && (label.size() > 2)
        && (label.data()[0] == (':' as u8))
        && (label.data()[1] == (' ' as u8)) {
        return label.subslice(2, label.size() - 2)
    }

    return label.copy()
}
