// zst/partial_spec_header/host.cc -- C++ against store.k's header: the
// primary and the partial each instantiated with the zero-sized Marker
// take no byte for that field, as Kairo laid them out.
#include "store.hh"
static_assert(sizeof(store::Store<store::Marker, signed char>) == 4);
static_assert(sizeof(store::Store<int, store::Marker>) == 8);
static_assert(sizeof(store::Store<int, long>) == 16);
int probe(const store::Store<int, store::Marker>& s) { return s.tag(); }
