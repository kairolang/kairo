/// --- The Kairo Project -------------- Extras/KaTAR/KTDecompress.k ------- ///
///
///   Archive extractor, the reverse of KTCompress: reads the trailer and the
///   table, refuses unsafe names, and writes each file to disk.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Version.hh" // ktextract_version

import TableEntry::*
import std::c_char
import std::io
import sys::args
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::rand

// The bytes as they are: pushing them one by one would encode each above 0x7f.
fn of_bytes(bytes: [const u8;]) -> string {
    if bytes.size() == 0 {
        return ""
    }

    return string::from_bytes_unchecked(const &bytes[0], bytes.size())
}

// A path's bytes, for messages and for joining entry names onto it.
fn text(path: OsStr) -> string {
    return of_bytes(path.bytes())
}

// Fills 'buf' from 'offset' on, or false when the file ends first or cannot be
// read.
fn read_exact(h: handle::RawHandle, @inout buf: [u8;], offset: usize) -> bool {
    try {
        var done: usize = 0
        while done < buf.size() {
            var rest: [u8;] = buf[done..buf.size()]
            var got:  usize = handle::read_at(h, &rest, (offset + done) as u64)
            if got == 0 {
                return false
            }

            done += got
        }
    } catch {
        return false
    }

    return true
}

// The decimal line of the trailer or the table at 'pos', which is moved past its
// newline. Null unless a number and a newline stand there.
fn number(bytes: [const u8;], @inout pos: usize) -> usize? {
    var digits: string = ""
    // the longest usize has 20 digits
    while pos < bytes.size() && digits.size() <= 20 {
        var c: u8 = bytes[pos]
        ++pos
        if c == ('\n' as u8) {
            return digits.parse<usize>()
        }

        digits.push(c)
    }

    return null
}

// Whether a code point drives the terminal, reorders the text around it or does
// not show: the C0 and C1 controls, DEL, the direction marks, embeddings,
// overrides and isolates, the zero width space and no-break space, and the line
// and paragraph separators.
fn is_hidden(cp: u32) -> bool {
    return cp < 0x20
        || (cp >= 0x7f && cp <= 0x9f)
        || cp == 0x061c
        || (cp >= 0x200e && cp <= 0x200f)
        || (cp >= 0x2028 && cp <= 0x202e)
        || (cp >= 0x2066 && cp <= 0x2069)
        || cp == 0x200b
        || cp == 0xfeff
}

// Entry names are the archive author's: one could drive the terminal, fake a
// line or show a name backwards, so every message shows those characters, and
// bytes that are no UTF-8, as \xNN.
fn printable(const message: string) -> string {
    var hex:   [const u8;] = b"0123456789abcdef"
    var bytes: [const u8;] = message.bytes()
    var out:   [u8]
    var i:     usize       = 0
    while i < bytes.size() {
        var lead: u8    = bytes[i]
        var n:    usize = 1
        if lead >= 0xf0 {
            n = 4
        } else if lead >= 0xe0 {
            n = 3
        } else if lead >= 0xc0 {
            n = 2
        }

        if n > bytes.size() - i {
            n = 1
        }

        var hidden: bool = lead < 0x80 && is_hidden(lead)
        if lead >= 0x80 {
            var one? = string::from_utf8(bytes[i..i + n])
            if !one? {
                n      = 1
                hidden = true
            } else {
                hidden = is_hidden(one[0])
            }
        }

        for b in bytes[i..i + n] {
            if hidden {
                out.push('\\' as u8)
                out.push('x' as u8)
                out.push(hex[(b >> 4) as usize])
                out.push(hex[(b & 0xf) as usize])
            } else {
                out.push(b)
            }
        }

        i += n
    }

    return of_bytes(out)
}

fn say(const message: string) {
    io::println(printable(message))
}

fn complain(const message: string) {
    io::eprintln(printable(message))
}

// ASCII case-folded compare of the n bytes at start against an upper-case
// literal of the same length.
fn eq_fold(bytes: *const u8, start: usize, n: usize, const upper: string) -> bool {
    if upper.size() != n {
        return false
    }

    var i: usize = 0
    while i < n {
        var c: u8 = bytes[start + i]
        if c >= ('a' as u8) && c <= ('z' as u8) {
            c = c - (32 as u8)
        }

        if c != upper.data()[i] {
            return false
        }

        i += 1
    }

    return true
}

// Windows opens CON, PRN, AUX, NUL, COM1-9, LPT1-9, CONIN$ and CONOUT$ as
// devices whatever the extension ('con.txt' too) and ignores spaces after the
// stem, so the component is judged by the text before its first '.'.
fn is_device_name(bytes: *const u8, start: usize, len: usize) -> bool {
    var stem: usize = 0
    while stem < len && bytes[start + stem] != ('.' as u8) {
        stem += 1
    }

    while stem > 0 && bytes[start + stem - 1] == (' ' as u8) {
        stem -= 1
    }

    if eq_fold(bytes, start, stem, "CON")
        || eq_fold(bytes, start, stem, "PRN")
        || eq_fold(bytes, start, stem, "AUX")
        || eq_fold(bytes, start, stem, "NUL")
        || eq_fold(bytes, start, stem, "CONIN$")
        || eq_fold(bytes, start, stem, "CONOUT$") {
        return true
    }

    if stem == 4 {
        var digit: u8 = bytes[start + 3]
        if digit >= ('1' as u8) && digit <= ('9' as u8) {
            return eq_fold(bytes, start, 3, "COM") || eq_fold(bytes, start, 3, "LPT")
        }
    }

    return false
}

// An archive is untrusted input and the names in it are joined onto the
// destination, so a name that is absolute, climbs with '..', or carries a
// Windows root would write wherever the archive author chooses. Names are
// refused, never rewritten: a sanitized name would extract to a path the
// archive did not ask for and hide that the archive is hostile. Returns the
// reason a name is unsafe, or an empty string if it is fine.
fn unsafe_name_reason(const name: string) -> string {
    var bytes: *const u8 = name.data()
    var n:     usize     = name.size()
    if n == 0 {
        return "empty name"
    }

    // Both separators are folded together up front because the archive may
    // have been built on a host whose separator differs from the extractor's;
    // '\' is an ordinary filename byte on POSIX but a separator on Windows,
    // so the only name safe everywhere is one safe under both readings.
    var comp_start: usize = 0
    var i:          usize = 0
    while i < n {
        var c: u8 = bytes[i]
        if c == (0 as u8) {
            return "name contains a NUL byte"
        }

        i += 1
    }

    // A leading separator covers '/x', '\x' and the UNC form '\\server\x'.
    var first: u8 = bytes[0]
    if first == ('/' as u8) || first == ('\\' as u8) {
        return "absolute path"
    }

    // 'C:x' is drive-relative, not absolute, so a root check alone misses it
    // yet on Windows it resolves against that drive's current directory.
    if n >= 2 {
        var d:     u8 = bytes[0]
        var colon: u8 = bytes[1]
        var is_alpha: bool = (d >= ('a' as u8) && d <= ('z' as u8))
            || (d >= ('A' as u8) && d <= ('Z' as u8))
        if is_alpha && colon == (':' as u8) {
            return "drive letter prefix"
        }
    }

    i = 0
    while i <= n {
        var at_end: bool = (i == n)
        var sep:    bool = at_end
        if (!at_end) {
            var ch: u8 = bytes[i]
            sep = (ch == ('/' as u8)) || (ch == ('\\' as u8))
            // 'name:stream' names an alternate data stream on NTFS, so a
            // name that is one file here writes a hidden stream there.
            if ch == (':' as u8) {
                return "':' in name"
            }
        }

        if sep {
            var len: usize = i - comp_start
            if len == 0 {
                return "empty path component"
            }

            if len == 2
                && bytes[comp_start] == ('.' as u8)
                && bytes[comp_start + 1] == ('.' as u8) {
                return "'..' component"
            }

            if at_end && len == 1 && bytes[i - 1] == ('.' as u8) {
                return "names no file"
            }

            // Windows drops trailing dots and spaces from a component, so
            // 'a.' and 'CON ' are 'a' and 'CON' there.
            var last: u8 = bytes[i - 1]
            if last == (' ' as u8) || (last == ('.' as u8) && len > 1) {
                return "component ends with a dot or a space"
            }

            if is_device_name(bytes, comp_start, len) {
                return "reserved device name"
            }

            comp_start = i + 1
        }

        i += 1
    }

    return ""
}

// An entry's name as it is written: its components, the "." ones dropped.
// Windows and macOS file systems take no notice of ASCII case. A NUL, which no
// name holds, joins them, so in byte order a path follows the name it is under
// before any other name that starts the same way.
fn written_name(const name: string) -> string {
    var bytes: [const u8;] = name.bytes()
    var out:   [u8]
    var start: usize       = 0
    for var i: usize = 0; i <= bytes.size(); ++i {
        if i < bytes.size() && !is_separator(bytes[i]) {
            continue
        }

        var part: [const u8;] = bytes[start..i]
        start = i + 1
        if part == b"." {
            continue
        }

        if out.size() > 0 {
            out.push(0 as u8)
        }

        for c in part {
            var b: u8 = c
            eval if defined!(_WIN32) || defined!(__APPLE__) {
                if b >= ('A' as u8) && b <= ('Z' as u8) {
                    b = b + (32 as u8)
                }
            }

            out.push(b)
        }
    }

    return of_bytes(out)
}

struct Written {
    var key:   string
    var entry: usize
}

fn by_key(a: *const Written, b: *const Written) -> Ordering {
    return a->key <=> b->key
}

// The OS opens a whole path and follows a link put into it after any check, so
// output is reached one component at a time, each from its parent's handle and
// never through a link.

fn is_separator(c: u8) -> bool {
    eval if defined!(_WIN32) {
        return c == ('/' as u8) || c == ('\\' as u8)
    } else {
        return c == ('/' as u8)
    }
}

// The destination is the caller's own path: links in it are followed. Null
// after printing why it cannot be opened. Its handles only reach what is in a
// folder, so one that may not be read is extracted into all the same.
fn open_destination(path: OsStr, const shown: string) -> handle::Handle? {
    const bytes: [const u8;] = path.bytes()
    for var i: usize = 1; i <= bytes.size(); ++i {
        if i == bytes.size() || is_separator(bytes[i]) {
            // what could not be made is reported by the open below
            try {
                fs::create_dir(OsStr::from_bytes(bytes[0..i]), 0o777)
            } catch { }
        }
    }

    try {
        return fs::open(path, fs::OpenOptions { read: false, directory: true })
    } catch e: PermissionDenied {
        complain(f"Error: cannot open '{shown}': permission denied")
    } catch {
        complain(f"Error: cannot create '{shown}'")
    }

    return null
}

// One directory step. create_dir_at reports whatever is already there, a link
// included, without following it, and the open then refuses all but a directory.
fn enter_dir(parent: handle::RawHandle,
             name:   OsStr) panic(NotFound, AlreadyExists, PermissionDenied, Unsupported, IoError) -> handle::Handle {
    try {
        fs::create_dir_at(parent, name, 0o777)
    } catch e: AlreadyExists { }

    return fs::open_at(
        parent,
        name,
        fs::OpenOptions { read: false, nofollow: true, directory: true },
    )
}

fn is_within(path: [const u8;], root: [const u8;]) -> bool {
    var n: usize = root.size()
    if n == 0 || path.size() < n || path[0..n] != root {
        return false
    }

    return path.size() == n || is_separator(root[n - 1]) || is_separator(path[n])
}

// Why a step the handle walk refused makes the entry unsafe, or empty when it
// is an ordinary failure. Looks the paths up again only to word the message.
// 'link' is the path of the component that failed.
fn escape_reason(const root:   string,
                 const target: string,
                 const link:   string,
                 parent:       handle::RawHandle,
                 name:         OsStr,
                 is_dir_step:  bool) -> string {
    try {
        fs::metadata(OsStr::of(target), true)
    } catch e: NotFound { } catch e: IoError {
        if e.kind != ErrorKind::NotADirectory && e.kind != ErrorKind::InvalidFilename {
            return "cannot resolve target"
        }
    } catch e: PermissionDenied {
        // a folder that may not be searched is no verdict: the link check says
        // whether the step passed through one
    } catch {
        return "cannot resolve target"
    }

    try {
        if fs::metadata_at(parent, name, false).file_type != fs::FileType::Symlink {
            return ""
        }
    } catch {
        return ""
    }

    try {
        var real_root = fs::canonicalize(OsStr::of(root))
        var real      = fs::canonicalize(OsStr::of(link))
        if !is_within(real.bytes(), real_root.bytes()) {
            return "resolves outside the destination"
        }

        // a link to the wrong kind of thing fails as that thing would
        if (fs::file_type(real.as_os_str(), true) == fs::FileType::Dir) != is_dir_step {
            return ""
        }
    } catch { }

    return "path passes through a symbolic link"
}

// What the system says about a name it does not take, or empty.
fn name_error(parent: handle::RawHandle, name: OsStr) -> string {
    try {
        fs::metadata_at(parent, name, false)
    } catch e: IoError {
        if e.kind == ErrorKind::InvalidFilename {
            return f": the name is too long or not valid here (system error {e.code})"
        }
    } catch { }

    return ""
}

// The message for an entry that could not be placed: the refusal when there is
// one, else 'failure'.
fn report_step(const name: string, const why: string, const failure: string) {
    if why.size() != 0 {
        complain(f"Error: refusing unsafe entry '{name}': {why}")
    } else {
        complain(failure)
    }
}

// Walks the first 'leaf' bytes of 'name' down from 'top' and creates each
// directory on the way. Returns the last one, which 'held' keeps open, or null
// after printing why.
fn open_parent(top:          handle::RawHandle,
               const root:   string,
               const target: string,
               const name:   string,
               leaf:         usize,
               @inout held:  handle::Handle?) -> handle::RawHandle? {
    var bytes: [const u8;]       = name.bytes()
    var dir:   handle::RawHandle = top
    var start: usize             = 0

    for var i: usize = 0; i < leaf; ++i {
        if !is_separator(bytes[i]) {
            continue
        }

        var part = OsStr::from_bytes(bytes[start..i])
        start = i + 1

        // "." is where the walk already is
        if part.bytes() == b"." {
            continue
        }

        try {
            var next = enter_dir(dir, part)
            dir = next.raw()
            // closes the directory the walk has left
            held = next
        } catch {
            var link = string::from_bytes_unchecked(
                target.data(),
                target.size() - bytes.size() + i,
            )

            report_step(
                name,
                escape_reason(root, target, link, dir, part, true),
                f"Error: cannot create directory for '{name}'" + name_error(
                    dir,
                    part,
                ),
            )

            return null
        }
    }

    return dir
}

// The permission bits of the regular file at 'leaf', which the file that
// replaces it keeps, without set-user-id, set-group-id and sticky. Null when
// there is none. WASI reports no bits, so nothing is carried over there.
fn kept_mode(dir: handle::RawHandle, leaf: OsStr) -> u16? {
    eval if !defined!(__wasi__) {
        try {
            var old = fs::metadata_at(dir, leaf, false)
            if old.file_type == fs::FileType::File {
                return old.mode & (0o777 as u16)
            }
        } catch { }
    }

    return null
}

priv eval TEMP_TRIES: u32 = 4

// A new file in 'dir' under a name of its own, given in 'temp', or null. The
// name holds 64 random bits, so neither a file left there nor an archive entry
// can be expected to have it, and create_new refuses one that does.
fn create_temp(dir: handle::RawHandle, mode: u16, @inout temp: string) -> handle::Handle? {
    var random: [u8; 8]
    for var n: u32 = 0; n < TEMP_TRIES; ++n {
        try {
            var bytes: [u8;] = random[0..8]
            rand::try_fill(&bytes)

            var bits: u64 = 0
            for b in bytes {
                bits = (bits << 8) | (b as u64)
            }

            temp = f".KTEXTRACT-{bits}"
            return fs::open_at(
                dir,
                OsStr::of(temp),
                fs::OpenOptions {
                    read:       false,
                    write:      true,
                    create_new: true,
                    nofollow:   true,
                    mode:       mode,
                },
            )
        } catch e: AlreadyExists { } catch {
            break
        }
    }

    return null
}

// Copies 'length' bytes of the archive from 'offset' through 'block', sets
// 'mode' if there is one and closes the file, so that a late error shows too.
// The open that made the file applied the umask to its bits, so the ones it
// takes over are set again on the handle. 'unread' says that the failure was
// the archive's.
fn fill(@move out:     handle::Handle,
        archive:       handle::RawHandle,
        offset:        usize,
        length:        usize,
        @inout block:  [u8],
        mode:          u16?,
        @inout unread: bool) -> bool {
    try {
        var copied: usize = 0
        while copied < length {
            var n: usize = block.size()
            if length - copied < n {
                n = length - copied
            }

            var chunk: [u8;] = block[0..n]
            if !read_exact(archive, &chunk, offset + copied) {
                unread = true
                return false
            }

            var done: usize = 0
            while done < n {
                done += handle::write(out.raw(), chunk[done..n])
            }

            copied += n
        }

        // Windows keeps no more than the read-only attribute, and a read-only
        // file is refused there
        eval if !defined!(__wasi__) && !defined!(_WIN32) {
            if mode != null {
                // a file system that cannot take the bits keeps what the open
                // gave the file
                try {
                    fs::handle_set_mode(out.raw(), mode)
                } catch { }
            }
        }

        handle::close(out)
    } catch {
        return false
    }

    return true
}

// Puts 'length' bytes of the archive at 'leaf' in 'dir'. What is there is never opened: the bytes go
// into a new file beside it, renamed over the name once complete, so a hard link
// there keeps its content. False after printing why.
fn write_file(dir:          handle::RawHandle,
              const root:   string,
              const target: string,
              const name:   string,
              leaf:         OsStr,
              archive:      handle::RawHandle,
              offset:       usize,
              length:       usize,
              @inout block: [u8]) -> bool {
    var failure: string = f"Error: cannot create '{target}'"

    var mode: u16?            = kept_mode(dir, leaf)
    var temp: string          = ""
    var out:  handle::Handle? = create_temp(dir, mode ?? 0o666, &temp)

    if out == null {
        report_step(
            name,
            escape_reason(root, target, target, dir, leaf, false),
            f"{failure}{name_error(dir, leaf)}",
        )

        return false
    }

    var unread: bool = false
    var written: bool = fill(
        out,
        archive,
        offset,
        length,
        &block,
        mode,
        &unread,
    )

    // a link at the name is refused; renaming over it would not follow it
    var linked: bool = false
    try {
        linked = fs::metadata_at(dir, leaf, false).file_type == fs::FileType::Symlink
    } catch { }

    if written && !linked {
        try {
            fs::rename_at(dir, OsStr::of(temp), dir, leaf, false)
            return true
        } catch { }
    }

    try {
        fs::remove_at(dir, OsStr::of(temp), false)
    } catch { }

    if !written && !linked {
        if unread {
            complain(f"Error: failed to read data for '{name}'")
        } else {
            complain(f"Error: failed to write data for '{name}'")
        }
    } else {
        report_step(
            name,
            escape_reason(root, target, target, dir, leaf, false),
            f"{failure}{name_error(dir, leaf)}",
        )
    }

    return false
}

priv eval USAGE: string = "usage: ktextract <archive_file> <output_folder>\n"
    "       ktextract --help | --version\n"
    "exit: 0 ok, 1 error"

pub fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
    if argc == 2 {
        var flag: [const u8;] = (args::get(1) ?? OsStr::of("")).bytes()
        if flag == b"--help" || flag == b"-h" {
            io::println(USAGE)
            return 0
        }

        if flag == b"--version" {
            var version: unsafe *const u8 = unsafe (ktextract_version() as unsafe *const u8)
            io::println(string(unsafe (version as *const u8)))
            return 0
        }
    }

    if argc != 3 {
        io::eprintln(USAGE)
        return 1
    }

    // sys::args has the paths as given, on Windows too
    var archive_path: OsStr  = args::get(1) ?? OsStr::of("")
    var output_path:  OsStr  = args::get(2) ?? OsStr::of("")
    var shown:        string = text(archive_path)

    // only a regular file has a size: a directory opens too, and a pipe would
    // block the open
    var info: fs::Metadata? = try fs::metadata(archive_path, true) catch => null

    var opened:    handle::Handle? = null
    var file_size: usize           = 0
    if info != null && info.file_type == fs::FileType::File {
        file_size = info.size as usize
        try {
            opened = fs::open(archive_path, fs::OpenOptions { read: true })
        } catch { }
    }

    if opened == null {
        complain(f"Error: cannot open '{shown}'")
        return 1
    }

    var archive: handle::RawHandle = opened.raw()

    // The trailer is the last two lines, so it starts after the third newline
    // from the end, or at the start of an archive of no files. Its two numbers
    // take under 64 bytes.
    var tail_size: usize = 64
    if file_size < tail_size {
        tail_size = file_size
    }

    var tail: [u8]
    tail.resize(tail_size)
    var tail_bytes: [u8;] = tail[0..tail_size]
    if !read_exact(archive, &tail_bytes, file_size - tail_size) {
        complain("Error: malformed archive trailer")
        return 1
    }

    var start:    usize = 0
    var newlines: i32   = 0
    for var i: usize = tail_size; i > 0; --i {
        if tail_bytes[i - 1] == ('\n' as u8) {
            newlines += 1
            if newlines == 3 {
                start = i
                break
            }
        }
    }

    var trailer_start:  usize  = file_size - tail_size + start
    var pos:            usize  = start
    var entry_count_n:  usize? = number(tail_bytes, &pos)
    var table_offset_n: usize? = number(tail_bytes, &pos)
    if (newlines < 3 && tail_size < file_size)
        || entry_count_n == null
        || table_offset_n == null
        || pos != tail_size {
        complain("Error: malformed archive trailer")
        return 1
    }

    var entry_count:  usize = entry_count_n
    var table_offset: usize = table_offset_n

    // A table entry takes several bytes, so a count past the file's size is
    // forged. The table grows as entries parse, never sized from the count.
    if entry_count > file_size || table_offset > trailer_start {
        complain("Error: malformed archive trailer")
        return 1
    }

    var table_size:  usize = trailer_start - table_offset
    var table_bytes: [u8]
    table_bytes.resize(table_size)
    var bytes: [u8;] = table_bytes[0..table_size]
    if !read_exact(archive, &bytes, table_offset) {
        complain("Error: malformed archive table")
        return 1
    }

    var table: [TableEntry]
    pos = 0

    for var i: usize = 0; i < entry_count; i += 1 {
        var namelen_n: usize? = number(bytes, &pos)
        if namelen_n == null || namelen_n > table_size - pos {
            complain("Error: malformed archive table")
            return 1
        }

        var namelen: usize = namelen_n

        // Names are archive bytes, not necessarily UTF-8; the checks below
        // refuse the unsafe ones, so the string only has to hold them.
        var name: string
        if namelen > 0 {
            name = string::from_bytes_unchecked(const &bytes[pos], namelen)
            pos += namelen
        }

        var offset_n: usize? = number(bytes, &pos)
        var length_n: usize? = number(bytes, &pos)
        if offset_n == null || length_n == null {
            complain("Error: malformed archive table")
            return 1
        }

        table.push(
            TableEntry { filename: name, offset: offset_n, length: length_n },
        )
    }

    // The table ends where the trailer starts.
    if pos != table_size {
        complain("Error: malformed archive table")
        return 1
    }

    // Validate every name before touching the disk so a hostile archive is
    // refused whole instead of leaving its earlier entries half-extracted.
    // Same stop-at-first-error convention as the rest of this tool.
    var next:  usize     = 0
    var names: [Written]
    for entry in table {
        var why = unsafe_name_reason(entry.filename)
        if why.size() != 0 {
            complain(f"Error: refusing unsafe entry '{entry.filename}': {why}")

            return 1
        }

        // The data section holds each file in table order, one newline after
        // each, so a wrong offset or length shows here.
        if entry.offset != next || next >= table_offset || entry.length >= table_offset - next {
            complain(f"Error: entry '{entry.filename}' does not match the data")

            return 1
        }

        next += entry.length + 1
    }

    if next != table_offset {
        complain("Error: malformed archive table")
        return 1
    }

    // One file written twice, or a name that is a file in one entry and a
    // directory in another, are neighbours once the written names are sorted.
    for var i: usize = 0; i < table.size(); ++i {
        names.push(Written { key: written_name(table[i].filename), entry: i })
    }

    names.sort_by(by_key)

    for var i: usize = 1; i < names.size(); ++i {
        var shorter: [const u8;] = names[i - 1].key.bytes()
        var longer:  [const u8;] = names[i].key.bytes()
        var size:    usize       = shorter.size()
        if longer.size() < size || longer[0..size] != shorter {
            continue
        }

        var same: bool = longer.size() == size
        if !same && longer[size] != (0 as u8) {
            continue
        }

        var first:  usize  = names[i - 1].entry
        var second: usize  = names[i].entry
        var later:  usize  = if first > second => first else => second
        var name:   string = table[later].filename.copy()
        if same {
            complain(
                f"Error: entry '{name}' repeats the name of an earlier entry",
            )
        } else if later == second {
            complain(
                f"Error: cannot create directory for '{name}': an earlier entry is a file there",
            )
        } else {
            complain(
                f"Error: cannot create '{name}': an earlier entry needs a directory there",
            )
        }

        return 1
    }

    var root: string          = text(output_path)
    var top:  handle::Handle? = open_destination(output_path, root)

    if top == null {
        return 1
    }

    var block: [u8]
    block.resize(65536)
    var done:   usize = 0
    var failed: bool  = false
    for entry in table {
        var name: [const u8;] = entry.filename.bytes()
        var leaf: usize       = name.size()
        while leaf > 0 && !is_separator(name[leaf - 1]) {
            --leaf
        }

        // the entry's path as the messages print it
        var target: string = root.copy()
        if target.size() > 0 && !is_separator(target.data()[target.size() - 1]) {
            target.push('/')
        }

        target += entry.filename

        var held: handle::Handle? = null
        var dir? = open_parent(
            top.raw(),
            root,
            target,
            entry.filename,
            leaf,
            &held,
        )

        if !dir? {
            failed = true
            break
        }

        if !write_file(
            dir,
            root,
            target,
            entry.filename,
            OsStr::from_bytes(name[leaf..name.size()]),
            archive,
            entry.offset,
            entry.length,
            &block,
        ) {
            failed = true
            break
        }

        ++done
        say(f"  extracted: {entry.filename} ({entry.length} bytes)")
    }

    if failed {
        if done > 0 {
            complain(
                f"{done} file(s) written before the error stay in '{root}'",
            )
        }

        return 1
    }

    say(f"{entry_count} files written to {root}.")
    return 0
}
