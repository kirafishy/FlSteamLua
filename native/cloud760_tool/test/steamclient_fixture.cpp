// SPDX-License-Identifier: MIT
// Offline public-ABI fixture. It only accesses the test-owned storage root.
#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <filesystem>
#include <cstdio>
#include <fstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;
namespace {
std::wstring Environment(const wchar_t* name) {
    const DWORD length = GetEnvironmentVariableW(name, nullptr, 0);
    std::wstring result(length, L'\0');
    if (length) result.resize(GetEnvironmentVariableW(name, result.data(), length));
    return result;
}
fs::path Root() { return fs::path(Environment(L"FL_CLOUD760_STORAGE_ROOT")); }
fs::path File(const char* name) {
    const std::string value(name);
    return Root() / fs::path(std::u8string(value.begin(), value.end()));
}
bool Exists(void*, const char* name) { return fs::is_regular_file(File(name)); }
int32_t Size(void*, const char* name) {
    std::error_code error;
    const auto size = fs::file_size(File(name), error);
    return error ? -1 : static_cast<int32_t>(size);
}
bool Write(void*, const char* name, const void* data, int32_t size) {
    const auto path = File(name);
    fs::create_directories(path.parent_path());
    std::ofstream stream(path, std::ios::binary | std::ios::trunc);
    stream.write(static_cast<const char*>(data), size);
    stream.close();
    return bool(stream);
}
int32_t Read(void*, const char* name, void* data, int32_t size) {
    std::ifstream stream(File(name), std::ios::binary);
    stream.read(static_cast<char*>(data), size);
    return static_cast<int32_t>(stream.gcount());
}
bool Delete(void*, const char* name) { return fs::remove(File(name)); }
bool Quota(void*, uint64_t* total, uint64_t* available) {
    *total = 1024ULL * 1024 * 1024;
    *available = *total / 2;
    return true;
}
bool Enabled(void*) { return Environment(L"FL_CLOUD760_DISABLED") != L"1"; }
int64_t Timestamp(void*, const char*) { return 1700000000; }
std::vector<std::string> names;
int32_t Count(void*) {
    names.clear();
    for (const auto& file : fs::recursive_directory_iterator(Root())) {
        if (!file.is_regular_file()) continue;
        const auto name = fs::relative(file.path(), Root()).generic_u8string();
        names.emplace_back(reinterpret_cast<const char*>(name.data()), name.size());
    }
    return static_cast<int32_t>(names.size());
}
const char* Name(void*, int32_t index, int32_t* size) {
    *size = Size(nullptr, names.at(index).c_str());
    return names[index].c_str();
}
int32_t Pipe(void*) { return 1; }
bool ReleasePipe(void*, int32_t) { return true; }
int32_t User(void*, int32_t) { return 1; }
void ReleaseUser(void*, int32_t, int32_t) {}
bool LoggedOn(void*) { return true; }
uint64_t SteamId(void*, uint64_t* output) {
    *output = 0x011000010000007bULL;
    return *output;
}
uint32_t AppId(void*) { return Environment(L"SteamAppId") == L"760" ? 760 : 0; }
struct Object { void** table; };
void* userTable[3] = {nullptr, reinterpret_cast<void*>(&LoggedOn), reinterpret_cast<void*>(&SteamId)};
void* utilsTable[10] = {};
void* remoteTable[24] = {};
Object userObject{userTable}, utilsObject{utilsTable}, remoteObject{remoteTable};
void* GetUser(void*, int32_t, int32_t, const char*) { return &userObject; }
void* GetUtils(void*, int32_t, const char*) { return &utilsObject; }
void* GetRemote(void*, int32_t, int32_t, const char*) { return &remoteObject; }
void* clientTable[18] = {};
Object clientObject{clientTable};
} // namespace

extern "C" __declspec(dllexport) void* CreateInterface(const char* version, int*) {
    if (std::string(version) != "SteamClient020" || Root().empty() || !fs::is_directory(Root()))
        return nullptr;
    std::fputs("Steam fixture diagnostics are not the JSON result channel\n", stdout);
    clientTable[0] = reinterpret_cast<void*>(&Pipe);
    clientTable[1] = reinterpret_cast<void*>(&ReleasePipe);
    clientTable[2] = reinterpret_cast<void*>(&User);
    clientTable[4] = reinterpret_cast<void*>(&ReleaseUser);
    clientTable[5] = reinterpret_cast<void*>(&GetUser);
    clientTable[9] = reinterpret_cast<void*>(&GetUtils);
    clientTable[17] = reinterpret_cast<void*>(&GetRemote);
    utilsTable[9] = reinterpret_cast<void*>(&AppId);
    remoteTable[0] = reinterpret_cast<void*>(&Write);
    remoteTable[1] = reinterpret_cast<void*>(&Read);
    remoteTable[6] = reinterpret_cast<void*>(&Delete);
    remoteTable[13] = reinterpret_cast<void*>(&Exists);
    remoteTable[14] = reinterpret_cast<void*>(&Exists);
    remoteTable[15] = reinterpret_cast<void*>(&Size);
    remoteTable[16] = reinterpret_cast<void*>(&Timestamp);
    remoteTable[18] = reinterpret_cast<void*>(&Count);
    remoteTable[19] = reinterpret_cast<void*>(&Name);
    remoteTable[20] = reinterpret_cast<void*>(&Quota);
    remoteTable[21] = reinterpret_cast<void*>(&Enabled);
    remoteTable[22] = reinterpret_cast<void*>(&Enabled);
    return &clientObject;
}
