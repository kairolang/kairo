/// --- The Kairo Project ------------------------ Support/FileIO/Path.k --- ///
///
///   Path: an absolute UTF-8 path, queried through LLVM's path library.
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
ffi "c++" import "llvm/ADT/SmallString.h"
ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/ADT/Twine.h"
ffi "c++" import "llvm/ADT/iterator_range.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "llvm/Support/Path.h"
ffi "c++" import "Native/FileSystem.hh" // dir_entry_type: `type` is a keyword
ffi "c++" import "system_error"

import Native::Shims::write_file_exact
import Support::Ascii::{
    find,
    string_from_ref,
}
import Support::FileIO::FileSystem::FileType

/// high-level abstraction over llvm::sys::path / llvm::sys::fs.
///
/// `Path` holds an absolute path as a plain UTF-8 string and answers every
/// query through LLVM's path library, the same one clang and the linker
/// API (Linker/API/FS.k) use. Sharing it is the point: a path Kairo
/// spells and a path clang spells for the same file come out of one
/// normaliser, so they compare equal as strings.
///
/// key behaviors:
///   - converts input into an absolute path on construction ('.' segments
///     dropped, '..' folded as the filesystem resolves it: see
///     _fold_dot_dots).
///   - performs validation unless `mustExist = false`.
///   - caches file type for faster attribute lookups.
///   - stores and returns the generic ('/'-separated) form on every host.
///
/// This class is designed as a thin wrapper and does not perform
/// any I/O beyond filesystem metadata queries.
///
/// See FileSystem, VirtualFileManager, MappedFileBuffer.

pub class Path {
    pub var path_data:  string   ///< absolute, generic-form path.
    pub var entry_type: FileType ///< cached type of the path entry.

    /// default constructor (creates empty path).
    pub fn Path(self) = default

    /// constructs and validates a new Path from string input.
    ///
    /// ### Parameters
    /// - `input`: raw path string (absolute or relative).
    /// - `mustExist`: if true, checks that the path exists on disk.
    ///
    /// - converts `input` into an absolute path against the process cwd.
    /// - crashes if the path is empty or non-existent when `mustExist` is true.
    ///
    /// Warning:
    /// this constructor performs a system call to check existence.
    pub fn Path(self, const input: string, must_exist: bool = false) {
        self.path_data = Path::_normalize(input)

        if self.path_data.is_empty() {
            kairo::std::ice_fail("Path: empty path string")
        }

        // Follows symlinks, as the libc++ status() this replaced did: a link
        // to a file reports regular_file, never symlink_file.
        self.entry_type = llvm::sys::fs::get_file_type(
            llvm::Twine(kairo::sref(self.path_data)),
            true,
        )

        if must_exist && !self._entry_exists() {
            kairo::std::ice_fail(f"Path: path does not exist: {self.path_data}")
        }
    }

    /// a Path for `abs` whose type the caller already knows, from
    /// a readdir record or a probe's own stat. No syscall.
    ///
    /// `abs` must already be absolute and generic-form (a
    /// Path::join off another Path is); it is stored as given.
    /// A second Path naming the same entry, its cached type included.
    pub fn copy(const self) -> Path {
        return Path::from_known(self.path_data, self.entry_type)
    }

    pub static fn from_known(const abs: string, t: FileType) -> Path {
        var p = Path()
        p.path_data  = abs.copy()
        p.entry_type = t
        return p
    }

    /// ICEs when the cwd cannot be read; a driver checks cwd_str() first
    /// (CompilerInstance::apply_input_options).
    pub static fn cwd() -> Path {
        return Path(Path::cwd_str())
    }

    /// the process cwd, or "" when getcwd fails: the directory was removed
    /// while the process stood in it, or a parent is not searchable.
    pub static fn cwd_str() -> string {
        var buf: llvm::SmallString<256>
        if llvm::sys::fs::current_path(&buf).value() != 0 {
            return ""
        }

        return string_from_ref(buf.str())
    }

    static fn home() -> Path {
        var buf: llvm::SmallString<256>
        if !llvm::sys::path::home_directory(&buf) {
            kairo::std::ice_fail("Path::home: no home directory (HOME not set)")
        }

        return Path(string_from_ref(buf.str()))
    }

    pub static fn temp_dir() -> Path {
        var buf: llvm::SmallString<256>
        llvm::sys::path::system_temp_directory(true, &buf)
        return Path(string_from_ref(buf.str()))
    }

    static fn root() -> Path {
        return Path("/")
    }

    /// `p` made absolute against `base`, IF it names something on
    /// disk; otherwise `p` exactly as given.
    ///
    /// For option values (-I, --sysroot, --resource-dir, inputs):
    /// resolving them once, up front, means nothing downstream
    /// re-resolves a relative spelling against a different
    /// directory (a PCH's, a chdir'd cwd). A path that does not exist
    /// is left alone so the diagnostic that rejects it later quotes
    /// what the user typed. No stat beyond the one existence check;
    /// symlinks are NOT resolved.
    ///
    /// ### Parameters
    /// - `base`: directory a relative `p` is taken against; "" means the
    ///   process cwd.
    pub static fn absolute_if_exists(p: string, const base: string = "") -> string {
        if p.is_empty() {
            return p
        }

        var cand = p.copy()
        if !base.is_empty() && !llvm::sys::path::is_absolute(llvm::Twine(kairo::sref(p))) {
            cand = Path::join_str(base, p.copy())
        }

        if !Path::exists_at(cand) {
            return p
        }

        return Path::_normalize(cand)
    }

    /// `rel` appended to `base`, purely lexically (no stat).
    ///
    /// An absolute `rel` replaces `base`, matching
    /// filesystem::path's operator/ that the callers were written
    /// against; llvm's append() would glue the two together instead.
    pub static fn join_str(const base: string, rel: string) -> string {
        if base.is_empty() || llvm::sys::path::is_absolute(llvm::Twine(kairo::sref(rel))) {
            return rel
        }

        // posix style: Path stores the generic form on every host, and a
        // native append would splice a '\\' into it on Windows.
        var buf = llvm::SmallString<256>(kairo::sref(base))
        llvm::sys::path::append(
            &buf,
            llvm::sys::path::Style::posix,
            llvm::Twine(kairo::sref(rel)),
        )

        return string_from_ref(buf.str())
    }

    /// `p` after the `old=new` entries of `maps` (`--remap-path-prefix`),
    /// applied the way clang applies -fmacro-prefix-map to `__FILE__`
    /// (LangOptions::remapPathPrefix): entries tried in descending order of
    /// `old`, the first that replace_path_prefix takes wins. Of two entries
    /// with one `old` the first counts (clang's map keeps the first insert);
    /// an entry with no `=` maps nothing. Kairo spells these names itself,
    /// so clang never sees them to remap.
    ///
    /// `last_wins`: as clang applies -fdebug-prefix-map and
    /// -fcoverage-prefix-map, the entries tried from the last to the first
    pub static fn remap_prefix(const p:    string,
                               const maps: [string],
                               last_wins:  bool = false) -> string {
        var out  = p.copy()
        var won  = llvm::StringRef() // `old` of the entry `out` came from
        var have = false
        for const *m in maps {
            var eq = find((*m), "=", 0)
            if eq == usize::MAX {
                continue
            }

            var old = kairo::sref((*m)).take_front(eq)
            if have && !last_wins && old.compare(won) <= 0 {
                continue
            }

            var to  = kairo::sref((*m)).drop_front(eq + 1)
            var buf = llvm::SmallString<256>(kairo::sref(p))
            if llvm::sys::path::replace_path_prefix(&buf, old, to) {
                out  = string_from_ref(buf.str())
                won  = old
                have = true
            }
        }

        return out
    }

    /// # string-level queries (no Path built, no stat)
    ///
    /// For callers holding a plain path string: building a Path stats the
    /// disk, and these only need the lexical answer.

    pub static fn parent_of(const p: string) -> string {
        var sr = llvm::sys::path::parent_path(kairo::sref(p))
        return string_from_ref(sr)
    }

    pub static fn filename_of(const p: string) -> string {
        var sr = llvm::sys::path::filename(kairo::sref(p))
        return string_from_ref(sr)
    }

    pub static fn stem_of(const p: string) -> string {
        var sr = llvm::sys::path::stem(kairo::sref(p))
        return string_from_ref(sr)
    }

    pub static fn extension_of(const p: string) -> string {
        var sr = llvm::sys::path::extension(kairo::sref(p))
        return string_from_ref(sr)
    }

    /// `p` with every symlink resolved, or `p` unchanged when it cannot
    ///        be (it does not exist). On Linux one lstat once `p`'s
    ///        directory is known (_real_by_dir), else realpath(3).
    ///
    /// For IDENTITY comparisons only: "are these two spellings one
    /// directory?", never for a path that is printed or stored:
    /// what the user typed (a vendored symlink) is what a diagnostic
    /// should quote.
    pub static fn real_path_of(p: string) -> string {
        if p.is_empty() {
            return p
        }

        // Linux's realpath only resolves links and dots, so a path whose
        // last part is no link is its directory's real path plus that part;
        // macOS and Windows also fix the last part's case, so they ask the OS
        var ok = false
        eval if defined!(__linux__) {
            return Path::_real_by_dir(p, &ok)
        } else {
            return Path::_real_path_os(p, &ok)
        }
    }

    /// real_path_of on Linux: the real path of `p`'s directory, from
    /// _real_dirs, plus its last part. One lstat of `p` per call, so a
    /// file made, deleted or turned into a link since is seen as realpath
    /// sees it: missing gives `p` back, a link is resolved whole. A
    /// directory not cached yet is found the same way, one lstat per level.
    /// `ok`: `p` exists (realpath answered).
    priv static fn _real_by_dir(const p: string, @inout ok: bool) -> string {
        ok = false
        var dir  = Path::parent_of(p)
        var leaf = Path::filename_of(p)
        // relative (the cwd may move), `.`/`..`, a trailing `/`, the root
        if !Path::is_absolute_str(dir)
            || leaf.is_empty()
            || leaf == "."
            || leaf == ".."
            || dir.size() >= p.size() {
            return Path::_real_path_os(p, &ok)
        }

        var *c   = Path::_real_dirs()
        var rdir = ""
        var hit  = false
        {
            var rlock = kairo::std::SharedLock(c->mu)
            var *got? = c->dirs.get(dir)
            if got != null {
                rdir = (*got).copy()
                hit  = true
            }
        }

        if !hit {
            var dir_ok = false
            rdir = Path::_real_by_dir(dir, &dir_ok)
            if !dir_ok {
                return p.copy() // no directory, so no `p`: realpath's failure answer
            }

            var wlock = kairo::std::UniqueLock(c->mu)
            c->dirs[dir] = rdir.copy()
        }

        var t = llvm::sys::fs::get_file_type(llvm::Twine(kairo::sref(p)), false)
        if t == FileType::file_not_found {
            return p.copy()
        }

        if t == FileType::symlink_file || t == FileType::status_error {
            return Path::_real_path_os(p, &ok)
        }

        ok = true
        if rdir.ends_with("/") {
            return rdir + leaf
        }

        return rdir + "/" + leaf
    }

    /// Directory spelling -> its real path, for _real_by_dir; shared by
    /// every thread. Stale only if a directory above one is swapped for a
    /// link, or a link above it retargeted, while the process runs.
    priv static fn _real_dirs() -> *RealDirs {
        static c: RealDirs
        return &c
    }

    /// realpath(3): one readlink per part of `p`. `p` itself when it
    /// fails, with `ok` false.
    priv static fn _real_path_os(const p: string, @inout ok: bool) -> string {
        ok = false
        var buf: llvm::SmallString<256>
        if llvm::sys::fs::real_path(llvm::Twine(kairo::sref(p)), &buf, false).value() != 0 {
            return p.copy()
        }

        var generic = llvm::sys::path::convert_to_slash(
            llvm::StringRef(buf.data(), buf.size()),
        )

        ok = true
        return string::from_bytes_unchecked(
            unsafe ((generic.data() as unsafe *const u8) as *const u8),
            generic.size(),
        )
    }

    /// # filesystem mutations

    /// `dir` and every missing parent. True when it exists afterwards.
    pub static fn make_dirs(const dir: string) -> bool {
        if dir.is_empty() {
            return true
        }

        return llvm::sys::fs::create_directories(
            llvm::Twine(kairo::sref(dir)),
            true,
        ).value() == 0
    }

    /// The directory `file` will be written into, created if missing.
    pub static fn make_parent_dirs(const file: string) -> bool {
        return Path::make_dirs(Path::parent_of(file))
    }

    /// chdir. False (nothing changed) when `dir` cannot be entered.
    pub static fn set_cwd(const dir: string) -> bool {
        return llvm::sys::fs::set_current_path(llvm::Twine(kairo::sref(dir))).value() == 0
    }

    /// `dir` and everything under it; a missing `dir` is not an error.
    pub static fn remove_tree(const dir: string) {
        if dir.is_empty() {
            return
        }

        llvm::sys::fs::remove_directories(llvm::Twine(kairo::sref(dir)), true)
    }

    pub static fn remove_file(const p: string) {
        llvm::sys::fs::remove(llvm::Twine(kairo::sref(p)), true)
    }

    /// Where temporary files may go, in the order they are tried: the
    /// system's temporary directory, /tmp and /var/tmp where the host has
    /// them, then the directory of `output` when one is given
    pub static fn temp_dirs(const output: string = "") -> [string] {
        var dirs: [string]
        dirs.push(Path::temp_dir().path_data.copy())
        eval if !defined!(_WIN32) {
            if !("/tmp" in dirs) {
                dirs.push("/tmp")
            }

            if !("/var/tmp" in dirs) {
                dirs.push("/var/tmp")
            }
        }

        if !output.is_empty() {
            var dir = Path::parent_of(output)
            if dir.is_empty() {
                dir = "."
            }

            if !(dir in dirs) {
                dirs.push(dir)
            }
        }

        return dirs
    }

    /// temp_dirs as one list, for a diagnostic
    pub static fn temp_dirs_text(const output: string = "") -> string {
        var text = ""
        for *dir in Path::temp_dirs(output) {
            if !text.is_empty() {
                text += ", "
            }

            text += dir->copy()
        }

        return text
    }

    /// A fresh, uniquely named directory in the first of temp_dirs(output)
    /// that takes one; "" when none does. The caller owns removing it
    /// (remove_tree)
    pub static fn make_temp_dir(const prefix: string, const output: string = "") -> string {
        for *dir in Path::temp_dirs(output) {
            // createUniqueDirectory puts a relative prefix under the system
            // temp dir, so an output directory such as "." is anchored first
            var base = llvm::SmallString<256>(
                kairo::sref(Path::join_str(dir->copy(), prefix.copy())),
            )

            llvm::sys::fs::make_absolute(&base)
            var out: llvm::SmallString<256>
            if llvm::sys::fs::createUniqueDirectory(llvm::Twine(base), &out).value() == 0 {
                return string_from_ref(out.str())
            }
        }

        return ""
    }

    /// Reads all of standard input into `out`. False on a read error.
    pub static fn read_stdin(out: *string) -> bool {
        var buf = llvm::MemoryBuffer::getSTDIN()
        if buf.getError().value() != 0 {
            return false
        }

        *out = string_from_ref(buf.get()->getBuffer())
        return true
    }

    /// Writes `text` to `p` in one go, truncating. False on failure.
    pub static fn write_file(const p: string, const text: string) -> bool {
        return write_file_exact(kairo::sref(p), kairo::sref(text)).value() == 0
    }

    /// the type of a directory_iterator entry, from the readdir
    /// record itself where the OS supplies one (d_type).
    ///
    /// A second stat is paid only for a symlink or an unknown type,
    /// and follows the link: a link to a directory must still be
    /// walked as one, as filesystem::directory_iterator's
    /// is_directory() did.
    pub static fn type_of_entry(const e: llvm::sys::fs::directory_entry) -> FileType {
        var t: FileType = kairo::dir_entry_type(e)
        if t == FileType::symlink_file || t == FileType::type_unknown {
            t = llvm::sys::fs::get_file_type(llvm::Twine(e.path()), true)
        }

        return t
    }

    /// whether `p` is spelled absolute: rooted at `/` (the generic form Path
    /// stores on every host), or absolute for the host, which on Windows
    /// adds a drive (`D:/x`) or a UNC root.
    pub static fn is_absolute_str(const p: string) -> bool {
        return (p.size() > 0 && p.data()[0] == ('/' as u8))
            || llvm::sys::path::is_absolute(llvm::Twine(kairo::sref(p)))
    }

    /// whether `p` names something on disk. One stat, no Path built,
    /// for probes that only need the answer.
    pub static fn exists_at(const p: string) -> bool {
        return llvm::sys::fs::exists(llvm::Twine(kairo::sref(p)))
    }

    /// checks if path exists.
    pub fn exists(const self) -> bool {
        return Path::exists_at(self.path_data)
    }

    /// returns file extension (including the dot).
    pub fn extension(const self) -> string {
        var sr = llvm::sys::path::extension(kairo::sref(self.path_data))
        return string_from_ref(sr)
    }

    /// returns the final filename component.
    pub fn filename(const self) -> string {
        var sr = llvm::sys::path::filename(kairo::sref(self.path_data))
        return string_from_ref(sr)
    }

    /// returns the final filename component without its extension.
    pub fn stem(const self) -> string {
        var sr = llvm::sys::path::stem(kairo::sref(self.path_data))
        return string_from_ref(sr)
    }

    /// the containing directory as a string; "" for a root or an
    /// empty Path. No stat.
    pub fn parent_path(const self) -> string {
        var sr = llvm::sys::path::parent_path(kairo::sref(self.path_data))
        return string_from_ref(sr)
    }

    /// `rel` under this path, as a string. No stat, for probes
    /// that stat the result themselves; `/` builds a full Path.
    pub fn join(const self, const rel: string) -> string {
        return Path::join_str(self.path_data, rel.copy())
    }

    /// this path relative to `base`, or "" when it is not strictly
    /// under `base` (equal, a sibling, or above it).
    ///
    /// Component-wise prefix match on the normalised strings, so
    /// `/a/bc` is not under `/a/b`. Lexical, like the
    /// lexically_relative() it replaces.
    pub fn relative_to(const self, const base: Path) -> string {
        var it   = llvm::sys::path::begin(kairo::sref(self.path_data))
        var end  = llvm::sys::path::end(kairo::sref(self.path_data))
        var bit  = llvm::sys::path::begin(kairo::sref(base.path_data))
        var bend = llvm::sys::path::end(kairo::sref(base.path_data))

        while bit != bend {
            if it == end || *it != *bit {
                return ""
            }

            ++it
            ++bit
        }

        if it == end {
            return ""
        }

        var buf: llvm::SmallString<256>
        while it != end {
            llvm::sys::path::append(
                &buf,
                llvm::sys::path::Style::posix,
                llvm::Twine(*it),
            )

            ++it
        }

        return string_from_ref(buf.str())
    }

    /// returns the absolute normalized path as string.
    pub fn full_path(const self) -> string {
        return self.path_data.copy()
    }

    /// returns the cached filesystem entry type.
    fn file_type(const self) -> FileType {
        return self.entry_type
    }

    /// true if the path refers to a directory.
    pub fn is_directory(const self) -> bool {
        return self.entry_type == FileType::directory_file
    }

    /// true if the path refers to a regular file.
    pub fn is_regular_file(const self) -> bool {
        return self.entry_type == FileType::regular_file
    }

    /// true if the path refers to a symbolic link.
    pub fn is_symlink(const self) -> bool {
        return self.entry_type == FileType::symlink_file
    }

    /// true if the path refers to a fifo node.
    fn is_fifo(const self) -> bool {
        return self.entry_type == FileType::fifo_file
    }

    /// true if the path refers to a unix domain socket.
    fn is_socket(const self) -> bool {
        return self.entry_type == FileType::socket_file
    }

    /// true if the path refers to a block device.
    fn is_block_device(const self) -> bool {
        return self.entry_type == FileType::block_file
    }

    /// true if the path refers to a character device.
    fn is_character_device(const self) -> bool {
        return self.entry_type == FileType::character_file
    }

    fn as_qualified_path(const self) -> [string] {
        /// returns a vector of path components from root to leaf.
        /// like for foo/bar/baz.txt, returns [abs .. "foo", "bar", "baz"].
        var components: [string]
        var range = llvm::make_range(
            llvm::sys::path::begin(kairo::sref(self.path_data)),
            llvm::sys::path::end(kairo::sref(self.path_data)),
        )

        for component in range {
            components.push(string_from_ref(component))
        }

        return components
    }

    pub fn op / (self, const other: string) -> Path {
        return Path(self.join(other))
    }

    fn op / (self, const other: Path) -> Path {
        return Path(self.join(other.path_data))
    }

    /// string representation for debugging/logging.
    ///
    /// ### Returns
    /// formatted as
    /// `"Path(path_data: <abs_path>, entry_type: <numeric_type>)"`.
    pub fn op as (const self) -> string {
        return f"Path(path_data: {self.path_data}, entry_type: {(self.entry_type as i32 as u32)})"
    }

    /// get_file_type() reports a failed stat as file_not_found (ENOENT) or
    /// status_error (anything else); both mean "nothing usable is there".
    priv fn _entry_exists(const self) -> bool {
        return self.entry_type != FileType::file_not_found
            && self.entry_type != FileType::status_error
    }

    /// Absolute against the process cwd, '.' segments dropped, '..'
    /// folded (_fold_dot_dots), generic separators.
    priv static fn _normalize(const input: string) -> string {
        var buf = llvm::SmallString<256>(kairo::sref(input))
        llvm::sys::fs::make_absolute(&buf)
        llvm::sys::path::remove_dots(&buf, false)
        var folded  = Path::_fold_dot_dots(string_from_ref(buf.str()))
        var generic = llvm::sys::path::convert_to_slash(kairo::sref(folded))

        return string::from_bytes_unchecked(
            unsafe ((generic.data() as unsafe *const u8) as *const u8),
            generic.size(),
        )
    }

    /// `abs` (absolute, native separators) with every `..` folded as the
    /// filesystem resolves it, so a file has one spelling however it was
    /// named: `/w/q/../p/x.k` is `/w/p/x.k`, and a module path, a source
    /// manager key or an include's identity computed from one spelling
    /// agrees with the other. The segment before a `..` is dropped when it
    /// is not a symlink; when it is, the path so far is resolved first,
    /// because `link/..` is the parent of the link's target, not the
    /// directory holding the link. A `..` at the root stays there. One
    /// lstat per `..`; a path without one is returned as it is.
    priv static fn _fold_dot_dots(const abs: string) -> string {
        if find(abs, "..", 0) == usize::MAX {
            return abs.copy()
        }

        var whole = kairo::sref(abs)
        var root  = llvm::sys::path::root_path(whole)
        var rel   = llvm::sys::path::relative_path(whole)
        var acc   = llvm::SmallString<256>(root)
        var any   = false
        var it    = llvm::sys::path::begin(rel)
        var end   = llvm::sys::path::end(rel)
        while it != end {
            if *it != kairo::sref("..") {
                llvm::sys::path::append(&acc, llvm::Twine(*it))
                ++it
                continue
            }

            any = true
            ++it
            if llvm::sys::fs::is_symlink_file(llvm::Twine(acc.str())) {
                var real: llvm::SmallString<256>
                if llvm::sys::fs::real_path(
                    llvm::Twine(acc.str()),
                    &real,
                    false,
                ).value() == 0 {
                    acc.clear()
                    llvm::sys::path::append(&acc, llvm::Twine(real.str()))
                }
            }

            if llvm::sys::path::root_path(acc.str()).size() < acc.size() {
                llvm::sys::path::remove_filename(&acc)
            }
        }

        if !any {
            return abs.copy()
        }

        return string_from_ref(acc.str())
    }
}

/// Path::_real_dirs's cache: what `mu` guards.
class RealDirs {
    pub var mu:   kairo::std::SharedMutex
    pub var dirs: {string: string}

    pub fn RealDirs(self) { }
}
