/// --- The Kairo Project ---------------------- Resolution/SearchRoot.k --- ///
///
///   SearchRoot: one import root, with its module name and directory index.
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
ffi "c++" import "llvm/ADT/ArrayRef.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/Support/Error.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "vector"

import Location::SourceManager::SourceManager
import Memory::MappedFileBuffer::MappedFileBuffer
import Resolution::DirEntry::DirEntry
import Resolution::FileExtensions::FileExtensions
import Support::Ascii::{
    copy_strings,
    is_ident_char,
    is_ident_start,
}
import Support::FileIO::Path::Path
import std
import std::c_char

pub class SearchRoot {
    pub var base_path: Path
    pub var ext_cfg:   *FileExtensions
    pub var root:      *DirEntry?
    pub var priority:  u32

    /// The root's MODULE name: the leading SEGMENTS every module under it
    /// carries (Compiler/Spec/Imports.md#path-resolution). `-I ~/foo` over a `~/foo/module.k` pinning
    /// `module foo` is a root named `foo`, so `~/foo/a.k` is `foo::a` from
    /// every importer. Empty for an unnamed
    /// search dir (the cwd, an unpinned -I): its files are importable by
    /// their bare path under it, with no prefix.
    ///
    /// Multi-segment because a root's name is a module PATH, not an
    /// identifier: Kairo's own standard library registers under `kairo::std`
    /// so that `Lib/std/vec.k` is `kairo::std::vec` and emits into
    /// `::kairo::std`, which can never collide with C++'s own `std`.
    pub var name: [string]

    /// The leading segments an IMPORT writes to reach this root. Equal to
    /// `name` unless the root registered a shorter spelling: the std root is
    /// NAMED `kairo::std` (its identity and namespace) but SPELLED `std`, so
    /// source writes `import std::io` and still gets `kairo::std::io`.
    /// resolve_module_rel matches on this; canonical_module_path never reads
    /// it, which is what keeps the emitted namespace independent of it.
    pub var spelling: [string]

    /// A library named by its pinned module.k (`module foo`): found in an
    /// immediate subdirectory of another root, or an -I dir whose own
    /// module.k pins it, except the driver's explicitly named roots
    /// (builtin, kairo::std). Reached by its NAME only: resolve_module_rel's
    /// last-resort probe of every root with the path as written skips it, so
    /// a pinned library never makes its files importable unqualified from
    /// the whole build.
    pub var discovered: bool = false

    /// One of the driver's explicitly named roots (builtin, kairo::std). Its
    /// tree is not read for files that pin their own path until no file
    /// answers an import of it (ImportResolver::resolve_library_pin).
    pub var toolchain: bool = false

    /// `base_path` with its symlinks resolved, for asking whether two roots
    /// are ONE directory: a vendored `b/geolink -> a/geometry` and an `-I
    /// a/geometry` must be one library, not an R018E between two spellings
    /// of it. Never printed; diagnostics quote base_path, what was typed.
    pub var real_dir: string

    /// How the root was found, for R018E: "the current directory", "a -I
    /// directory", "a subdirectory of ..." and so on. Empty when unknown.
    pub var origin: string

    fn SearchRoot(self,
                  const path:     Path,
                  priority:       u32,
                  ext_cfg:        *FileExtensions,
                  const name:     [string] = Vector<string>(),
                  const spelling: [string] = Vector<string>(),
                  const origin:   string   = "") {
        self.origin    = origin.copy()
        self.base_path = path.copy()
        self.real_dir  = Path::real_path_of(path.full_path())
        self.priority  = priority
        self.name      = copy_strings(name)
        self.spelling = if (spelling.size() > 0) => (copy_strings(spelling))
                        else => copy_strings(name)

        self.ext_cfg = ext_cfg
        self.root    = @create DirEntry(path.filename(), true)
        self.root->set_fs_path(path)
        self.root->ext_cfg = ext_cfg
    }

    // Move-only: the destructor destroys `root`, so a copy would destroy it
    // twice. The source is left with no root.
    @move fn SearchRoot(self, other: Self) {
        self.base_path  = other.base_path
        self.ext_cfg    = other.ext_cfg
        self.root       = other.root
        self.priority   = other.priority
        self.name       = std::move(other.name)
        self.spelling   = std::move(other.spelling)
        self.discovered = other.discovered
        self.toolchain  = other.toolchain
        self.real_dir   = std::move(other.real_dir)
        self.origin     = std::move(other.origin)
        other.root      = &null
    }

    fn op finally (self) {
        if self.root != &null {
            @destroy self.root
        }
    }
}

/// Split a root name written as a module path (`kairo::std`) into its
/// segments. One home for the split so a module.k pin, the driver's own
/// registrations and any future caller agree on what a dotted name means.
/// An empty or all-separator name yields an empty vec: an unnamed search dir.
pub fn split_module_name(const name: string) -> [string] {
    var out:    [string]
    var current          = string()

    // `run` is the offset of the first byte not yet in `current`; every cut
    // is at an ASCII colon, so no run ends inside a character.
    var i:   usize = 0
    var run: usize = 0
    while i < name.size() {
        if i + 1 < name.size()
            && name.data()[i] == (':' as u8)
            && name.data()[i + 1] == (':' as u8) {
            current += name[run..i]
            if current.size() > 0 {
                out.push(current.copy())
                current = string()
            }

            i += 2
            run = i
            continue
        }

        i += 1
    }

    current += name[run..]
    if current.size() > 0 {
        out.push(current.copy())
    }

    return out
}

/// `a::b::c` from its segments.
pub fn join_import_segments(const segs: [string]) -> string {
    var s = ""
    for var i: usize = 0; i < segs.size(); ++i {
        if i > 0 {
            s += "::"
        }

        s += segs[i]
    }

    return s
}

/// The MODULE ROOT of a file in directory `dir`: the nearest directory at
/// or above it that holds a `module.k` (pinned or not), or "" when none
/// does. One walk for both of its readers, so `import module::x` resolves
/// from exactly the directory whose files share `prot` (AST/VisibilityFacts.k):
/// a module is one thing to the import and to the access check. Walked on
/// the real path, so a symlinked tree and its target agree, and bounded by
/// the filesystem root. `missed` gets each module.k that was not there.
pub fn module_dir_at_or_above(const dir: string, missed: *[string]? = null) -> string {
    if dir.is_empty() || dir.starts_with("<") {
        return ""
    }

    var cur = Path::real_path_of(dir.copy())
    while cur.size() > 0 {
        var mod_k = Path::join_str(cur, "module.k")
        if Path::exists_at(mod_k) {
            return cur
        }

        if missed != null {
            missed->push(mod_k)
        }

        // Stop BEFORE an empty parent: joining "" with module.k is a
        // relative path, and the probe would read the cwd's module.k.
        var up = Path::parent_of(cur)
        if up.size() == 0 || up.size() >= cur.size() {
            break
        }

        cur = up.copy()
    }

    return ""
}

/// Whether `file` is a module.k, the one file whose pin names its directory
/// as a library; any other file's pin is its own module path
/// (Compiler/Spec/Imports.md#module-pinning).
pub fn pin_names_library(const file: string) -> bool {
    return Path::filename_of(file) == "module.k"
}

/// Two roots claiming ONE name is a build error (Compiler/Spec/Imports.md#path-resolution); two roots
/// where one name is a PREFIX of the other is not, because longest-first
/// matching in resolve_module_rel decides between them unambiguously.
pub fn root_names_equal(const a: [string], const b: [string]) -> bool {
    if a.size() != b.size() {
        return false
    }

    for var i: usize = 0; i < a.size(); ++i {
        if a[i] != b[i] {
            return false
        }
    }

    return true
}

/// True when `name` is a leading-segment prefix of `segments`. The empty
/// name (an unnamed search dir) is a prefix of everything, so callers that must not
/// match it check `name.size() > 0` first.
pub fn root_name_matches(const name: [string], const segments: [string]) -> bool {
    if name.size() > segments.size() {
        return false
    }

    for var i: usize = 0; i < name.size(); ++i {
        if name[i] != segments[i] {
            return false
        }
    }

    return true
}

/// Reads the pin of a module.k: the path of its bare `module a::b` declaration
/// when that is the file's FIRST declaration, else nothing.
///
/// A byte scan, not a lex: the resolver decides library names at index time,
/// before there is a SourceManager fid for the file, and it may look at a
/// module.k in every immediate subdirectory of every search root, so the cost
/// has to be one map and a few bytes, never a tokenization. It agrees with
/// the parser's `_is_module_pin` on what a pin is: comments are trivia, the
/// path is `ident (:: ident)*`, and it ends at `;`, EOF or a newline that is
/// not followed by `{` (`module foo` NEWLINE `{` is the block form).
pub class ModulePinScanner {
    pub var d: kairo::std::ConstPtr<u8> = &null
    pub var n: usize                    = 0
    pub var i: usize                    = 0

    fn at(self, k: usize) -> u8 {
        return if (k < self.n) => (self.d[k]) else => (0)
    }

    /// Spaces, tabs, `//` to end of line and NESTED `/* */` (the lexer nests
    /// them); newlines too when `nl` is set.
    fn skip(self, nl: bool) {
        while self.i < self.n {
            var c = self.at(self.i)
            if c == (' ' as u8) || c == ('\t' as u8) || c == ('\r' as u8) {
                self.i += 1
                continue
            }

            if c == ('\n' as u8) && nl {
                self.i += 1
                continue
            }

            if c == ('/' as u8) && self.at(self.i + 1) == ('/' as u8) {
                while self.i < self.n && self.at(self.i) != ('\n' as u8) {
                    self.i += 1
                }

                continue
            }

            if c == ('/' as u8) && self.at(self.i + 1) == ('*' as u8) {
                var depth: usize = 1
                self.i += 2
                while self.i < self.n && depth > 0 {
                    if self.at(self.i) == ('*' as u8) && self.at(self.i + 1) == ('/' as u8) {
                        depth -= 1
                        self.i += 2
                        continue
                    }

                    if self.at(self.i) == ('/' as u8) && self.at(self.i + 1) == ('*' as u8) {
                        depth += 1
                        self.i += 2
                        continue
                    }

                    self.i += 1
                }

                continue
            }

            return
        }
    }

    /// The identifier at the cursor, consumed, or "" with the cursor unmoved.
    fn ident(self) -> string {
        var out = string()
        if !is_ident_start(self.at(self.i)) {
            return out
        }

        while self.i < self.n && is_ident_char(self.at(self.i)) {
            out.push(self.at(self.i)) // identifier bytes are ASCII
            self.i += 1
        }

        return out
    }

    fn scan(self) -> [string] {
        var none: [string]
        // A UTF-8 BOM is not a declaration.
        if self.at(0) == 0xEF && self.at(1) == 0xBB && self.at(2) == 0xBF {
            self.i = 3
        }

        self.skip(true)
        if self.ident() != "module" {
            return none
        }

        var segs: [string]
        while true {
            self.skip(false)
            var seg = self.ident()
            if seg.size() == 0 {
                return none
            }

            segs.push(seg)
            self.skip(false)
            if self.at(self.i) == (':' as u8) && self.at(self.i + 1) == (':' as u8) {
                self.i += 2
                continue
            }

            break
        }

        if self.i >= self.n {
            return segs
        }

        var c = self.at(self.i)
        if c == (';' as u8) {
            return segs
        }

        if c != ('\n' as u8) {
            return none
        }

        self.skip(true)
        if self.i < self.n && self.at(self.i) == ('{' as u8) {
            return none
        }

        return segs
    }
}

/// How much of a file read_module_pin reads before it reads the whole: the
/// license header and first declaration of nearly every file.
eval PIN_HEAD_BYTES: usize = 4096

/// The path pinned by the first declaration of `file`, or empty. `read_ok`,
/// when given, is whether the file could be read: a file that could not has
/// no pin only for this call.
pub fn read_module_pin(file: string, read_ok: *bool? = &null) -> [string] {
    if read_ok != &null {
        *unwrap!(read_ok) = false
    }

    var none: [string]
    var fd = llvm::sys::fs::openNativeFileForRead(
        llvm::Twine(kairo::sref(file)),
    )

    if !(fd as bool) {
        llvm::consumeError(fd.takeError())
        return none
    }

    var head: [u8; PIN_HEAD_BYTES]
    var n:    usize                = 0
    var ok                         = true
    while n < PIN_HEAD_BYTES {
        var got = llvm::sys::fs::readNativeFile(
            fd.get(),
            llvm::MutableArrayRef<c_char>(
                unsafe ((unsafe &head[n]) as unsafe *c_char),
                PIN_HEAD_BYTES - n,
            ),
        )

        if !(got as bool) {
            llvm::consumeError(got.takeError())
            ok = false
            break
        }

        if got.get() == 0 {
            break
        }

        n += got.get() as usize
    }

    llvm::sys::fs::closeFile(&fd.get())
    if !ok {
        return none
    }

    // A scan that stops short of the end of the head, with the two bytes it
    // may look ahead, reads nothing the rest of the file could change.
    var sc = ModulePinScanner{}
    sc.d = unsafe (&head[0] as kairo::std::ConstPtr<u8>)
    sc.n = n
    var pin = sc.scan()
    if n == PIN_HEAD_BYTES && sc.i + 2 >= n {
        var buf = MappedFileBuffer()
        buf.load(&file)
        if !buf.is_valid() {
            return none
        }

        var mem = buf.bytes()
        pin = read_module_pin_bytes(mem.data(), mem.size())
    }

    if read_ok != &null {
        *unwrap!(read_ok) = true
    }

    return pin
}

/// The library name pinned by the first declaration of the text
/// `data[0..size]`, or empty: read_module_pin's scan over bytes already in
/// memory.
pub fn read_module_pin_bytes(data: kairo::std::ConstPtr<u8>, size: usize) -> [string] {
    var sc = ModulePinScanner{}
    sc.d = data
    sc.n = size
    return sc.scan()
}

/// read_module_pin of `file`, from the unsaved buffer `sm` holds for it
/// when it holds one (a language server's open document), else from the
/// disk. `sm` may be null.
pub fn read_module_pin_in(sm: *SourceManager?, file: string) -> [string] {
    if sm != null && sm->has_overlays() {
        var data: kairo::std::ConstPtr<u8> = &null
        var size: usize                    = 0
        if sm->overlay_bytes(Path(file), &data, &size) {
            return read_module_pin_bytes(data, size)
        }

        var real = Path::real_path_of(file.copy())
        if real != file && sm->overlay_bytes(Path(real), &data, &size) {
            return read_module_pin_bytes(data, size)
        }
    }

    return read_module_pin(file.copy())
}
