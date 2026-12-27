#pragma once
#include <string>

/// Loads every model and runs each step of a scan on a drawn picture. Returns one line per step, with its time in
/// milliseconds. Throws when a step gives something impossible.
std::string timeScanSteps(const std::string& modelFolder, int threads);
