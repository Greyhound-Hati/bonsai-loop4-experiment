// Independent Bonsai Loop Lab experiment. Included into the pinned llama-hparams.h.
#include <cstdlib>
#include <sstream>
#include <locale>
#include <stdexcept>
#include <string>
#include <vector>
#include <limits>

namespace bonsai_lab {
struct visit {
    uint32_t physical = 0;
    uint32_t pass = 0;
    float strength = 1.0f;
    float contrast = 0.0f;
    bool euler = false;
    bool first = false;
    bool last = false;
    bool final_pass = false;
};
struct plan {
    uint32_t count = 0; // zero means completely disabled
    std::array<visit, LLAMA_MAX_LAYERS> visits{};
};
inline std::vector<std::string> split(const std::string & s, char delimiter) {
    std::vector<std::string> result;
    size_t pos = 0;
    while (true) {
        const auto end = s.find(delimiter, pos);
        result.push_back(s.substr(pos, end == std::string::npos ? end : end - pos));
        if (result.back().empty()) throw std::invalid_argument("Bonsai plan: empty field");
        if (end == std::string::npos) return result;
        pos = end + 1;
    }
}
inline uint32_t index(const std::string & s) {
    uint32_t n = 0;
    for (char c : s) {
        if (c < '0' || c > '9' || n > 63) throw std::invalid_argument("Bonsai plan: invalid index");
        n = n * 10 + uint32_t(c - '0');
    }
    if (s.empty() || n > 63) throw std::invalid_argument("Bonsai plan: index outside 0..63");
    return n;
}
inline float fraction(const std::string & s) {
    std::istringstream input(s);
    input.imbue(std::locale::classic());
    float n = 0;
    input >> std::noskipws >> n;
    if (!input || input.peek() != std::char_traits<char>::eof() || !std::isfinite(n) || n < 0 || n > 1)
        throw std::invalid_argument("Bonsai plan: expected finite fraction in [0,1]");
    return n;
}
// Wire protocol v1: sorted first:last:R|E:strength,strength:contrast;...
// A profile is validated separately by the launcher. Independently validate here.
inline plan parse(const std::string & wire) {
    plan p;
    if (wire.empty()) return p;
    uint32_t next = 0;
    auto push = [&](visit v) {
        if (p.count >= LLAMA_MAX_LAYERS) throw std::invalid_argument("Bonsai plan exceeds LLAMA_MAX_LAYERS");
        p.visits[p.count++] = v;
    };
    for (const auto & block : split(wire, ';')) {
        auto f = split(block, ':');
        if (f.size() != 5) throw std::invalid_argument("Bonsai plan: expected five fields");
        const uint32_t first = index(f[0]), last = index(f[1]);
        if (first < next || last < first || (f[2] != "R" && f[2] != "E"))
            throw std::invalid_argument("Bonsai plan: overlapping/unsorted range or invalid mode");
        const auto strengths = split(f[3], ',');
        const float contrast = fraction(f[4]);
        if (strengths.size() < 2 || strengths.size() > LLAMA_MAX_LAYERS ||
            (f[2] == "R" && fraction(strengths[0]) != 1.0f))
            throw std::invalid_argument("Bonsai plan: at least two passes; residual first pass must be 1");
        while (next < first) { visit v; v.physical = next++; push(v); }
        for (size_t pass = 0; pass < strengths.size(); ++pass) {
            for (uint32_t i = first; i <= last; ++i) {
                visit v;
                v.physical = i; v.pass = uint32_t(pass); v.strength = fraction(strengths[pass]);
                v.euler = f[2] == "E"; v.first = i == first; v.last = i == last;
                v.final_pass = pass + 1 == strengths.size(); v.contrast = contrast;
                push(v);
            }
        }
        next = last + 1;
    }
    while (next < 64) { visit v; v.physical = next++; push(v); }
    return p;
}
inline uint32_t graph_budget(uint32_t base, uint32_t count) {
    if (!count) return base;
    // Scale existing conservative budget by logical depth; reserve eight extra
    // graph nodes/visit plus row alignment. No guarantee of available memory.
    const uint64_t n = (uint64_t(base) * count + 63) / 64 + uint64_t(count) * 8;
    if (n > uint64_t(std::numeric_limits<int32_t>::max())) throw std::overflow_error("Bonsai graph node budget overflow");
    return uint32_t(n);
}
} // namespace bonsai_lab
