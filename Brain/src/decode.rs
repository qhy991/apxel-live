use crate::weights::{Linear, Weights};
use apxinf_core::{Error, Result};
use apxinf_mlx::{greedy_token_arrays, Array, Compiled, MlxDType, Stream};

const HEAD_DIM: usize = 128;
const QUERY_HEADS: usize = 32;
const KV_HEADS: usize = 8;
const HIDDEN: usize = QUERY_HEADS * HEAD_DIM;
const EPS: f32 = 1e-6;
const CONTEXT: usize = 4096;
const MAX_PREFIX: usize = 512;

#[derive(Clone)]
struct Kv {
    keys: Array,
    values: Array,
}

struct VisualPrefix {
    embeddings: Vec<f32>,
    cache: Vec<Kv>,
}

impl VisualPrefix {
    fn matches(&self, rows: &[f32]) -> bool {
        self.embeddings.len() == rows.len()
            && self
                .embeddings
                .iter()
                .zip(rows)
                .all(|(a, b)| a.to_bits() == b.to_bits())
    }
}

pub struct Decoder {
    stream: Stream,
    weights: Weights,
    swiglu: Compiled,
    cache: Vec<Kv>,
    prefix: Option<VisualPrefix>,
}

impl Decoder {
    pub fn new(stream: Stream, weights: Weights) -> Result<Self> {
        if weights.layer_count() != 36 || weights.embed.rows() != weights.head.rows() {
            return Err(Error::Contract("invalid MiniCPM-o 4.5 decoder geometry"));
        }
        let swiglu = Compiled::with_shapeless(&stream, 1, true, |a| {
            let [gate, up] = a else {
                return Err(Error::Contract("SwiGLU expects gate and up"));
            };
            Ok(vec![gate.mul(&gate.sigmoid()?)?.mul(up)?])
        })?;
        Ok(Self {
            stream,
            weights,
            swiglu,
            cache: Vec::new(),
            prefix: None,
        })
    }

    pub fn reset(&mut self, keep_prefix: bool) {
        self.cache.clear();
        if !keep_prefix {
            self.prefix = None;
        }
    }

    fn lookup(&self, ids: &[i32]) -> Result<Array> {
        if ids.is_empty()
            || ids.len() > CONTEXT
            || ids
                .iter()
                .any(|&id| id as usize >= self.weights.embed.rows())
        {
            return Err(Error::Contract("invalid MiniCPM-o token input"));
        }
        self.weights
            .embed
            .embed(&Array::from_i32(&self.stream, &[ids.len()], ids)?)
    }

    pub fn embed(&self, ids: &[i32]) -> Result<Vec<f32>> {
        self.lookup(ids)?.to_f32_vec()
    }

    pub fn prefill(&mut self, embeddings: &[f32], prefix: usize) -> Result<(u32, usize)> {
        let rows = embeddings.len() / HIDDEN;
        if !(1..=CONTEXT).contains(&rows) || embeddings.len() % HIDDEN != 0 || prefix >= rows {
            return Err(Error::Contract("invalid MiniCPM-o prefill or empty suffix"));
        }
        let prefix = if prefix <= MAX_PREFIX { prefix } else { 0 };
        let (visual, suffix) = embeddings.split_at(prefix * HIDDEN);
        let hit = self.prefix.as_ref().is_some_and(|p| p.matches(visual));
        self.reset(hit);
        if let Some(saved) = &self.prefix {
            self.cache.clone_from(&saved.cache);
        } else if prefix > 0 {
            let input = Array::from_f32(&self.stream, &[prefix, HIDDEN], visual)?;
            self.transform(input, 0)?;
            self.prefix = Some(VisualPrefix {
                embeddings: visual.to_vec(),
                cache: self.cache.clone(),
            });
        }
        let input = Array::from_f32(&self.stream, &[rows - prefix, HIDDEN], suffix)?;
        let token = self.forward(input, prefix)?;
        Ok((token, if hit { prefix } else { 0 }))
    }

    pub fn next(&mut self, id: u32) -> Result<u32> {
        let pos = self
            .cache
            .first()
            .ok_or(Error::Contract("prefill required before decode"))?
            .keys
            .shape()[2];
        if pos >= CONTEXT {
            return Err(Error::Contract("MiniCPM-o context full"));
        }
        self.forward(self.lookup(&[id as i32])?.cast(MlxDType::F32)?, pos)
    }

    fn transform(&mut self, mut x: Array, pos: usize) -> Result<Array> {
        let rows = x.shape()[0];
        let offset = Array::from_i32(&self.stream, &[1], &[pos as i32])?;
        let mut pending = Vec::with_capacity(self.weights.layer_count());
        let streaming = self.weights.streaming();
        self.weights.for_each_layer(|i, layer| {
            // Keep the residual stream in FP32 while the quantized GEMMs consume FP16.
            let n = x
                .fast_rms_norm(&layer.input_norm, EPS)?
                .cast(MlxDType::F16)?;
            let rotated = |w: &Linear, norm: &Array, heads| {
                w.project(&n)?
                    .reshape(&[1, rows, heads, HEAD_DIM])?
                    .fast_rms_norm(norm, EPS)?
                    .transpose(&[0, 2, 1, 3])?
                    .rope(&offset, HEAD_DIM, false, 1_000_000.0, 1.0)
            };
            let q = rotated(&layer.q, &layer.q_norm, QUERY_HEADS)?;
            let k = rotated(&layer.k, &layer.k_norm, KV_HEADS)?;
            let v = layer
                .v
                .project(&n)?
                .reshape(&[1, rows, KV_HEADS, HEAD_DIM])?
                .transpose(&[0, 2, 1, 3])?;
            let (keys, values) = match self.cache.get(i) {
                Some(prev) => (
                    Array::concat(&[&prev.keys, &k], 2)?,
                    Array::concat(&[&prev.values, &v], 2)?,
                ),
                None => (k, v),
            };
            let attended = q
                .sdpa(
                    &keys,
                    &values,
                    (HEAD_DIM as f32).sqrt().recip(),
                    rows > 1,
                    None,
                )?
                .transpose(&[0, 2, 1, 3])?
                .reshape(&[rows, HIDDEN])?;
            x = x.add(&layer.o.project(&attended)?)?;
            let n = x
                .fast_rms_norm(&layer.post_norm, EPS)?
                .cast(MlxDType::F16)?;
            let activated = self
                .swiglu
                .call(&[layer.gate.project(&n)?, layer.up.project(&n)?])?
                .remove(0);
            x = x.add(&layer.down.project(&activated)?)?;
            // A lazy residual or KV array would keep this block's weights alive.
            if streaming {
                self.stream
                    .eval(&[x.clone(), keys.clone(), values.clone()])?;
            }
            pending.push(Kv { keys, values });
            Ok(())
        })?;

        self.cache = pending;
        Ok(x)
    }

    fn forward(&mut self, x: Array, pos: usize) -> Result<u32> {
        let x = self.transform(x, pos)?;
        let rows = x.shape()[0];
        // Only the last position predicts the next token. Never allocate T x vocabulary.
        let last = x
            .slice_axis(0, rows - 1, rows)?
            .fast_rms_norm(&self.weights.norm, EPS)?
            .cast(MlxDType::F16)?;
        let logits = self.weights.head.project(&last)?;
        let (_, checked) = greedy_token_arrays(&logits)?;
        let mut outputs = Vec::with_capacity(1 + 2 * self.cache.len());
        outputs.push(checked.clone());
        outputs.extend(
            self.cache
                .iter()
                .flat_map(|kv| [kv.keys.clone(), kv.values.clone()]),
        );
        self.stream.eval(&outputs)?;
        let id = checked.to_u32_scalar()?;
        if id as usize >= self.weights.embed.rows() {
            return Err(Error::Contract("MiniCPM-o returned invalid logits"));
        }
        Ok(id)
    }
}
