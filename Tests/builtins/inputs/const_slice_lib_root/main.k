import ROOT::probe

fn main() -> i32 {
    if probe::total() != 2323 {
        return 1
    }

    return 0
}
