// use.cc: the same calls against the header --emit-headers writes.
#include "pairext.hh"

int use() {
    pairext::Pair<long> p(1, 2);
    return (int)pairext::__kairo_ext_Pair::first(&p) + pairext::__kairo_ext_Pair::is_empty(&p);
}
