ffi "c++" import "vector"

pub class Mention {
    pub var at: u32 = 0

    pub fn Mention(self) = default
}

/// Nothing in this file completes `cxx::std::vector<Mention>`: when the
/// file is walked the type of `entries` is not resolved yet.
pub class Log {
    pub var entries: unsafe *cxx::std::vector<Mention> = &null

    pub fn Log(self) = default
}
