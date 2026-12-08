/// What the file system records about a file.

import module::error::*
import module::os_str::*

/// What kind of object a path names.
pub enum FileType { File, Dir, Symlink, Other }
//@ enum FileType from linux, posix: mode & S_IFMT: S_IFREG => .File, S_IFDIR => .Dir, S_IFLNK => .Symlink, _ => .Other

/// What the file system records about a file.
pub struct Metadata {
    pub var file_type: FileType
    pub var size: u32
    //@ from linux statx: file_type = file_type_from(stx_mode), size = stx_size as u32
    //@ from posix stat: file_type = file_type_from(st_mode), size = st_size as u32
}

/// How a file is opened.
pub struct OpenOptions {
    pub var read: bool = true
    pub var write: bool = false
    pub var append: bool = false
    pub var truncate: bool = false
    pub var create: bool = false
    pub var create_new: bool = false
    //@ flags linux, posix: read & !write => O_RDONLY, write & !read => O_WRONLY, read & write => O_RDWR,
    //@+                    append => O_APPEND, truncate => O_TRUNC, create => O_CREAT, create_new => O_CREAT | O_EXCL
    //@ flags windows access: read => GENERIC_READ, write => GENERIC_WRITE
    //@ flags windows disposition: create_new => CREATE_NEW, create & truncate => CREATE_ALWAYS, create => OPEN_ALWAYS,
    //@+                           _ => OPEN_EXISTING
}

/// What the file system records about `path`, following symbolic links.
//@ linux:   statx(AT_FDCWD, path, AT_STATX_SYNC_AS_STAT, STATX_BASIC_STATS | STATX_BTIME, out)
//@+         | newfstatat(AT_FDCWD, path, out, 0)
//@ posix:   stat(path, out)
//@ windows, uefi: hand
pub fn metadata(path: OsStr) panic(FsError!) -> Metadata

priv fn metadata_windows(path: OsStr) panic(FsError!) -> Metadata {
    panic NotFound { code: 0 }
}

priv fn metadata_uefi(path: OsStr) panic(FsError!) -> Metadata {
    panic NotFound { code: 0 }
}
