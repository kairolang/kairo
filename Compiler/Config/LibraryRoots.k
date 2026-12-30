/// --- The Kairo Project ------------------------ Config/LibraryRoots.k --- ///
///
///   The libraries the toolchain ships, one row each: the module root the
///   driver registers for it, the directory it is staged in, and the flag
///   that names another copy.
///
///   The table is the only list of them. The flag registry defines each
///   row's flag, PreprocessorOptions holds one directory per row, root
///   discovery fills it, the import resolver gets one named root per row,
///   and "is this file library code" asks every row. A library added to the
///   toolchain is a row here and a directory in the staged tree.
///
///   Two rows are addressed by position as well, because the compiler reads
///   them for more than their root: builtin (the prelude, the lang items,
///   the runtime beside it) and std (the lang items it declares).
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

import AST::LangItems::{
    builtin_root_name,
    std_root_name,
    std_root_spelling,
}
import Resolution::SearchRoot::split_module_name
import Support::Ascii::copy_strings

/// Which flag takes a library out of a build. The layers stack builtin <-
/// os <- sys <- std, each built on the ones below it, so a flag that takes
/// one out needs the flags of every layer above it (CompilerSetup's
/// _check_library_flags).
pub enum LibraryRootGate derives u8 {
    /// --no-builtins: no copy is searched for (a found one would bring the
    /// hosted runtime beside it), its flag still registers the root.
    Builtins,
    /// --no-stdlib: no root at all, with or without its flag.
    Stdlib,
    /// --no-syslib, as Stdlib.
    Syslib,
    /// --no-oslib, as Stdlib.
    Oslib,
}

pub class LibraryRoot {
    /// the root's identity: the leading segments of every module under it
    /// and the namespace its declarations emit into
    pub var name:      string   = ""
    pub var name_segs: [string]
    /// what an import writes to reach it
    pub var spelling: string = ""
    /// its directory under <prefix>/lib, and under a given --resource-dir
    pub var subdir: string = ""
    /// the flag naming another copy, without the dashes
    pub var flag:      string = ""
    pub var flag_help: string = ""
    /// P008W when no copy is found: "<missing> not found: searched <dir>",
    /// and its note. Empty: a tree without this library is complete, and an
    /// import of it is an ordinary unresolved import.
    pub var missing:      string          = ""
    pub var missing_hint: string          = ""
    pub var gate:         LibraryRootGate = LibraryRootGate::Stdlib

    /// `segs` (a module path) lies under this root.
    pub fn holds(const self, const segs: [string]) -> bool {
        // the identity unsplit, as one segment
        if segs.size() > 0 && segs[0] == self.name {
            return true
        }

        if segs.size() < self.name_segs.size() {
            return false
        }

        for var i: usize = 0; i < self.name_segs.size(); ++i {
            if segs[i] != self.name_segs[i] {
                return false
            }
        }

        return true
    }
}

/// Rows of library_roots() the compiler names.
pub const BUILTIN_ROOT: usize = 0
pub const STD_ROOT:     usize = 1
pub const OS_ROOT:      usize = 2
pub const SYS_ROOT:     usize = 3

fn _library_root(const name:     string,
                 const spelling: string,
                 const subdir:   string,
                 const flag:     string) -> LibraryRoot {
    var r = LibraryRoot()
    r.name      = name.copy()
    r.name_segs = split_module_name(name)
    r.spelling  = spelling.copy()
    r.subdir    = subdir.copy()
    r.flag      = flag.copy()
    return r
}

fn _make_library_roots() -> [LibraryRoot] {
    var rows: [LibraryRoot]

    // BUILTIN_ROOT
    var builtin = _library_root(
        builtin_root_name(),
        builtin_root_name(),
        "builtin",
        "builtins-dir",
    )

    builtin.flag_help = "builtin module tree, overrides <resource-dir>/builtin; its parent becomes the runtime root"
    builtin.missing = "builtin module tree"
    builtin.missing_hint = "pass --builtins-dir=<dir> naming the directory that holds builtin's module.k; without it the prelude does not load and lang items such as `string` stay unbound"
    builtin.gate = LibraryRootGate::Builtins
    rows.push(builtin)

    // STD_ROOT
    var std_ = _library_root(
        std_root_name(),
        std_root_spelling(),
        "std",
        "std-dir",
    )

    std_.flag_help = "directory holding Kairo's standard library tree; overrides <resource-dir>/std"
    std_.missing   = "standard library"
    std_.missing_hint = "pass --std-dir=<dir> naming the standard library tree, or --no-stdlib to build without it"
    std_.gate = LibraryRootGate::Stdlib
    rows.push(std_)

    // The host's own interfaces, one module per system. Only --no-oslib
    // takes it out: a program built without std or a C library is the one
    // that calls the kernel through it.
    var os = _library_root("kairo::os", "os", "os", "os-dir")
    os.flag_help = "directory holding the os library tree (the host's own interfaces); overrides <resource-dir>/os"
    os.gate = LibraryRootGate::Oslib
    rows.push(os)

    // The portable layer over os that std reaches the host through. A tree
    // without it is complete, as one without os is.
    var sys = _library_root("kairo::sys", "sys", "sys", "sys-dir")
    sys.flag_help = "directory holding the sys library tree (the portable layer over os); overrides <resource-dir>/sys"
    sys.gate = LibraryRootGate::Syslib
    rows.push(sys)

    return rows
}

/// The table. Row order is the order the roots are registered in.
pub fn library_roots() -> *[LibraryRoot] {
    static rows: [LibraryRoot] = _make_library_roots()
    return &rows
}

/// `segs` (a module path) lies under one of the toolchain's libraries.
pub fn in_library_root(const segs: [string]) -> bool {
    for *r in *library_roots() {
        if r->holds(segs) {
            return true
        }
    }

    return false
}
