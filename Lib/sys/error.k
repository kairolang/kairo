/// --- The Kairo Project ---------------------------- Lib/sys/error.k --- ///
///
///   sys::error: how every sys function reports failure. Failure is a panic
///   with one of four fixed sets of error types, `FsError!`, `MemError!`,
///   `SpawnError!` and `NetError!`; absence is `T?`. A condition callers
///   handle by name has its own type; every other one is an `IoError` with a
///   kind.
///   Each error is 8 bytes or less and carries the platform's code: an errno,
///   a Win32 or Winsock code, a WASI errno.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

// The codes sys raises itself where no OS has one (cold's WOULD_BLOCK_CODE,
// BROKEN_PIPE_CODE, INVALID_INPUT_CODE); translate below names them. They
// sit above every EFI status, so the two never meet.
eval if backend!(uefi, legacy16, legacy, freestanding) {
    prot eval SYS_WOULD_BLOCK:   i32 = 0x40000001
    prot eval SYS_BROKEN_PIPE:   i32 = 0x40000002
    prot eval SYS_INVALID_INPUT: i32 = 0x40000003
}

/// The thing named does not exist.
pub struct NotFound { pub var code: i32 }
/// The thing to create is already there.
pub struct AlreadyExists { pub var code: i32 }
/// The OS refused: access rights, a privilege, a policy.
pub struct PermissionDenied { pub var code: i32 }
/// Nothing listens at the address.
pub struct ConnectionRefused { pub var code: i32 }
/// The peer closed the connection abruptly.
pub struct ConnectionReset { pub var code: i32 }
/// The operation's own deadline passed.
pub struct TimedOut { pub var code: i32 }
/// The OS has no memory or address space left for the request.
pub struct OutOfMemory { pub var code: i32 }
/// This file system, device or object cannot do the operation. Run-time state
/// only: what a target cannot do at all fails the build.
pub struct Unsupported { pub var code: i32 }

/// What an `IoError` is about.
pub enum ErrorKind derives u8 {
    /// A path component that must be a directory is something else.
    NotADirectory,
    /// The operation does not apply to a directory.
    IsADirectory,
    /// The directory still has entries.
    DirectoryNotEmpty,
    /// An argument has a value the call does not accept.
    InvalidInput,
    /// The name is not valid on this file system (reserved, too long or holds a
    /// forbidden character).
    InvalidFilename,
    /// The data ended before the amount asked for.
    UnexpectedEof,
    /// The file system is mounted read-only.
    ReadOnlyFilesystem,
    /// The device has no free space left.
    StorageFull,
    /// The file would pass the largest size the file system or the process
    /// allows.
    FileTooLarge,
    /// The two paths are on different file systems.
    CrossesDevices,
    /// Too many symbolic links were followed, a link points back at itself, or
    /// an open with `nofollow` met a link.
    FilesystemLoop,
    /// The object is in use and cannot be used or removed now.
    Busy,
    /// A limit of the process or the system was reached: open files, watches,
    /// processes.
    ResourceLimit,
    /// The other end of a pipe or stream is closed.
    BrokenPipe,
    /// The socket is not connected.
    NotConnected,
    /// The address is already bound.
    AddrInUse,
    /// The address is not one this machine can bind.
    AddrNotAvailable,
    /// The connection was aborted before it was accepted or while it was set
    /// up.
    ConnectionAborted,
    /// There is no route to the network.
    NetworkUnreachable,
    /// There is no route to the host.
    HostUnreachable,
    /// The operation would deadlock, for example a lock held in a cycle.
    Deadlock,
    /// The arguments and environment of a new process are larger than the OS
    /// allows.
    ArgumentListTooLong,
    /// The network is down.
    NetworkDown,
    // a condition with its own type, raised by a function whose set lacks that type
    /// The thing named does not exist.
    NotFound,
    /// The thing to create is already there.
    AlreadyExists,
    /// The OS refused: access rights, a privilege, a policy.
    PermissionDenied,
    /// Nothing listens at the address.
    ConnectionRefused,
    /// The peer closed the connection abruptly.
    ConnectionReset,
    /// The operation's own deadline passed.
    TimedOut,
    /// The OS has no memory or address space left for the request.
    OutOfMemory,
    /// This file system, device or object cannot do the operation.
    Unsupported,
    /// Any failure with no kind of its own; `code` holds the platform's code.
    Other,
}

/// Every failure with no type of its own.
pub struct IoError {
    /// What the failure is about.
    pub var kind: ErrorKind
    /// The platform's code: an errno, a Win32 or Winsock code, a WASI errno.
    pub var code: i32
}

/// The error types of a call whose signature says `panic(FsError!)`, as most
/// file and handle calls do.
///
/// It is a macro that stands for the list in its braces: `panic(FsError!)` on
/// a function declares all five types. A caller catches each type by its own
/// name, and a bare `catch` takes the rest. `import sys::error::*` brings in
/// the macro and the types it names; importing the macro alone is not enough
/// to write it.
///
/// \example
/// ```kairo
/// import std::io::println
/// import sys::error::*
/// import sys::fs
/// import sys::os_str::OsStr
///
/// fn main() {
///     try {
///         var file = fs::open(OsStr::of("missing.txt"), fs::OpenOptions { read: true })
///         println("opened")
///     } catch e: NotFound {
///         println(f"no such file (code {e.code})")
///     } catch e: PermissionDenied {
///         println(f"not allowed (code {e.code})")
///     } catch {
///         println("cannot open it")
///     }
/// }
/// ```
pub macro FsError! { NotFound, AlreadyExists, PermissionDenied, Unsupported, IoError }
/// The error types of a call whose signature says `panic(MemError!)`, as the
/// address-space calls of `sys::mem` do. Used as `FsError!` is.
pub macro MemError! { OutOfMemory, PermissionDenied, Unsupported, IoError }
/// The error types of a call whose signature says `panic(SpawnError!)`, as
/// those that start a process or a thread do. Used as `FsError!` is.
pub macro SpawnError! { NotFound, PermissionDenied, OutOfMemory, Unsupported, IoError }
/// The error types of a call whose signature says `panic(NetError!)`, as
/// socket calls do: every condition that has a type. Used as `FsError!` is.
pub macro NetError! { NotFound, AlreadyExists, PermissionDenied, ConnectionRefused, ConnectionReset, TimedOut, OutOfMemory, Unsupported, IoError }

/// A code's condition: one of the types above, or a kind.
prot enum Cond derives u8 {
    NotFound,
    AlreadyExists,
    PermissionDenied,
    ConnectionRefused,
    ConnectionReset,
    TimedOut,
    OutOfMemory,
    Unsupported,
    Kind,
}

/// What `translate` says about a code.
prot struct Translated {
    pub var cond: Cond
    pub var kind: ErrorKind
}

prot fn kind_of(k: ErrorKind) -> Translated {
    return Translated { cond: Cond::Kind, kind: k }
}

prot fn cond_of(c: Cond) -> Translated {
    return Translated { cond: c, kind: ErrorKind::Other }
}

/// The kind an `IoError` carries for a condition whose type the raising
/// function's set does not hold.
prot fn demoted(t: Translated) -> ErrorKind = match t.cond {
    case Cond::Kind              => t.kind
    case Cond::NotFound          => ErrorKind::NotFound
    case Cond::AlreadyExists     => ErrorKind::AlreadyExists
    case Cond::PermissionDenied  => ErrorKind::PermissionDenied
    case Cond::ConnectionRefused => ErrorKind::ConnectionRefused
    case Cond::ConnectionReset   => ErrorKind::ConnectionReset
    case Cond::TimedOut          => ErrorKind::TimedOut
    case Cond::OutOfMemory       => ErrorKind::OutOfMemory
    default => ErrorKind::Unsupported
}

/// The `IoError` of a platform code: its kind, and the code.
prot fn io_error(code: i32) -> IoError {
    return IoError { kind: demoted(translate(code)), code: code }
}

/// Raises a failure recorded as an `IoError` (a `sys::poll` completion's)
/// the way its call would have: as the condition's own type where the code
/// has one, else `e` as it is.
pub fn raise_io(e: IoError) panic(NetError!) {
    match translate(e.code).cond {
        case Cond::NotFound {
            panic NotFound { code: e.code }
        } case Cond::AlreadyExists {
            panic AlreadyExists { code: e.code }
        } case Cond::PermissionDenied {
            panic PermissionDenied { code: e.code }
        } case Cond::ConnectionRefused {
            panic ConnectionRefused { code: e.code }
        } case Cond::ConnectionReset {
            panic ConnectionReset { code: e.code }
        } case Cond::TimedOut {
            panic TimedOut { code: e.code }
        } case Cond::OutOfMemory {
            panic OutOfMemory { code: e.code }
        } case Cond::Unsupported {
            panic Unsupported { code: e.code }
        } default {
            panic e
        }
    }
}

//@ translate linux, posix: ENOENT => NotFound, EEXIST => AlreadyExists, EACCES | EPERM => PermissionDenied,
//@+   ECONNREFUSED => ConnectionRefused, ECONNRESET => ConnectionReset, ETIMEDOUT => TimedOut, ENOMEM => OutOfMemory,
//@+   ENOSYS | ENOTSUP | EOPNOTSUPP | EAFNOSUPPORT | EPROTONOSUPPORT => Unsupported,
//@+   ENOTDIR => kind .NotADirectory, EISDIR => kind .IsADirectory, ENOTEMPTY => kind .DirectoryNotEmpty,
//@+   EINVAL | ESPIPE => kind .InvalidInput, ENAMETOOLONG | EILSEQ => kind .InvalidFilename,
//@+   EROFS => kind .ReadOnlyFilesystem, ENOSPC | EDQUOT => kind .StorageFull, EFBIG => kind .FileTooLarge,
//@+   EXDEV => kind .CrossesDevices, ELOOP => kind .FilesystemLoop, EBUSY | ETXTBSY => kind .Busy,
//@+   EAGAIN | EMFILE | ENFILE | EMLINK => kind .ResourceLimit, EPIPE => kind .BrokenPipe,
//@+   ENOTCONN => kind .NotConnected, EADDRINUSE => kind .AddrInUse, EADDRNOTAVAIL => kind .AddrNotAvailable,
//@+   ECONNABORTED => kind .ConnectionAborted, ENETUNREACH => kind .NetworkUnreachable,
//@+   EHOSTUNREACH => kind .HostUnreachable, EDEADLK => kind .Deadlock, E2BIG => kind .ArgumentListTooLong,
//@+   _ => kind .Other
//@ translate windows: ERROR_FILE_NOT_FOUND | ERROR_PATH_NOT_FOUND | ERROR_INVALID_DRIVE | ERROR_BAD_NETPATH
//@+   | ERROR_BAD_NET_NAME | ERROR_MOD_NOT_FOUND | ERROR_ENVVAR_NOT_FOUND | ERROR_NOT_FOUND | WSAHOST_NOT_FOUND
//@+   | WSANO_DATA => NotFound,
//@+   ERROR_ALREADY_EXISTS | ERROR_FILE_EXISTS => AlreadyExists,
//@+   ERROR_ACCESS_DENIED | ERROR_NETWORK_ACCESS_DENIED | ERROR_PRIVILEGE_NOT_HELD | ERROR_ELEVATION_REQUIRED
//@+   | WSAEACCES => PermissionDenied,
//@+   ERROR_CONNECTION_REFUSED | WSAECONNREFUSED => ConnectionRefused,
//@+   ERROR_NETNAME_DELETED | WSAECONNRESET => ConnectionReset,
//@+   ERROR_TIMEOUT | ERROR_SEM_TIMEOUT | WAIT_TIMEOUT | WSAETIMEDOUT | WSATRY_AGAIN => TimedOut,
//@+   ERROR_NOT_ENOUGH_MEMORY | ERROR_OUTOFMEMORY | ERROR_COMMITMENT_LIMIT | ERROR_NOT_ENOUGH_QUOTA
//@+   | WSAENOBUFS | WSA_NOT_ENOUGH_MEMORY => OutOfMemory,
//@+   ERROR_NOT_SUPPORTED | ERROR_CALL_NOT_IMPLEMENTED | WSAEOPNOTSUPP | WSAEAFNOSUPPORT => Unsupported,
//@+   ERROR_DIRECTORY => kind .NotADirectory, ERROR_DIR_NOT_EMPTY => kind .DirectoryNotEmpty,
//@+   ERROR_INVALID_PARAMETER | ERROR_NEGATIVE_SEEK | WSAEINVAL => kind .InvalidInput,
//@+   ERROR_INVALID_NAME | ERROR_BAD_PATHNAME | ERROR_FILENAME_EXCED_RANGE
//@+   | ERROR_NO_UNICODE_TRANSLATION => kind .InvalidFilename,
//@+   ERROR_HANDLE_EOF => kind .UnexpectedEof, ERROR_WRITE_PROTECT => kind .ReadOnlyFilesystem,
//@+   ERROR_DISK_FULL | ERROR_HANDLE_DISK_FULL => kind .StorageFull, ERROR_FILE_TOO_LARGE => kind .FileTooLarge,
//@+   ERROR_NOT_SAME_DEVICE => kind .CrossesDevices, ERROR_CANT_RESOLVE_FILENAME => kind .FilesystemLoop,
//@+   ERROR_BUSY | ERROR_SHARING_VIOLATION | ERROR_LOCK_VIOLATION | ERROR_PIPE_BUSY => kind .Busy,
//@+   ERROR_TOO_MANY_OPEN_FILES | WSAEMFILE => kind .ResourceLimit,
//@+   ERROR_BROKEN_PIPE | ERROR_NO_DATA | WSAESHUTDOWN => kind .BrokenPipe,
//@+   ERROR_PIPE_NOT_CONNECTED | WSAENOTCONN => kind .NotConnected, WSAEADDRINUSE => kind .AddrInUse,
//@+   WSAEADDRNOTAVAIL => kind .AddrNotAvailable, ERROR_CONNECTION_ABORTED | WSAECONNABORTED => kind .ConnectionAborted,
//@+   ERROR_NETWORK_UNREACHABLE | WSAENETUNREACH => kind .NetworkUnreachable,
//@+   ERROR_HOST_UNREACHABLE | WSAEHOSTUNREACH => kind .HostUnreachable,
//@+   ERROR_POSSIBLE_DEADLOCK => kind .Deadlock, _ => kind .Other
//@ translate wasi: ERRNO_NOENT => NotFound, ERRNO_EXIST => AlreadyExists, ERRNO_ACCES | ERRNO_PERM => PermissionDenied,
//@+   ERRNO_CONNREFUSED => ConnectionRefused, ERRNO_CONNRESET => ConnectionReset, ERRNO_TIMEDOUT => TimedOut,
//@+   ERRNO_NOMEM => OutOfMemory, ERRNO_NOSYS | ERRNO_NOTSUP | ERRNO_AFNOSUPPORT | ERRNO_PROTONOSUPPORT => Unsupported,
//@+   ERRNO_NOTDIR => kind .NotADirectory, ERRNO_ISDIR => kind .IsADirectory, ERRNO_NOTEMPTY => kind .DirectoryNotEmpty,
//@+   ERRNO_INVAL | ERRNO_SPIPE => kind .InvalidInput, ERRNO_NAMETOOLONG | ERRNO_ILSEQ => kind .InvalidFilename,
//@+   ERRNO_ROFS => kind .ReadOnlyFilesystem, ERRNO_NOSPC | ERRNO_DQUOT => kind .StorageFull,
//@+   ERRNO_FBIG => kind .FileTooLarge, ERRNO_XDEV => kind .CrossesDevices, ERRNO_LOOP => kind .FilesystemLoop,
//@+   ERRNO_BUSY | ERRNO_TXTBSY => kind .Busy, ERRNO_AGAIN | ERRNO_MFILE | ERRNO_NFILE | ERRNO_MLINK => kind .ResourceLimit,
//@+   ERRNO_PIPE => kind .BrokenPipe, ERRNO_NOTCONN => kind .NotConnected, ERRNO_ADDRINUSE => kind .AddrInUse,
//@+   ERRNO_ADDRNOTAVAIL => kind .AddrNotAvailable, ERRNO_CONNABORTED => kind .ConnectionAborted,
//@+   ERRNO_NETUNREACH => kind .NetworkUnreachable, ERRNO_HOSTUNREACH => kind .HostUnreachable,
//@+   ERRNO_DEADLK => kind .Deadlock, ERRNO_2BIG => kind .ArgumentListTooLong, _ => kind .Other
//@ translate uefi: EFI_NOT_FOUND => NotFound, EFI_ACCESS_DENIED | EFI_SECURITY_VIOLATION => PermissionDenied,
//@+   EFI_OUT_OF_RESOURCES => OutOfMemory, EFI_UNSUPPORTED => Unsupported, EFI_TIMEOUT => TimedOut,
//@+   EFI_INVALID_PARAMETER | EFI_BAD_BUFFER_SIZE | EFI_BUFFER_TOO_SMALL => kind .InvalidInput,
//@+   EFI_WRITE_PROTECTED => kind .ReadOnlyFilesystem, EFI_VOLUME_FULL => kind .StorageFull,
//@+   EFI_NOT_READY => kind .Busy, EFI_END_OF_FILE => kind .UnexpectedEof,
//@+   EFI_CONNECTION_REFUSED | EFI_PORT_UNREACHABLE | EFI_PROTOCOL_UNREACHABLE => ConnectionRefused,
//@+   EFI_CONNECTION_RESET => ConnectionReset, EFI_NETWORK_UNREACHABLE => kind .NetworkUnreachable,
//@+   EFI_HOST_UNREACHABLE | EFI_ICMP_ERROR => kind .HostUnreachable,
//@+   EFI_NO_MAPPING => kind .NetworkUnreachable, EFI_NO_MEDIA => kind .NetworkDown, EFI_NO_RESPONSE => TimedOut,
//@+   EFI_ALREADY_STARTED => kind .AddrInUse, EFI_CONNECTION_FIN => kind .NotConnected,
//@+   EFI_ABORTED => kind .ConnectionAborted, SYS_WOULD_BLOCK => kind .ResourceLimit, SYS_BROKEN_PIPE => kind .BrokenPipe,
//@+   _ => kind .Other
//@ translate else: SYS_INVALID_INPUT => kind .InvalidInput, SYS_WOULD_BLOCK => kind .ResourceLimit,
//@+   SYS_BROKEN_PIPE => kind .BrokenPipe, _ => kind .Other
