// Corpus for sema/check/member_spec_overlap_files.k: fixes both, which
// resolves the overlap of args.k and inst.k.
import lib::*

extend G<u8> {
    pub fn <> m<i32>(self) -> i32 { return 4 }
}
