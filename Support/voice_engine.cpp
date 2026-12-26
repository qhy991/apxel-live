#include "omni-impl.h"
#include "omni.h"
#include "audition.h"
#include "common.h"
#include "vision.h"
#include <iostream>
#include <string>
#include <unistd.h>

extern "C" int32_t desk_next_token(const float *, int32_t);

// The worker uses synchronous prefill only. No decoder, speech or chat state is shared.
static void reset(omni_context *ctx) {
    llama_memory_clear(llama_get_memory(ctx->ctx_llama), true);
    audition_whisper_clear_kv_cache(ctx->ctx_audio);
    sliding_window_reset(ctx);
    ctx->n_past = ctx->n_keep = 0;
    ctx->round_start_positions.clear();
    ctx->system_prompt_initialized = false;
}

static std::string select_action(omni_context *ctx) {
    auto *llm = ctx->ctx_llama;
    const auto *vocab = llama_model_get_vocab(llama_get_model(llm));
    auto ids = common_tokenize(llm, std::string("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"), false, true);
    std::string answer;
    // Decode the full vocabulary. A prose answer must never become a digit by masking.
    for (int step = 0; step < 6; ++step) {
        if (llama_decode(llm, llama_batch_get_one(ids.data(), static_cast<int32_t>(ids.size()))) != 0) {
            throw std::runtime_error("decode");
        }
        auto id = desk_next_token(llama_get_logits_ith(llm, -1), llama_vocab_n_tokens(vocab));
        if (id < 0) throw std::runtime_error("apxinf");
        // MiniCPM-o also terminates single-turn text with its own speech EOS.
        if (id == ctx->special_token_tts_eos || llama_vocab_is_eog(vocab, id)) return answer;
        answer += common_token_to_piece(llm, id);
        if (answer.find_first_not_of("0123456789 \n\t\r") != std::string::npos) return "";
        ids.assign(1, id);
    }
    return "";
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    const std::string weights = argv[1];
    common_init();
    llama_log_set(nullptr, nullptr);
    common_params params;
    params.model.path = weights + "/MiniCPM-o-4_5-Q4_K_M.gguf";
    params.vpm_model = weights + "/vision/MiniCPM-o-4_5-vision-F16.gguf";
    params.apm_model = weights + "/audio/MiniCPM-o-4_5-audio-F16.gguf";
    params.n_ctx = 4096;
    params.n_gpu_layers = 99;
    params.sampling.temp = 0;
    params.sampling.seed = 42;
    auto *ctx = omni_init(&params, 2, false, weights + "/tts");
    if (!ctx || !ctx->ctx_audio || !ctx->ctx_vision || !ctx->ctx_llama) return 3;
    ctx->async = false;
    std::string directory;
    while (std::getline(std::cin, directory)) {
        if (directory.empty() || directory.front() != '/' || chdir(directory.c_str())) return 4;
        ctx->ref_audio_path = "in_0000.wav";
        if (!stream_prefill(ctx, "in_0000.wav", "", 0, 4) ||
            !stream_prefill(ctx, "in_0001.wav", "in_0001.jpg", 1, 4)) return 5;
        const auto n = ctx->n_past;
        const auto answer = select_action(ctx);
        reset(ctx);
        if (chdir("/")) return 6;
        std::cout.flush();
        std::cerr << "\nDESK_RESULT apxinf-mlx " << n << " " << answer << "|END|" << std::endl;
    }
    omni_free(ctx);
    return 0;
}
