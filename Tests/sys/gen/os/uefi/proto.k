eval if defined!(__UEFI__) {
    pub struct EfiFile {
        pub var revision: u64
    }
    pub struct EfiGuid {
        pub var data: u64
    }
    pub eval EFI_BUFFER_TOO_SMALL: usize = 5
    pub eval EFI_NOT_FOUND: usize = 14

    pub fn Read(file: unsafe *EfiFile, size: unsafe *usize, buf: unsafe *void) unsafe -> usize
    pub fn Close(file: unsafe *EfiFile) unsafe -> usize
    pub fn GetVariable(name: unsafe *const u16, guid: unsafe *const EfiGuid, attrs: unsafe *u32, size: unsafe *usize, data: unsafe *void) unsafe -> usize
}
