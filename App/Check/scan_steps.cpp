#include <TargetConditionals.h>

#if TARGET_OS_SIMULATOR
#include "scan_steps.h"

#include "recognition/models.h"
#include "recognition/text.h"

#include <opencv2/features2d.hpp>
#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <functional>
#include <memory>
#include <sstream>
#include <stdexcept>
#include <vector>

namespace {

constexpr int RUNS = 10;

double millis(const std::function<void()>& work) {
    auto start = std::chrono::steady_clock::now();
    work();
    return std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
}

/// A card-like picture: a frame, a title and enough detail for the picture check to work on.
cv::Mat drawnPhoto() {
    cv::Mat photo(1920, 1080, CV_8UC3, cv::Scalar(70, 80, 90));
    cv::Rect card(190, 480, 700, 978);
    cv::rectangle(photo, card, cv::Scalar(20, 20, 20), cv::FILLED);
    cv::rectangle(photo, card - cv::Size(60, 60) + cv::Point(30, 30), cv::Scalar(190, 205, 215), cv::FILLED);
    cv::RNG random(7);
    for (int i = 0; i < 900; i++) {
        cv::Point at(random.uniform(250, 830), random.uniform(620, 1000));
        cv::circle(photo, at, random.uniform(3, 22), cv::Scalar(random.uniform(0, 255), random.uniform(0, 255), random.uniform(0, 255)), cv::FILLED);
    }
    cv::putText(photo, "Volcanic Island", {250, 575}, cv::FONT_HERSHEY_SIMPLEX, 1.6, cv::Scalar(10, 10, 10), 4, cv::LINE_AA);
    return photo;
}

}  // namespace

std::string timeScanSteps(const std::string& folder, int threads) {
    std::ostringstream report;
    report.precision(0);
    report << std::fixed;
    auto measure = [&](const char* step, const std::function<void()>& work) {
        double first = millis(work);
        std::vector<double> times;
        for (int i = 0; i < RUNS; i++) times.push_back(millis(work));
        std::sort(times.begin(), times.end());
        report << step << ": " << times[RUNS / 2] << " ms (first " << first << ", slowest " << times.back() << ")\n";
    };

    std::unique_ptr<fortmox::Model> corners, fingerprint;
    std::unique_ptr<fortmox::TextReader> text;
    report << "Loading: " << millis([&] {
        corners = std::make_unique<fortmox::Model>(folder + "/mtg_4kp_s_r4b_fp16.onnx", threads);
        fingerprint = std::make_unique<fortmox::Model>(folder + "/mtg_embed_fp16.onnx", threads);
        text = std::make_unique<fortmox::TextReader>(folder + "/en_PP-OCRv3_det_infer.onnx", folder + "/en_PP-OCRv3_rec_infer.onnx", threads);
    }) << " ms\n";

    cv::Mat photo = drawnPhoto(), card = photo(cv::Rect(190, 480, 700, 978)).clone();
    measure("Corners", [&] {
        if (!std::isfinite(fortmox::findCorners(*corners, photo).score)) throw std::runtime_error("corners: not a number");
    });
    measure("Fingerprints of 4 crops", [&] {
        auto prints = fortmox::fingerprints(*fingerprint, {card, card, card, card});
        double length = 0;
        for (float v : prints.at(0)) length += v * v;
        if (prints[0].size() != 256 || std::abs(length - 1) > .01) throw std::runtime_error("fingerprint: wrong size or length");
    });
    measure("Photo details", [&] {
        cv::Mat gray, descriptors;
        cv::cvtColor(photo, gray, cv::COLOR_BGR2GRAY);
        cv::resize(gray, gray, {900, 1600}, 0, 0, cv::INTER_AREA);
        std::vector<cv::KeyPoint> points;
        cv::SIFT::create(6000)->detectAndCompute(gray, {}, points, descriptors);
        if (points.size() < 500) throw std::runtime_error("photo details: too few");
    });
    std::string title;
    measure("Title", [&] {
        title.clear();
        for (auto& line : text->read(card.rowRange(0, 160), 224)) title += line.text;
    });
    if (title.find("olcanic") == std::string::npos) throw std::runtime_error("title: read \"" + title + "\"");
    report << "Title read: " << title << "\n";
    return report.str();
}

#endif
