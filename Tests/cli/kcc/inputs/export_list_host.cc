#include "kcc_panic_export_list.hh"

int main() {
    kcc_panic_export_list::Point p{};
    p.x = 3;
    return kcc_panic_export_list::plain(p.x) - 4;
}
