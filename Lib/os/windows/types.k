/// --- The Kairo Project --------------------- Lib/os/windows/types.k --- ///
///
///   The C types os::windows passes to the Win32, NT and Winsock APIs,
///   as aliases under their SDK names: an alias is the C type itself, so a
///   value made here passes to any C function that takes it, and the names
///   match the API documentation. Pointer typedefs (LPDWORD, LPCWSTR, ...) are
///   spelled as Kairo pointers in os::windows and get no alias.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(_WIN32) {
    ffi "c++" import "../include/windows.hh" as c

    // integers

    pub type BOOL = c::BOOL
    pub type BOOLEAN = c::BOOLEAN
    pub type BYTE = c::BYTE
    pub type UCHAR = c::UCHAR
    pub type WORD = c::WORD
    pub type DWORD = c::DWORD
    pub type UINT = c::UINT
    pub type LONG = c::LONG
    pub type ULONG = c::ULONG
    /// Pointer-sized: 8 bytes on 64-bit targets, 4 on i686 and armv7.
    /// The rights asked of an object: GENERIC_*, FILE_* and standard rights.
    pub type ACCESS_MASK = c::ACCESS_MASK
    pub type ULONG_PTR = c::ULONG_PTR
    pub type DWORD_PTR = c::DWORD_PTR
    pub type SIZE_T = c::SIZE_T
    /// An NT status: negative is an error (high bits 11), zero is success.
    pub type NTSTATUS = c::NTSTATUS
    pub type HRESULT = c::HRESULT
    /// A Winsock socket: an unsigned pointer-sized integer, not a HANDLE type.
    pub type SOCKET = c::SOCKET
    /// A socket group id (WSASocketW); always 0 outside QoS.
    pub type GROUP = c::GROUP

    // handles

    /// A kernel object handle. Two values are not handles: null, and
    /// `invalid_handle_value()`, which is also the pseudo handle of the
    /// current process.
    pub type HANDLE = c::HANDLE
    pub type HMODULE = c::HMODULE
    pub type BCRYPT_ALG_HANDLE = c::BCRYPT_ALG_HANDLE
    /// Opaque: InitializeProcThreadAttributeList reports its size.
    pub type PROC_THREAD_ATTRIBUTE_LIST = c::_PROC_THREAD_ATTRIBUTE_LIST

    // structs

    pub type GUID = c::GUID
    pub type LARGE_INTEGER = c::LARGE_INTEGER
    pub type FILETIME = c::FILETIME
    pub type OVERLAPPED = c::OVERLAPPED
    /// One record of ReadDirectoryChangesW: `NextEntryOffset` (0 for the
    /// last), `Action`, `FileNameLength` in bytes, then the name, UTF-16
    /// with no terminator.
    pub type FILE_NOTIFY_INFORMATION = c::FILE_NOTIFY_INFORMATION
    /// One record of ReadDirectoryChangesExW's extended class: the fields
    /// of `FILE_NOTIFY_INFORMATION` plus the entry's attributes, times,
    /// size and file id; the name starts at byte 84.
    pub type FILE_NOTIFY_EXTENDED_INFORMATION = c::os::file_notify_extended
    pub type OVERLAPPED_ENTRY = c::OVERLAPPED_ENTRY
    pub type SECURITY_ATTRIBUTES = c::SECURITY_ATTRIBUTES
    pub type SYSTEM_INFO = c::SYSTEM_INFO
    pub type MEMORY_BASIC_INFORMATION = c::MEMORY_BASIC_INFORMATION
    pub type BY_HANDLE_FILE_INFORMATION = c::BY_HANDLE_FILE_INFORMATION
    pub type WIN32_FIND_DATAW = c::WIN32_FIND_DATAW
    pub type STARTUPINFOW = c::STARTUPINFOW
    /// STARTUPINFOW plus the attribute list, for EXTENDED_STARTUPINFO_PRESENT.
    pub type STARTUPINFOEXW = c::STARTUPINFOEXW
    pub type PROCESS_INFORMATION = c::PROCESS_INFORMATION
    pub type CONSOLE_SCREEN_BUFFER_INFO = c::CONSOLE_SCREEN_BUFFER_INFO
    pub type CONSOLE_READCONSOLE_CONTROL = c::CONSOLE_READCONSOLE_CONTROL
    pub type RTL_OSVERSIONINFOW = c::RTL_OSVERSIONINFOW
    /// netapi32's level 4 of NetUserGetInfo.
    pub type USER_INFO_4 = c::USER_INFO_4
    pub type TOKEN_USER = c::TOKEN_USER
    pub type TOKEN_PRIMARY_GROUP = c::TOKEN_PRIMARY_GROUP
    pub type EXCEPTION_POINTERS = c::EXCEPTION_POINTERS
    pub type EXCEPTION_RECORD = c::EXCEPTION_RECORD

    // NtCreateFile's arguments (winternl.h)

    /// A counted UTF-16 string: `Length` and `MaximumLength` in bytes, no
    /// terminator needed.
    pub type UNICODE_STRING = c::UNICODE_STRING
    /// What NtCreateFile opens: `ObjectName`, under `RootDirectory` when that
    /// is not null.
    pub type OBJECT_ATTRIBUTES = c::OBJECT_ATTRIBUTES
    pub type IO_STATUS_BLOCK = c::IO_STATUS_BLOCK
    /// What NtSetInformationFile changes; the Windows SDK names one member, the
    /// numbers are the driver kit's.
    pub type FILE_INFORMATION_CLASS = c::FILE_INFORMATION_CLASS

    // GetFileInformationByHandleEx / SetFileInformationByHandle buffers

    pub type FILE_INFO_BY_HANDLE_CLASS = c::FILE_INFO_BY_HANDLE_CLASS
    pub type FILE_BASIC_INFO = c::FILE_BASIC_INFO
    pub type FILE_STANDARD_INFO = c::FILE_STANDARD_INFO
    pub type FILE_ATTRIBUTE_TAG_INFO = c::FILE_ATTRIBUTE_TAG_INFO
    pub type FILE_END_OF_FILE_INFO = c::FILE_END_OF_FILE_INFO
    pub type FILE_DISPOSITION_INFO = c::FILE_DISPOSITION_INFO
    /// Variable length: `FileName` runs `FileNameLength` bytes past the struct.
    pub type FILE_RENAME_INFO = c::FILE_RENAME_INFO
    pub type FILE_ID_BOTH_DIR_INFO = c::FILE_ID_BOTH_DIR_INFO

    // enums

    pub type FINDEX_INFO_LEVELS = c::FINDEX_INFO_LEVELS
    pub type FINDEX_SEARCH_OPS = c::FINDEX_SEARCH_OPS
    pub type COMPUTER_NAME_FORMAT = c::COMPUTER_NAME_FORMAT
    pub type SID_NAME_USE = c::SID_NAME_USE
    pub type TOKEN_INFORMATION_CLASS = c::TOKEN_INFORMATION_CLASS

    // sockets

    pub type WSADATA = c::WSADATA
    /// winsock2.h defines WSAOVERLAPPED as a macro for OVERLAPPED.
    pub type WSAOVERLAPPED = c::OVERLAPPED
    pub type WSABUF = c::WSABUF
    pub type WSAPROTOCOL_INFOW = c::WSAPROTOCOL_INFOW
    pub type SOCKADDR = c::SOCKADDR
    pub type SOCKADDR_IN = c::SOCKADDR_IN
    pub type SOCKADDR_IN6 = c::SOCKADDR_IN6
    pub type SOCKADDR_STORAGE = c::SOCKADDR_STORAGE
    pub type ADDRINFOW = c::ADDRINFOW
    pub type LINGER = c::LINGER

    // callbacks into Kairo, in Kairo's own function shape; the shim's WINAPI
    // trampolines call them, so they are plain Kairo functions on every arch

    /// `fn(arg: unsafe *void) -> u32`, the start routine of a THREAD_START.
    pub type LPTHREAD_START_ROUTINE = c::os::thread_start_routine
    /// `fn(ctrl_type: u32) -> i32`, SetConsoleCtrlHandler's handler.
    pub type PHANDLER_ROUTINE = c::os::handler_routine
    /// `fn(info: unsafe *EXCEPTION_POINTERS) -> i32`.
    pub type PVECTORED_EXCEPTION_HANDLER = c::os::vectored_exception_handler
    /// CreateThread's context: the thread runs `start(arg)` and exits with its
    /// result. Owned by the caller, valid until the thread returns from start.
    pub type THREAD_START = c::os::thread_start
    /// RegisterWaitForSingleObject's context: when the object is signalled, one
    /// packet (`bytes`, `key`, no OVERLAPPED) is posted to `port`. Owned by the
    /// caller, valid until UnregisterWaitEx has returned.
    pub type WAIT_POST = c::os::wait_post
}
