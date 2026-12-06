// One call from each group of os::windows, with an assertion on what
// the OS returns and an error path where the group has a cheap one. The
// exit code names the first check that failed; the link tests build it for
// every Windows target, the run tests run it under Wine.
import std::ctypes::c_wchar
import std::io::println
import os::*
import os::*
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

fn on_exception(info: unsafe *windows::EXCEPTION_POINTERS) -> i32 {
    if info[0].ExceptionRecord[0].ExceptionCode != RAISED_CODE {
        return windows::EXCEPTION_CONTINUE_SEARCH
    }

    raised_count += 1
    return windows::EXCEPTION_CONTINUE_EXECUTION
}

// Never called: no console event is raised here (Wine's runner has no
// console for GenerateConsoleCtrlEvent).
fn on_ctrl(ctrl_type: u32) -> i32 {
    return 0
}

fn main() -> i32 {
    // errors: CloseHandle of a null handle fails with ERROR_INVALID_HANDLE
    windows::SetLastError(0)
    if windows::CloseHandle(&null) != 0 {
        return 10
    }

    if windows::GetLastError() != windows::ERROR_INVALID_HANDLE {
        return 11
    }

    if windows::RtlNtStatusToDosError(windows::STATUS_ACCESS_VIOLATION) != windows::ERROR_NOACCESS {
        return 12
    }

    // handles
    var out: windows::HANDLE = windows::GetStdHandle(windows::STD_OUTPUT_HANDLE)
    if out == windows::invalid_handle_value() {
        return 20
    }

    var hflags: windows::DWORD = 0
    if windows::GetHandleInformation(out, unsafe &hflags) == 0 {
        return 21
    }

    // memory
    var si: windows::SYSTEM_INFO
    windows::GetSystemInfo(unsafe &si)
    if si.dwPageSize == 0 {
        return 30
    }

    var mem: unsafe *void = windows::VirtualAlloc(
        &null,
        4096,
        windows::MEM_COMMIT | windows::MEM_RESERVE,
        windows::PAGE_READWRITE,
    )

    if mem == &null {
        return 31
    }

    var bytes: unsafe *u8 = unsafe (mem as unsafe *u8)
    bytes[0] = 42
    if windows::VirtualFree(mem, 0, windows::MEM_RELEASE) == 0 {
        return 32
    }

    // files: a missing path is INVALID_FILE_ATTRIBUTES and ERROR_FILE_NOT_FOUND
    var path: [c_wchar; 64]
    widen("kos-no-such-file.txt", unsafe &path[0])
    if windows::GetFileAttributesW(unsafe &path[0]) != windows::INVALID_FILE_ATTRIBUTES {
        return 40
    }

    if windows::GetLastError() != windows::ERROR_FILE_NOT_FOUND {
        return 41
    }

    // pipes
    var rd: windows::HANDLE = &null
    var wr: windows::HANDLE = &null
    if windows::CreatePipe(unsafe &rd, unsafe &wr, &null, 0) == 0 {
        return 50
    }

    var msg          = "pipe"
    var n:  windows::DWORD = 0
    if windows::WriteFile(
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
    if windows::ReadFile(rd, unsafe &buf[0], 8, unsafe &n, &null) == 0 || n != 4 || buf[0] != 'p' as u8 {
        return 52
    }

    windows::CloseHandle(rd)
    windows::CloseHandle(wr)

    // completion
    var port: windows::HANDLE = windows::CreateIoCompletionPort(
        windows::invalid_handle_value(),
        &null,
        0,
        1,
    )

    if port == &null {
        return 60
    }

    if windows::PostQueuedCompletionStatus(port, 5, 9, &null) == 0 {
        return 61
    }

    var entry:   windows::OVERLAPPED_ENTRY
    var removed: windows::ULONG            = 0
    if windows::GetQueuedCompletionStatusEx(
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

    windows::CloseHandle(port)

    // wait/wake: the value differs from the undesired one, so no wait
    var word:      u32 = 1
    var undesired: u32 = 0
    if windows::WaitOnAddress(unsafe &word, unsafe &undesired, 4, 0) == 0 {
        return 70
    }

    windows::WakeByAddressSingle(unsafe &word)

    // time
    var freq: windows::LARGE_INTEGER
    if windows::QueryPerformanceFrequency(unsafe &freq) == 0 || freq.QuadPart <= 0 {
        return 80
    }

    windows::Sleep(0)

    // random
    var rnd: [u8; 16]
    if windows::BCryptGenRandom(
        &null,
        unsafe &rnd[0],
        16,
        windows::BCRYPT_USE_SYSTEM_PREFERRED_RNG,
    ) != windows::STATUS_SUCCESS {
        return 90
    }

    // sockets: before WSAStartup every call is WSANOTINITIALISED
    var s = windows::WSASocketW(
        windows::AF_INET,
        windows::SOCK_STREAM,
        windows::IPPROTO_TCP,
        &null,
        0,
        windows::WSA_FLAG_OVERLAPPED,
    )

    if s != windows::INVALID_SOCKET {
        return 100
    }

    if windows::WSAGetLastError() != windows::WSANOTINITIALISED {
        return 101
    }

    var wsa: windows::WSADATA
    if windows::WSAStartup(windows::makeword(2, 2), unsafe &wsa) != 0 {
        return 102
    }

    s = windows::WSASocketW(
        windows::AF_INET,
        windows::SOCK_STREAM,
        windows::IPPROTO_TCP,
        &null,
        0,
        windows::WSA_FLAG_OVERLAPPED | windows::WSA_FLAG_NO_HANDLE_INHERIT,
    )

    if s == windows::INVALID_SOCKET {
        return 103
    }

    var nb: windows::ULONG = 1
    if windows::ioctlsocket(s, windows::FIONBIO, unsafe &nb) != 0 {
        return 104
    }

    var guid                    = windows::WSAID_CONNECTEX
    var connectex: unsafe *void = &null
    var got:       windows::DWORD     = 0
    if windows::WSAIoctl(
        s,
        windows::SIO_GET_EXTENSION_FUNCTION_POINTER,
        unsafe &guid,
        sizeof windows::GUID as windows::DWORD,
        unsafe &connectex,
        sizeof unsafe *void as windows::DWORD,
        unsafe &got,
        &null,
    ) != 0 {
        return 105
    }

    if connectex == &null {
        return 106
    }

    if windows::closesocket(s) != 0 {
        return 107
    }

    windows::WSACleanup()

    // process
    if windows::GetCurrentProcessId() == 0 {
        return 110
    }

    var exe: [c_wchar; 260]
    if windows::GetModuleFileNameW(&null, unsafe &exe[0], 260) == 0 {
        return 111
    }

    // threads: the exit code and the arg write come back through the
    // trampoline on every arch, i686 included
    var seen:  u32             = 0
    var start: windows::THREAD_START
    start.start = thread_main
    start.arg   = unsafe &seen
    var tid: windows::DWORD = 0
    var th: windows::HANDLE = windows::CreateThread(&null, 0, unsafe &start, 0, unsafe &tid)
    if th == &null {
        return 120
    }

    if windows::WaitForSingleObject(th, windows::INFINITE) != windows::WAIT_OBJECT_0 {
        return 121
    }

    var thread_code: windows::DWORD = 0
    if windows::GetExitCodeThread(th, unsafe &thread_code) == 0 || thread_code != 0x7a11 {
        return 124
    }

    if seen != 0x5eed {
        return 125
    }

    windows::CloseHandle(th)

    var code: windows::DWORD = 0
    if windows::GetExitCodeProcess(windows::GetCurrentProcess(), unsafe &code) == 0 || code != windows::STILL_ACTIVE {
        return 122
    }

    if windows::GetActiveProcessorCount(windows::ALL_PROCESSOR_GROUPS) == 0 {
        return 123
    }

    // dl
    var k32: [c_wchar; 16]
    widen("kernel32.dll", unsafe &k32[0])
    var lib: windows::HMODULE = windows::LoadLibraryExW(unsafe &k32[0], &null, 0)
    if lib == &null {
        return 130
    }

    if windows::GetProcAddress(lib, "GetTickCount".c_str()) == &null {
        return 131
    }

    windows::FreeLibrary(lib)

    // tty
    if windows::GetFileType(out) == windows::FILE_TYPE_UNKNOWN && windows::GetLastError() != windows::ERROR_SUCCESS {
        return 140
    }

    // signals: a zero size reads the current guarantee
    var guarantee: windows::ULONG = 0
    if windows::SetThreadStackGuarantee(unsafe &guarantee) == 0 {
        return 150
    }

    // signals: a vectored handler continues past a raised exception, once;
    // a second add while one is live registers nothing
    var veh: unsafe *void = windows::AddVectoredExceptionHandler(1, on_exception)
    if veh == &null {
        return 151
    }

    if windows::AddVectoredExceptionHandler(0, on_exception) != &null {
        return 152
    }

    windows::RaiseException(RAISED_CODE, 0, 0, &null)
    if raised_count != 1 {
        return 153
    }

    if windows::RemoveVectoredExceptionHandler(veh) == 0 {
        return 154
    }

    // signals: console handler add and remove; the trampoline is registered
    // once, so a second add is not a second registration
    if windows::SetConsoleCtrlHandler(on_ctrl, 1) == 0 || windows::SetConsoleCtrlHandler(on_ctrl, 1) == 0 {
        return 155
    }

    if windows::SetConsoleCtrlHandler(on_ctrl, 0) == 0 {
        return 156
    }

    if windows::SetConsoleCtrlHandler(on_ctrl, 0) != 0 {
        return 157
    }

    // info
    var vi: windows::RTL_OSVERSIONINFOW
    vi.dwOSVersionInfoSize = sizeof windows::RTL_OSVERSIONINFOW as windows::ULONG
    if windows::RtlGetVersion(unsafe &vi) != windows::STATUS_SUCCESS || vi.dwMajorVersion < 6 {
        return 160
    }

    println("all groups ok")
    // crt: exit runs the CRT's atexit handlers, then ExitProcess
    windows_crt::exit(0)
    return 1
}
