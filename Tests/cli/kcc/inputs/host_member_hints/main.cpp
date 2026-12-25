#include "values.k"

int main() {
    auto a = values::find(1);
    values::Account acct;
    a.has_value();
    *a;
    acct.owner.c_str();
    return 0;
}
