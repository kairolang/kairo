eval if defined!(__linux__) {
    pub eval AT_STATX_SYNC_AS_STAT: i32 = 0
    pub eval STATX_BASIC_STATS: u32 = 0x7ff
    pub eval STATX_BTIME: u32 = 0x800
}
