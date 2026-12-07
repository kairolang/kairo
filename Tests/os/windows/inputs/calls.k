// One call from each group of os::windows, with an assertion on what
// the OS returns and an error path where the group has a cheap one. The
// exit code names the first check that failed; the link tests build it for
// every Windows target, the run tests run it under Wine.
eval if defined!(_WIN32) {
    import os::windows::bcrypt as windows_bcrypt
    import os::windows::minwinbase as windows_minwinbase
    import os::windows::misc as windows_misc
    import os::windows::shim as windows_shim
    import os::windows::sys as windows_sys
    import os::windows::types as windows_types
    import os::windows::winbase as windows_winbase
    import os::windows::winerror_error as windows_winerror_error
    import os::windows::winerror_misc as windows_winerror_misc
    import os::windows::winnt_misc as windows_winnt_misc
    import os::windows::winsock2 as windows_winsock2
}
eval if defined!(_WIN32) {
    import os::windows_crt::crt as windows_crt_crt
}
import std::ctypes::c_wchar
import std::io::println
// An ASCII string as a NUL-terminated UTF-16 buffer.
fn widen(const s: string, out: unsafe *c_wchar) unsafe {
    var i: usize = 0
    while i < s.size() {
        out[i] = s.data()[i] as c_wchar
        i += 1
    }

    out[i] = 0
}

// Runs on the new thread, called from the shim's WINAPI trampoline.
fn thread_main(arg: unsafe *void) -> u32 {
    var seen: unsafe *u32 = unsafe (arg as unsafe *u32)
    seen[0] = 0x5eed
    return 0x7a11
}

// Bit 29 set marks a customer code (NTSTATUS layout): the OS never raises it.
eval RAISED_CODE: u32 = 0xe0001234

static raised_count: u32 = 0

fn on_exception(info: unsafe *windows_types::EXCEPTION_POINTERS) -> i32 {
    if info[0].ExceptionRecord[0].ExceptionCode != RAISED_CODE {
        return windows_misc::EXCEPTION_CONTINUE_SEARCH
    }

    raised_count += 1
    return windows_misc::EXCEPTION_CONTINUE_EXECUTION
}

// Never called: no console event is raised here (Wine's runner has no
// console for GenerateConsoleCtrlEvent).
fn on_ctrl(ctrl_type: u32) -> i32 {
    return 0
}

fn main() -> i32 {
    // errors: CloseHandle of a null handle fails with ERROR_INVALID_HANDLE
    windows_sys::SetLastError(0)
    if windows_sys::CloseHandle(&null) != 0 {
        return 10
    }

    if windows_sys::GetLastError() != windows_winerror_error::ERROR_INVALID_HANDLE {
        return 11
    }

    if windows_sys::RtlNtStatusToDosError(windows_winnt_misc::STATUS_ACCESS_VIOLATION) != windows_winerror_error::ERROR_NOACCESS {
        return 12
    }

    // handles
    var out: windows_types::HANDLE = windows_sys::GetStdHandle(windows_winbase::STD_OUTPUT_HANDLE)
    if out == windows_sys::invalid_handle_value() {
        return 20
    }

    var hflags: windows_types::DWORD = 0
    if unsafe windows_sys::GetHandleInformation(out, unsafe &hflags) == 0 {
        return 21
    }

    // memory
    var si: windows_types::SYSTEM_INFO
    unsafe windows_sys::GetSystemInfo(unsafe &si)
    if si.dwPageSize == 0 {
        return 30
    }

    var mem: unsafe *void = unsafe windows_sys::VirtualAlloc(
        &null,
        4096,
        windows_winnt_misc::MEM_COMMIT | windows_winnt_misc::MEM_RESERVE,
        windows_winnt_misc::PAGE_READWRITE,
    )

    if mem == &null {
        return 31
    }

    var bytes: unsafe *u8 = unsafe (mem as unsafe *u8)
    bytes[0] = 42
    if unsafe windows_sys::VirtualFree(mem, 0, windows_winnt_misc::MEM_RELEASE) == 0 {
        return 32
    }

    // files: a missing path is INVALID_FILE_ATTRIBUTES and ERROR_FILE_NOT_FOUND
    var path: [c_wchar; 64]
    unsafe widen("os-no-such-file.txt", unsafe &path[0])
    if unsafe windows_sys::GetFileAttributesW(unsafe &path[0]) != windows_misc::INVALID_FILE_ATTRIBUTES {
        return 40
    }

    if windows_sys::GetLastError() != windows_winerror_error::ERROR_FILE_NOT_FOUND {
        return 41
    }

    // pipes
    var rd: windows_types::HANDLE = &null
    var wr: windows_types::HANDLE = &null
    if unsafe windows_sys::CreatePipe(unsafe &rd, unsafe &wr, &null, 0) == 0 {
        return 50
    }

    var msg                = "pipe"
    var n:  windows_types::DWORD = 0
    if unsafe windows_sys::WriteFile(
        wr,
        unsafe (msg.data() as unsafe *const u8),
        4,
        unsafe &n,
        &null,
    ) == 0
        || n != 4 {
        return 51
    }

    var buf: [u8; 8]
    if unsafe windows_sys::ReadFile(rd, unsafe &buf[0], 8, unsafe &n, &null) == 0
        || n != 4
        || buf[0] != 'p' as u8 {
        return 52
    }

    windows_sys::CloseHandle(rd)
    windows_sys::CloseHandle(wr)

    // completion
    var port: windows_types::HANDLE = windows_sys::CreateIoCompletionPort(
        windows_sys::invalid_handle_value(),
        &null,
        0,
        1,
    )

    if port == &null {
        return 60
    }

    if unsafe windows_sys::PostQueuedCompletionStatus(port, 5, 9, &null) == 0 {
        return 61
    }

    var entry:   windows_types::OVERLAPPED_ENTRY
    var removed: windows_types::ULONG            = 0
    if unsafe windows_sys::GetQueuedCompletionStatusEx(
        port,
        unsafe &entry,
        1,
        unsafe &removed,
        0,
        0,
    ) == 0 {
        return 62
    }

    if removed != 1 || entry.dwNumberOfBytesTransferred != 5 || entry.lpCompletionKey != 9 {
        return 63
    }

    windows_sys::CloseHandle(port)

    // wait/wake: the value differs from the undesired one, so no wait
    var word:      u32 = 1
    var undesired: u32 = 0
    if unsafe windows_sys::WaitOnAddress(unsafe &word, unsafe &undesired, 4, 0) == 0 {
        return 70
    }

    unsafe windows_sys::WakeByAddressSingle(unsafe &word)

    // time
    var freq: windows_types::LARGE_INTEGER
    if unsafe windows_sys::QueryPerformanceFrequency(unsafe &freq) == 0 || freq.QuadPart <= 0 {
        return 80
    }

    windows_sys::Sleep(0)

    // random
    var rnd: [u8; 16]
    if unsafe windows_sys::BCryptGenRandom(
        &null,
        unsafe &rnd[0],
        16,
        windows_bcrypt::BCRYPT_USE_SYSTEM_PREFERRED_RNG,
    ) != windows_shim::STATUS_SUCCESS {
        return 90
    }

    // sockets: before WSAStartup every call is WSANOTINITIALISED
    var s = unsafe windows_sys::WSASocketW(
        windows_winsock2::AF_INET,
        windows_winsock2::SOCK_STREAM,
        windows_winsock2::IPPROTO_TCP,
        &null,
        0,
        windows_winsock2::WSA_FLAG_OVERLAPPED,
    )

    if s != windows_misc::INVALID_SOCKET {
        return 100
    }

    if windows_sys::WSAGetLastError() != windows_winerror_misc::WSANOTINITIALISED {
        return 101
    }

    var wsa: windows_types::WSADATA
    if unsafe windows_sys::WSAStartup(windows_sys::makeword(2, 2), unsafe &wsa) != 0 {
        return 102
    }

    s = unsafe windows_sys::WSASocketW(
        windows_winsock2::AF_INET,
        windows_winsock2::SOCK_STREAM,
        windows_winsock2::IPPROTO_TCP,
        &null,
        0,
        windows_winsock2::WSA_FLAG_OVERLAPPED | windows_winsock2::WSA_FLAG_NO_HANDLE_INHERIT,
    )

    if s == windows_misc::INVALID_SOCKET {
        return 103
    }

    var nb: windows_types::ULONG = 1
    if unsafe windows_sys::ioctlsocket(s, windows_winsock2::FIONBIO, unsafe &nb) != 0 {
        return 104
    }

    var guid                      = windows_shim::WSAID_CONNECTEX
    var connectex: unsafe *void   = &null
    var got:       windows_types::DWORD = 0
    if unsafe windows_sys::WSAIoctl(
        s,
        windows_winsock2::SIO_GET_EXTENSION_FUNCTION_POINTER,
        unsafe &guid,
        sizeof windows_types::GUID as windows_types::DWORD,
        unsafe &connectex,
        sizeof unsafe *void as windows_types::DWORD,
        unsafe &got,
        &null,
    ) != 0 {
        return 105
    }

    if connectex == &null {
        return 106
    }

    if windows_sys::closesocket(s) != 0 {
        return 107
    }

    windows_sys::WSACleanup()

    // process
    if windows_sys::GetCurrentProcessId() == 0 {
        return 110
    }

    var exe: [c_wchar; 260]
    if unsafe windows_sys::GetModuleFileNameW(&null, unsafe &exe[0], 260) == 0 {
        return 111
    }

    // threads: the exit code and the arg write come back through the
    // trampoline on every arch, i686 included
    var seen:  u32                   = 0
    var start: windows_types::THREAD_START
    start.start = thread_main
    start.arg   = unsafe &seen
    var tid: windows_types::DWORD = 0
    var th: windows_types::HANDLE = unsafe windows_sys::CreateThread(
        &null,
        0,
        unsafe &start,
        0,
        unsafe &tid,
    )

    if th == &null {
        return 120
    }

    if windows_sys::WaitForSingleObject(th, windows_winbase::INFINITE) != windows_winbase::WAIT_OBJECT_0 {
        return 121
    }

    var thread_code: windows_types::DWORD = 0
    if unsafe windows_sys::GetExitCodeThread(th, unsafe &thread_code) == 0 || thread_code != 0x7a11 {
        return 124
    }

    if seen != 0x5eed {
        return 125
    }

    windows_sys::CloseHandle(th)

    var code: windows_types::DWORD = 0
    if unsafe windows_sys::GetExitCodeProcess(windows_sys::GetCurrentProcess(), unsafe &code) == 0
        || code != windows_minwinbase::STILL_ACTIVE {
        return 122
    }

    if windows_sys::GetActiveProcessorCount(windows_winnt_misc::ALL_PROCESSOR_GROUPS) == 0 {
        return 123
    }

    // dl
    var k32: [c_wchar; 16]
    unsafe widen("kernel32.dll", unsafe &k32[0])
    var lib: windows_types::HMODULE = unsafe windows_sys::LoadLibraryExW(
        unsafe &k32[0],
        &null,
        0,
    )

    if lib == &null {
        return 130
    }

    if unsafe windows_sys::GetProcAddress(lib, "GetTickCount".c_str()) == &null {
        return 131
    }

    windows_sys::FreeLibrary(lib)

    // tty
    if windows_sys::GetFileType(out) == windows_winbase::FILE_TYPE_UNKNOWN
        && windows_sys::GetLastError() != windows_winerror_error::ERROR_SUCCESS {
        return 140
    }

    // signals: a zero size reads the current guarantee
    var guarantee: windows_types::ULONG = 0
    if unsafe windows_sys::SetThreadStackGuarantee(unsafe &guarantee) == 0 {
        return 150
    }

    // signals: a vectored handler continues past a raised exception, once;
    // a second add while one is live registers nothing
    var veh: unsafe *void = unsafe windows_sys::AddVectoredExceptionHandler(
        1,
        on_exception,
    )

    if veh == &null {
        return 151
    }

    if unsafe windows_sys::AddVectoredExceptionHandler(0, on_exception) != &null {
        return 152
    }

    unsafe windows_sys::RaiseException(RAISED_CODE, 0, 0, &null)
    if raised_count != 1 {
        return 153
    }

    if unsafe windows_sys::RemoveVectoredExceptionHandler(veh) == 0 {
        return 154
    }

    // signals: console handler add and remove; the trampoline is registered
    // once, so a second add is not a second registration
    if unsafe windows_sys::SetConsoleCtrlHandler(on_ctrl, 1) == 0
        || unsafe windows_sys::SetConsoleCtrlHandler(on_ctrl, 1) == 0 {
        return 155
    }

    if unsafe windows_sys::SetConsoleCtrlHandler(on_ctrl, 0) == 0 {
        return 156
    }

    if unsafe windows_sys::SetConsoleCtrlHandler(on_ctrl, 0) != 0 {
        return 157
    }

    // info
    var vi: windows_types::RTL_OSVERSIONINFOW
    vi.dwOSVersionInfoSize = sizeof windows_types::RTL_OSVERSIONINFOW as windows_types::ULONG
    if unsafe windows_sys::RtlGetVersion(unsafe &vi) != windows_shim::STATUS_SUCCESS || vi.dwMajorVersion < 6 {
        return 160
    }

    println("all groups ok")
    // crt: exit runs the CRT's atexit handlers, then ExitProcess
    windows_crt_crt::exit(0)
    return 1
}
