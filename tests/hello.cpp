// Copyright (C) 2026 Joseph Maloney
// SPDX-License-Identifier: BSD-2-Clause
//
// Built by scripts/test-libcxx.sh against the runtime's libc++, both as a
// program and as a shared library: C++23 library features, exceptions and
// threads, so the checks see what WebKit's code will pull in.
#include <expected>
#include <format>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

extern "C" __attribute__((visibility("default"))) int hello_count(const char* text)
{
    std::vector<std::string> words;
    std::string word;
    for (const char* p = text; ; ++p) {
        if (!*p || *p == ' ') {
            if (!word.empty())
                words.push_back(word);
            word.clear();
            if (!*p)
                break;
        } else
            word += *p;
    }
    return static_cast<int>(words.size());
}

#ifndef HELLO_LIBRARY
static std::expected<int, std::string> parse(const std::string& s)
{
    try {
        return std::stoi(s);
    } catch (const std::exception& e) {
        return std::unexpected(std::string(e.what()));
    }
}

int main()
{
    int sum = 0;
    std::thread t([&] { sum = hello_count("a portable WebKit engine"); });
    t.join();
    auto bad = parse("x");
    std::string line = std::format("{} words, parse: {}", sum, bad ? "?" : bad.error());
    return line.empty() ? 1 : 0;
}
#endif
