// Corpus for sema/check/member_spec_overlap_files.k: the same arguments
// as both.k.
import lib::*

extend G<u8> {
    pub fn <> m<i32>(self) -> i32 { return 5 }
}
