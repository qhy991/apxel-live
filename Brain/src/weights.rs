//! MiniCPM-o 4.5 Q4_K_M. Keep GGUF's per-group quantization on the Metal stream.
use apxinf_core::{Error, Result};
use apxinf_mlx::{Array, MetalKernel, MlxDType, Stream, TemplateArg};
use std::{
    collections::HashMap,
    fs::File,
    io::{BufReader, Read, Seek},
    path::Path,
    rc::Rc,
};

const WIDTH: usize = 4096;
const FF: usize = 12288;
pub const VOCAB: usize = 151748;
const LAYERS: usize = 36;
const HEAD_TILE: usize = 16384;

pub struct Weights {
    pub norm: Array,
    storage: Storage,
}

enum Storage {
    Resident {
        embed: Linear,
        layers: Vec<Layer>,
        head: Linear,
    },
    Streamed {
        loader: Box<Loader>,
        embed: Region,
        head: Region,
        logged_layers: bool,
        logged_head: bool,
    },
}

pub struct Layer {
    pub input_norm: Array,
    pub q: Linear,
    pub k: Linear,
    pub v: Linear,
    pub q_norm: Array,
    pub k_norm: Array,
    pub o: Linear,
    pub post_norm: Array,
    pub gate: Linear,
    pub up: Linear,
    pub down: Linear,
}

// GGUF stores pairs of 32-element groups in the low and high nibbles of the
// same bytes. MLX expects consecutive groups and one affine pair per group.
const PACK_Q4: &str = r#"
    const uint i = thread_position_in_grid.x;
    const uint base = (i / 32) * 144;
    const uint g = (i / 4) % 8;
    const uint offset = base + 16 + (g / 2) * 32 + (i % 4) * 8;
    uint word = 0;
    for (uint j = 0; j < 8; ++j)
        word |= ((uint(raw[offset + j]) >> ((g & 1) * 4)) & 15) << (4 * j);
    packed[i] = word;
    if (i % 4 == 0) {
        const float d = float(as_type<half>(ushort(raw[base] | (raw[base+1] << 8))));
        const float m = float(as_type<half>(ushort(raw[base+2] | (raw[base+3] << 8))));
        const uint a = raw[base + 4 + (g % 4)];
        const uint b = raw[base + 8 + (g % 4)];
        const uint c = raw[base + 12 + (g % 4)];
        const uint scale = g < 4 ? (a & 63) : ((a >> 6) << 4) | (c & 15);
        const uint bias  = g < 4 ? (b & 63) : ((b >> 6) << 4) | (c >> 4);
        scales[i / 4] = half(d * float(scale));
        biases[i / 4] = half(-m * float(bias));
    }
"#;

// Q6_K has signed scales every 16 elements. Requantizing to MLX group 32
// loses information. For a single token each SIMD group reduces a whole row.
// For prefill each SIMD group unpacks one block for the following dense GEMM.
const PROJECT_Q6: &str = r#"
    const uint i = thread_position_in_grid.x;
    const uint lane = i % 32;
    const uint blocks = K / 256;
    const uint row = GEMV ? i / 32 : (i / 32) / blocks;
    const uint first = GEMV ? 0 : (i / 32) % blocks;
    float sum = 0;
    for (uint b = first; b < (GEMV ? blocks : first + 1); ++b) {
        const uint base = (row * blocks + b) * 210;
        const float d = float(as_type<half>(ushort(raw[base+208] | (raw[base+209] << 8))));
        for (uint j = 0; j < 8; ++j) {
            const uint lo = raw[base + (j / 4) * 64 + (j % 2) * 32 + lane];
            const uint hi = raw[base + 128 + (j / 4) * 32 + lane];
            const int q = int(((lo >> ((j & 2) * 2)) & 15) | (((hi >> ((j % 4) * 2)) & 3) << 4)) - 32;
            const int scale = int(as_type<char>(raw[base + 192 + 2 * j + lane / 16]));
            const uint col = b * 256 + j * 32 + lane;
            const float w = d * float(scale * q);
            if (GEMV) sum += w * float(x[col]);
            else out[row * K + col] = half(w);
        }
    }
    if (GEMV) {
        sum = simd_sum(sum);
        if (lane == 0) out[row] = half(sum);
    }
"#;

enum Packing {
    Affine([Array; 3]),
    Q6(Array, Rc<MetalKernel>),
}

pub struct Linear {
    rows: usize,
    cols: usize,
    packing: Packing,
}

impl Linear {
    // Streamed rows are already in token order, including duplicate ids.
    fn embed(&self, ids: Option<&[i32]>) -> Result<Array> {
        let Packing::Affine([words, scales, biases]) = &self.packing else {
            return Err(Error::Contract("expected Q4_K token embeddings"));
        };
        let [words, scales, biases] = if let Some(ids) = ids {
            let ids = Array::from_i32(words.stream(), &[ids.len()], ids)?;
            [
                words.take(&ids, 0)?,
                scales.take(&ids, 0)?,
                biases.take(&ids, 0)?,
            ]
        } else {
            [words.clone(), scales.clone(), biases.clone()]
        };
        words.dequantize(&scales, &biases, 32, 4)
    }

    pub fn project(&self, x: &Array) -> Result<Array> {
        let (n, k) = (self.rows, self.cols);
        if x.dtype() != MlxDType::F16 || !matches!(x.shape(), &[t, d] if d == k && t > 0) {
            return Err(Error::Contract(
                "expected FP16 projection input [tokens, width]",
            ));
        }
        match &self.packing {
            Packing::Affine([w, s, b]) => x.quantized_matmul(w, s, b, true, 32, 4),
            Packing::Q6(raw, kernel) => {
                let gemv = x.shape()[0] == 1;
                let (shape, threads) = if gemv {
                    ([1, n], n * 32)
                } else {
                    ([n, k], n * k / 8)
                };
                // SAFETY: validated [N,K] has K/256 whole 210-byte blocks per
                // row. Every 32 lanes visit each column exactly once. GEMV
                // reads K input elements and only lane zero writes the row.
                let mut outputs = unsafe {
                    kernel.call(
                        &[raw.clone(), x.clone()],
                        &[(&shape, MlxDType::F16)],
                        [threads, 1, 1],
                        [256, 1, 1],
                        &[
                            ("K", TemplateArg::Int(k as i32)),
                            ("GEMV", TemplateArg::Bool(gemv)),
                        ],
                    )?
                };
                let result = outputs.remove(0);
                if gemv {
                    Ok(result)
                } else {
                    x.matmul(&result.transpose(&[1, 0])?)
                }
            }
        }
    }
}

impl Weights {
    pub fn load(stream: &Stream, path: &Path) -> Result<Self> {
        let streaming = match std::env::var("APXEL_STREAM_LAYERS").as_deref() {
            Err(std::env::VarError::NotPresent) | Ok("0") => false,
            Ok("1") if cfg!(feature = "mlx-file-read") => true,
            Ok("1") => {
                return Err(Error::Contract(
                    "APXEL_STREAM_LAYERS requires mlx-file-read",
                ))
            }
            _ => return Err(Error::Contract("APXEL_STREAM_LAYERS must be 0 or 1")),
        };
        let mut f = Loader::open(stream, path)?;
        let (norm, storage) = if streaming {
            let head = f.region("output", &[WIDTH, VOCAB])?;
            let norm = f.norm("output_norm", WIDTH)?;
            let embed = f.region("token_embd", &[WIDTH, VOCAB])?;
            if embed.kind != 12 || head.kind != 14 {
                return Err(Error::Contract(
                    "streaming expects Q4_K embeddings and Q6_K output",
                ));
            }
            f.check_file()?;
            (
                norm,
                Storage::Streamed {
                    loader: Box::new(f),
                    embed,
                    head,
                    logged_layers: false,
                    logged_head: false,
                },
            )
        } else {
            let head = f.linear("output", VOCAB, WIDTH)?;
            let norm = f.norm("output_norm", WIDTH)?;
            let embed = f.linear("token_embd", VOCAB, WIDTH)?;
            if !matches!(embed.packing, Packing::Affine(_)) {
                return Err(Error::Contract("unexpected MiniCPM-o embedding format"));
            }
            let layers = (0..LAYERS).map(|i| f.layer(i)).collect::<Result<_>>()?;
            #[cfg(feature = "mlx-file-read")]
            eprintln!(
                "mlx-file-read tensors={} bytes={}",
                f.regions_read, f.bytes_read
            );
            (
                norm,
                Storage::Resident {
                    embed,
                    layers,
                    head,
                },
            )
        };
        Ok(Self { norm, storage })
    }

    pub fn layer_count(&self) -> usize {
        match &self.storage {
            Storage::Resident { layers, .. } => layers.len(),
            Storage::Streamed { .. } => LAYERS,
        }
    }

    pub fn streaming(&self) -> bool {
        matches!(self.storage, Storage::Streamed { .. })
    }

    pub fn embed(&mut self, ids: &[i32]) -> Result<Array> {
        match &mut self.storage {
            Storage::Resident { embed, .. } => embed.embed(Some(ids)),
            Storage::Streamed { loader, embed, .. } => {
                loader.check_file()?;
                let raw = if let [id] = ids {
                    loader.read_rows(embed, *id as usize, 1)?
                } else {
                    let rows = ids
                        .iter()
                        .map(|&id| loader.read_rows(embed, id as usize, 1))
                        .collect::<Result<Vec<_>>>()?;
                    Array::concat(&rows.iter().collect::<Vec<_>>(), 0)?
                };
                loader.check_file()?;
                loader.pack(embed.kind, raw, ids.len(), WIDTH)?.embed(None)
            }
        }
    }

    pub fn for_each_layer(
        &mut self,
        mut step: impl FnMut(usize, &Layer) -> Result<()>,
    ) -> Result<()> {
        match &mut self.storage {
            Storage::Resident { layers, .. } => {
                for (i, layer) in layers.iter().enumerate() {
                    step(i, layer)?;
                }
            }
            Storage::Streamed {
                loader,
                logged_layers,
                ..
            } => {
                loader.check_file()?;
                for i in 0..LAYERS {
                    step(i, &loader.layer(i)?)?;
                }
                loader.check_file()?;
                if !*logged_layers {
                    eprintln!("mlx-stream-layers layers={LAYERS}");
                    *logged_layers = true;
                }
            }
        }
        Ok(())
    }

    pub fn logits(&mut self, last: &Array) -> Result<Array> {
        match &mut self.storage {
            Storage::Resident { head, .. } => head.project(last),
            Storage::Streamed {
                loader,
                head,
                logged_head,
                ..
            } => {
                loader.check_file()?;
                let mut tiles = Vec::with_capacity(VOCAB.div_ceil(HEAD_TILE));
                for start in (0..VOCAB).step_by(HEAD_TILE) {
                    let rows = (VOCAB - start).min(HEAD_TILE);
                    let raw = loader.read_rows(head, start, rows)?;
                    let tile = loader.pack(head.kind, raw, rows, WIDTH)?.project(last)?;
                    // Force the projection before the next read to release these weights.
                    loader.stream.eval(std::slice::from_ref(&tile))?;
                    tiles.push(tile);
                }
                loader.check_file()?;
                let logits = Array::concat(&tiles.iter().collect::<Vec<_>>(), 1)?;
                if !*logged_head {
                    loader.stream.eval(std::slice::from_ref(&logits))?;
                    eprintln!("mlx-stream-head rows={VOCAB} tiles={}", tiles.len());
                    *logged_head = true;
                }
                Ok(logits)
            }
        }
    }
}

// A validated tensor with an absolute file offset. Each GGUF matrix row is
// composed of whole quantization blocks. A vector is a single row.
struct Region {
    offset: u64,
    kind: u32,
    dtype: MlxDType,
    rows: usize,
    row_elements: usize,
}

struct Tensor {
    shape: Vec<usize>,
    kind: u32,
    offset: u64,
}

struct Loader {
    reader: BufReader<File>,
    start: u64,
    index: HashMap<String, Tensor>,
    stream: Stream,
    source: std::fs::Metadata,
    q4: MetalKernel,
    q6: Rc<MetalKernel>,
    #[cfg(feature = "mlx-file-read")]
    regions_read: usize,
    #[cfg(feature = "mlx-file-read")]
    bytes_read: usize,
}

impl Loader {
    fn open(stream: &Stream, path: &Path) -> Result<Self> {
        let mut reader = BufReader::new(File::open(path)?);
        let source = reader.get_ref().metadata()?;
        let (start, index) = directory(&mut reader)?;
        let q4 = MetalKernel::new(
            stream,
            "desk_q4k",
            &["raw"],
            &["packed", "scales", "biases"],
            PACK_Q4,
            "",
        )?;
        let q6 = Rc::new(MetalKernel::new(
            stream,
            "desk_q6k",
            &["raw", "x"],
            &["out"],
            PROJECT_Q6,
            "",
        )?);
        Ok(Self {
            reader,
            start,
            index,
            stream: stream.clone(),
            source,
            q4,
            q6,
            #[cfg(feature = "mlx-file-read")]
            regions_read: 0,
            #[cfg(feature = "mlx-file-read")]
            bytes_read: 0,
        })
    }

    fn check_file(&self) -> Result<()> {
        let current = self.reader.get_ref().metadata()?;
        if current.len() != self.source.len() || current.modified()? != self.source.modified()? {
            return Err(Error::Contract("MiniCPM-o GGUF changed during streaming"));
        }
        Ok(())
    }

    fn layer(&mut self, i: usize) -> Result<Layer> {
        let name = |s: &str| format!("blk.{i}.{s}");
        Ok(Layer {
            k: self.linear(&name("attn_k"), 1024, WIDTH)?,
            k_norm: self.norm(&name("attn_k_norm"), 128)?.cast(MlxDType::F16)?,
            input_norm: self.norm(&name("attn_norm"), WIDTH)?,
            o: self.linear(&name("attn_output"), WIDTH, WIDTH)?,
            q: self.linear(&name("attn_q"), WIDTH, WIDTH)?,
            q_norm: self.norm(&name("attn_q_norm"), 128)?.cast(MlxDType::F16)?,
            v: self.linear(&name("attn_v"), 1024, WIDTH)?,
            down: self.linear(&name("ffn_down"), WIDTH, FF)?,
            gate: self.linear(&name("ffn_gate"), FF, WIDTH)?,
            post_norm: self.norm(&name("ffn_norm"), WIDTH)?,
            up: self.linear(&name("ffn_up"), FF, WIDTH)?,
        })
    }

    fn region(&self, name: &str, shape: &[usize]) -> Result<Region> {
        let tensor = self
            .index
            .get(&format!("{name}.weight"))
            .ok_or_else(|| Error::Other(format!("GGUF missing {name}")))?;
        if tensor.shape != shape {
            return Err(Error::Other(format!("GGUF {name} shape mismatch")));
        }
        let (rows, row_elements, dtype) = match (tensor.kind, shape) {
            (0, &[n]) => (1, n, MlxDType::F32),
            (12, &[cols, rows]) if cols % 256 == 0 => (rows, cols / 256 * 144, MlxDType::U8),
            (14, &[cols, rows]) if cols % 256 == 0 => (rows, cols / 256 * 210, MlxDType::U8),
            _ => {
                return Err(Error::Other(format!(
                    "GGUF unsupported {name} type {}",
                    tensor.kind
                )))
            }
        };
        let offset = self
            .start
            .checked_add(tensor.offset)
            .ok_or(Error::Contract("GGUF offset overflow"))?;
        let bytes = row_elements * dtype.size_in_bytes() * rows;
        if offset
            .checked_add(bytes as u64)
            .is_none_or(|end| end > self.source.len())
        {
            return Err(Error::Contract("GGUF tensor exceeds file length"));
        }
        Ok(Region {
            offset,
            kind: tensor.kind,
            dtype,
            rows,
            row_elements,
        })
    }

    fn read_rows(&mut self, tensor: &Region, start: usize, rows: usize) -> Result<Array> {
        if rows == 0 || start >= tensor.rows || rows > tensor.rows - start {
            return Err(Error::Contract("invalid GGUF row range"));
        }
        let dtype = tensor.dtype;
        let elements = rows * tensor.row_elements;
        let bytes = elements * dtype.size_in_bytes();
        let skip = start * tensor.row_elements * dtype.size_in_bytes();
        let offset = tensor
            .offset
            .checked_add(skip as u64)
            .ok_or(Error::Contract("GGUF row offset overflow"))?;
        #[cfg(feature = "mlx-file-read")]
        let raw = {
            let array = Array::from_file_at(
                &self.stream,
                &[elements],
                dtype,
                self.reader.get_ref(),
                offset,
            )?;
            self.regions_read += 1;
            self.bytes_read += bytes;
            array
        };
        #[cfg(not(feature = "mlx-file-read"))]
        let raw = {
            self.reader.seek(std::io::SeekFrom::Start(offset))?;
            let mut data = vec![0; bytes];
            self.reader.read_exact(&mut data)?;
            Array::from_bytes(&self.stream, &[elements], dtype, &data)?
        };
        Ok(raw)
    }

    fn norm(&mut self, name: &str, d: usize) -> Result<Array> {
        let region = self.region(name, &[d])?;
        self.read_rows(&region, 0, 1)
    }

    fn linear(&mut self, name: &str, rows: usize, cols: usize) -> Result<Linear> {
        let region = self.region(name, &[cols, rows])?;
        let raw = self.read_rows(&region, 0, rows)?;
        self.pack(region.kind, raw, rows, cols)
    }

    fn pack(&self, kind: u32, raw: Array, rows: usize, cols: usize) -> Result<Linear> {
        let packing = if kind == 12 {
            let groups = [rows, cols / 32];
            // SAFETY: each 144-byte block produces 32 disjoint words, and
            // every fourth thread writes the affine pair for one group.
            let values = unsafe {
                self.q4.call(
                    &[raw],
                    &[
                        (&[rows, cols / 8], MlxDType::U32),
                        (&groups, MlxDType::F16),
                        (&groups, MlxDType::F16),
                    ],
                    [rows * cols / 8, 1, 1],
                    [256, 1, 1],
                    &[],
                )?
            };
            self.stream.eval(&values)?;
            Packing::Affine(values.try_into().unwrap())
        } else {
            Packing::Q6(raw, Rc::clone(&self.q6))
        };
        Ok(Linear {
            rows,
            cols,
            packing,
        })
    }
}

// apxinf-loader currently skips GGML quantized matrices. Only read the v3
// directory and the metadata types present in this checkpoint.
fn directory(r: &mut BufReader<File>) -> Result<(u64, HashMap<String, Tensor>)> {
    fn word(r: &mut impl Read) -> Result<u32> {
        let mut bytes = [0u8; 4];
        r.read_exact(&mut bytes)?;
        Ok(u32::from_le_bytes(bytes))
    }
    fn long(r: &mut impl Read) -> Result<u64> {
        let mut bytes = [0u8; 8];
        r.read_exact(&mut bytes)?;
        Ok(u64::from_le_bytes(bytes))
    }
    fn name(r: &mut impl Read) -> Result<String> {
        let count = long(r)?;
        if count > 256 {
            return Err(Error::Contract("GGUF key too long"));
        }
        let mut data = vec![0; count as usize];
        r.read_exact(&mut data)?;
        String::from_utf8(data).map_err(|_| Error::Contract("invalid GGUF key"))
    }
    if word(r)? != u32::from_le_bytes(*b"GGUF")
        || word(r)? != 3
        || long(r)? != (LAYERS * 11 + 3) as u64
    {
        return Err(Error::Contract("expected MiniCPM-o 4.5 GGUF v3"));
    }
    let mut alignment = 32u64;
    let mut architecture = false;
    for _ in 0..long(r)? {
        let key = name(r)?;
        let kind = word(r)?;
        match (key.as_str(), kind) {
            ("general.alignment", 4) => alignment = word(r)? as u64,
            ("general.architecture", 8) => architecture = name(r)? == "qwen3",
            (_, 4..=6) => r.seek_relative(4)?,
            (_, 7) => r.seek_relative(1)?,
            (_, 8 | 9) => {
                let (element, count) = if kind == 9 {
                    (word(r)?, long(r)?)
                } else {
                    (8, 1)
                };
                match element {
                    4..=6 if count <= i64::MAX as u64 / 4 => r.seek_relative((count * 4) as i64)?,
                    8 => {
                        for _ in 0..count {
                            let len = i64::try_from(long(r)?)
                                .map_err(|_| Error::Contract("GGUF string too long"))?;
                            r.seek_relative(len)?;
                        }
                    }
                    _ => return Err(Error::Contract("unsupported GGUF array")),
                }
            }
            _ => return Err(Error::Other(format!("unsupported GGUF metadata {key}"))),
        }
    }
    if !architecture || !alignment.is_power_of_two() {
        return Err(Error::Contract(
            "expected Qwen3 GGUF alignment and architecture",
        ));
    }
    let mut index = HashMap::new();
    for _ in 0..(LAYERS * 11 + 3) {
        let key = name(r)?;
        let rank = word(r)?;
        if !(1..=2).contains(&rank) {
            return Err(Error::Contract("unknown MiniCPM-o tensor rank"));
        }
        let shape = (0..rank)
            .map(|_| long(r).map(|v| v as usize))
            .collect::<Result<_>>()?;
        let tensor = Tensor {
            shape,
            kind: word(r)?,
            offset: long(r)?,
        };
        if index.insert(key, tensor).is_some() {
            return Err(Error::Contract("duplicate GGUF tensor"));
        }
    }
    let start = r.stream_position()?.next_multiple_of(alignment);
    Ok((start, index))
}
