use apxinf_core::{DType, Device};
use apxinf_model::{
    AutoModel, GenerationBoundary, GenerationOptions, GenerationRequest, LlmInput, LoadOptions,
    LoadedModel,
};
use apxinf_tokenizer::Tokenizer;
use serde::Deserialize;
use serde_json::{json, Map, Value};
use std::io::{self, BufRead, Read, Write};
use std::path::Path;
use std::process::ExitCode;

const MAX_LINE: u64 = 128 * 1024;
const CONTEXT: usize = 8192;
const MAX_OUTPUT: usize = 1024;

#[derive(Deserialize)]
struct Turn {
    messages: Vec<Value>,
    max_tokens: usize,
}

struct Brain {
    model: LoadedModel,
    tokenizer: Tokenizer,
    eos: Vec<u32>,
}

fn emit(event: Value) -> io::Result<()> {
    let mut out = io::stdout().lock();
    writeln!(out, "{event}")?;
    out.flush()
}

impl Brain {
    fn load(path: &Path) -> Result<Self, &'static str> {
        let tokenizer = Tokenizer::from_file(path.join("tokenizer.json"))
            .map_err(|_| "无法读取本地模型的分词器，请检查模型目录。")?;
        let model = AutoModel::load_model(
            Device::Metal(0),
            path,
            &LoadOptions {
                model_name: Some("metal_qwen3".into()),
                model_variant: Some("bf16-compiled".into()),
                text_weight_dtype: Some(DType::BF16),
                ..Default::default()
            },
        )
        .map_err(|_| "无法用 Metal 加载本地 Qwen3-0.6B，请检查模型文件和可用内存。")?;
        let eos = model
            .generation_defaults()
            .ok()
            .and_then(|options| options.eos_token_ids.clone())
            .filter(|ids| !ids.is_empty())
            .ok_or("模型缺少停止标记，请检查生成配置。")?;
        Ok(Self {
            model,
            tokenizer,
            eos,
        })
    }

    fn answer(&mut self, line: &[u8]) -> Result<String, &'static str> {
        let Turn {
            messages,
            max_tokens,
        } = serde_json::from_slice(line).map_err(|_| "无法读取对话请求。")?;
        if messages.is_empty()
            || messages.iter().any(|m| {
                !matches!(m["role"].as_str(), Some("system" | "user" | "assistant"))
                    || !m["content"].is_string()
            })
            || !(1..=MAX_OUTPUT).contains(&max_tokens)
        {
            return Err("请提供有效对话和回答长度。");
        }

        let options = Map::from_iter([("enable_thinking".into(), Value::Bool(false))]);
        let input = self
            .tokenizer
            .apply_rich_chat_template(&messages, &options)
            .and_then(|text| self.tokenizer.encode(&text))
            .map_err(|_| "无法编码对话，请检查本地对话模板。")?;
        if input.len() > CONTEXT - max_tokens {
            return Err("上下文超过 8192 个词元，请缩短输入或开始新对话。");
        }

        let mut generation = GenerationOptions::greedy(max_tokens, None);
        generation.eos_token_ids = Some(self.eos.clone());
        let start = self.tokenizer.token_to_id("<think>");
        let end = self.tokenizer.token_to_id("</think>");
        let mut hidden = false;
        let mut decoder = self.tokenizer.incremental_decoder(true);
        let mut text = String::new();
        let model = self.model.text_mut().map_err(|_| "本地模型不可用。")?;
        let result = model.generate_streaming_controlled_dyn(
            GenerationRequest {
                input: LlmInput::text(&input),
                options: &generation,
            },
            &mut |event| {
                if let GenerationBoundary::Token(token) = event {
                    let id = token.token_id;
                    if Some(id) == start {
                        hidden = true;
                    } else if Some(id) == end {
                        hidden = false;
                    } else if !hidden && !self.eos.contains(&id) {
                        let delta = decoder.push(id)?;
                        if !delta.is_empty() {
                            text.push_str(&delta);
                            emit(json!({"event":"partial", "text":text}))?;
                        }
                    }
                }
                Ok(true)
            },
        );
        model.reset();
        result.map_err(|_| "本地推理失败，请缩短输入后重试。")?;
        text.push_str(&decoder.finish().map_err(|_| "无法解码回答。")?);
        if text.trim().is_empty() {
            return Err("模型未返回可显示的回答，请换一种问法。");
        }
        Ok(text)
    }
}

fn serve(mut brain: Brain) -> io::Result<()> {
    emit(json!({"event":"ready","model":"Qwen3-0.6B"}))?;
    let mut stdin = io::stdin().lock();
    let mut line = Vec::new();
    loop {
        line.clear();
        let n = stdin
            .by_ref()
            .take(MAX_LINE + 1)
            .read_until(b'\n', &mut line)?;
        if n == 0 {
            return Ok(());
        }
        if n as u64 > MAX_LINE {
            if !line.ends_with(b"\n") {
                stdin.skip_until(b'\n')?;
            }
            emit(json!({"event":"error", "text":"对话请求过长，请缩短输入。"}))?;
            continue;
        }
        match brain.answer(&line) {
            Ok(text) => emit(json!({"event":"done", "text":text}))?,
            Err(text) => emit(json!({"event":"error", "text":text}))?,
        }
    }
}

fn main() -> ExitCode {
    let mut args = std::env::args_os().skip(1);
    let init = match (args.next(), args.next()) {
        (Some(path), None) if Path::new(&path).is_absolute() => Brain::load(Path::new(&path)),
        _ => Err("请指定本地模型的绝对路径。"),
    };
    match init {
        Ok(brain) => match serve(brain) {
            Ok(()) => ExitCode::SUCCESS,
            Err(_) => ExitCode::FAILURE,
        },
        Err(text) => {
            let _ = emit(json!({"event":"error", "text":text}));
            ExitCode::FAILURE
        }
    }
}
