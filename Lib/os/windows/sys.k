/// --- The Kairo Project ----------------------- Lib/os/windows/sys.k --- ///
///
///   The Win32, NT and Winsock calls of the Windows platform, each under its
///   own SDK name and C signature, wide (W) variants only. They return what
///   the API returns: a BOOL, a HANDLE, an NTSTATUS or a Winsock int, with the
///   error in GetLastError or WSAGetLastError; nothing here retries, allocates
///   or reads the CRT.
///
///   Overlapped I/O completes through an I/O completion port or the
///   OVERLAPPED's event; no call here takes a completion routine (an APC).
///   The callback calls (CreateThread, SetConsoleCtrlHandler,
///   AddVectoredExceptionHandler) take plain Kairo functions, which the shim
///   calls from WINAPI trampolines; their rules are on each.
///
///   Import libraries: kernel32 (linked by default), ws2_32 (sockets),
///   synchronization (WaitOnAddress), bcrypt (BCryptGenRandom), ntdll
///   (RtlGetVersion, RtlNtStatusToDosError). The shim names them for the
///   Windows SDK's linker; a windows-gnu link adds them by default.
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

    import builtin::ctypes::c_char
    import builtin::ctypes::c_wchar
    import self::types::*

    // --- errors ------------------------------------------------------------

    pub inline fn GetLastError() -> DWORD {
        return c::GetLastError()
    }

    pub inline fn SetLastError(err_code: DWORD) {
        c::SetLastError(err_code)
    }

    pub inline fn WSAGetLastError() -> i32 {
        return c::WSAGetLastError()
    }

    pub inline fn RtlNtStatusToDosError(status: NTSTATUS) -> ULONG {
        return c::RtlNtStatusToDosError(status)
    }

    /// Opens or makes a file, named by `object_attributes`: an NT path, or a
    /// path under the directory handle its RootDirectory holds, which the
    /// Win32 calls cannot take. ntdll. The status is the answer; GetLastError
    /// is not set.
    pub inline fn NtCreateFile(file_handle:        unsafe *HANDLE,
                               desired_access:     ACCESS_MASK,
                               object_attributes:  unsafe *OBJECT_ATTRIBUTES,
                               io_status_block:    unsafe *IO_STATUS_BLOCK,
                               allocation_size:    unsafe *LARGE_INTEGER,
                               file_attributes:    ULONG,
                               share_access:       ULONG,
                               create_disposition: ULONG,
                               create_options:     ULONG,
                               ea_buffer:          unsafe *void,
                               ea_length:          ULONG) unsafe -> NTSTATUS {
        return c::NtCreateFile(
            file_handle,
            desired_access,
            object_attributes,
            io_status_block,
            allocation_size,
            file_attributes,
            share_access,
            create_disposition,
            create_options,
            ea_buffer,
            ea_length,
        )
    }

    /// Changes what `file_information_class` names of the open file: class 10
    /// renames it from a FILE_RENAME_INFO, whose `RootDirectory` takes a
    /// directory handle, which the Win32 calls cannot. ntdll. The status is
    /// the answer; GetLastError is not set.
    pub inline fn NtSetInformationFile(file_handle:            HANDLE,
                                       io_status_block:        unsafe *IO_STATUS_BLOCK,
                                       file_information:       unsafe *void,
                                       length:                 ULONG,
                                       file_information_class: FILE_INFORMATION_CLASS) unsafe -> NTSTATUS {
        return c::NtSetInformationFile(
            file_handle,
            io_status_block,
            file_information,
            length,
            file_information_class,
        )
    }

    // --- handles -----------------------------------------------------------

    pub inline fn CloseHandle(object: HANDLE) -> BOOL {
        return c::CloseHandle(object)
    }

    pub inline fn DuplicateHandle(source_process_handle: HANDLE,
                                  source_handle:         HANDLE,
                                  target_process_handle: HANDLE,
                                  target_handle:         unsafe *HANDLE,
                                  desired_access:        DWORD,
                                  inherit_handle:        BOOL,
                                  options:               DWORD) unsafe -> BOOL {
        return c::DuplicateHandle(
            source_process_handle,
            source_handle,
            target_process_handle,
            target_handle,
            desired_access,
            inherit_handle,
            options,
        )
    }

    pub inline fn GetHandleInformation(object: HANDLE, flags: unsafe *DWORD) unsafe -> BOOL {
        return c::GetHandleInformation(object, flags)
    }

    pub inline fn SetHandleInformation(object: HANDLE, mask: DWORD, flags: DWORD) -> BOOL {
        return c::SetHandleInformation(object, mask, flags)
    }

    /// INVALID_HANDLE_VALUE: what CreateFileW and the other handle-returning
    /// calls give on failure. A pointer made from -1, so no constant holds it.
    pub inline fn invalid_handle_value() -> HANDLE {
        return c::os::invalid_handle_value()
    }

    pub inline fn GetStdHandle(std_handle: DWORD) -> HANDLE {
        return c::GetStdHandle(std_handle)
    }

    pub inline fn SetStdHandle(std_handle: DWORD, handle: HANDLE) -> BOOL {
        return c::SetStdHandle(std_handle, handle)
    }

    // --- memory ------------------------------------------------------------

    pub inline fn VirtualAlloc(address:         unsafe *void,
                               size:            SIZE_T,
                               allocation_type: DWORD,
                               protect:         DWORD) unsafe -> unsafe *void {
        return c::VirtualAlloc(address, size, allocation_type, protect)
    }

    pub inline fn VirtualFree(address:   unsafe *void,
                              size:      SIZE_T,
                              free_type: DWORD) unsafe -> BOOL {
        return c::VirtualFree(address, size, free_type)
    }

    pub inline fn VirtualProtect(address:     unsafe *void,
                                 size:        SIZE_T,
                                 new_protect: DWORD,
                                 old_protect: unsafe *DWORD) unsafe -> BOOL {
        return c::VirtualProtect(address, size, new_protect, old_protect)
    }

    pub inline fn VirtualQuery(address: unsafe *const void,
                               buffer:  unsafe *MEMORY_BASIC_INFORMATION,
                               length:  SIZE_T) unsafe -> SIZE_T {
        return c::VirtualQuery(address, buffer, length)
    }

    pub inline fn GetSystemInfo(system_info: unsafe *SYSTEM_INFO) unsafe {
        c::GetSystemInfo(system_info)
    }

    pub inline fn GetLargePageMinimum() -> SIZE_T {
        return c::GetLargePageMinimum()
    }

    // --- files -------------------------------------------------------------

    pub inline fn CreateFileW(file_name:            unsafe *const c_wchar,
                              desired_access:       DWORD,
                              share_mode:           DWORD,
                              security_attributes:  unsafe *SECURITY_ATTRIBUTES,
                              creation_disposition: DWORD,
                              flags_and_attributes: DWORD,
                              template_file:        HANDLE) unsafe -> HANDLE {
        return c::CreateFileW(
            file_name,
            desired_access,
            share_mode,
            security_attributes,
            creation_disposition,
            flags_and_attributes,
            template_file,
        )
    }

    pub inline fn ReadFile(file:                    HANDLE,
                           buffer:                  unsafe *void,
                           number_of_bytes_to_read: DWORD,
                           number_of_bytes_read:    unsafe *DWORD,
                           overlapped:              unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::ReadFile(
            file,
            buffer,
            number_of_bytes_to_read,
            number_of_bytes_read,
            overlapped,
        )
    }

    pub inline fn WriteFile(file:                     HANDLE,
                            buffer:                   unsafe *const void,
                            number_of_bytes_to_write: DWORD,
                            number_of_bytes_written:  unsafe *DWORD,
                            overlapped:               unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::WriteFile(
            file,
            buffer,
            number_of_bytes_to_write,
            number_of_bytes_written,
            overlapped,
        )
    }

    pub inline fn SetFilePointerEx(file:             HANDLE,
                                   distance_to_move: LARGE_INTEGER,
                                   new_file_pointer: unsafe *LARGE_INTEGER,
                                   move_method:      DWORD) unsafe -> BOOL {
        return c::SetFilePointerEx(
            file,
            distance_to_move,
            new_file_pointer,
            move_method,
        )
    }

    pub inline fn FlushFileBuffers(file: HANDLE) -> BOOL {
        return c::FlushFileBuffers(file)
    }

    pub inline fn SetEndOfFile(file: HANDLE) -> BOOL {
        return c::SetEndOfFile(file)
    }

    pub inline fn GetFileInformationByHandle(file:             HANDLE,
                                             file_information: unsafe *BY_HANDLE_FILE_INFORMATION) unsafe -> BOOL {
        return c::GetFileInformationByHandle(file, file_information)
    }

    pub inline fn GetFileInformationByHandleEx(file:                   HANDLE,
                                               file_information_class: FILE_INFO_BY_HANDLE_CLASS,
                                               file_information:       unsafe *void,
                                               buffer_size:            DWORD) unsafe -> BOOL {
        return c::GetFileInformationByHandleEx(
            file,
            file_information_class,
            file_information,
            buffer_size,
        )
    }

    pub inline fn SetFileInformationByHandle(file:                   HANDLE,
                                             file_information_class: FILE_INFO_BY_HANDLE_CLASS,
                                             file_information:       unsafe *void,
                                             buffer_size:            DWORD) unsafe -> BOOL {
        return c::SetFileInformationByHandle(
            file,
            file_information_class,
            file_information,
            buffer_size,
        )
    }

    /// A second handle to the object `original_file` holds, with the access
    /// asked for now; no name is looked up. invalid_handle_value() on failure.
    pub inline fn ReOpenFile(original_file:        HANDLE,
                             desired_access:       DWORD,
                             share_mode:           DWORD,
                             flags_and_attributes: DWORD) unsafe -> HANDLE {
        return c::ReOpenFile(
            original_file,
            desired_access,
            share_mode,
            flags_and_attributes,
        )
    }

    pub inline fn GetFileAttributesW(file_name: unsafe *const c_wchar) unsafe -> DWORD {
        return c::GetFileAttributesW(file_name)
    }

    pub inline fn CreateDirectoryW(path_name:           unsafe *const c_wchar,
                                   security_attributes: unsafe *SECURITY_ATTRIBUTES) unsafe -> BOOL {
        return c::CreateDirectoryW(path_name, security_attributes)
    }

    pub inline fn RemoveDirectoryW(path_name: unsafe *const c_wchar) unsafe -> BOOL {
        return c::RemoveDirectoryW(path_name)
    }

    pub inline fn DeleteFileW(file_name: unsafe *const c_wchar) unsafe -> BOOL {
        return c::DeleteFileW(file_name)
    }

    pub inline fn MoveFileExW(existing_file_name: unsafe *const c_wchar,
                              new_file_name:      unsafe *const c_wchar,
                              flags:              DWORD) unsafe -> BOOL {
        return c::MoveFileExW(existing_file_name, new_file_name, flags)
    }

    pub inline fn CreateSymbolicLinkW(symlink_file_name: unsafe *const c_wchar,
                                      target_file_name:  unsafe *const c_wchar,
                                      flags:             DWORD) unsafe -> BOOLEAN {
        return c::CreateSymbolicLinkW(
            symlink_file_name,
            target_file_name,
            flags,
        )
    }

    pub inline fn CreateHardLinkW(file_name:           unsafe *const c_wchar,
                                  existing_file_name:  unsafe *const c_wchar,
                                  security_attributes: unsafe *SECURITY_ATTRIBUTES) unsafe -> BOOL {
        return c::CreateHardLinkW(
            file_name,
            existing_file_name,
            security_attributes,
        )
    }

    pub inline fn GetFinalPathNameByHandleW(file:          HANDLE,
                                            file_path:     unsafe *c_wchar,
                                            file_path_len: DWORD,
                                            flags:         DWORD) unsafe -> DWORD {
        return c::GetFinalPathNameByHandleW(
            file,
            file_path,
            file_path_len,
            flags,
        )
    }

    pub inline fn FindFirstFileExW(file_name:        unsafe *const c_wchar,
                                   info_level:       FINDEX_INFO_LEVELS,
                                   find_file_data:   unsafe *void,
                                   search_op:        FINDEX_SEARCH_OPS,
                                   search_filter:    unsafe *void,
                                   additional_flags: DWORD) unsafe -> HANDLE {
        return c::FindFirstFileExW(
            file_name,
            info_level,
            find_file_data,
            search_op,
            search_filter,
            additional_flags,
        )
    }

    pub inline fn FindNextFileW(find_file:      HANDLE,
                                find_file_data: unsafe *WIN32_FIND_DATAW) unsafe -> BOOL {
        return c::FindNextFileW(find_file, find_file_data)
    }

    pub inline fn FindClose(find_file: HANDLE) -> BOOL {
        return c::FindClose(find_file)
    }

    pub inline fn LockFileEx(file:                         HANDLE,
                             flags:                        DWORD,
                             reserved:                     DWORD,
                             number_of_bytes_to_lock_low:  DWORD,
                             number_of_bytes_to_lock_high: DWORD,
                             overlapped:                   unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::LockFileEx(
            file,
            flags,
            reserved,
            number_of_bytes_to_lock_low,
            number_of_bytes_to_lock_high,
            overlapped,
        )
    }

    /// The result of overlapped I/O on `file`: the bytes moved into
    /// `transferred`, waiting for it to finish when `wait` is nonzero.
    pub inline fn GetOverlappedResult(file:        HANDLE,
                                      overlapped:  unsafe *OVERLAPPED,
                                      transferred: unsafe *DWORD,
                                      wait:        BOOL) unsafe -> BOOL {
        return c::GetOverlappedResult(file, overlapped, transferred, wait)
    }

    pub inline fn UnlockFileEx(file:                           HANDLE,
                               reserved:                       DWORD,
                               number_of_bytes_to_unlock_low:  DWORD,
                               number_of_bytes_to_unlock_high: DWORD,
                               overlapped:                     unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::UnlockFileEx(
            file,
            reserved,
            number_of_bytes_to_unlock_low,
            number_of_bytes_to_unlock_high,
            overlapped,
        )
    }

    pub inline fn GetCurrentDirectoryW(buffer_length: DWORD,
                                       buffer:        unsafe *c_wchar) unsafe -> DWORD {
        return c::GetCurrentDirectoryW(buffer_length, buffer)
    }

    pub inline fn SetCurrentDirectoryW(path_name: unsafe *const c_wchar) unsafe -> BOOL {
        return c::SetCurrentDirectoryW(path_name)
    }

    pub inline fn GetFullPathNameW(file_name:     unsafe *const c_wchar,
                                   buffer_length: DWORD,
                                   buffer:        unsafe *c_wchar,
                                   file_part:     unsafe *unsafe *c_wchar) unsafe -> DWORD {
        return c::GetFullPathNameW(file_name, buffer_length, buffer, file_part)
    }

    // --- pipes -------------------------------------------------------------

    pub inline fn CreatePipe(read_pipe:       unsafe *HANDLE,
                             write_pipe:      unsafe *HANDLE,
                             pipe_attributes: unsafe *SECURITY_ATTRIBUTES,
                             size:            DWORD) unsafe -> BOOL {
        return c::CreatePipe(read_pipe, write_pipe, pipe_attributes, size)
    }

    pub inline fn CreateNamedPipeW(name:                unsafe *const c_wchar,
                                   open_mode:           DWORD,
                                   pipe_mode:           DWORD,
                                   max_instances:       DWORD,
                                   out_buffer_size:     DWORD,
                                   in_buffer_size:      DWORD,
                                   default_time_out:    DWORD,
                                   security_attributes: unsafe *SECURITY_ATTRIBUTES) unsafe -> HANDLE {
        return c::CreateNamedPipeW(
            name,
            open_mode,
            pipe_mode,
            max_instances,
            out_buffer_size,
            in_buffer_size,
            default_time_out,
            security_attributes,
        )
    }

    // --- completion --------------------------------------------------------

    pub inline fn CreateIoCompletionPort(file_handle:                  HANDLE,
                                         existing_completion_port:     HANDLE,
                                         completion_key:               ULONG_PTR,
                                         number_of_concurrent_threads: DWORD) -> HANDLE {
        return c::CreateIoCompletionPort(
            file_handle,
            existing_completion_port,
            completion_key,
            number_of_concurrent_threads,
        )
    }

    pub inline fn GetQueuedCompletionStatusEx(completion_port:         HANDLE,
                                              completion_port_entries: unsafe *OVERLAPPED_ENTRY,
                                              count:                   ULONG,
                                              num_entries_removed:     unsafe *ULONG,
                                              milliseconds:            DWORD,
                                              alertable:               BOOL) unsafe -> BOOL {
        return c::GetQueuedCompletionStatusEx(
            completion_port,
            completion_port_entries,
            count,
            num_entries_removed,
            milliseconds,
            alertable,
        )
    }

    pub inline fn PostQueuedCompletionStatus(completion_port:             HANDLE,
                                             number_of_bytes_transferred: DWORD,
                                             completion_key:              ULONG_PTR,
                                             overlapped:                  unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::PostQueuedCompletionStatus(
            completion_port,
            number_of_bytes_transferred,
            completion_key,
            overlapped,
        )
    }

    pub inline fn CancelIoEx(file: HANDLE, overlapped: unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::CancelIoEx(file, overlapped)
    }

    /// Waits once, on a thread-pool thread, for `object` to be signalled, then
    /// posts `context`'s packet to its port through a CALLBACK trampoline in
    /// the shim. The caller owns `context`: it must stay valid until
    /// UnregisterWaitEx has returned for the handle written to `wait`.
    pub inline fn RegisterWaitForSingleObject(wait:    unsafe *HANDLE,
                                              object:  HANDLE,
                                              context: unsafe *WAIT_POST) unsafe -> BOOL {
        return c::os::register_wait_post(wait, object, context)
    }

    /// With `completion_event` INVALID_HANDLE_VALUE, returns after any running
    /// callback has returned.
    pub inline fn UnregisterWaitEx(wait: HANDLE, completion_event: HANDLE) unsafe -> BOOL {
        return c::UnregisterWaitEx(wait, completion_event)
    }

    pub inline fn SetFileCompletionNotificationModes(file_handle: HANDLE, flags: UCHAR) -> BOOL {
        return c::SetFileCompletionNotificationModes(file_handle, flags)
    }

    /// An unnamed event when `name` is null.
    pub inline fn CreateEventW(event_attributes: unsafe *SECURITY_ATTRIBUTES,
                               manual_reset:     BOOL,
                               initial_state:    BOOL,
                               name:             unsafe *const c_wchar) unsafe -> HANDLE {
        return c::CreateEventW(
            event_attributes,
            manual_reset,
            initial_state,
            name,
        )
    }

    pub inline fn CreateWaitableTimerExW(timer_attributes: unsafe *SECURITY_ATTRIBUTES,
                                         timer_name:       unsafe *const c_wchar,
                                         flags:            DWORD,
                                         desired_access:   DWORD) unsafe -> HANDLE {
        return c::CreateWaitableTimerExW(
            timer_attributes,
            timer_name,
            flags,
            desired_access,
        )
    }

    /// No completion routine (a WINAPI callback): wait on the timer handle.
    pub inline fn SetWaitableTimer(timer:    HANDLE,
                                   due_time: unsafe *const LARGE_INTEGER,
                                   period:   LONG,
                                   resume:   BOOL) unsafe -> BOOL {
        return c::SetWaitableTimer(
            timer,
            due_time,
            period,
            &null,
            &null,
            resume,
        )
    }

    // --- wait/wake --------------------------------------------------------

    // synchronization.lib: the API set api-ms-win-core-synch-l1-2-0.

    pub inline fn WaitOnAddress(address:         unsafe *void,
                                compare_address: unsafe *void,
                                address_size:    SIZE_T,
                                milliseconds:    DWORD) unsafe -> BOOL {
        return c::WaitOnAddress(
            address,
            compare_address,
            address_size,
            milliseconds,
        )
    }

    pub inline fn WakeByAddressSingle(address: unsafe *void) unsafe {
        c::WakeByAddressSingle(address)
    }

    pub inline fn WakeByAddressAll(address: unsafe *void) unsafe {
        c::WakeByAddressAll(address)
    }

    // --- time --------------------------------------------------------------

    pub inline fn QueryPerformanceCounter(performance_count: unsafe *LARGE_INTEGER) unsafe -> BOOL {
        return c::QueryPerformanceCounter(performance_count)
    }

    pub inline fn QueryPerformanceFrequency(frequency: unsafe *LARGE_INTEGER) unsafe -> BOOL {
        return c::QueryPerformanceFrequency(frequency)
    }

    pub inline fn GetSystemTimePreciseAsFileTime(system_time_as_file_time: unsafe *FILETIME) unsafe {
        c::GetSystemTimePreciseAsFileTime(system_time_as_file_time)
    }

    pub inline fn Sleep(milliseconds: DWORD) {
        c::Sleep(milliseconds)
    }

    pub inline fn SleepEx(milliseconds: DWORD, alertable: BOOL) -> DWORD {
        return c::SleepEx(milliseconds, alertable)
    }

    // --- random ------------------------------------------------------------

    pub inline fn BCryptGenRandom(algorithm:  BCRYPT_ALG_HANDLE,
                                  buffer:     unsafe *UCHAR,
                                  buffer_len: ULONG,
                                  flags:      ULONG) unsafe -> NTSTATUS {
        return c::BCryptGenRandom(algorithm, buffer, buffer_len, flags)
    }

    // --- sockets -----------------------------------------------------------

    /// MAKEWORD(lo, hi): WSAStartup's version, `makeword(2, 2)` for 2.2.
    pub inline fn makeword(lo: BYTE, hi: BYTE) -> WORD {
        return c::os::makeword(lo, hi)
    }

    pub inline fn WSAStartup(version_requested: WORD, wsa_data: unsafe *WSADATA) unsafe -> i32 {
        return c::WSAStartup(version_requested, wsa_data)
    }

    pub inline fn WSACleanup() -> i32 {
        return c::WSACleanup()
    }

    pub inline fn WSASocketW(af:            i32,
                             socket_type:   i32,
                             protocol:      i32,
                             protocol_info: unsafe *WSAPROTOCOL_INFOW,
                             g:             GROUP,
                             flags:         DWORD) unsafe -> SOCKET {
        return c::WSASocketW(af, socket_type, protocol, protocol_info, g, flags)
    }

    pub inline fn closesocket(s: SOCKET) -> i32 {
        return c::closesocket(s)
    }

    pub inline fn bind(s: SOCKET, name: unsafe *const SOCKADDR, namelen: i32) unsafe -> i32 {
        return c::bind(s, name, namelen)
    }

    pub inline fn listen(s: SOCKET, backlog: i32) -> i32 {
        return c::listen(s, backlog)
    }

    pub inline fn connect(s: SOCKET, name: unsafe *const SOCKADDR, namelen: i32) unsafe -> i32 {
        return c::connect(s, name, namelen)
    }

    pub inline fn accept(s: SOCKET, addr: unsafe *SOCKADDR, addrlen: unsafe *i32) unsafe -> SOCKET {
        return c::accept(s, addr, addrlen)
    }

    pub inline fn getsockname(s:       SOCKET,
                              name:    unsafe *SOCKADDR,
                              namelen: unsafe *i32) unsafe -> i32 {
        return c::getsockname(s, name, namelen)
    }

    pub inline fn getpeername(s:       SOCKET,
                              name:    unsafe *SOCKADDR,
                              namelen: unsafe *i32) unsafe -> i32 {
        return c::getpeername(s, name, namelen)
    }

    /// No completion routine: overlapped results come through an I/O completion
    /// port or the OVERLAPPED's event (the routine would be a WINAPI callback).
    pub inline fn WSARecv(s:                     SOCKET,
                          buffers:               unsafe *WSABUF,
                          buffer_count:          DWORD,
                          number_of_bytes_recvd: unsafe *DWORD,
                          flags:                 unsafe *DWORD,
                          overlapped:            unsafe *WSAOVERLAPPED) unsafe -> i32 {
        return c::WSARecv(
            s,
            buffers,
            buffer_count,
            number_of_bytes_recvd,
            flags,
            overlapped,
            &null,
        )
    }

    /// No completion routine: overlapped results come through an I/O completion
    /// port or the OVERLAPPED's event (the routine would be a WINAPI callback).
    pub inline fn WSASend(s:                    SOCKET,
                          buffers:              unsafe *WSABUF,
                          buffer_count:         DWORD,
                          number_of_bytes_sent: unsafe *DWORD,
                          flags:                DWORD,
                          overlapped:           unsafe *WSAOVERLAPPED) unsafe -> i32 {
        return c::WSASend(
            s,
            buffers,
            buffer_count,
            number_of_bytes_sent,
            flags,
            overlapped,
            &null,
        )
    }

    /// No completion routine: overlapped results come through an I/O completion
    /// port or the OVERLAPPED's event (the routine would be a WINAPI callback).
    pub inline fn WSARecvFrom(s:                     SOCKET,
                              buffers:               unsafe *WSABUF,
                              buffer_count:          DWORD,
                              number_of_bytes_recvd: unsafe *DWORD,
                              flags:                 unsafe *DWORD,
                              from:                  unsafe *SOCKADDR,
                              fromlen:               unsafe *i32,
                              overlapped:            unsafe *WSAOVERLAPPED) unsafe -> i32 {
        return c::WSARecvFrom(
            s,
            buffers,
            buffer_count,
            number_of_bytes_recvd,
            flags,
            from,
            fromlen,
            overlapped,
            &null,
        )
    }

    /// No completion routine: overlapped results come through an I/O completion
    /// port or the OVERLAPPED's event (the routine would be a WINAPI callback).
    pub inline fn WSASendTo(s:                    SOCKET,
                            buffers:              unsafe *WSABUF,
                            buffer_count:         DWORD,
                            number_of_bytes_sent: unsafe *DWORD,
                            flags:                DWORD,
                            to:                   unsafe *const SOCKADDR,
                            tolen:                i32,
                            overlapped:           unsafe *WSAOVERLAPPED) unsafe -> i32 {
        return c::WSASendTo(
            s,
            buffers,
            buffer_count,
            number_of_bytes_sent,
            flags,
            to,
            tolen,
            overlapped,
            &null,
        )
    }

    pub inline fn send(s: SOCKET, buf: unsafe *const c_char, len: i32, flags: i32) unsafe -> i32 {
        return c::send(s, buf, len, flags)
    }

    pub inline fn recv(s: SOCKET, buf: unsafe *c_char, len: i32, flags: i32) unsafe -> i32 {
        return c::recv(s, buf, len, flags)
    }

    pub inline fn sendto(s:     SOCKET,
                         buf:   unsafe *const c_char,
                         len:   i32,
                         flags: i32,
                         to:    unsafe *const SOCKADDR,
                         tolen: i32) unsafe -> i32 {
        return c::sendto(s, buf, len, flags, to, tolen)
    }

    pub inline fn recvfrom(s:       SOCKET,
                           buf:     unsafe *c_char,
                           len:     i32,
                           flags:   i32,
                           from:    unsafe *SOCKADDR,
                           fromlen: unsafe *i32) unsafe -> i32 {
        return c::recvfrom(s, buf, len, flags, from, fromlen)
    }

    pub inline fn shutdown(s: SOCKET, how: i32) -> i32 {
        return c::shutdown(s, how)
    }

    pub inline fn setsockopt(s:       SOCKET,
                             level:   i32,
                             optname: i32,
                             optval:  unsafe *const c_char,
                             optlen:  i32) unsafe -> i32 {
        return c::setsockopt(s, level, optname, optval, optlen)
    }

    pub inline fn getsockopt(s:       SOCKET,
                             level:   i32,
                             optname: i32,
                             optval:  unsafe *c_char,
                             optlen:  unsafe *i32) unsafe -> i32 {
        return c::getsockopt(s, level, optname, optval, optlen)
    }

    pub inline fn ioctlsocket(s: SOCKET, cmd: LONG, argp: unsafe *ULONG) unsafe -> i32 {
        return c::ioctlsocket(s, cmd, argp)
    }

    /// No completion routine: overlapped results come through an I/O completion
    /// port or the OVERLAPPED's event (the routine would be a WINAPI callback).
    pub inline fn WSAIoctl(s:               SOCKET,
                           io_control_code: DWORD,
                           in_buffer:       unsafe *void,
                           in_buffer_len:   DWORD,
                           out_buffer:      unsafe *void,
                           out_buffer_len:  DWORD,
                           bytes_returned:  unsafe *DWORD,
                           overlapped:      unsafe *WSAOVERLAPPED) unsafe -> i32 {
        return c::WSAIoctl(
            s,
            io_control_code,
            in_buffer,
            in_buffer_len,
            out_buffer,
            out_buffer_len,
            bytes_returned,
            overlapped,
            &null,
        )
    }

    // Winsock extension functions: `fn_ptr` is the pointer WSAIoctl returned for
    // SIO_GET_EXTENSION_FUNCTION_POINTER with the matching WSAID_* GUID.

    pub inline fn AcceptEx(fn_ptr:                unsafe *void,
                           listen_socket:         SOCKET,
                           accept_socket:         SOCKET,
                           output:                unsafe *void,
                           receive_length:        DWORD,
                           local_address_length:  DWORD,
                           remote_address_length: DWORD,
                           bytes_received:        unsafe *DWORD,
                           overlapped:            unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::os::accept_ex(
            fn_ptr,
            listen_socket,
            accept_socket,
            output,
            receive_length,
            local_address_length,
            remote_address_length,
            bytes_received,
            overlapped,
        )
    }

    pub inline fn ConnectEx(fn_ptr:      unsafe *void,
                            s:           SOCKET,
                            name:        unsafe *const SOCKADDR,
                            name_length: i32,
                            send_buffer: unsafe *void,
                            send_length: DWORD,
                            bytes_sent:  unsafe *DWORD,
                            overlapped:  unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::os::connect_ex(
            fn_ptr,
            s,
            name,
            name_length,
            send_buffer,
            send_length,
            bytes_sent,
            overlapped,
        )
    }

    pub inline fn GetAcceptExSockaddrs(fn_ptr:                unsafe *void,
                                       output:                unsafe *void,
                                       receive_length:        DWORD,
                                       local_address_length:  DWORD,
                                       remote_address_length: DWORD,
                                       local:                 unsafe *unsafe *SOCKADDR,
                                       local_length:          unsafe *i32,
                                       remote:                unsafe *unsafe *SOCKADDR,
                                       remote_length:         unsafe *i32) unsafe {
        c::os::get_accept_ex_sockaddrs(
            fn_ptr,
            output,
            receive_length,
            local_address_length,
            remote_address_length,
            local,
            local_length,
            remote,
            remote_length,
        )
    }

    pub inline fn GetAddrInfoW(node_name:    unsafe *const c_wchar,
                               service_name: unsafe *const c_wchar,
                               hints:        unsafe *const ADDRINFOW,
                               result:       unsafe *unsafe *ADDRINFOW) unsafe -> i32 {
        return c::GetAddrInfoW(node_name, service_name, hints, result)
    }

    pub inline fn FreeAddrInfoW(addr_info: unsafe *ADDRINFOW) unsafe {
        c::FreeAddrInfoW(addr_info)
    }

    // --- process -----------------------------------------------------------

    pub inline fn CreateProcessW(application_name:    unsafe *const c_wchar,
                                 command_line:        unsafe *c_wchar,
                                 process_attributes:  unsafe *SECURITY_ATTRIBUTES,
                                 thread_attributes:   unsafe *SECURITY_ATTRIBUTES,
                                 inherit_handles:     BOOL,
                                 creation_flags:      DWORD,
                                 environment:         unsafe *void,
                                 current_directory:   unsafe *const c_wchar,
                                 startup_info:        unsafe *STARTUPINFOW,
                                 process_information: unsafe *PROCESS_INFORMATION) unsafe -> BOOL {
        return c::CreateProcessW(
            application_name,
            command_line,
            process_attributes,
            thread_attributes,
            inherit_handles,
            creation_flags,
            environment,
            current_directory,
            startup_info,
            process_information,
        )
    }

    /// Copies the file `existing` to `new_name` with its attributes and
    /// streams, through the file system's own copy where it has one (block
    /// cloning on ReFS, offload on SMB). With no progress routine: its
    /// WINAPI convention differs on i686. `cancel` may be null;
    /// COPY_FILE_FAIL_IF_EXISTS in `flags` keeps an existing file.
    pub inline fn CopyFileExW(existing: unsafe *const c_wchar,
                              new_name: unsafe *const c_wchar,
                              cancel:   unsafe *BOOL,
                              flags:    DWORD) unsafe -> BOOL {
        return c::os::copy_file(existing, new_name, cancel, flags)
    }

    pub inline fn GetExitCodeProcess(process: HANDLE, exit_code: unsafe *DWORD) unsafe -> BOOL {
        return c::GetExitCodeProcess(process, exit_code)
    }

    pub inline fn WaitForSingleObject(handle: HANDLE, milliseconds: DWORD) -> DWORD {
        return c::WaitForSingleObject(handle, milliseconds)
    }

    pub inline fn TerminateProcess(process: HANDLE, exit_code: UINT) -> BOOL {
        return c::TerminateProcess(process, exit_code)
    }

    pub inline fn OpenProcessToken(process:        HANDLE,
                                   desired_access: DWORD,
                                   token:          unsafe *HANDLE) unsafe -> BOOL {
        return c::OpenProcessToken(process, desired_access, token)
    }

    /// The user this thread runs as; `size` is in and out, in wide
    /// characters with the terminator. Too small: ERROR_INSUFFICIENT_BUFFER,
    /// with the size needed in `size`.
    pub inline fn GetUserNameW(buffer: unsafe *c_wchar, size: unsafe *DWORD) unsafe -> BOOL {
        return c::GetUserNameW(buffer, size)
    }

    /// The temporary directory, with a trailing separator; the length
    /// without the terminator, or the size needed when `length` is too small.
    pub inline fn GetTempPathW(length: DWORD, buffer: unsafe *c_wchar) unsafe -> DWORD {
        return c::GetTempPathW(length, buffer)
    }

    /// GetTempPath2W (Windows 10 build 20348 and Windows 11), called through
    /// `fn_ptr` from GetProcAddress on kernel32: it is missing before.
    pub inline fn GetTempPath2W(fn_ptr: unsafe *void,
                                length: DWORD,
                                buffer: unsafe *c_wchar) unsafe -> DWORD {
        return c::os::get_temp_path2(fn_ptr, length, buffer)
    }

    /// Starts watching the directory `directory` (opened with
    /// FILE_LIST_DIRECTORY and FILE_FLAG_BACKUP_SEMANTICS). With an
    /// OVERLAPPED the records arrive with its completion; `buffer` is
    /// DWORD-aligned and stays valid until then.
    pub inline fn ReadDirectoryChangesW(directory:      HANDLE,
                                        buffer:         unsafe *void,
                                        buffer_length:  DWORD,
                                        watch_subtree:  BOOL,
                                        notify_filter:  DWORD,
                                        bytes_returned: unsafe *DWORD,
                                        overlapped:     unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::ReadDirectoryChangesW(
            directory,
            buffer,
            buffer_length,
            watch_subtree,
            notify_filter,
            bytes_returned,
            overlapped,
            &null,
        )
    }

    /// ReadDirectoryChangesExW (Windows 10 1709), called through `fn_ptr`
    /// from GetProcAddress on kernel32: it is missing before, and in Wine.
    /// `info_class` READ_DIRECTORY_NOTIFY_EXTENDED_INFORMATION gives
    /// `FILE_NOTIFY_EXTENDED_INFORMATION` records.
    pub inline fn ReadDirectoryChangesExW(fn_ptr:         unsafe *void,
                                          directory:      HANDLE,
                                          buffer:         unsafe *void,
                                          buffer_length:  DWORD,
                                          watch_subtree:  BOOL,
                                          notify_filter:  DWORD,
                                          bytes_returned: unsafe *DWORD,
                                          overlapped:     unsafe *OVERLAPPED,
                                          info_class:     i32) unsafe -> BOOL {
        return c::os::read_directory_changes_ex(
            fn_ptr,
            directory,
            buffer,
            buffer_length,
            watch_subtree,
            notify_filter,
            bytes_returned,
            overlapped,
            info_class,
        )
    }

    /// The long form of `short_path`, written to `long_path`; the length
    /// without the terminator, the size needed when `buffer` is too small,
    /// or 0 on failure. Both may be the same buffer.
    pub inline fn GetLongPathNameW(short_path: unsafe *const c_wchar,
                                   long_path:  unsafe *c_wchar,
                                   buffer:     DWORD) unsafe -> DWORD {
        return c::GetLongPathNameW(short_path, long_path, buffer)
    }

    /// userenv.dll's GetUserProfileDirectoryW, called through `fn_ptr` from
    /// GetProcAddress, so a program is not linked to userenv. `size` is in
    /// and out, as GetUserNameW's.
    pub inline fn GetUserProfileDirectoryW(fn_ptr: unsafe *void,
                                           token:  HANDLE,
                                           buffer: unsafe *c_wchar,
                                           size:   unsafe *DWORD) unsafe -> BOOL {
        return c::os::get_user_profile_directory(fn_ptr, token, buffer, size)
    }

    /// The SID, the domain and the kind of the account `name` names (a bare
    /// name or DOMAIN\name); `server` null is this machine. Each size is
    /// in and out: bytes for the SID, characters with the terminator for
    /// the domain. ERROR_INSUFFICIENT_BUFFER gives the sizes needed.
    pub inline fn LookupAccountNameW(server:      unsafe *const c_wchar,
                                     name:        unsafe *const c_wchar,
                                     sid:         unsafe *void,
                                     sid_size:    unsafe *DWORD,
                                     domain:      unsafe *c_wchar,
                                     domain_size: unsafe *DWORD,
                                     kind:        unsafe *SID_NAME_USE) unsafe -> BOOL {
        return c::LookupAccountNameW(
            server,
            name,
            sid,
            sid_size,
            domain,
            domain_size,
            kind,
        )
    }

    /// The name, the domain and the kind of the account `sid` names, as
    /// LookupAccountNameW's sizes.
    pub inline fn LookupAccountSidW(server:      unsafe *const c_wchar,
                                    sid:         unsafe *void,
                                    name:        unsafe *c_wchar,
                                    name_size:   unsafe *DWORD,
                                    domain:      unsafe *c_wchar,
                                    domain_size: unsafe *DWORD,
                                    kind:        unsafe *SID_NAME_USE) unsafe -> BOOL {
        return c::LookupAccountSidW(
            server,
            sid,
            name,
            name_size,
            domain,
            domain_size,
            kind,
        )
    }

    pub inline fn GetTokenInformation(token:      HANDLE,
                                      info_class: TOKEN_INFORMATION_CLASS,
                                      info:       unsafe *void,
                                      info_size:  DWORD,
                                      needed:     unsafe *DWORD) unsafe -> BOOL {
        return c::GetTokenInformation(
            token,
            info_class,
            info,
            info_size,
            needed,
        )
    }

    /// netapi32's NetUserGetInfo, called through `fn_ptr` from
    /// GetProcAddress, so a program is not linked to netapi32. `buffer`
    /// gets a block NetApiBufferFree frees; 0 is success.
    pub inline fn NetUserGetInfo(fn_ptr: unsafe *void,
                                 server: unsafe *const c_wchar,
                                 name:   unsafe *const c_wchar,
                                 level:  DWORD,
                                 buffer: unsafe *unsafe *u8) unsafe -> DWORD {
        return c::os::net_user_get_info(fn_ptr, server, name, level, buffer)
    }

    /// netapi32's NetLocalGroupGetMembers, through `fn_ptr` as
    /// NetUserGetInfo; `resume` is the continuation handle, 0 at the start.
    pub inline fn NetLocalGroupGetMembers(fn_ptr:     unsafe *void,
                                          server:     unsafe *const c_wchar,
                                          group:      unsafe *const c_wchar,
                                          level:      DWORD,
                                          buffer:     unsafe *unsafe *u8,
                                          max_length: DWORD,
                                          entries:    unsafe *DWORD,
                                          total:      unsafe *DWORD,
                                          resume:     unsafe *DWORD_PTR) unsafe -> DWORD {
        return c::os::net_local_group_get_members(
            fn_ptr,
            server,
            group,
            level,
            buffer,
            max_length,
            entries,
            total,
            resume,
        )
    }

    /// netapi32's NetApiBufferFree, through `fn_ptr`.
    pub inline fn NetApiBufferFree(fn_ptr: unsafe *void, buffer: unsafe *void) unsafe -> DWORD {
        return c::os::net_api_buffer_free(fn_ptr, buffer)
    }

    /// A string value of HKEY_LOCAL_MACHINE, REG_EXPAND_SZ expanded. `size`
    /// is in and out, in bytes with the terminator. 0 is success.
    pub inline fn RegGetValueLocalMachineW(subkey: unsafe *const c_wchar,
                                           value:  unsafe *const c_wchar,
                                           data:   unsafe *void,
                                           size:   unsafe *DWORD) unsafe -> i32 {
        return c::os::reg_get_machine_string(subkey, value, data, size)
    }

    // ntdll's wait completion packets (Windows 8), each called through
    // `fn_ptr` from GetProcAddress on ntdll: no import library declares
    // them, and Wine lacks them.

    /// A packet that posts to a completion port when the object it is
    /// associated with is signaled.
    pub inline fn NtCreateWaitCompletionPacket(fn_ptr:            unsafe *void,
                                               packet:            unsafe *HANDLE,
                                               desired_access:    ACCESS_MASK,
                                               object_attributes: unsafe *OBJECT_ATTRIBUTES) unsafe -> NTSTATUS {
        return c::os::nt_create_wait_completion_packet(
            fn_ptr,
            packet,
            desired_access,
            object_attributes,
        )
    }

    /// Posts `packet` to `port` once, when `target` is signaled, as the
    /// entry (`key`, `apc_context` as its OVERLAPPED, `information` as its
    /// byte count). `already_signaled` is set when `target` was signaled at
    /// the call.
    pub inline fn NtAssociateWaitCompletionPacket(fn_ptr:           unsafe *void,
                                                  packet:           HANDLE,
                                                  port:             HANDLE,
                                                  target:           HANDLE,
                                                  key:              unsafe *void,
                                                  apc_context:      unsafe *void,
                                                  status:           NTSTATUS,
                                                  information:      ULONG_PTR,
                                                  already_signaled: unsafe *BOOLEAN) unsafe -> NTSTATUS {
        return c::os::nt_associate_wait_completion_packet(
            fn_ptr,
            packet,
            port,
            target,
            key,
            apc_context,
            status,
            information,
            already_signaled,
        )
    }

    /// Takes back the association of `packet`. With `remove_signaled_packet`
    /// a packet already posted and not yet dequeued is removed too.
    /// STATUS_PENDING: the packet is being posted and still comes.
    pub inline fn NtCancelWaitCompletionPacket(fn_ptr:                 unsafe *void,
                                               packet:                 HANDLE,
                                               remove_signaled_packet: BOOLEAN) unsafe -> NTSTATUS {
        return c::os::nt_cancel_wait_completion_packet(
            fn_ptr,
            packet,
            remove_signaled_packet,
        )
    }

    pub inline fn GetCurrentProcess() -> HANDLE {
        return c::GetCurrentProcess()
    }

    pub inline fn GetCurrentProcessId() -> DWORD {
        return c::GetCurrentProcessId()
    }

    /// The command line the process was started with, as one string. The
    /// pointer is into the process's own block and stays valid.
    pub inline fn GetCommandLineW() -> unsafe *c_wchar {
        return c::GetCommandLineW()
    }

    /// The module whose file name is `name`, or this program's own for null.
    /// The handle is not counted: it is never passed to FreeLibrary.
    pub inline fn GetModuleHandleW(name: unsafe *const c_wchar) unsafe -> HMODULE {
        return c::GetModuleHandleW(name)
    }

    pub inline fn SetFileAttributesW(name:       unsafe *const c_wchar,
                                     attributes: DWORD) unsafe -> BOOL {
        return c::SetFileAttributesW(name, attributes)
    }

    pub inline fn DeviceIoControl(device:     HANDLE,
                                  code:       DWORD,
                                  in_buf:     unsafe *void,
                                  in_size:    DWORD,
                                  out_buf:    unsafe *void,
                                  out_size:   DWORD,
                                  returned:   unsafe *DWORD,
                                  overlapped: unsafe *OVERLAPPED) unsafe -> BOOL {
        return c::DeviceIoControl(
            device,
            code,
            in_buf,
            in_size,
            out_buf,
            out_size,
            returned,
            overlapped,
        )
    }

    pub inline fn GetModuleFileNameW(hmodule:  HMODULE,
                                     filename: unsafe *c_wchar,
                                     size:     DWORD) unsafe -> DWORD {
        return c::GetModuleFileNameW(hmodule, filename, size)
    }

    pub inline fn GetEnvironmentStringsW() -> unsafe *c_wchar {
        return c::GetEnvironmentStringsW()
    }

    pub inline fn FreeEnvironmentStringsW(env: unsafe *c_wchar) unsafe -> BOOL {
        return c::FreeEnvironmentStringsW(env)
    }

    pub inline fn GetEnvironmentVariableW(name:   unsafe *const c_wchar,
                                          buffer: unsafe *c_wchar,
                                          size:   DWORD) unsafe -> DWORD {
        return c::GetEnvironmentVariableW(name, buffer, size)
    }

    pub inline fn SetEnvironmentVariableW(name:  unsafe *const c_wchar,
                                          value: unsafe *const c_wchar) unsafe -> BOOL {
        return c::SetEnvironmentVariableW(name, value)
    }

    pub inline fn InitializeProcThreadAttributeList(
        attribute_list:  unsafe *PROC_THREAD_ATTRIBUTE_LIST,
        attribute_count: DWORD,
        flags:           DWORD,
        size:            unsafe *SIZE_T,
    ) unsafe -> BOOL {
        return c::InitializeProcThreadAttributeList(
            attribute_list,
            attribute_count,
            flags,
            size,
        )
    }

    pub inline fn UpdateProcThreadAttribute(attribute_list: unsafe *PROC_THREAD_ATTRIBUTE_LIST,
                                            flags:          DWORD,
                                            attribute:      DWORD_PTR,
                                            value:          unsafe *void,
                                            size:           SIZE_T,
                                            previous_value: unsafe *void,
                                            return_size:    unsafe *SIZE_T) unsafe -> BOOL {
        return c::UpdateProcThreadAttribute(
            attribute_list,
            flags,
            attribute,
            value,
            size,
            previous_value,
            return_size,
        )
    }

    pub inline fn DeleteProcThreadAttributeList(attribute_list: unsafe *PROC_THREAD_ATTRIBUTE_LIST) unsafe {
        c::DeleteProcThreadAttributeList(attribute_list)
    }

    pub inline fn ExitProcess(exit_code: UINT) -> ! {
        c::ExitProcess(exit_code)
    }

    // --- threads -----------------------------------------------------------

    /// The thread runs `context.start(context.arg)` through a WINAPI
    /// trampoline in the shim and exits with its result (GetExitCodeThread).
    /// The caller owns `context`: it must stay valid until the thread has
    /// returned from start.
    pub inline fn CreateThread(thread_attributes: unsafe *SECURITY_ATTRIBUTES,
                               stack_size:        SIZE_T,
                               context:           unsafe *THREAD_START,
                               creation_flags:    DWORD,
                               thread_id:         unsafe *DWORD) unsafe -> HANDLE {
        return c::os::create_thread(
            thread_attributes,
            stack_size,
            context,
            creation_flags,
            thread_id,
        )
    }

    pub inline fn GetExitCodeThread(thread_handle: HANDLE,
                                    exit_code:     unsafe *DWORD) unsafe -> BOOL {
        return c::GetExitCodeThread(thread_handle, exit_code)
    }

    pub inline fn GetCurrentThreadId() -> DWORD {
        return c::GetCurrentThreadId()
    }

    pub inline fn SwitchToThread() -> BOOL {
        return c::SwitchToThread()
    }

    pub inline fn SetThreadDescription(thread_handle:      HANDLE,
                                       thread_description: unsafe *const c_wchar) unsafe -> HRESULT {
        return c::SetThreadDescription(thread_handle, thread_description)
    }

    pub inline fn GetActiveProcessorCount(group_number: WORD) -> DWORD {
        return c::GetActiveProcessorCount(group_number)
    }

    /// Whether the processor has the feature `feature` (a PF_ constant) and
    /// the OS lets a program use it.
    pub inline fn IsProcessorFeaturePresent(feature: DWORD) -> BOOL {
        return c::IsProcessorFeaturePresent(feature)
    }

    // --- dl ----------------------------------------------------------------

    pub inline fn LoadLibraryExW(lib_file_name: unsafe *const c_wchar,
                                 file:          HANDLE,
                                 flags:         DWORD) unsafe -> HMODULE {
        return c::LoadLibraryExW(lib_file_name, file, flags)
    }

    /// The export's address, or null. Call it through a shim function that
    /// knows its type: a raw address carries no calling convention.
    pub inline fn GetProcAddress(hmodule:   HMODULE,
                                 proc_name: unsafe *const c_char) unsafe -> unsafe *void {
        return c::os::get_proc_address(hmodule, proc_name)
    }

    pub inline fn FreeLibrary(lib_module: HMODULE) -> BOOL {
        return c::FreeLibrary(lib_module)
    }

    // --- tty ---------------------------------------------------------------

    pub inline fn GetConsoleMode(console_handle: HANDLE, mode: unsafe *DWORD) unsafe -> BOOL {
        return c::GetConsoleMode(console_handle, mode)
    }

    pub inline fn SetConsoleMode(console_handle: HANDLE, mode: DWORD) -> BOOL {
        return c::SetConsoleMode(console_handle, mode)
    }

    pub inline fn WriteConsoleW(console_output:           HANDLE,
                                buffer:                   unsafe *const void,
                                number_of_chars_to_write: DWORD,
                                number_of_chars_written:  unsafe *DWORD,
                                reserved:                 unsafe *void) unsafe -> BOOL {
        return c::WriteConsoleW(
            console_output,
            buffer,
            number_of_chars_to_write,
            number_of_chars_written,
            reserved,
        )
    }

    pub inline fn ReadConsoleW(console_input:           HANDLE,
                               buffer:                  unsafe *void,
                               number_of_chars_to_read: DWORD,
                               number_of_chars_read:    unsafe *DWORD,
                               input_control:           unsafe *CONSOLE_READCONSOLE_CONTROL) unsafe -> BOOL {
        return c::ReadConsoleW(
            console_input,
            buffer,
            number_of_chars_to_read,
            number_of_chars_read,
            input_control,
        )
    }

    pub inline fn GetConsoleScreenBufferInfo(
        console_output:             HANDLE,
        console_screen_buffer_info: unsafe *CONSOLE_SCREEN_BUFFER_INFO,
    ) unsafe -> BOOL {
        return c::GetConsoleScreenBufferInfo(
            console_output,
            console_screen_buffer_info,
        )
    }

    pub inline fn GetFileType(file: HANDLE) -> DWORD {
        return c::GetFileType(file)
    }

    // --- signals -----------------------------------------------------------

    /// One handler per process: the shim's WINAPI trampoline is registered
    /// once and calls the one handler it holds, so a second add replaces the
    /// handler and it still runs once per event. Remove with the handler the
    /// slot holds; any other fails with ERROR_INVALID_PARAMETER. A null
    /// handler is passed to the OS as is (add: ignore CTRL+C).
    pub inline fn SetConsoleCtrlHandler(handler_routine: PHANDLER_ROUTINE,
                                        add:             BOOL) unsafe -> BOOL {
        return c::os::set_console_ctrl_handler(handler_routine, add)
    }

    pub inline fn GenerateConsoleCtrlEvent(ctrl_event: DWORD, process_group_id: DWORD) -> BOOL {
        return c::GenerateConsoleCtrlEvent(ctrl_event, process_group_id)
    }

    /// One handler per process: while one registration is live, a second add
    /// returns null and registers nothing. The returned handle goes to
    /// RemoveVectoredExceptionHandler, after which an add may register again.
    pub inline fn AddVectoredExceptionHandler(first:   ULONG,
                                              handler: PVECTORED_EXCEPTION_HANDLER) unsafe -> unsafe *void {
        return c::os::add_vectored_exception_handler(first, handler)
    }

    /// Takes only the handle the live AddVectoredExceptionHandler returned;
    /// any other returns 0.
    pub inline fn RemoveVectoredExceptionHandler(handle: unsafe *void) unsafe -> ULONG {
        return c::os::remove_vectored_exception_handler(handle)
    }

    pub inline fn RaiseException(exception_code:      DWORD,
                                 exception_flags:     DWORD,
                                 number_of_arguments: DWORD,
                                 arguments:           unsafe *const ULONG_PTR) unsafe {
        c::RaiseException(
            exception_code,
            exception_flags,
            number_of_arguments,
            arguments,
        )
    }

    pub inline fn SetThreadStackGuarantee(stack_size_in_bytes: unsafe *ULONG) unsafe -> BOOL {
        return c::SetThreadStackGuarantee(stack_size_in_bytes)
    }

    // --- info --------------------------------------------------------------

    pub inline fn GetComputerNameExW(name_type: COMPUTER_NAME_FORMAT,
                                     buffer:    unsafe *c_wchar,
                                     size:      unsafe *DWORD) unsafe -> BOOL {
        return c::GetComputerNameExW(name_type, buffer, size)
    }

    pub inline fn RtlGetVersion(version_information: unsafe *RTL_OSVERSIONINFOW) unsafe -> NTSTATUS {
        return c::RtlGetVersion(version_information)
    }
}
