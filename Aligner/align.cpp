#include "whisper.cpp"
#include <fstream>
#include <iostream>
#include <sstream>

struct Row { double from, to; std::vector<std::string> words; std::vector<std::vector<whisper_token>> tokens; std::vector<double> at; double score = 0; };

static bool read_wav(const char * path, std::vector<float> & out) {
    std::ifstream f(path, std::ios::binary);
    std::vector<char> d((std::istreambuf_iterator<char>(f)), {});
    if (d.size() < 46 || memcmp(d.data(), "RIFF", 4) != 0) return false;
    size_t n = (d.size() - 44) / 2;
    out.resize(n);
    for (size_t i = 0; i < n; i++) { int16_t v; memcpy(&v, d.data() + 44 + i * 2, 2); out[i] = v / 32768.0f; }
    return true;
}

static void quiet(ggml_log_level, const char *, void *) {}

static bool solve(whisper_context * ctx, std::vector<Row> & rows, size_t a, size_t b, const std::vector<float> & pcm, double origin, const char * lang, int threads) {
    whisper_state * st = ctx->state;
    const size_t begin = (size_t) std::max(0.0, origin * 16000);
    std::vector<float> part(16000 * 30, 0.0f);
    if (begin < pcm.size()) std::copy(pcm.begin() + begin, pcm.begin() + std::min(pcm.size(), begin + part.size()), part.begin());
    if (whisper_pcm_to_mel(ctx, part.data(), (int) part.size(), threads) != 0 || whisper_encode(ctx, 0, threads) != 0) return false;

    std::vector<whisper_token> tokens = { whisper_token_sot(ctx) };
    if (whisper_is_multilingual(ctx)) { tokens.push_back(whisper_token_lang(ctx, whisper_lang_id(lang))); tokens.push_back(whisper_token_transcribe(ctx)); }
    tokens.push_back(whisper_token_not(ctx));
    std::vector<std::pair<size_t, size_t>> span;
    for (size_t i = a; i < b; i++) {
        size_t s = tokens.size();
        for (auto & w : rows[i].tokens) tokens.insert(tokens.end(), w.begin(), w.end());
        span.push_back({ s, tokens.size() });
    }
    tokens.push_back(whisper_token_eot(ctx));
    whisper_kv_cache_clear(st->kv_self);
    whisper_batch_prep_legacy(st->batch, tokens.data(), (int) tokens.size(), 0, 0);
    whisper_kv_cache_seq_rm(st->kv_self, 0, 0, -1);
    if (!whisper_decode_internal(*ctx, *st, st->batch, threads, true, nullptr, nullptr) || !st->aheads_cross_QKs) return false;

    auto * q = st->aheads_cross_QKs;
    const int T = (int) q->ne[0], F = (int) q->ne[1], H = (int) q->ne[2];
    std::vector<float> raw((size_t) T * F * H), w((size_t) T * F, 0.0f), tmp((size_t) T * F);
    ggml_backend_tensor_get(q, raw.data(), 0, raw.size() * sizeof(float));
    for (int h = 0; h < H; h++) {
        for (int f = 0; f < F; f++) {
            const float * r = raw.data() + (size_t) T * (f + (size_t) F * h);
            double m = 0, v = 0;
            for (int t = 0; t < T; t++) m += r[t];
            m /= T;
            for (int t = 0; t < T; t++) v += (r[t] - m) * (r[t] - m);
            v = sqrt(v / T) + 1e-9;
            for (int t = 0; t < T; t++) tmp[(size_t) t * F + f] = (float) ((r[t] - m) / v);
        }
        for (int t = 0; t < T; t++) for (int f = 0; f < F; f++) {
            float k[7];
            for (int i = 0; i < 7; i++) k[i] = tmp[(size_t) t * F + std::min(F - 1, std::max(0, f + i - 3))];
            std::nth_element(k, k + 3, k + 7);
            w[(size_t) t * F + f] += k[3] / H;
        }
    }
    for (size_t i = a; i < b; i++) {
        Row & row = rows[i];
        const int t0 = (int) span[i - a].first, n = (int) (span[i - a].second - span[i - a].first);
        const int f0 = std::max(0, (int) ((row.from - origin) * 50)), f1 = std::min(F, (int) ((row.to - origin) * 50));
        const int m = f1 - f0;
        if (n < 1 || m < n) continue;
        const float blank = 0.6f;
        const int S = n + 2;
        std::vector<float> c((size_t) S * m, -1e30f);
        std::vector<char> from((size_t) S * m, 0);
        auto score = [&](int k, int f) { return k == 0 || k == n + 1 ? blank : w[(size_t) (t0 + k - 1) * F + f0 + f]; };
        c[0] = score(0, 0);
        c[(size_t) m] = score(1, 0);
        for (int f = 1; f < m; f++) for (int k = 0; k < S; k++) {
            float best = c[(size_t) k * m + f - 1]; char d = 0;
            if (k > 0 && c[(size_t) (k - 1) * m + f - 1] > best) { best = c[(size_t) (k - 1) * m + f - 1]; d = 1; }
            if (best > -1e29f) c[(size_t) k * m + f] = best + score(k, f);
            from[(size_t) k * m + f] = d;
        }
        std::vector<int> first(n, 0);
        int k = c[(size_t) (n + 1) * m + m - 1] > c[(size_t) n * m + m - 1] ? n + 1 : n;
        double sum = 0; int used = 0;
        for (int f = m - 1; f >= 0; f--) {
            if (k > 0 && k <= n) { sum += score(k, f); used++; first[k - 1] = f; }
            if (f > 0 && from[(size_t) k * m + f]) k--;
        }
        row.score = used ? sum / used : 0;
        int t = 0;
        for (auto & word : row.tokens) { row.at.push_back(origin + (f0 + first[t]) / 50.0); t += (int) word.size(); }
    }
    return true;
}

int main(int argc, char ** argv) {
    if (argc < 6) { fprintf(stderr, "lyric-align model preset audio.wav lines.tsv lang [threads]\n"); return 2; }
    whisper_log_set(quiet, nullptr);
    auto p = whisper_context_default_params();
    p.use_gpu = false; p.flash_attn = false; p.dtw_token_timestamps = true;
    p.dtw_aheads_preset = !strcmp(argv[2], "medium") ? WHISPER_AHEADS_MEDIUM : !strcmp(argv[2], "base") ? WHISPER_AHEADS_BASE : WHISPER_AHEADS_SMALL;
    whisper_context * ctx = whisper_init_from_file_with_params(argv[1], p);
    std::vector<float> pcm;
    if (!ctx || !read_wav(argv[3], pcm)) return 1;
    const int threads = argc > 6 ? atoi(argv[6]) : 4;
    std::vector<Row> rows;
    std::ifstream in(argv[4]);
    for (std::string line; std::getline(in, line);) {
        std::stringstream s(line); Row r; std::string w;
        if (!(s >> r.from >> r.to)) return 2;
        while (s >> w) {
            r.words.push_back(w);
            std::vector<whisper_token> t(64);
            int n = whisper_tokenize(ctx, (" " + w).c_str(), t.data(), (int) t.size());
            if (n < 1) { n = 1; t[0] = whisper_token_not(ctx) - 1; n = whisper_tokenize(ctx, " a", t.data(), 64); }
            t.resize(n); r.tokens.push_back(t);
        }
        rows.push_back(r);
    }
    for (size_t a = 0; a < rows.size();) {
        const double origin = std::max(0.0, rows[a].from - 0.5);
        size_t b = a, count = 0;
        while (b < rows.size()) {
            size_t n = 0; for (auto & w : rows[b].tokens) n += w.size();
            if (b > a && (rows[b].to - origin > 29.5 || count + n > 200)) break;
            count += n; b++;
        }
        if (count <= 400 && !solve(ctx, rows, a, b, pcm, origin, argv[5], threads)) return 1;
        a = b;
    }
    for (auto & r : rows) { printf("%.3f", r.score); for (double t : r.at) printf(" %.2f", t); printf("\n"); }
    whisper_free(ctx);
}
