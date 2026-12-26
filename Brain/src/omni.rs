//! One worker owns one Metal stream and at most one reusable visual prefix.
mod decode;
mod weights;

use apxinf_core::Result;
use apxinf_mlx::{memory_stats, set_cache_limit, Stream};
use decode::Decoder;
use std::{cell::RefCell, ffi::CStr, os::unix::ffi::OsStrExt, path::Path};

thread_local! {
    static MODEL: RefCell<Option<Decoder>> = const { RefCell::new(None) };
}

fn run(f: impl FnOnce() -> Result<i32>) -> i32 {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(Ok(n)) => n,
        Ok(Err(e)) => {
            eprintln!("apxinf-metal: {e}");
            -1
        }
        Err(_) => -1,
    }
}

fn with_model(f: impl FnOnce(&mut Decoder) -> Result<i32>) -> i32 {
    run(|| {
        MODEL.with(|slot| match slot.borrow_mut().as_mut() {
            Some(model) => f(model),
            None => Ok(-1),
        })
    })
}

/// # Safety
/// The caller passes the path of the GGUF as a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn desk_load(file: *const std::ffi::c_char) -> i32 {
    if file.is_null() {
        return -1;
    }
    run(|| {
        let bytes = unsafe { CStr::from_ptr(file) }.to_bytes();
        let path = Path::new(std::ffi::OsStr::from_bytes(bytes));
        let stream = Stream::metal(0)?;
        set_cache_limit(128 * 1024 * 1024)?;
        let weights = weights::Weights::load(&stream, path)?;
        let count = weights.layers.len();
        let model = Decoder::new(stream, weights)?;
        MODEL.with(|slot| slot.replace(Some(model)));
        Ok(count as i32)
    })
}

/// # Safety
/// Input contains n token ids and output has space for n rows of 4096 floats.
#[no_mangle]
pub unsafe extern "C" fn desk_embed(ids: *const i32, n: usize, output: *mut f32) -> i32 {
    if ids.is_null() || output.is_null() || !(1..=4096).contains(&n) {
        return -1;
    }
    with_model(|model| {
        let ids = unsafe { std::slice::from_raw_parts(ids, n) };
        let rows = model.embed(ids)?;
        if rows.len() != n * 4096 {
            return Ok(-1);
        }
        unsafe { std::ptr::copy_nonoverlapping(rows.as_ptr(), output, rows.len()) };
        Ok(0)
    })
}

/// # Safety
/// The prompt buffer contains n contiguous text, image and audio embeddings.
/// reused receives the number of rows restored from the cached visual prefix.
#[no_mangle]
pub unsafe extern "C" fn desk_prefill(
    data: *const f32,
    n: usize,
    prefix: usize,
    reused: *mut usize,
) -> i32 {
    if data.is_null() || reused.is_null() || !(1..=4096).contains(&n) {
        return -1;
    }
    with_model(|model| {
        let rows = unsafe { std::slice::from_raw_parts(data, n * 4096) };
        let (id, hits) = model.prefill(rows, prefix)?;
        unsafe { *reused = hits };
        Ok(id as i32)
    })
}

#[no_mangle]
pub extern "C" fn desk_decode(id: u32) -> i32 {
    with_model(|model| Ok(model.next(id)? as i32))
}

#[no_mangle]
pub extern "C" fn desk_reset(keep_prefix: bool) -> i32 {
    with_model(|model| {
        model.reset(keep_prefix);
        Ok((memory_stats()?.peak_bytes >> 20) as i32)
    })
}
