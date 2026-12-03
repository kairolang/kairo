#pragma once

// A copy constructor nothing outside the class may call.
struct PrivCopy {
    PrivCopy() = default;

private:
    PrivCopy(const PrivCopy&) = default;
};
