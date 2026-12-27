#pragma once
#include <onnxruntime_cxx_api.h>
#include <opencv2/core.hpp>
#include <string>
#include <vector>

namespace fortmox {

/// Red, green and blue as the models learned them: less the mean, by the deviation.
inline constexpr float MEAN[] = {.485f, .456f, .406f}, DEVIATION[] = {.229f, .224f, .225f};

/// A model with one picture-like input. Takes and returns 32-bit numbers, also when the model itself works in 16 bits.
class Model {
public:
    struct Output {
        std::vector<int64_t> shape;
        std::vector<float> values;
    };
    Model(const std::string& path, int threads);
    std::vector<Output> run(const std::vector<float>& input, const std::vector<int64_t>& shape);
    std::string metadata(const char* key) const;

private:
    Ort::Session session;
    std::vector<std::string> inputs, outputs;
    bool half = false;
};

/// The card's corners in the photo, with how sure the model is that there is a card.
struct Corners {
    float score;
    std::vector<cv::Point2f> points;
};
Corners findCorners(Model& model, const cv::Mat& photo);

/// 256 numbers per picture, scaled to length 1.
std::vector<std::vector<float>> fingerprints(Model& model, const std::vector<cv::Mat>& pictures);

/// The shipped fingerprints, one byte per number.
class Index {
public:
    explicit Index(const std::string& path);
    struct Hit {
        size_t row;
        float similarity;
    };
    std::vector<Hit> nearest(const std::vector<float>& query, size_t count, const std::vector<char>& hidden) const;
    const std::string& key(size_t row) const { return keys[row]; }
    size_t size() const { return keys.size(); }

private:
    std::vector<std::string> keys;
    std::vector<float> scales;
    std::vector<int8_t> values;
    size_t length = 0;
};

}  // namespace fortmox
