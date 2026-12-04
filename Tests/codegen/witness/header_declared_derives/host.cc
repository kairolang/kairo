// A C++ host instantiating lib's template bounded on Container with
// conformers lib declares only as Sub, which derives Container: the
// Container specializations come from those declarations alone.
#include "lib.hh"
int main() {
    return ::lib::one(::lib::Flat{6})          // 6
         + ::lib::one(::lib::Wrap<int>{9});    // 1
}
