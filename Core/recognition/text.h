#pragma once
#include "models.h"
#include "recognition.h"

#include <array>
#include <map>
#include <string>
#include <vector>

namespace fortmox {

struct Line {
    std::string text;
    double confidence;
};

/// Reads printed lines with PaddleOCR's English models.
class TextReader {
public:
    TextReader(const std::string& finder, const std::string& reader, int threads);
    /// Pictures whose shorter side is under `shortest` are enlarged to it first, so small print can be found.
    std::vector<Line> read(const cv::Mat& bgr, int shortest = 736);

private:
    std::vector<cv::RotatedRect> findLines(const cv::Mat& bgr, int shortest);
    Model finder, reader;
    std::vector<std::string> letters;
};

/// Lower-case a-z and 0-9 only.
std::string plainLetters(const std::string& text);

/// The card names that lines of text could be, best first.
class NameMatcher {
public:
    explicit NameMatcher(const std::map<std::string, std::vector<std::string>>& keys);
    std::vector<ReadName> match(const std::string& line, size_t limit) const;
    std::vector<ReadName> match(const std::vector<Line>& lines) const;

private:
    struct Key {
        std::string letters;
        const std::vector<std::string>* names;
        std::array<uint8_t, 36> counts;
    };
    const std::map<std::string, std::vector<std::string>>& exact;
    std::vector<Key> keys;
};

}  // namespace fortmox
