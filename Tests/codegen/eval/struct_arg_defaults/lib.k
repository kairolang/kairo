pub struct Inner {
    pub var a: i32 = 2
    pub var b: [i32; 2] = [5, 6]
}
pub struct P {
    pub var x: i32 = 3
    pub var y: f32 = 0.5
    pub var on: bool = true
    pub var z: i32
    pub var inner: Inner = Inner { }
}
pub class <eval V: P> At {
    pub fn At(self) { }
    pub fn sum(const self) -> i32 {
        return V.x + (V.y * 4.0f32) as i32 + V.z + V.inner.a + V.inner.b[1] + (if V.on => 100 else => 0)
    }
}
