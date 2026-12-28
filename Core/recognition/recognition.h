// Fort Mox card recognition: photo in, card and version out. No platform code, so it runs the same on a PC and a phone.
// The app supplies card facts and Scryfall pictures through CardSource; everything else is in here.
#pragma once
#include <opencv2/core.hpp>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace fortmox {

/// One printing. A two-faced printing has two pictures: the key of its back is the id with the first '-' as '~'.
struct Card {
    std::string id, oracle, name, flavorName, set, number, art, backArt;
    bool hasBack = false;
    bool scannable = false;
};

bool isBack(const std::string& key);
std::string printingOf(const std::string& key);
std::string backOf(const std::string& id);

/// What the recogniser needs to know about cards. The app answers from its own database and picture cache.
class CardSource {
public:
    virtual ~CardSource() = default;
    virtual const Card* find(const std::string& id) const = 0;
    virtual const Card* find(const std::string& set, const std::string& number) const = 0;
    /// Scannable printings with this name or flavour name, newest first.
    virtual std::vector<const Card*> named(const std::string& name, size_t limit) const = 0;
    /// Scannable printings of the same card, newest first.
    virtual std::vector<const Card*> printings(const std::string& oracle) const = 0;
    /// Every scannable name, also each half of "A // B", as lower-case a-z0-9 -> the full names it stands for.
    virtual const std::map<std::string, std::vector<std::string>>& nameKeys() const = 0;
    /// Scryfall's picture for a key; empty when it can't be had. Asked from several threads at once.
    virtual cv::Mat picture(const std::string& key) = 0;
    /// These pictures may be asked for next, most likely first: a source that downloads can start now.
    virtual void soon(const std::vector<std::string>&) {}
};

/// Everything that decides how strict and how thorough a scan is.
struct Settings {
    int photoSide = 1600, photoPoints = 6000;
    int referencePoints = 1000;
    bool bothWaysUp = true;   // look again with the card turned round when nothing looks much like it
    bool guided = true;       // use the card's corners to say where each detail should be
    bool stopEarly = true;    // stop checking once one card is clearly found
    bool allSameArt = true;   // also check printings with the winner's art that the shortlist missed
    bool nameMustAgree = true;
    bool versionRule = true;
    bool pcCrops = false;     // the desktop app's three crops instead of the phone's four
    double sameArt = .5;      // of the winner's score: the same card with at least this could be the version
    int sure = 80, maybe = 40, readMaybe = 24;

    static Settings phone() { return {}; }
    /// The desktop app's recognition, to compare step by step.
    static Settings desktop() {
        Settings s;
        s.referencePoints = 2500;
        s.bothWaysUp = s.guided = s.stopEarly = s.allSameArt = s.nameMustAgree = s.versionRule = false;
        s.pcCrops = true;
        s.sameArt = .7;
        s.sure = 100, s.maybe = 50, s.readMaybe = 25;
        return s;
    }
};

struct Models {
    std::string corners, fingerprint, textFinder, textReader, index;
};

/// The part of a photo with the card, as fractions of its size.
struct Guide {
    double x = .15, y = .15, w = .7, h = .7;
};

struct Candidate {
    std::string key;
    int inliers = 0;
    float similarity = 0;
    std::vector<cv::Point2f> corners;  // in the photo; empty when the picture didn't match
};

struct ReadName {
    std::string name;
    double score = 0;
};

enum class Verdict { None, Maybe, Sure };

struct Result {
    Verdict verdict = Verdict::None;
    float cornerScore = 0;
    std::vector<Candidate> versions;  // the answer first, then other versions of the same card it could be
    std::vector<Candidate> others;    // different cards
    bool askVersion = false;
    bool nameDisagrees = false;
    std::vector<std::string> closest;  // when it isn't sure: the printings it could best be, to choose from
    std::vector<ReadName> names;
    std::vector<Candidate> checked;
    std::vector<cv::Point2f> outline;  // the card's own top left first, as far as is known
    std::vector<std::vector<float>> fingerprints;
    std::map<std::string, double> millis;
};

/// Where a card is in a photo; no corners when there is none.
struct Outline {
    float score = 0;
    std::vector<cv::Point2f> corners;  // top left in the photo first, clockwise: an upside-down card starts at its own bottom right
};

/// recognize() may run on one thread while another uses the rest.
class Recognizer {
public:
    Recognizer(const Models& models, CardSource& cards, Settings settings, int threads = 1);
    ~Recognizer();
    /// `guide` is where the card is if it can't be found; `known` is what findCard() said about this same photo, when it was already asked.
    Result recognize(const cv::Mat& photoBgr, const Guide& guide, const Outline* known = nullptr);
    /// Only looks where the card is: quick enough to run on a camera picture all the time.
    Outline findCard(const cv::Mat& photoBgr);
    size_t knownPictures() const;
    /// The fingerprint of a Scryfall picture, for printings newer than the shipped index.
    std::vector<float> fingerprint(const cv::Mat& pictureBgr);
    /// Leaves these cards out of the search, to test what happens with a card the index doesn't know.
    void hide(std::function<bool(const std::string& key)> hidden);

private:
    struct Impl;
    std::unique_ptr<Impl> impl;
};

}  // namespace fortmox
