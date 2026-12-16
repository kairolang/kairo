// use.cc: the same calls against the header --emit-headers writes.
#include "boxext.hh"

int use() {
    int n = 9;
    return boxext::__kairo_ext_Box__of_signed_sint::make(3)
        + boxext::__kairo_ext_Box__of_signed_sshort::make(3)
        + (int)boxext::__kairo_ext_Box::id<long>(5)
        + boxext::__kairo_ext_Box__of__u_ukairo_uft0_p::load<int>(&n);
}
