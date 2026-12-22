// Corpus for sema/check/member_spec_overlap_files.k: both.k with an
// error that stops the file before its specialization is paired.
import lib::*

fn broken() -> NoSuchType { return 0 }

extend G<u8> {
    pub fn <> m<i32>(self) -> i32 { return 4 }
}
