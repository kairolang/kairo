// Imported by param_assigned_generic_run.k.

@no_inline
pub fn <T> sink_far(t: T) { }

pub fn <T> assign_far(a: T, b: T, take: bool) {
    if take {
        sink_far<T>(a)
    }

    a = b
}
