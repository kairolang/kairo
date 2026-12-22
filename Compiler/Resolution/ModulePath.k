/// --- The Kairo Project ---------------------- Resolution/ModulePath.k --- ///
///
///   ModulePath: a module path as a list of identifier tokens.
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

import AST::ForeignReservedWords::is_cxx_keyword
import Support::Ascii::is_ident_char
import Token::IdentifierToken::IdentifierToken

pub class ModulePath impl Hash { // 256-bit class (32 bytes - max)
    pub var segments: [IdentifierToken] ///< each segment is an identifier token this does not include the "::" tokens

    pub fn ModulePath(self) = default
    @move fn ModulePath(self, other: Self) = default

    /// A duplicate: every field copied.
    pub fn copy(const self) -> Self {
        var out = ModulePath()
        out.segments = self.segments.copy()
        return out
    }

    fn op < (const self, const other: ModulePath) -> bool {
        var n = self.segments.size()
        if other.segments.size() < n {
            n = other.segments.size()
        }

        for i in (0 as usize)..(n) {
            if self.segments[i].name != other.segments[i].name {
                return self.segments[i].name < other.segments[i].name
            }
        }

        return self.segments.size() < other.segments.size()
    }

    /// Same segment names in the same order; token positions are not compared.
    pub fn op == (const self, const other: ModulePath) -> bool {
        if self.segments.size() != other.segments.size() {
            return false
        }

        for i in (0 as usize)..(self.segments.size()) {
            if self.segments[i].name != other.segments[i].name {
                return false
            }
        }

        return true
    }

    /// Hashes what == compares: the count, then each segment's name.
    fn hash(const self, @inout h: Hasher) {
        h.write_usize(self.segments.size())
        for i in (0 as usize)..(self.segments.size()) {
            h.write_u64(self.segments[i].name as u64)
        }
    }
}

/// `s`, a file or directory name, as one C++ identifier: any other byte
/// (each byte of a multibyte character) becomes `_`, a leading digit gets a
/// `_` before it, and a C++ keyword one after it (`operator` -> `operator_`;
/// a trailing `_` cannot collide with another keyword). Idempotent.
pub fn cxx_segment_of(const s: string) -> string {
    var out = ""
    for var i: usize = 0; i < s.size(); ++i {
        var c = s.data()[i]
        if is_ident_char(c) {
            out.push(c)
        } else {
            out += "_"
        }
    }

    if out.size() == 0 {
        return "_"
    }

    if out.data()[0] >= ('0' as u8) && out.data()[0] <= ('9' as u8) {
        return "_" + out
    }

    if is_cxx_keyword(out) {
        return out + "_"
    }

    return out
}

/// `geo/vec.hh` for the module path `geo::vec`: where `--emit-headers` puts
/// a module's header under its output directory, each segment spelled as a
/// C++ identifier (cxx_segment_of). The one statement of that layout, for
/// the emitter (Speller::header_path) and for kals, which tells the clangd
/// bridge where the header is (Analyzer/Index/Worker.k).
///
/// `stem`: the file stem of a file whose own pin gives it the path. Several
/// files may pin one path, so each writes `geo/vec.<stem>.k.hh`, a name no
/// module path, and no `.decl.hh` part of one (Friends::decl_unit_path),
/// spells: a segment holds no `.`.
pub fn header_path_of(segs: [const string;], const stem: string = "") -> string {
    var s = ""
    for var i: usize = 0; i < segs.size(); ++i {
        if i > 0 {
            s += "/"
        }

        s += cxx_segment_of(segs[i])
    }

    if !stem.is_empty() {
        s += "." + cxx_segment_of(stem) + ".k"
    }

    s += ".hh"
    return s
}

// --- file and path spellings ---------------------------------------------------
//
// For the tools around the compiler (kals) that name Kairo files and paths
// without a ModulePath in hand. The compiler's own sites still spell them.

/// `k`: a Kairo source file's extension.
pub fn kairo_ext() -> string {
    return "k"
}

/// `.k`.
pub fn kairo_dot_ext() -> string {
    return "." + kairo_ext()
}

/// `module`: the stem of the file that makes a directory a module.
pub fn module_file_stem() -> string {
    return "module"
}

/// `module.k`: `geo/module.k` is the module `geo`.
pub fn module_file_name() -> string {
    return module_file_stem() + kairo_dot_ext()
}

/// `::`, between the segments of a module path.
pub fn path_separator() -> string {
    return "::"
}
