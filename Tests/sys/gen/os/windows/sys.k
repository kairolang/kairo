eval if defined!(_WIN32) {
    import self::types::*

    pub fn GetLastError() -> DWORD
    pub fn SetLastError(code: DWORD)
    pub fn ReadFile(file: HANDLE, buf: unsafe *void, len: DWORD, done: unsafe *DWORD, overlapped: unsafe *OVERLAPPED) unsafe -> BOOL
    pub fn CloseHandle(h: HANDLE) -> BOOL
    pub fn GetConsoleMode(h: HANDLE, mode: unsafe *DWORD) unsafe -> BOOL
    pub fn GetEnvironmentVariableW(name: unsafe *const u16, buf: unsafe *u16, size: DWORD) unsafe -> DWORD
}
