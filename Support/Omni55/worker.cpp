// One offline MiniCPM-o 5.5 session. No browser, tool execution or network endpoint.
#include "omni.h"
#include "audition.h"
#include "common.h"
#include "vision.h"
#include "nlohmann/json.hpp"
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <sys/sysctl.h>

using json = nlohmann::json;
using Clock = std::chrono::steady_clock;
static constexpr int width = 2048, threads = 4, context = 2048;
static int64_t ms(Clock::time_point t) {
    return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now() - t).count();
}

struct Media {
    std::string path;
    std::unique_ptr<vision_ctx, decltype(&vision_free)> vision{nullptr, vision_free};
    std::unique_ptr<audition_ctx, decltype(&audition_free)> audio{nullptr, audition_free};

    explicit Media(const std::string &root) : path(root) {}

    std::vector<float> image(const std::string &dir, int &h, int &w) {
        if (!vision) {
            vision.reset(vision_init((path + "/vision/MiniCPM-o-5_5-vision-F16.gguf").c_str(),
                                     {true, GGML_LOG_LEVEL_WARN, nullptr}));
            if (!vision || vision_n_mmproj_embd(vision.get()) != width) throw std::runtime_error("vision model");
            vision_set_max_slice_nums(vision.get(), 1);
        }
        std::ifstream in(dir + "/in_0001.jpg", std::ios::binary | std::ios::ate);
        const auto size = in.tellg();
        if (size <= 0 || size > 16*1024*1024) throw std::runtime_error("image size");
        std::vector<unsigned char> data(static_cast<size_t>(size));
        vision_image_u8_ptr img(vision_image_u8_init());
        if (!in.seekg(0).read(reinterpret_cast<char *>(data.data()), size) || !img ||
            !vision_image_load_from_bytes(data.data(), data.size(), img.get())) throw std::runtime_error("image");
        std::vector<std::vector<float>> chunks;
        vision_image_plan plan;
        if (!vision_image_packed_encode(vision.get(), threads, img.get(), chunks, &plan) ||
            chunks.size() != 1 || plan.chunks.size() != 1) throw std::runtime_error("image projection");
        // A 14px patch with the 4x projector occupies one 56px cell in the O5 canvas.
        h = plan.chunks[0].ny / 56;
        w = plan.chunks[0].nx / 56;
        if (h <= 0 || w <= 0 || h*w != plan.total_tokens_out || chunks[0].size() != size_t(h*w)*width)
            throw std::runtime_error("image grid");
        return std::move(chunks[0]);
    }

    std::vector<float> speech(const std::string &dir) {
        if (!audio) {
            audio.reset(audition_init((path + "/audio/MiniCPM-o-5_5-audio-F16.gguf").c_str(), {true,GGML_LOG_LEVEL_WARN}));
            if (!audio || audition_n_mmproj_embd(audio.get()) != width) throw std::runtime_error("audio model");
        }
        audition_whisper_clear_kv_cache(audio.get());
        std::unique_ptr<omni_embed,decltype(&omni_embed_free)> p(
            omni_audio_embed_make_with_filename(audio.get(), threads, dir+"/in_0001.wav"), omni_embed_free);
        if (!p || !p->embed || p->n_pos <= 0 || p->n_pos > context) throw std::runtime_error("speech projection");
        return {p->embed, p->embed + p->n_pos*width};
    }
};

struct Input {
    const llama_model *model;
    std::vector<float> rows;
    using Position = std::array<llama_pos,3>;
    std::vector<Position> pos;
    llama_pos cursor = 0;

    explicit Input(const llama_model *m) : model(m) {}
    void text(const std::string &s, bool special = true) {
        const auto ids = common_tokenize(llama_model_get_vocab(model),s,false,special);
        if (ids.empty() || pos.size()+ids.size()>context) throw std::length_error("input");
        const size_t offset = rows.size();
        rows.resize(offset + width*ids.size());
        if (llama_model_token_embd(model,ids.data(),int(ids.size()),rows.data()+offset))
            throw std::runtime_error("text embedding");
        for (size_t i=0; i<ids.size(); ++i, ++cursor) pos.push_back({cursor,cursor,cursor});
    }

    void canvas(const std::vector<float> &pixels, int h, int w) {
        // Text advances diagonally; all cells and the two border tokens share time.
        const auto base = cursor;
        text("<image>");
        if (cursor != base+1) throw std::runtime_error("image marker");
        pos.back() = {base,base-1,base-1};
        for (int y=0;y<h;++y) for (int x=0;x<w;++x) pos.push_back({base,base+y,base+x});
        rows.insert(rows.end(), pixels.begin(),pixels.end());
        text("</image>");
        if (cursor != base+2) throw std::runtime_error("image marker");
        pos.back() = {base,base+h,base+w};
        cursor = base + std::max(h,w)+1;
    }

    void prefill(llama_context *ctx) {
        const size_t count = pos.size();
        if (count > context || rows.size()!=count*width) throw std::length_error("input");
        std::vector<llama_pos> packed(4*count,0);
        for (size_t j=0;j<count;++j)
            for (int a=0;a<3;++a) packed[a*count+j] = pos[j][a];
        llama_batch b{};
        b.n_tokens = int(count);
        b.embd = rows.data();
        b.pos = packed.data();
        if (llama_decode(ctx,b)) throw std::runtime_error("prefill");
    }
};

struct Worker {
    Media media;
    std::unique_ptr<llama_model,decltype(&llama_model_free)> model{nullptr,llama_model_free};
    std::unique_ptr<llama_context,decltype(&llama_free)> ctx{nullptr,llama_free};
    const llama_vocab *vocab;
    llama_token speechEnd;
    bool cpuDecoder = true;
    explicit Worker(const std::string &root, int batch=context) : media(root) {
        // This Q4_K_M checkpoint lacks les.moe.layout. Map experts on demand, never
        // use the duplex slot-bank settings or prefetch the entire 21 GB on a 16 GB Mac.
        setenv("LLAMA_PREFETCH_LIMIT","0",1);
        auto p=llama_model_default_params();
        p.use_mmap=true;
        p.use_mlock=false;
        p.use_extra_bufts=false;
        p.moe_slot_bank=0;
        p.moe_decode_window=0;
        p.moe_prefill_resident=0;
        // A Metal mapping spans the first through last tensor, including the
        // interleaved experts. Small Macs need a file-backed CPU decoder.
        uint64_t ram=0;
        size_t length=sizeof(ram);
        cpuDecoder = sysctlbyname("hw.memsize",&ram,&length,nullptr,0) != 0 || ram < (32ULL<<30);
        static ggml_backend_dev_t noGPU[]={nullptr};
        static const llama_model_tensor_buft_override overrides[]={llm_ffn_exps_cpu_override(),{nullptr,nullptr}};
        if (cpuDecoder) {
            p.devices=noGPU;
            p.n_gpu_layers=0;
        } else {
            p.tensor_buft_overrides=overrides;
            p.n_gpu_layers=99;
        }
        model.reset(llama_model_load_from_file((root+"/MiniCPM-o-5_5-Q4_K_M.gguf").c_str(),p));
        if (!model) throw std::runtime_error("model load");
        vocab=llama_model_get_vocab(model.get());
        char name[64]{};
        llama_model_meta_val_str(model.get(),"general.name",name,sizeof(name));
        if (std::string(name)!="MiniCPM-o-5_5" || llama_model_n_layer(model.get())!=40 ||
            llama_model_n_embd(model.get())!=width || llama_n_pos_per_embd(model.get())!=4 ||
            llama_vocab_n_tokens(vocab)!=248168) throw std::runtime_error("wrong model");
        auto end=common_tokenize(vocab,"<|tts_eos|>",false,true);
        if (end.size()!=1) throw std::runtime_error("speech end");
        speechEnd=end.front();
        auto cp=llama_context_default_params();
        cp.n_ctx=context; cp.n_batch=batch; cp.n_ubatch=std::min(batch,512);
        if (cpuDecoder) {
            cp.offload_kqv=false;
            cp.op_offload=false;
        }
        cp.n_threads=threads; cp.n_threads_batch=threads;
        ctx.reset(llama_init_from_model(model.get(),cp));
        if (!ctx) throw std::runtime_error("model context");
    }
    json run(const json &req) {
        const auto start=Clock::now();
        llama_memory_clear(llama_get_memory(ctx.get()),true);
        const std::string dir=req.at("directory");
        Input in(model.get());
        in.text("<|im_start|>user\n<image_id>0</image_id>");
        int h=0,w=0;
        auto pixels=media.image(dir,h,w);
        in.canvas(pixels,h,w);
        int audio=0;
        if (req.contains("question")) {
            in.text("\n");
            in.text(req.at("question").get<std::string>(),false);
        } else {
            auto features=media.speech(dir);
            audio=int(features.size()/width);
            in.text("\n<|audio_start|>");
            in.rows.insert(in.rows.end(),features.begin(),features.end());
            for (int j=0;j<audio;++j,++in.cursor) in.pos.push_back({in.cursor,in.cursor,in.cursor});
            in.text("<|audio_end|>\n请根据录音，从图片中选择对应的操作。只回答一个编号。没有匹配或取消就回答0。");
        }
        in.text("<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n");
        const auto encode=ms(start);
        const auto pre=Clock::now();
        in.prefill(ctx.get());
        std::string answer;
        int count=0;
        const auto *scores=llama_get_logits_ith(ctx.get(),-1);
        const auto prefill=ms(pre);
        const auto dec=Clock::now();
        for (;;) {
            if (!scores) throw std::runtime_error("missing logits");
            llama_token token=int(std::max_element(scores,scores+llama_vocab_n_tokens(vocab))-scores);
            if (!std::isfinite(scores[token])) throw std::runtime_error("bad logits");
            if (llama_vocab_is_eog(vocab,token) || token==speechEnd) break;
            if (++count>(audio?6:128) || in.pos.size()+count>context) throw std::length_error("output");
            answer+=common_token_to_piece(vocab,token);
            if (audio && answer.find_first_not_of("0123456789 \n\t\r")!=std::string::npos) break;
            llama_batch b=llama_batch_get_one(&token,1);
            b.pos=&in.cursor;
            if (llama_decode(ctx.get(),b)) throw std::runtime_error("decode");
            ++in.cursor;
            scores=llama_get_logits_ith(ctx.get(),-1);
        }
        return {{"model","MiniCPM-o-5_5-Q4_K_M.gguf"},{"layers",llama_model_n_layer(model.get())},
                {"backend","llama.cpp-omni"},{"decoder",cpuDecoder ? "cpu-mmap" : "metal-cpu"},
                {"selector","greedy"},{"images",1},{"audio_tokens",audio},
                {"prefill",in.pos.size()},{"encode_ms",encode},{"prefill_ms",prefill},{"decode_ms",ms(dec)},
                {"generated",count},{"text",answer}};
    }
};

#include "duplex.hpp"

int main(int argc,char **argv) {
    const bool native = argc==5 && std::string(argv[2])=="--duplex";
    if (!native && argc!=2 && argc!=3) return 2;
    try {
        common_init();
        llama_backend_init();
        if (native) { duplex(argv[1],argv[3],argv[4]); return 0; }
        if (argc==3) {
            // Encoder-only diagnostic for machines where the decoder has not arrived.
            Media m(argv[1]); int h=0,w=0;
            auto img=m.image(argv[2],h,w);
            auto ok=[](const std::vector<float>&v){return std::all_of(v.begin(),v.end(),[](float x){return std::isfinite(x);}) && std::any_of(v.begin(),v.end(),[](float x){return x!=0;});};
            if (!ok(img)) throw std::runtime_error("invalid visual rows");
            std::cout<<"vision="<<h<<"x"<<w<<" width="<<width<<std::endl;
            if (std::ifstream(std::string(argv[2])+"/in_0001.wav")) {
                auto wav=m.speech(argv[2]);
                if (!ok(wav)) throw std::runtime_error("invalid audio rows");
                std::cout<<"speech="<<wav.size()/width<<" width="<<width<<std::endl;
            }
            return 0;
        }
        Worker worker(argv[1]);
        std::string line;
        while (std::getline(std::cin,line)) {
            json result;
            try { result=worker.run(json::parse(line)); }
            catch (const std::length_error &e) {result={{"limit",e.what()}};}
            std::cerr<<"\nDESK_RESULT "<<result.dump()<<std::endl;
        }
    } catch(const std::exception &e) {
        std::cerr<<"\nDESK_FAILURE "<<e.what()<<std::endl;
        return 3;
    }
}
