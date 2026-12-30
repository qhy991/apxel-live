#pragma once
#include "unicode.h"
#include <condition_variable>
#include <cstdio>
#include <sys/file.h>
#include <unistd.h>
#include <fcntl.h>

// The inference worker owns both the decoder and the native speech context.
// stdout carries length-prefixed JSON followed by the indicated 24 kHz PCM.
struct DuplexOutput {
    int fd = dup(STDOUT_FILENO);
    DuplexOutput() {
        if (fd < 0 || dup2(STDERR_FILENO, STDOUT_FILENO) < 0) throw std::runtime_error("output pipe");
    }
    ~DuplexOutput() { close(fd); }
    void send(const void *bytes, size_t size) {
        auto data = static_cast<const char *>(bytes);
        while (size) {
            auto n = write(fd,data,size);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) throw std::runtime_error("closed output");
            data += n; size -= n;
        }
    }
    void packet(json meta, const std::vector<int16_t> &pcm = {}) {
        meta["samples"] = pcm.size();
        auto text = meta.dump();
        uint32_t n = uint32_t(text.size());
        send(&n,sizeof(n));
        send(text.data(),n);
        send(pcm.data(),pcm.size()*2);
    }
};

struct SpeechBoundary {
    std::mutex lock;
    std::condition_variable available;
    int64_t id = 0;
    bool final = false;
    std::vector<int16_t> audio;
    void produced(int index, const std::vector<float> &samples, bool end) {
        std::lock_guard guard(lock);
        id = id == 0 && index > 0 && samples.size() <= 192000 ? index : -1;
        final = end;
        if (id > 0) {
            audio.resize(samples.size());
            for (size_t i=0; i<samples.size(); ++i) {
                if (!std::isfinite(samples[i])) { id = -1; break; }
                audio[i] = int16_t(std::lrint(std::clamp(samples[i]*32768.f,-32768.f,32767.f)));
            }
        }
        available.notify_one();
    }
};

static void duplex(const std::string &root, const std::string &ref, const char *lockPath) {
    DuplexOutput output;
    // Same advisory lock as voice.py. Held until this one-purpose subprocess exits.
    int lease = open(lockPath,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);
    if (lease < 0) throw std::runtime_error("session lock");
    if (flock(lease,LOCK_EX|LOCK_NB) != 0) {
        output.packet({{"event","busy"}});
        return;
    }
    setenv("OMNI_LLM_WARMUP","0",1);
    constexpr int batch = 128;
    Worker worker(root,batch);
    common_params params;
    params.model.path = root+"/MiniCPM-o-5_5-Q4_K_M.gguf";
    params.apm_model = root+"/audio/MiniCPM-o-5_5-audio-F16.gguf";
    params.tts_model = root+"/tts/MiniCPM-o-5_5-tts-F16.gguf";
    params.n_ctx = context;
    params.n_batch = batch;
    params.n_ubatch = batch;
    params.cpuparams.n_threads = threads;
    params.n_gpu_layers = worker.cpuDecoder ? 0 : -1;
    params.sampling.seed = 42;
    SpeechBoundary unit;
    std::unique_ptr<omni_context,decltype(&omni_free)> ctx(
        omni_init(&params,1,true,root+"/tts",worker.cpuDecoder?0:-1,"gpu:0",
                  true,worker.model.get(),worker.ctx.get(),"",omni::OmniVersion::Auto,false,root+"/token2wav-gguf",5),
        omni_free);
    if (!ctx || ctx->version != omni::OmniVersion::O5 || !ctx->ctx_audio || !ctx->ctx_tts_llama ||
        !ctx->token2wav_initialized || !ctx->duplex_slot_protocol || ctx->ctx_llama != worker.ctx.get())
        throw std::runtime_error("incomplete O5 native speech");
    ctx->async = true;
    ctx->sliding_window_config.mode = "off";
    ctx->duplex_unit_cb = [&](int id, const std::vector<float> &pcm, bool end) { unit.produced(id,pcm,end); };
    ctx->live_system_prompt = "你是本机助手。用一句简短中文回答，不声称已操作电脑。";
    if (!omni_duplex_session_begin(ctx.get(),ref,"")) throw std::runtime_error("session start");
    output.packet({{"event","ready"},{"model","MiniCPM-o-5_5-Q4_K_M.gguf"},{"input",16000},{"output",24000}});
    std::array<int16_t,16000> pcm;
    std::array<float,16000> samples;
    std::string pending;
    int64_t seq = 0;
    while (true) {
        const int op = std::cin.get();
        if (op == EOF || op == 'E') break;
        if (op == 'X') {
            const bool cut = omni_duplex_cut_reply(ctx.get());
            output.packet({{"event",cut?"cut":"reset"},{"seq",seq}});
            if (!cut) break;
            ctx->force_listen_next.store(true);
            pending.clear();
            continue;
        }
        if (op!='A' || !std::cin.read((char*)pcm.data(),sizeof(pcm))) throw std::runtime_error("audio frame");
        if (ctx->n_past > context-128) { output.packet({{"event","full"}}); break; }
        for (size_t i=0; i<pcm.size(); ++i) samples[i]=pcm[i]/32768.f;
        ctx->live_skip_startup = seq >= 1;
        const auto started = Clock::now();
        const auto id = omni_duplex_push_pcm(ctx.get(),samples.data(),int(samples.size()),++seq);
        OmniDuplexFrameResult frame;
        if (id<=0 || !omni_duplex_wait_next_frame(ctx.get(),&frame,300000) ||
            !frame.ok || frame.frame_id!=id || frame.user_seq!=seq) throw std::runtime_error("frame result");
        std::unique_lock guard(unit.lock);
        if (!unit.available.wait_for(guard,std::chrono::seconds(120),[&]{ return unit.id!=0; }) || unit.id!=id)
            throw std::runtime_error("speech boundary");
        auto text = frame.is_speak ? pending + frame.text : std::string();
        pending.clear();
        if (!text.empty() && !common_utf8_is_complete(text)) {
            size_t i=text.size()-1;
            while (i && (text[i]&0xc0)==0x80) --i;
            pending = text.substr(i);
            text.resize(i);
        }
        output.packet({{"event",frame.is_speak?"speak":"listen"},{"seq",seq},{"text",text},
                       {"final",unit.final},{"ms",ms(started)}},unit.audio);
        unit.id=0;
    }
    omni_duplex_session_end(ctx.get());
}
