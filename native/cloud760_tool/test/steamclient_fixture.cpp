// SPDX-License-Identifier: MIT
// Offline public-ABI fixture. It only accesses test-owned storage directories.
#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <bcrypt.h>
#include <algorithm>
#include <cstring>
#include <filesystem>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <map>
#include <string>
#include <string_view>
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
fs::path CacheRoot() {
    const auto configured = Environment(L"FL_CLOUD760_CACHE_ROOT");
    return configured.empty() ? Root() : fs::path(configured);
}
fs::path File(const char* name) {
    const std::string value(name);
    return CacheRoot() / fs::path(std::u8string(value.begin(), value.end()));
}
fs::path RemoteFile(std::string_view name) {
    return Root() / fs::path(std::u8string(name.begin(), name.end()));
}
fs::path UploadFile(std::string_view name) {
    return fs::path(Environment(L"FL_CLOUD760_UPLOAD_ROOT")) /
        fs::path(std::u8string(name.begin(), name.end()));
}
std::string Narrow(std::wstring_view value) {
    if (value.empty()) return {};
    const auto count = WideCharToMultiByte(CP_UTF8, 0, value.data(),
        static_cast<int>(value.size()), nullptr, 0, nullptr, nullptr);
    std::string result(count, '\0');
    WideCharToMultiByte(CP_UTF8, 0, value.data(), static_cast<int>(value.size()),
        result.data(), count, nullptr, nullptr);
    return result;
}
std::string ReadBytes(const fs::path& path) {
    std::ifstream stream(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(stream), std::istreambuf_iterator<char>()};
}
std::string Sha1(const fs::path& path) {
    const auto bytes = ReadBytes(path);
    BCRYPT_ALG_HANDLE algorithm = nullptr;
    if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA1_ALGORITHM, nullptr, 0) < 0)
        return {};
    std::string digest(20, '\0');
    const auto status = BCryptHash(algorithm, nullptr, 0,
        reinterpret_cast<PUCHAR>(const_cast<char*>(bytes.data())),
        static_cast<ULONG>(bytes.size()), reinterpret_cast<PUCHAR>(digest.data()),
        static_cast<ULONG>(digest.size()));
    BCryptCloseAlgorithmProvider(algorithm, 0);
    return status < 0 ? std::string() : digest;
}
std::string Hex(std::string_view bytes) {
    constexpr char digits[] = "0123456789abcdef";
    std::string result;
    for (const unsigned char byte : bytes) {
        result += digits[byte >> 4];
        result += digits[byte & 15];
    }
    return result;
}
std::string UrlPath(std::string_view name) {
    constexpr char digits[] = "0123456789ABCDEF";
    std::string result;
    for (const unsigned char byte : name) {
        if ((byte >= 'a' && byte <= 'z') || (byte >= 'A' && byte <= 'Z') ||
            (byte >= '0' && byte <= '9') || byte == '-' || byte == '_' ||
            byte == '.' || byte == '~') {
            result += byte;
        } else {
            result += '%';
            result += digits[byte >> 4];
            result += digits[byte & 15];
        }
    }
    return result;
}

void Varint(std::string& output, uint64_t value) {
    while (value >= 128) {
        output += static_cast<char>((value & 127) | 128);
        value >>= 7;
    }
    output += static_cast<char>(value);
}
void Number(std::string& output, uint32_t field, uint64_t value) {
    Varint(output, static_cast<uint64_t>(field) << 3);
    Varint(output, value);
}
void Bytes(std::string& output, uint32_t field, std::string_view value) {
    Varint(output, (static_cast<uint64_t>(field) << 3) | 2);
    Varint(output, value.size());
    output.append(value);
}
bool ReadVarint(std::string_view input, size_t& offset, uint64_t& result) {
    result = 0;
    for (unsigned shift = 0; shift < 64 && offset < input.size(); shift += 7) {
        const auto byte = static_cast<uint8_t>(input[offset++]);
        result |= static_cast<uint64_t>(byte & 127) << shift;
        if (!(byte & 128)) return true;
    }
    return false;
}
struct Field {
    uint32_t number;
    uint64_t value;
    std::string bytes;
};
std::vector<Field> Fields(std::string_view input) {
    std::vector<Field> fields;
    size_t offset = 0;
    while (offset < input.size()) {
        uint64_t key = 0, value = 0;
        if (!ReadVarint(input, offset, key)) return {};
        if ((key & 7) == 0) {
            if (!ReadVarint(input, offset, value)) return {};
            fields.push_back({static_cast<uint32_t>(key >> 3), value, {}});
        } else if ((key & 7) == 2) {
            if (!ReadVarint(input, offset, value) || value > input.size() - offset)
                return {};
            fields.push_back({static_cast<uint32_t>(key >> 3), 0,
                std::string(input.substr(offset, static_cast<size_t>(value)))});
            offset += static_cast<size_t>(value);
        } else {
            return {};
        }
    }
    return fields;
}
uint64_t GetNumber(const std::vector<Field>& fields, uint32_t number) {
    for (const auto& field : fields) if (field.number == number) return field.value;
    return 0;
}
std::string GetBytes(const std::vector<Field>& fields, uint32_t number) {
    for (const auto& field : fields) if (field.number == number) return field.bytes;
    return {};
}
std::vector<fs::path> RemoteFiles() {
    std::vector<fs::path> files;
    for (const auto& file : fs::recursive_directory_iterator(Root())) {
        if (file.is_regular_file()) files.push_back(file.path());
    }
    std::sort(files.begin(), files.end());
    return files;
}

struct Response {
    std::string bytes;
    int result = 1;
};
std::map<uint64_t, Response> responses;
uint64_t nextHandle = 1;
uint64_t SendMethod(void*, const char* method, const void* input,
    uint32_t size, uint64_t) {
    const std::string name(method);
    const auto request = Fields({static_cast<const char*>(input), size});
    Response response;
    auto& output = response.bytes;
    const auto appField = name == "Cloud.CommitHTTPUpload#1" || name == "Cloud.Delete#1"
        ? 2U : 1U;
    if (GetNumber(request, appField) != 760) {
        response.result = 8;
    } else if (Narrow(Environment(L"FL_CLOUD760_FAIL_METHOD")) == name) {
        response.result = 2;
    } else if (name == "Cloud.ClientGetAppQuotaUsage#1") {
        const auto files = RemoteFiles();
        uint64_t used = 0;
        for (const auto& file : files) used += fs::file_size(file);
        Number(output, 1, files.size());
        if (used) Number(output, 2, used);
        Number(output, 3, 10000);
        Number(output, 4, 20'000'000'000ULL);
    } else if (name == "Cloud.GetAppFileChangelist#1") {
        Number(output, 1, 123);
        for (const auto& path : RemoteFiles()) {
            const auto utf8 = fs::relative(path, Root()).generic_u8string();
            std::string file;
            Bytes(file, 1, {reinterpret_cast<const char*>(utf8.data()), utf8.size()});
            Bytes(file, 2, Sha1(path));
            Number(file, 3, 1700000000);
            if (fs::file_size(path)) Number(file, 4, fs::file_size(path));
            Number(file, 5, 0);
            Bytes(output, 2, file);
        }
    } else if (name == "Cloud.BeginHTTPUpload#1") {
        if (GetBytes(request, 6) != "all") {
            response.result = 8;
        } else {
            Bytes(output, 3, "127.0.0.1:" + Narrow(Environment(L"FL_CLOUD760_HTTP_PORT")));
            Bytes(output, 4, "/upload/" + UrlPath(GetBytes(request, 3)));
            Number(output, 5, 0);
            std::string header;
            Bytes(header, 1, "X-Cloud760-Token");
            Bytes(header, 2, "fixture-upload");
            Bytes(output, 6, header);
        }
    } else if (name == "Cloud.CommitHTTPUpload#1") {
        const auto filename = GetBytes(request, 4);
        const auto staged = UploadFile(filename);
        const bool committed = GetNumber(request, 1) == 1 &&
            Environment(L"FL_CLOUD760_COMMIT_FALSE") != L"1" &&
            fs::is_regular_file(staged) && Hex(Sha1(staged)) == GetBytes(request, 3);
        if (committed) {
            const auto destination = RemoteFile(filename);
            fs::create_directories(destination.parent_path());
            fs::copy_file(staged, destination, fs::copy_options::overwrite_existing);
            fs::remove(staged);
        }
        Number(output, 1, committed);
    } else if (name == "Cloud.ClientFileDownload#1") {
        const auto filename = GetBytes(request, 2);
        const auto path = RemoteFile(filename);
        if (!fs::is_regular_file(path)) {
            response.result = 9;
        } else {
            auto sha = Sha1(path);
            if (Environment(L"FL_CLOUD760_BAD_HASH") == L"1" && !sha.empty())
                sha[0] ^= 0xff;
            Number(output, 1, 760);
            const auto wireFile = Environment(L"FL_CLOUD760_DOWNLOAD_BODY");
            Number(output, 2, fs::file_size(wireFile.empty() ? path : fs::path(wireFile)));
            Number(output, 3, fs::file_size(path));
            Bytes(output, 4, sha);
            Number(output, 5, 1700000000);
            Number(output, 6, 0);
            Bytes(output, 7, "127.0.0.1:" + Narrow(Environment(L"FL_CLOUD760_HTTP_PORT")));
            Bytes(output, 8, "/download/" + UrlPath(filename));
            Number(output, 9, 0);
            std::string header;
            Bytes(header, 1, "X-Cloud760-Token");
            Bytes(header, 2, "fixture-download");
            Bytes(output, 10, header);
            Number(output, 11, 0);
        }
    } else if (name == "Cloud.Delete#1") {
        std::error_code error;
        fs::remove(RemoteFile(GetBytes(request, 1)), error);
        if (error) response.result = 2;
    } else {
        response.result = 21;
    }
    const auto handle = nextHandle++;
    responses.emplace(handle, std::move(response));
    return handle;
}
bool ResponseInfo(void*, uint64_t handle, uint32_t* size, int* result) {
    const auto found = responses.find(handle);
    if (found == responses.end()) return false;
    *size = static_cast<uint32_t>(found->second.bytes.size());
    *result = found->second.result;
    return true;
}
bool ResponseData(void*, uint64_t handle, void* data, uint32_t size, bool release) {
    const auto found = responses.find(handle);
    if (data == nullptr || size == 0 || found == responses.end() || size != found->second.bytes.size())
        return false;
    if (size) std::memcpy(data, found->second.bytes.data(), size);
    if (release) responses.erase(found);
    return true;
}
bool ReleaseMethod(void*, uint64_t handle) { return responses.erase(handle) != 0; }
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
    *total = 10ULL * 1024 * 1024;
    *available = *total / 2;
    return true;
}
bool Enabled(void*) { return Environment(L"FL_CLOUD760_DISABLED") != L"1"; }
int64_t Timestamp(void*, const char*) { return 1700000000; }
std::vector<std::string> names;
int32_t Count(void*) {
    names.clear();
    for (const auto& file : fs::recursive_directory_iterator(CacheRoot())) {
        if (!file.is_regular_file()) continue;
        const auto name = fs::relative(file.path(), CacheRoot()).generic_u8string();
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
void* unifiedTable[4] = {reinterpret_cast<void*>(&SendMethod),
    reinterpret_cast<void*>(&ResponseInfo), reinterpret_cast<void*>(&ResponseData),
    reinterpret_cast<void*>(&ReleaseMethod)};
Object userObject{userTable}, utilsObject{utilsTable}, remoteObject{remoteTable},
    unifiedObject{unifiedTable};
void* GetUser(void*, int32_t, int32_t, const char*) { return &userObject; }
void* GetUtils(void*, int32_t, const char*) { return &utilsObject; }
void* GetRemote(void*, int32_t, int32_t, const char*) { return &remoteObject; }
void* GetGeneric(void*, int32_t, int32_t, const char* version) {
    return std::string_view(version) == "STEAMUNIFIEDMESSAGES_INTERFACE_VERSION001"
        ? &unifiedObject : nullptr;
}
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
    clientTable[12] = reinterpret_cast<void*>(&GetGeneric);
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
