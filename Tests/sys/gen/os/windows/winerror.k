eval if defined!(_WIN32) {
    pub eval ERROR_FILE_NOT_FOUND: u32 = 2
    pub eval ERROR_ACCESS_DENIED: u32 = 5
    pub eval ERROR_BROKEN_PIPE: u32 = 109
    pub eval ERROR_ENVVAR_NOT_FOUND: u32 = 203
    pub eval GENERIC_READ: u32 = 0x80000000
    pub eval GENERIC_WRITE: u32 = 0x40000000
    pub eval CREATE_NEW: u32 = 1
    pub eval CREATE_ALWAYS: u32 = 2
    pub eval OPEN_EXISTING: u32 = 3
    pub eval OPEN_ALWAYS: u32 = 4
}
