// foo_reexport.k  middle module for RE-EXPORT (case 7).
//   `pub import bar::*` is surface: an importer of this module SHOULD see
//   bar's names (id, Box, ...) attributed to this module's edge.
//
//   The re-export fold gives an importer of this module bar's names, taken
//   from the source's overlay entries whose originating import edge is
//   pub/prot. See RESOLUTION.md #2 "explicit re-export".

pub import bar::*

pub fn helper() -> i32 {
    return 1
}
