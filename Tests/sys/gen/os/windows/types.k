eval if defined!(_WIN32) {
    // an integer here, so the fixtures cast to it without a pointer
    pub type HANDLE = usize
    pub type DWORD = u32
    pub type BOOL = i32
    pub struct OVERLAPPED {
        pub var offset: u64
    }
}
