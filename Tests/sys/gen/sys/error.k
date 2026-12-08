/// How the fixture functions report failure: a panic with a named set.

pub struct NotFound { pub var code: i32 }
pub struct AlreadyExists { pub var code: i32 }
pub struct PermissionDenied { pub var code: i32 }
pub struct Unsupported { pub var code: i32 }

pub enum ErrorKind derives u8 {
    NotADirectory,
    BrokenPipe,
    Other,
}

pub struct IoError {
    pub var kind: ErrorKind
    pub var code: i32
}

pub macro FsError! { NotFound, AlreadyExists, PermissionDenied, Unsupported, IoError }

pub enum Cond derives u8 {
    NotFound,
    AlreadyExists,
    PermissionDenied,
    Kind,
}

pub struct Translated {
    pub var cond: Cond
    pub var kind: ErrorKind
}

pub fn kind_of(k: ErrorKind) -> Translated {
    return Translated { cond: Cond::Kind, kind: k }
}

pub fn cond_of(c: Cond) -> Translated {
    return Translated { cond: c, kind: ErrorKind::Other }
}

//@ translate linux, posix: ENOENT => NotFound, EEXIST => AlreadyExists, EACCES | EPERM => PermissionDenied,
//@+                        ENOTDIR => kind .NotADirectory, _ => kind .Other
//@ translate windows: ERROR_FILE_NOT_FOUND => NotFound, ERROR_ACCESS_DENIED => PermissionDenied,
//@+                   ERROR_BROKEN_PIPE => kind .BrokenPipe, _ => kind .Other
