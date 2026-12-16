// box_main.cpp: a C++ host calling the statics of boxext.k's extend blocks,
// each through the companion struct of the block's target: an instance's is
// named by its arguments, a partial target's by its arguments with the
// block's own parameters numbered, and the generic block's is the record's.
#include "boxext.k"
#include <cstdio>

int main() {
    int a = boxext::__kairo_ext_Box__of_signed_sint::make(3);
    int b = boxext::__kairo_ext_Box__of_signed_sshort::make(3);
    long c = boxext::__kairo_ext_Box::id<long>(5);
    int n = 9;
    int d = boxext::__kairo_ext_Box__of__u_ukairo_uft0_p::load<int>(&n);
    std::printf("%d %d %ld %d %d\n", a, b, c, d, boxext::kairo_side());
    return 0;
}
