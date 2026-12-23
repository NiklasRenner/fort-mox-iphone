#include "text.h"

#include "picture_check.h"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>
#include <numeric>
#include <sstream>

namespace fortmox {
namespace {

constexpr float MEAN[] = {.485f, .456f, .406f}, DEVIATION[] = {.229f, .224f, .225f};
constexpr int LINE_HEIGHT = 48, BATCH = 6;
constexpr size_t MOST_LINES = 40;

double distance(cv::Point2f a, cv::Point2f b) { return cv::norm(cv::Point2d(a) - cv::Point2d(b)); }

/// One line cut out straight; tall ones are turned.
cv::Mat cutOut(const cv::Mat& bgr, const cv::RotatedRect& box) {
    cv::Point2f p[4];
    box.points(p);
    std::stable_sort(p, p + 4, [](auto& a, auto& b) { return a.x < b.x; });
    if (p[0].y > p[1].y) std::swap(p[0], p[1]);
    if (p[2].y > p[3].y) std::swap(p[2], p[3]);
    auto topLeft = p[0], bottomLeft = p[1], topRight = p[2], bottomRight = p[3];
    int w = std::max(1, (int)std::max(distance(topLeft, topRight), distance(bottomLeft, bottomRight)));
    int h = std::max(1, (int)std::max(distance(topLeft, bottomLeft), distance(topRight, bottomRight)));
    cv::Mat line = flatten(bgr, {w, h}, {topLeft, topRight, bottomRight, bottomLeft}, cv::INTER_CUBIC, cv::BORDER_REPLICATE);
    if ((double)h / w >= 1.5) cv::rotate(line, line, cv::ROTATE_90_COUNTERCLOCKWISE);
    return line;
}

}  // namespace

TextReader::TextReader(const std::string& finderPath, const std::string& readerPath, int threads)
    : finder(finderPath, threads), reader(readerPath, threads) {
    letters.emplace_back();
    std::istringstream all(reader.metadata("character"));
    for (std::string line; std::getline(all, line);) letters.push_back(line);
    letters.emplace_back(" ");
}

std::vector<cv::RotatedRect> TextReader::findLines(const cv::Mat& bgr, int shortest) {
    int w = bgr.cols, h = bgr.rows, shorter = std::min(w, h);
    double grow = shorter < shortest ? (double)shortest / shorter : 1;
    auto to32 = [&](int side) { return std::max(32, cvRound(side * grow / 32) * 32); };
    int W = to32(w), H = to32(h);
    cv::Mat sized;
    cv::resize(bgr, sized, {W, H});
    std::vector<float> input(3ul * W * H);
    for (int y = 0; y < H; y++) {
        auto* row = sized.ptr<cv::Vec3b>(y);
        for (int x = 0; x < W; x++)
            for (int c = 0; c < 3; c++) input[((size_t)c * H + y) * W + x] = (row[x][c] / 255.f - MEAN[c]) / DEVIATION[c];
    }
    auto out = finder.run(input, {1, 3, H, W});
    cv::Mat likely(H, W, CV_32F, out[0].values.data());
    cv::Mat text = likely > .3f;
    cv::dilate(text, text, cv::Mat::ones(2, 2, CV_8U));
    std::vector<std::vector<cv::Point>> outlines;
    cv::findContours(text, outlines, cv::RETR_LIST, cv::CHAIN_APPROX_SIMPLE);

    std::vector<cv::RotatedRect> lines;
    for (auto& outline : outlines) {
        auto box = cv::minAreaRect(outline);
        if (std::min(box.size.width, box.size.height) < 3) continue;
        cv::Point2f p[4];
        box.points(p);
        auto [left, right] = std::minmax({p[0].x, p[1].x, p[2].x, p[3].x});
        auto [top, bottom] = std::minmax({p[0].y, p[1].y, p[2].y, p[3].y});
        int x0 = std::max(0, (int)left), y0 = std::max(0, (int)top), x1 = std::min(W - 1, (int)right + 1), y1 = std::min(H - 1, (int)bottom + 1);
        if (x1 <= x0 || y1 <= y0) continue;
        cv::Rect around(x0, y0, x1 - x0 + 1, y1 - y0 + 1);
        cv::Mat inside = cv::Mat::zeros(around.size(), CV_8U);
        std::vector<cv::Point> shape;
        for (auto& q : p) shape.emplace_back((int)(q.x - x0), (int)(q.y - y0));
        cv::fillPoly(inside, std::vector<std::vector<cv::Point>>{shape}, 1);
        if (cv::mean(likely(around), inside)[0] < .5) continue;
        double a = box.size.width, b = box.size.height, more = a * b * 1.6 / (2 * (a + b));
        a += 2 * more, b += 2 * more;
        if (std::min(a, b) < 5) continue;
        double sx = (double)w / W, sy = (double)h / H, angle = box.angle * CV_PI / 180;
        bool lying = std::abs(std::cos(angle)) >= std::abs(std::sin(angle));
        lines.emplace_back(cv::Point2f(box.center.x * sx, box.center.y * sy),
                           lying ? cv::Size2f(a * sx, b * sy) : cv::Size2f(a * sy, b * sx), box.angle);
    }
    std::stable_sort(lines.begin(), lines.end(), [](auto& a, auto& b) { return a.size.area() > b.size.area(); });
    if (lines.size() > MOST_LINES) lines.resize(MOST_LINES);
    return lines;
}

std::vector<Line> TextReader::read(const cv::Mat& bgr, int shortest) {
    std::vector<cv::Mat> cuts;
    for (auto& box : findLines(bgr, shortest)) cuts.push_back(cutOut(bgr, box));
    auto shape = [&](size_t i) { return (double)cuts[i].cols / cuts[i].rows; };
    std::vector<size_t> order(cuts.size());
    std::iota(order.begin(), order.end(), 0);
    std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) { return shape(a) < shape(b); });

    std::vector<Line> lines(cuts.size());
    for (size_t start = 0; start < order.size(); start += BATCH) {
        size_t n = std::min<size_t>(BATCH, order.size() - start);
        int W = std::max(8, (int)(LINE_HEIGHT * shape(order[start + n - 1])));
        std::vector<float> input(n * 3 * LINE_HEIGHT * W);
        for (size_t j = 0; j < n; j++) {
            size_t i = order[start + j];
            cv::Mat line;
            cv::resize(cuts[i], line, {std::min(W, (int)std::ceil(LINE_HEIGHT * shape(i))), LINE_HEIGHT});
            for (int y = 0; y < line.rows; y++) {
                auto* row = line.ptr<cv::Vec3b>(y);
                for (int x = 0; x < line.cols; x++)
                    for (int c = 0; c < 3; c++) input[((j * 3 + c) * LINE_HEIGHT + y) * W + x] = row[x][c] / 127.5f - 1;
            }
        }
        auto out = reader.run(input, {(int64_t)n, 3, LINE_HEIGHT, W});
        size_t steps = out[0].shape[1], classes = out[0].shape[2];
        for (size_t j = 0; j < n; j++) {
            auto& line = lines[order[start + j]];
            double sum = 0;
            int kept = 0;
            size_t last = 0;
            for (size_t s = 0; s < steps; s++) {
                auto from = out[0].values.begin() + (j * steps + s) * classes;
                auto top = std::max_element(from, from + classes);
                size_t c = top - from;
                if (c && c != last && c < letters.size()) line.text += letters[c], sum += *top, kept++;
                last = c;
            }
            line.confidence = kept ? sum / kept : 0;
        }
    }
    lines.erase(std::remove_if(lines.begin(), lines.end(), [](auto& l) { return l.text.find_first_not_of(' ') == std::string::npos; }), lines.end());
    return lines;
}

std::string plainLetters(const std::string& text) {
    std::string out;
    for (unsigned char c : text) {
        if (c >= 'A' && c <= 'Z') out += (char)(c + 32);
        else if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) out += (char)c;
    }
    return out;
}

namespace {

constexpr size_t SHORTEST_LINE = 5, SHORTEST_PIECE = 8;
constexpr double PIECE_SHARE = .6;

std::array<uint8_t, 36> countLetters(const std::string& s) {
    std::array<uint8_t, 36> n{};
    for (char c : s) n[c >= 'a' ? c - 'a' : c - '0' + 26]++;
    return n;
}

/// Edits from one text to the other; anything from `limit` up counts as `limit`.
int edits(const std::string& a, const std::string& b, int limit) {
    std::vector<int> row(b.size() + 1);
    std::iota(row.begin(), row.end(), 0);
    for (size_t i = 1; i <= a.size(); i++) {
        int corner = row[0], least = row[0] = (int)i;
        for (size_t j = 1; j <= b.size(); j++) {
            int up = row[j];
            row[j] = std::min({row[j - 1] + 1, up + 1, corner + (a[i - 1] != b[j - 1])});
            corner = up;
            least = std::min(least, row[j]);
        }
        if (least >= limit) return limit;
    }
    return std::min(row.back(), limit);
}

void bestFirst(std::vector<ReadName>& names, size_t limit) {
    std::sort(names.begin(), names.end(), [](auto& a, auto& b) { return a.score != b.score ? a.score > b.score : a.name < b.name; });
    if (names.size() > limit) names.resize(limit);
}

}  // namespace

NameMatcher::NameMatcher(const std::map<std::string, std::vector<std::string>>& nameKeys) : exact(nameKeys) {
    for (auto& [letters, names] : nameKeys) keys.push_back({letters, &names, countLetters(letters)});
}

std::vector<ReadName> NameMatcher::match(const std::string& line, size_t limit) const {
    auto q = plainLetters(line);
    if (q.size() < SHORTEST_LINE) return {};
    std::vector<ReadName> out;
    if (auto same = exact.find(q); same != exact.end()) {
        for (auto& n : same->second) out.push_back({n, 1});
        bestFirst(out, limit);
        return out;
    }
    auto counts = countLetters(q);
    std::map<std::string, double> best;
    for (auto& k : keys) {
        size_t longer = std::max(k.letters.size(), q.size()), shorter = std::min(k.letters.size(), q.size());
        size_t allowed = longer / 5;
        double score = 0;
        if (longer - shorter <= allowed) {
            size_t missing = 0;
            for (int i = 0; i < 36; i++) missing += std::max(0, counts[i] - k.counts[i]);
            if (missing <= allowed) {
                int d = edits(q, k.letters, (int)allowed + 1);
                if (d <= (int)allowed) score = 1 - (double)d / longer;
            }
        }
        if (score == 0 && q.size() >= SHORTEST_PIECE && q.size() >= k.letters.size() * PIECE_SHARE && k.letters.find(q) != std::string::npos)
            score = .8 * q.size() / k.letters.size() + .12;
        if (score > 0)
            for (auto& n : *k.names) best[n] = std::max(best[n], score);
    }
    for (auto& [name, score] : best) out.push_back({name, score});
    bestFirst(out, limit);
    return out;
}

std::vector<ReadName> NameMatcher::match(const std::vector<Line>& lines) const {
    std::map<std::string, double> best;
    for (auto& l : lines)
        if (l.confidence >= .5)
            for (auto& n : match(l.text, 3)) best[n.name] = std::max(best[n.name], n.score);
    std::vector<ReadName> out;
    for (auto& [name, score] : best) out.push_back({name, score});
    bestFirst(out, 4);
    return out;
}

}  // namespace fortmox
