#include "omni.h"
#include "audition.h"
#include "common.h"
#include "vision.h"
#include "nlohmann/json.hpp"

#include <algorithm>
#include <chrono>
#include <cstring>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

// Exported by the pinned omni runtime, but omitted from its public header.
bool omni_image_embed_make_chunks_with_filename(vision_ctx *, int, std::string, std::vector<std::vector<float>> &);

extern "C" {
int32_t desk_load(const char *);
int32_t desk_embed(const int32_t *, size_t, float *);
int32_t desk_prefill(const float *, size_t, size_t, size_t *);
int32_t desk_decode(uint32_t);
int32_t desk_reset(bool);
}

using json = nlohmann::json;
using Clock = std::chrono::steady_clock;
constexpr size_t width = 4096;
constexpr size_t limit = 2048;
constexpr int threads = 4;

static int64_t elapsed(Clock::time_point start) {
    return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - start).count();
}

// One gather for every text span. Encoded image and speech rows keep their original positions.
struct Prompt {
    explicit Prompt(const llama_vocab *v) : vocab(v) {}
    const llama_vocab *vocab;
    std::vector<llama_token> ids;
    std::vector<size_t> positions;
    std::vector<float> rows;
    size_t size() const { return rows.size() / width; }

    void text(const std::string &s, bool special = true) {
        const auto tokens = common_tokenize(vocab, s, false, special);
        if (tokens.size() > limit - size()) throw std::length_error("input");
        for (size_t i = 0; i < tokens.size(); ++i) positions.push_back(size() + i);
        ids.insert(ids.end(), tokens.begin(), tokens.end());
        rows.resize(rows.size() + width * tokens.size());
    }

    void media(const float *p, size_t n) {
        if (!p || !n || n > limit - size()) throw std::runtime_error("invalid projection");
        rows.insert(rows.end(), p, p + n * width);
    }

    void fill() {
        std::vector<float> table(ids.size() * width);
        if (desk_embed(ids.data(), ids.size(), table.data()) != 0) throw std::runtime_error("embedding");
        for (size_t i = 0; i < ids.size(); ++i)
            std::copy_n(table.data() + i * width, width, rows.data() + positions[i] * width);
    }
};

struct Frame {
    std::string jpeg;
    vision_image_f32_batch inputs;
    std::vector<std::vector<float>> chunks;

    static bool identical(const vision_image_f32 &a, const vision_image_f32 &b) {
        return a.nx == b.nx && a.ny == b.ny && a.buf.size() == b.buf.size() &&
            std::memcmp(a.buf.data(), b.buf.data(), a.buf.size() * sizeof(float)) == 0;
    }

    size_t update(vision_ctx *ctx, std::string bytes) {
        if (bytes == jpeg) return chunks.size();
        vision_image_u8_ptr source(vision_image_u8_init());
        Frame next;
        if (!source || !vision_image_load_from_bytes(reinterpret_cast<const unsigned char *>(bytes.data()), bytes.size(), source.get()) ||
            !vision_image_preprocess(ctx, source.get(), &next.inputs) || next.inputs.entries.empty())
            throw std::runtime_error("image preprocessing");
        next.jpeg = std::move(bytes);
        const int tokens = vision_n_output_tokens(ctx);
        if (tokens <= 0 || tokens > static_cast<int>(limit)) throw std::runtime_error("vision tokens");
        size_t hits = 0;
        next.chunks.resize(next.inputs.entries.size());
        for (size_t i = 0; i < next.chunks.size(); ++i) {
            const auto &image = next.inputs.entries[i];
            auto &projection = next.chunks[i];
            if (i < inputs.entries.size() && identical(*image, *inputs.entries[i])) {
                projection = std::move(chunks[i]);
                ++hits;
            } else {
                projection.resize(width * tokens);
                if (!vision_image_encode(ctx, threads, image.get(), projection.data()))
                    throw std::runtime_error("vision projection");
            }
        }
        *this = std::move(next);
        return hits;
    }
};

static std::string frame_bytes(const std::string &file) {
    std::ifstream in(file, std::ios::binary | std::ios::ate);
    const auto length = in.tellg();
    if (length <= 0 || length > 16 * 1024 * 1024) throw std::runtime_error("image length");
    std::string bytes(static_cast<size_t>(length), '\0');
    if (!in.seekg(0).read(bytes.data(), length)) throw std::runtime_error("image read");
    return bytes;
}

struct Engine {
    std::string root;
    std::unique_ptr<llama_model, decltype(&llama_model_free)> tokenizer{nullptr, llama_model_free};
    std::unique_ptr<vision_ctx, decltype(&vision_free)> vision{nullptr, vision_free};
    std::unique_ptr<audition_ctx, decltype(&audition_free)> audio{nullptr, audition_free};
    const llama_vocab *vocab = nullptr;
    llama_token speech_eos;
    int layers;
    Frame cached;

    void clear_frame() {
        cached = {};
        if (desk_reset(false) < 0) throw std::runtime_error("reset");
    }

    explicit Engine(const std::string &weights) : root(weights) {
        const auto file = root + "/MiniCPM-o-4_5-Q4_K_M.gguf";
        auto options = llama_model_default_params();
        options.vocab_only = true;
        options.n_gpu_layers = 0;
        tokenizer.reset(llama_model_load_from_file(file.c_str(), options));
        if (!tokenizer) throw std::runtime_error("tokenizer");
        vocab = llama_model_get_vocab(tokenizer.get());
        auto eos = common_tokenize(vocab, "<|tts_eos|>", false, true);
        if (eos.size() != 1 || llama_vocab_n_tokens(vocab) != 151748) throw std::runtime_error("wrong vocabulary");
        speech_eos = eos.front();
        layers = desk_load(file.c_str());
        if (layers != 36) throw std::runtime_error("model load");
        vision.reset(vision_init((root + "/vision/MiniCPM-o-4_5-vision-F16.gguf").c_str(),
                                 {true, GGML_LOG_LEVEL_WARN, nullptr}));
        if (!vision || vision_n_mmproj_embd(vision.get()) != width) throw std::runtime_error("vision model");
        vision_set_max_slice_nums(vision.get(), 4);
    }

    int add_audio(Prompt &p, const std::string &file) {
        std::unique_ptr<omni_embed, decltype(&omni_embed_free)> embedding(
            omni_audio_embed_make_with_filename(audio.get(), threads, file), omni_embed_free);
        if (!embedding || embedding->n_pos <= 0) throw std::runtime_error("audio encode");
        p.media(embedding->embed, embedding->n_pos);
        return embedding->n_pos;
    }

    json run(const json &request) {
        const auto start = Clock::now();
        const std::string dir = request.at("directory");
        const bool spoken = !request.contains("question");
        const bool agent = !spoken && request.value("agent", false);
        const auto file = dir + "/in_0001.jpg";
        auto jpeg = agent ? frame_bytes(file) : std::string{};
        const bool frame_hit = agent && jpeg == cached.jpeg;
        if (!agent && !cached.jpeg.empty()) clear_frame();
        int audio_tokens = 0;
        Prompt p(vocab);
        if (spoken) {
            if (!audio) {
                audio.reset(audition_init((root + "/audio/MiniCPM-o-4_5-audio-F16.gguf").c_str(),
                                          {true, GGML_LOG_LEVEL_WARN}));
                if (!audio || audition_n_mmproj_embd(audio.get()) != width) throw std::runtime_error("audio model");
            }
            audition_whisper_clear_kv_cache(audio.get());
            p.text("<|im_start|>system\n模仿音频样本的音色并生成新的内容。\n<|audio_start|>");
            add_audio(p, dir + "/in_0000.wav");
            p.text("<|audio_end|>你的任务是用这种声音模式来当一个助手。请认真、高质量地回复用户的问题。请用高自然度的方式和用户聊天。<|im_end|>\n<|im_start|>user\n");
            p.text("<unit>");
        } else {
            p.text("<|im_start|>user\n");
        }
        std::vector<std::vector<float>> scratch;
        size_t chunks_reused = 0;
        if (agent) {
            if (!frame_hit && !cached.jpeg.empty() && desk_reset(false) < 0) throw std::runtime_error("reset");
            chunks_reused = cached.update(vision.get(), std::move(jpeg));
        } else if (!omni_image_embed_make_chunks_with_filename(vision.get(), threads, file, scratch) || scratch.empty()) {
            throw std::runtime_error("image encode");
        }
        const auto &images = agent ? cached.chunks : scratch;
        for (size_t i = 0; i < images.size(); ++i) {
            if (images[i].size() % width) throw std::runtime_error("image shape");
            p.text(i ? "<slice>" : "<image>");
            p.media(images[i].data(), images[i].size() / width);
            p.text(i ? "</slice>" : "</image>");
        }
        if (images.size() > 1) p.text("\n");
        const size_t prefix = agent ? p.size() : 0;
        if (spoken) {
            p.text("<|audio_start|>");
            audio_tokens = add_audio(p, dir + "/in_0001.wav");
            p.text("<|audio_end|>");
            audition_whisper_clear_kv_cache(audio.get());
        } else {
            p.text(request.at("question").get<std::string>(), false);
        }
        p.text("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n");
        p.fill();
        const auto encoded = Clock::now();
        size_t reused = 0;
        auto token = desk_prefill(p.rows.data(), p.size(), prefix, &reused);
        const auto first = Clock::now();
        std::string answer;
        int count = 0;
        for (;;) {
            if (token < 0 || token >= llama_vocab_n_tokens(vocab)) throw std::runtime_error("decode");
            if (token == speech_eos || llama_vocab_is_eog(vocab, token)) break;
            if (++count > (spoken ? 6 : 128)) throw std::length_error("output");
            answer += common_token_to_piece(vocab, token);
            if (spoken && answer.find_first_not_of("0123456789 \n\t\r") != std::string::npos) break;
            token = desk_decode(token);
        }
        const auto peak = desk_reset(agent);
        if (peak <= 0) throw std::runtime_error("reset");
        const int64_t encoding = std::chrono::duration_cast<std::chrono::milliseconds>(encoded - start).count();
        json result = {{"text",answer}, {"prefill",p.size()}, {"images",images.size()}, {"audio_tokens",audio_tokens},
                {"layers",layers}, {"backend","apxinf-metal"}, {"selector","apxinf-mlx"}, {"mlx_peak_mib",peak},
                {"encode_ms",encoding}, {"prefill_ms",std::chrono::duration_cast<std::chrono::milliseconds>(first - encoded).count()},
                {"decode_ms",elapsed(first)}, {"generated",count}};
        if (agent) {
            result["frame_hit"] = frame_hit;
            result["chunks_reused"] = chunks_reused;
            result["kv_rows_reused"] = reused;
            result["visual_rows"] = prefix;
        }
        return result;
    }
};

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    try {
        common_init();
        llama_backend_init();
        Engine model(argv[1]);
        std::string line;
        while (std::getline(std::cin, line)) {
            json result;
            try {
                result = model.run(json::parse(line));
            } catch (const std::length_error &e) {
                model.clear_frame();
                result = {{"limit",e.what()}};
            }
            std::cout.flush();
            std::cerr << "\nDESK_RESULT " << result.dump() << std::endl;
        }
    } catch (const std::exception &e) {
        std::cerr << "\nDESK_FAILURE " << e.what() << std::endl;
        return 3;
    }
}
