#include "dash_l_shared.hh"
#include <cstdlib>

int main(int argc, char **argv) {
    if (argc == 1)
        return dash_l_shared::shared_at(5);
    return dash_l_shared::at<int>(0, std::strtoul(argv[1], nullptr, 10));
}
