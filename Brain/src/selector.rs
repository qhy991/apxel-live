//! Native action-token decoding for the Studio worker.
use apxinf_mlx::{greedy_token_arrays, Array, Stream};

thread_local! {
    static STREAM: Option<Stream> = Stream::metal(0).ok();
}

/// # Safety
/// The forward pass owns a contiguous vocabulary row of `count` f32s until return.
#[no_mangle]
pub unsafe extern "C" fn desk_next_token(logits: *const f32, count: i32) -> i32 {
    if logits.is_null() || count <= 0 {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let row = unsafe { std::slice::from_raw_parts(logits, count as usize) };
        STREAM.with(|stream| {
            let input = Array::from_f32(stream.as_ref()?, &[1, row.len()], row).ok()?;
            let (_, token) = greedy_token_arrays(&input).ok()?;
            let id = token.to_u32_scalar().ok()?;
            (id < count as u32).then_some(id as i32)
        })
    })
    .ok()
    .flatten()
    .unwrap_or(-1)
}
