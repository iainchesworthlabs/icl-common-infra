// SPDX-License-Identifier: GPL-3.0-or-later
// Reads its own manifest, icon and version resource. The exit code is 0 if they are correct.
#include <windows.h>

#include <cstdio>
#include <string>
#include <vector>

namespace
{

int failures = 0;

void check(bool is_good, const char* text)
{
    std::printf("%s  %s\n", is_good ? "pass" : "FAIL", text);
    failures += is_good ? 0 : 1;
}

std::string read_manifest()
{
    const HRSRC found = FindResourceW(nullptr, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(24));
    const HGLOBAL loaded = found != nullptr ? LoadResource(nullptr, found) : nullptr;
    return loaded != nullptr
               ? std::string(static_cast<const char*>(LockResource(loaded)), SizeofResource(nullptr, found))
               : std::string();
}

std::wstring read_version_text(const std::wstring& name)
{
    std::vector<wchar_t> path(32768);
    GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    std::vector<char> data(GetFileVersionInfoSizeW(path.data(), nullptr));
    void* text = nullptr;
    UINT length = 0;
    if (data.empty() || GetFileVersionInfoW(path.data(), 0, static_cast<DWORD>(data.size()), data.data()) == 0 ||
        VerQueryValueW(data.data(), (L"\\StringFileInfo\\040904B0\\" + name).c_str(), &text, &length) == 0)
    {
        return {};
    }
    return static_cast<const wchar_t*>(text);
}

} // namespace

int main()
{
    const std::string manifest = read_manifest();
    const std::string level = "requestedExecutionLevel";
    const std::size_t first = manifest.find(level);
    check(manifest.find("asInvoker") != std::string::npos, "the manifest asks for no administrator rights");
    check(first != std::string::npos && manifest.find("<" + level, first + 1) == std::string::npos,
          "the manifest has one execution level");
    check(manifest.find("longPathAware") != std::string::npos, "the manifest permits long paths");
    check(GetACP() == CP_UTF8, "the code page of the program is UTF-8");
    check(manifest.find("com.yourcompany") == std::string::npos, "the manifest is not the one of Qt");
    check(FindResourceW(nullptr, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(14)) != nullptr, "the program has an icon");
    check(read_version_text(L"FileDescription") == L"Program for a test", "Windows shows the description");
    check(read_version_text(L"FileVersion") == L"1.2.3.0", "Windows shows the version");
    return failures == 0 ? 0 : 1;
}
