#pragma once

// A copy constructor nothing outside the class may call. Declaring it
// suppresses the implicit move, so a move falls back to it as well.
struct PrivCopy {
    PrivCopy() = default;
    int v = 0;

private:
    PrivCopy(const PrivCopy&) = default;
};

// A copy constructor only a derived class may call.
struct ProtCopy {
    ProtCopy() = default;
    int v = 0;

protected:
    ProtCopy(const ProtCopy&) = default;
};
