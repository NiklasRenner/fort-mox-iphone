#include "models.h"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <numeric>
#include <stdexcept>

namespace fortmox {
namespace {

Ort::Env& environment() {
    static Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "fortmox");
    return env;
}

Ort::Session open(const std::string& path, int threads) {
    Ort::SessionOptions options;
    options.SetIntraOpNumThreads(threads);
    return Ort::Session(environment(), path.c_str(), options);
}

constexpr float MEAN[] = {.485f, .456f, .406f}, DEVIATION[] = {.229f, .224f, .225f};

}  // namespace

Model::Model(const std::string& path, int threads) : session(open(path, threads)) {
    Ort::AllocatorWithDefaultOptions memory;
    for (size_t i = 0; i < session.GetInputCount(); i++) inputs.emplace_back(session.GetInputNameAllocated(i, memory).get());
    for (size_t i = 0; i < session.GetOutputCount(); i++) outputs.emplace_back(session.GetOutputNameAllocated(i, memory).get());
    half = session.GetInputTypeInfo(0).GetTensorTypeAndShapeInfo().GetElementType() == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT16;
}

std::string Model::metadata(const char* key) const {
    Ort::AllocatorWithDefaultOptions memory;
    auto value = session.GetModelMetadata().LookupCustomMetadataMapAllocated(key, memory);
    return value ? value.get() : "";
}

std::vector<Model::Output> Model::run(const std::vector<float>& input, const std::vector<int64_t>& shape) {
    auto cpu = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    std::vector<Ort::Float16_t> halves;
    Ort::Value tensor{nullptr};
    if (half) {
        halves.reserve(input.size());
        for (float v : input) halves.emplace_back(v);
        tensor = Ort::Value::CreateTensor<Ort::Float16_t>(cpu, halves.data(), halves.size(), shape.data(), shape.size());
    } else {
        tensor = Ort::Value::CreateTensor<float>(cpu, const_cast<float*>(input.data()), input.size(), shape.data(), shape.size());
    }
    const char* in[] = {inputs[0].c_str()};
    std::vector<const char*> out;
    for (auto& o : outputs) out.push_back(o.c_str());
    auto values = session.Run(Ort::RunOptions{nullptr}, in, &tensor, 1, out.data(), out.size());

    std::vector<Output> result;
    for (auto& v : values) {
        auto info = v.GetTensorTypeAndShapeInfo();
        Output o{info.GetShape(), std::vector<float>(info.GetElementCount())};
        if (info.GetElementType() == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) {
            std::copy_n(v.GetTensorData<float>(), o.values.size(), o.values.begin());
        } else if (info.GetElementType() == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT16) {
            auto* p = v.GetTensorData<Ort::Float16_t>();
            std::transform(p, p + o.values.size(), o.values.begin(), [](Ort::Float16_t f) { return f.ToFloat(); });
        } else {
            throw std::runtime_error("unexpected model output type");
        }
        result.push_back(std::move(o));
    }
    return result;
}

Corners findCorners(Model& model, const cv::Mat& photo) {
    constexpr int SIDE = 640;
    cv::Mat small;
    cv::resize(photo, small, {SIDE, SIDE});
    std::vector<float> input(3 * SIDE * SIDE);
    for (int y = 0; y < SIDE; y++) {
        auto* row = small.ptr<cv::Vec3b>(y);
        for (int x = 0; x < SIDE; x++)
            for (int c = 0; c < 3; c++) input[(c * SIDE + y) * SIDE + x] = row[x][2 - c] / 255.f;
    }
    auto out = model.run(input, {1, 3, SIDE, SIDE});
    auto& scores = out[0].values;
    size_t best = std::max_element(scores.begin(), scores.end()) - scores.begin();
    Corners found{scores[best], {}};
    for (int i = 0; i < 4; i++)
        found.points.emplace_back(out[2].values[best * 8 + i * 2] * photo.cols, out[2].values[best * 8 + i * 2 + 1] * photo.rows);
    return found;
}

std::vector<std::vector<float>> fingerprints(Model& model, const std::vector<cv::Mat>& pictures) {
    constexpr int W = 320, H = 448;
    std::vector<float> input(pictures.size() * 3 * W * H);
    for (size_t i = 0; i < pictures.size(); i++) {
        cv::Mat small;
        cv::resize(pictures[i], small, {W, H}, 0, 0, cv::INTER_AREA);
        float* to = input.data() + i * 3 * W * H;
        for (int y = 0; y < H; y++) {
            auto* row = small.ptr<cv::Vec3b>(y);
            for (int x = 0; x < W; x++)
                for (int c = 0; c < 3; c++) to[(c * H + y) * W + x] = (row[x][2 - c] / 255.f - MEAN[c]) / DEVIATION[c];
        }
    }
    auto out = model.run(input, {(int64_t)pictures.size(), 3, H, W});
    size_t length = out[0].values.size() / pictures.size();
    std::vector<std::vector<float>> result;
    for (size_t i = 0; i < pictures.size(); i++) {
        auto from = out[0].values.begin() + i * length;
        std::vector<float> v(from, from + length);
        float size = std::sqrt(std::inner_product(v.begin(), v.end(), v.begin(), 0.f));
        for (float& f : v) f /= size;
        result.push_back(std::move(v));
    }
    return result;
}

Index::Index(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    char magic[4];
    uint32_t count = 0, size = 0;
    file.read(magic, 4).read((char*)&count, 4).read((char*)&size, 4);
    if (!file || std::string(magic, 4) != "FMX1") throw std::runtime_error("not a fingerprint index: " + path);
    length = size;
    std::string ids(count * 36ul, 0);
    scales.resize(count);
    values.resize(count * length);
    file.read(ids.data(), ids.size()).read((char*)scales.data(), count * 4ul).read((char*)values.data(), values.size());
    if (!file) throw std::runtime_error("fingerprint index is cut off: " + path);
    keys.reserve(count);
    for (uint32_t i = 0; i < count; i++) keys.push_back(ids.substr(i * 36ul, 36));
}

std::vector<Index::Hit> Index::nearest(const std::vector<float>& query, size_t count, const std::vector<char>& hidden) const {
    // the query in 16 bits keeps the sum exact enough and lets the compiler use wide integer instructions
    float most = 0;
    for (float f : query) most = std::max(most, std::abs(f));
    std::vector<int16_t> q(length);
    for (size_t i = 0; i < length; i++) q[i] = (int16_t)std::lround(query[i] / most * 32767);
    std::vector<Hit> hits(keys.size());
    for (size_t r = 0; r < keys.size(); r++) {
        const int8_t* v = values.data() + r * length;
        int32_t sum = 0;
        for (size_t i = 0; i < length; i++) sum += ((int32_t)q[i] * v[i]) >> 2;
        hits[r] = {r, hidden.empty() || !hidden[r] ? sum * 4.f * scales[r] * most / 32767 : -2.f};
    }
    count = std::min(count, hits.size());
    std::partial_sort(hits.begin(), hits.begin() + count, hits.end(), [](auto& a, auto& b) { return a.similarity > b.similarity; });
    hits.resize(count);
    return hits;
}

}  // namespace fortmox
