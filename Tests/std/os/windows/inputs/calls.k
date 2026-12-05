// One call from each group of std::os::windows, with an assertion on what
// the OS returns and an error path where the group has a cheap one. The
// exit code names the first check that failed; the link tests build it for
// every Windows target, the run tests run it under Wine.
import std::ctypes::c_wchar
import std::io::println
import std::os::windows::crt
import std::os::windows::sys as w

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

fn on_exception(info: unsafe *w::EXCEPTION_POINTERS) -> i32 {
    if info[0].ExceptionRecord[0].ExceptionCode != RAISED_CODE {
        return w::EXCEPTION_CONTINUE_SEARCH
    }

    raised_count += 1
    return w::EXCEPTION_CONTINUE_EXECUTION
}

// Never called: no console event is raised here (Wine's runner has no
// console for GenerateConsoleCtrlEvent).
fn on_ctrl(ctrl_type: u32) -> i32 {
    return 0
}

fn main() -> i32 {
    // errors: CloseHandle of a null handle fails with ERROR_INVALID_HANDLE
    w::SetLastError(0)
    if w::CloseHandle(&null) != 0 {
        return 10
    }

    if w::GetLastError() != w::ERROR_INVALID_HANDLE {
        return 11
    }

    if w::RtlNtStatusToDosError(w::STATUS_ACCESS_VIOLATION) != w::ERROR_NOACCESS {
        return 12
    }

    // handles
    var out: w::HANDLE = w::GetStdHandle(w::STD_OUTPUT_HANDLE)
    if out == w::invalid_handle_value() {
        return 20
    }

    var hflags: w::DWORD = 0
    if w::GetHandleInformation(out, unsafe &hflags) == 0 {
        return 21
    }

    // memory
    var si: w::SYSTEM_INFO
    w::GetSystemInfo(unsafe &si)
    if si.dwPageSize == 0 {
        return 30
    }

    var mem: unsafe *void = w::VirtualAlloc(
        &null,
        4096,
        w::MEM_COMMIT | w::MEM_RESERVE,
        w::PAGE_READWRITE,
    )

    if mem == &null {
        return 31
    }

    var bytes: unsafe *u8 = unsafe (mem as unsafe *u8)
    bytes[0] = 42
    if w::VirtualFree(mem, 0, w::MEM_RELEASE) == 0 {
        return 32
    }

    // files: a missing path is INVALID_FILE_ATTRIBUTES and ERROR_FILE_NOT_FOUND
    var path: [c_wchar; 64]
    widen("kos-no-such-file.txt", unsafe &path[0])
    if w::GetFileAttributesW(unsafe &path[0]) != w::INVALID_FILE_ATTRIBUTES {
        return 40
    }

    if w::GetLastError() != w::ERROR_FILE_NOT_FOUND {
        return 41
    }

    // pipes
    var rd: w::HANDLE = &null
    var wr: w::HANDLE = &null
    if w::CreatePipe(unsafe &rd, unsafe &wr, &null, 0) == 0 {
        return 50
    }

    var msg          = "pipe"
    var n:  w::DWORD = 0
    if w::WriteFile(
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
    if w::ReadFile(rd, unsafe &buf[0], 8, unsafe &n, &null) == 0 || n != 4 || buf[0] != 'p' as u8 {
        return 52
    }

    w::CloseHandle(rd)
    w::CloseHandle(wr)

    // completion
    var port: w::HANDLE = w::CreateIoCompletionPort(
        w::invalid_handle_value(),
        &null,
        0,
        1,
    )

    if port == &null {
        return 60
    }

    if w::PostQueuedCompletionStatus(port, 5, 9, &null) == 0 {
        return 61
    }

    var entry:   w::OVERLAPPED_ENTRY
    var removed: w::ULONG            = 0
    if w::GetQueuedCompletionStatusEx(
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

    w::CloseHandle(port)

    // wait/wake: the value differs from the undesired one, so no wait
    var word:      u32 = 1
    var undesired: u32 = 0
    if w::WaitOnAddress(unsafe &word, unsafe &undesired, 4, 0) == 0 {
        return 70
    }

    w::WakeByAddressSingle(unsafe &word)

    // time
    var freq: w::LARGE_INTEGER
    if w::QueryPerformanceFrequency(unsafe &freq) == 0 || freq.QuadPart <= 0 {
        return 80
    }

    w::Sleep(0)

    // random
    var rnd: [u8; 16]
    if w::BCryptGenRandom(
        &null,
        unsafe &rnd[0],
        16,
        w::BCRYPT_USE_SYSTEM_PREFERRED_RNG,
    ) != w::STATUS_SUCCESS {
        return 90
    }

    // sockets: before WSAStartup every call is WSANOTINITIALISED
    var s = w::WSASocketW(
        w::AF_INET,
        w::SOCK_STREAM,
        w::IPPROTO_TCP,
        &null,
        0,
        w::WSA_FLAG_OVERLAPPED,
    )

    if s != w::INVALID_SOCKET {
        return 100
    }

    if w::WSAGetLastError() != w::WSANOTINITIALISED {
        return 101
    }

    var wsa: w::WSADATA
    if w::WSAStartup(w::makeword(2, 2), unsafe &wsa) != 0 {
        return 102
    }

    s = w::WSASocketW(
        w::AF_INET,
        w::SOCK_STREAM,
        w::IPPROTO_TCP,
        &null,
        0,
        w::WSA_FLAG_OVERLAPPED | w::WSA_FLAG_NO_HANDLE_INHERIT,
    )

    if s == w::INVALID_SOCKET {
        return 103
    }

    var nb: w::ULONG = 1
    if w::ioctlsocket(s, w::FIONBIO, unsafe &nb) != 0 {
        return 104
    }

    var guid                    = w::WSAID_CONNECTEX
    var connectex: unsafe *void = &null
    var got:       w::DWORD     = 0
    if w::WSAIoctl(
        s,
        w::SIO_GET_EXTENSION_FUNCTION_POINTER,
        unsafe &guid,
        sizeof w::GUID as w::DWORD,
        unsafe &connectex,
        sizeof unsafe *void as w::DWORD,
        unsafe &got,
        &null,
    ) != 0 {
        return 105
    }

    if connectex == &null {
        return 106
    }

    if w::closesocket(s) != 0 {
        return 107
    }

    w::WSACleanup()

    // process
    if w::GetCurrentProcessId() == 0 {
        return 110
    }

    var exe: [c_wchar; 260]
    if w::GetModuleFileNameW(&null, unsafe &exe[0], 260) == 0 {
        return 111
    }

    // threads: the exit code and the arg write come back through the
    // trampoline on every arch, i686 included
    var seen:  u32             = 0
    var start: w::THREAD_START
    start.start = thread_main
    start.arg   = unsafe &seen
    var tid: w::DWORD = 0
    var th: w::HANDLE = w::CreateThread(&null, 0, unsafe &start, 0, unsafe &tid)
    if th == &null {
        return 120
    }

    if w::WaitForSingleObject(th, w::INFINITE) != w::WAIT_OBJECT_0 {
        return 121
    }

    var thread_code: w::DWORD = 0
    if w::GetExitCodeThread(th, unsafe &thread_code) == 0 || thread_code != 0x7a11 {
        return 124
    }

    if seen != 0x5eed {
        return 125
    }

    w::CloseHandle(th)

    var code: w::DWORD = 0
    if w::GetExitCodeProcess(w::GetCurrentProcess(), unsafe &code) == 0 || code != w::STILL_ACTIVE {
        return 122
    }

    if w::GetActiveProcessorCount(w::ALL_PROCESSOR_GROUPS) == 0 {
        return 123
    }

    // dl
    var k32: [c_wchar; 16]
    widen("kernel32.dll", unsafe &k32[0])
    var lib: w::HMODULE = w::LoadLibraryExW(unsafe &k32[0], &null, 0)
    if lib == &null {
        return 130
    }

    if w::GetProcAddress(lib, "GetTickCount".c_str()) == &null {
        return 131
    }

    w::FreeLibrary(lib)

    // tty
    if w::GetFileType(out) == w::FILE_TYPE_UNKNOWN && w::GetLastError() != w::ERROR_SUCCESS {
        return 140
    }

    // signals: a zero size reads the current guarantee
    var guarantee: w::ULONG = 0
    if w::SetThreadStackGuarantee(unsafe &guarantee) == 0 {
        return 150
    }

    // signals: a vectored handler continues past a raised exception, once;
    // a second add while one is live registers nothing
    var veh: unsafe *void = w::AddVectoredExceptionHandler(1, on_exception)
    if veh == &null {
        return 151
    }

    if w::AddVectoredExceptionHandler(0, on_exception) != &null {
        return 152
    }

    w::RaiseException(RAISED_CODE, 0, 0, &null)
    if raised_count != 1 {
        return 153
    }

    if w::RemoveVectoredExceptionHandler(veh) == 0 {
        return 154
    }

    // signals: console handler add and remove; the trampoline is registered
    // once, so a second add is not a second registration
    if w::SetConsoleCtrlHandler(on_ctrl, 1) == 0 || w::SetConsoleCtrlHandler(on_ctrl, 1) == 0 {
        return 155
    }

    if w::SetConsoleCtrlHandler(on_ctrl, 0) == 0 {
        return 156
    }

    if w::SetConsoleCtrlHandler(on_ctrl, 0) != 0 {
        return 157
    }

    // info
    var vi: w::RTL_OSVERSIONINFOW
    vi.dwOSVersionInfoSize = sizeof w::RTL_OSVERSIONINFOW as w::ULONG
    if w::RtlGetVersion(unsafe &vi) != w::STATUS_SUCCESS || vi.dwMajorVersion < 6 {
        return 160
    }

    println("all groups ok")
    // crt: exit runs the CRT's atexit handlers, then ExitProcess
    crt::exit(0)
    return 1
}
