// SPDX-License-Identifier: MIT
#define WIN32_LEAN_AND_MEAN
#include <Windows.h>
#include <bcrypt.h>
#include <winhttp.h>

#include "steam760_remote.h"
#include "miniz.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <limits>
#include <stdexcept>
#include <string_view>
#include <thread>

namespace Steam760Cleanup {
namespace {
using Bytes = std::vector<uint8_t>;
constexpr uint32_t AppId = 760;
constexpr size_t MaxResponseBytes = 64 * 1024 * 1024;

template <typename Result, typename... Args>
Result Invoke(void* object, size_t slot, Args... args) {
    using Function = Result(__fastcall*)(void*, Args...);
    return reinterpret_cast<Function>((*reinterpret_cast<void***>(object))[slot])(object, args...);
}

class Message {
public:
    struct Field {
        uint32_t number;
        uint8_t wire;
        uint64_t integer = 0;
        Bytes bytes;
    };

    Message() = default;
    explicit Message(const Bytes& bytes) {
        size_t position = 0;
        while (position < bytes.size()) {
            const auto tag = ReadInteger(bytes, position);
            Field field{static_cast<uint32_t>(tag >> 3), static_cast<uint8_t>(tag & 7)};
            if (!field.number || tag >> 3 > 0x1fffffff) Invalid();
            switch (field.wire) {
            case 0: field.integer = ReadInteger(bytes, position); break;
            case 1: case 5: {
                const size_t length = field.wire == 1 ? 8 : 4;
                if (length > bytes.size() - position) Invalid();
                for (size_t i = 0; i < length; ++i)
                    field.integer |= uint64_t(bytes[position++]) << (8 * i);
                break;
            }
            case 2: {
                const auto length = ReadInteger(bytes, position);
                if (length > bytes.size() - position) Invalid();
                field.bytes.assign(bytes.begin() + position, bytes.begin() + position + static_cast<size_t>(length));
                position += static_cast<size_t>(length);
                break;
            }
            default: Invalid();
            }
            fields.push_back(std::move(field));
        }
    }

    void Number(uint32_t field, uint64_t number) {
        AppendInteger(encoded, uint64_t(field) << 3);
        AppendInteger(encoded, number);
    }
    void Data(uint32_t field, const Bytes& bytes) {
        AppendInteger(encoded, (uint64_t(field) << 3) | 2);
        AppendInteger(encoded, bytes.size());
        encoded.insert(encoded.end(), bytes.begin(), bytes.end());
    }
    void Text(uint32_t field, const std::string& text) {
        Data(field, Bytes(text.begin(), text.end()));
    }
    uint64_t Number(uint32_t field, uint64_t defaultValue = 0) const {
        const auto* value = Find(field);
        if (!value) return defaultValue;
        if (value->wire != 0 && value->wire != 1 && value->wire != 5) Invalid();
        return value->integer;
    }
    Bytes Data(uint32_t field) const {
        const auto* value = Find(field);
        if (!value) return {};
        if (value->wire != 2) Invalid();
        return value->bytes;
    }
    std::string Text(uint32_t field) const {
        const auto value = Data(field);
        return std::string(value.begin(), value.end());
    }
    bool Has(uint32_t field) const { return Find(field) != nullptr; }
    const Bytes& Encode() const { return encoded; }
    std::vector<Field> fields;

private:
    const Field* Find(uint32_t number) const {
        const auto it = std::find_if(fields.begin(), fields.end(),
            [number](const Field& field) { return field.number == number; });
        return it == fields.end() ? nullptr : &*it;
    }
    [[noreturn]] static void Invalid() { throw std::runtime_error("invalid_cloud_response"); }
    static uint64_t ReadInteger(const Bytes& bytes, size_t& position) {
        uint64_t value = 0;
        for (unsigned shift = 0; shift < 64; shift += 7) {
            if (position == bytes.size()) Invalid();
            const auto byte = bytes[position++];
            if (shift == 63 && byte > 1) Invalid();
            value |= uint64_t(byte & 0x7f) << shift;
            if (!(byte & 0x80)) return value;
        }
        Invalid();
    }
    static void AppendInteger(Bytes& bytes, uint64_t number) {
        do {
            auto byte = static_cast<uint8_t>(number & 0x7f);
            number >>= 7;
            bytes.push_back(byte | (number ? 0x80 : 0));
        } while (number);
    }
    Bytes encoded;
};

std::wstring Wide(const std::string& text) {
    const auto length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
        static_cast<int>(text.size()), nullptr, 0);
    if (!length && !text.empty()) throw std::runtime_error("invalid_cloud_url");
    std::wstring wide(length, L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(),
        static_cast<int>(text.size()), wide.data(), length);
    return wide;
}

class InternetHandle final {
public:
    explicit InternetHandle(HINTERNET value) : value(value) {
        if (!value) throw std::runtime_error("cloud_http_open_failed");
    }
    ~InternetHandle() { WinHttpCloseHandle(value); }
    InternetHandle(const InternetHandle&) = delete;
    InternetHandle& operator=(const InternetHandle&) = delete;
    HINTERNET value;
};

Bytes Transfer(const wchar_t* method, const Message& info, uint32_t hostField,
               uint32_t pathField, uint32_t secureField, uint32_t headersField,
               const Bytes& body = {}) {
    const auto host = info.Text(hostField);
    const auto path = info.Text(pathField);
    if (host.empty() || host.find_first_of("/\\\r\n@?#") != host.npos ||
        path.empty() || path.front() != '/' || path.find_first_of("\r\n") != path.npos ||
        host.find('\0') != host.npos || path.find('\0') != path.npos)
        throw std::runtime_error("invalid_cloud_url");
    const auto url = Wide(std::string(info.Number(secureField) ? "https://" : "http://") + host + path);
    URL_COMPONENTS parts{};
    parts.dwStructSize = sizeof(parts);
    parts.dwHostNameLength = parts.dwUrlPathLength = parts.dwExtraInfoLength = DWORD(-1);
    if (!WinHttpCrackUrl(url.c_str(), static_cast<DWORD>(url.size()), 0, &parts))
        throw std::runtime_error("invalid_cloud_url");
    const std::wstring hostname(parts.lpszHostName, parts.dwHostNameLength);
    const std::wstring target = std::wstring(parts.lpszUrlPath, parts.dwUrlPathLength) +
        std::wstring(parts.lpszExtraInfo, parts.dwExtraInfoLength);
    InternetHandle session(WinHttpOpen(L"FlSteamLua/SteamCloud760", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
        WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0));
    WinHttpSetTimeouts(session.value, 10000, 15000, 30000, 30000);
    InternetHandle connection(WinHttpConnect(session.value, hostname.c_str(), parts.nPort, 0));
    InternetHandle request(WinHttpOpenRequest(connection.value, method, target.c_str(), nullptr,
        WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES,
        parts.nScheme == INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0));
    const DWORD redirects = WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
    WinHttpSetOption(request.value, WINHTTP_OPTION_REDIRECT_POLICY,
        const_cast<DWORD*>(&redirects), sizeof(redirects));
    std::wstring headers;
    for (const auto& field : info.fields) {
        if (field.number != headersField) continue;
        if (field.wire != 2) throw std::runtime_error("invalid_cloud_headers");
        const Message header(field.bytes);
        const auto name = header.Text(1), value = header.Text(2);
        if (name.empty() || name.find_first_of(":\r\n") != name.npos ||
            value.find_first_of("\r\n") != value.npos ||
            name.find('\0') != name.npos || value.find('\0') != value.npos)
            throw std::runtime_error("invalid_cloud_headers");
        headers += Wide(name + ": " + value + "\r\n");
    }
    if (!WinHttpSendRequest(request.value, headers.c_str(), static_cast<DWORD>(headers.size()),
            body.empty() ? WINHTTP_NO_REQUEST_DATA : const_cast<uint8_t*>(body.data()),
            static_cast<DWORD>(body.size()), static_cast<DWORD>(body.size()), 0) ||
        !WinHttpReceiveResponse(request.value, nullptr))
        throw std::runtime_error("cloud_http_transfer_failed");
    DWORD status = 0, size = sizeof(status);
    if (!WinHttpQueryHeaders(request.value, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX) ||
        status < 200 || status >= 300)
        throw std::runtime_error("cloud_http_status_failed");
    Bytes result;
    std::array<uint8_t, 65536> buffer{};
    for (;;) {
        DWORD count = 0;
        if (!WinHttpReadData(request.value, buffer.data(), static_cast<DWORD>(buffer.size()), &count))
            throw std::runtime_error("cloud_http_read_failed");
        if (!count) break;
        if (result.size() + count > MaxStorageBytes)
            throw std::runtime_error("cloud_file_too_large");
        result.insert(result.end(), buffer.begin(), buffer.begin() + count);
    }
    return result;
}

Bytes Sha1(const Bytes& bytes) {
    BCRYPT_ALG_HANDLE algorithm = nullptr;
    if (BCryptOpenAlgorithmProvider(&algorithm, BCRYPT_SHA1_ALGORITHM, nullptr, 0) < 0)
        throw std::runtime_error("cloud_hash_failed");
    Bytes result(20);
    const auto status = BCryptHash(algorithm, nullptr, 0,
        bytes.empty() ? nullptr : const_cast<uint8_t*>(bytes.data()),
        static_cast<ULONG>(bytes.size()), result.data(), static_cast<ULONG>(result.size()));
    BCryptCloseAlgorithmProvider(algorithm, 0);
    if (status < 0) throw std::runtime_error("cloud_hash_failed");
    return result;
}

std::string Hex(const Bytes& bytes) {
    constexpr char digits[] = "0123456789abcdef";
    std::string result;
    result.reserve(bytes.size() * 2);
    for (const auto byte : bytes) {
        result.push_back(digits[byte >> 4]);
        result.push_back(digits[byte & 15]);
    }
    return result;
}

Message AppRequest() {
    Message request;
    request.Number(1, AppId);
    return request;
}
} // namespace

Bytes RemoteFiles::Call(const char* method, const Bytes& request) {
    // ISteamUnifiedMessages001, as exposed by the installed Steam client.
    const auto handle = Invoke<uint64_t>(messages_, 0, method, request.data(),
        static_cast<uint32_t>(request.size()), uint64_t(0));
    if (!handle) throw std::runtime_error("cloud_request_failed");
    struct Release {
        void* messages;
        uint64_t handle;
        ~Release() { Invoke<bool>(messages, 3, handle); }
    } release{messages_, handle};
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(30);
    uint32_t length = 0;
    int32_t result = 0;
    while (!Invoke<bool>(messages_, 1, handle, &length, &result)) {
        if (std::chrono::steady_clock::now() >= deadline)
            throw std::runtime_error("cloud_request_timeout");
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    if (result != 1) throw std::runtime_error("cloud_request_eresult_" + std::to_string(result));
    if (length > MaxResponseBytes) throw std::runtime_error("cloud_response_too_large");
    // Empty protobuf responses are complete at ResponseInfo. Steam rejects a
    // zero-length GetMethodResponseData buffer even when its address is valid.
    if (!length) return {};
    Bytes response(length);
    if (!Invoke<bool>(messages_, 2, handle, response.data(), length, false))
        throw std::runtime_error("cloud_response_read_failed");
    return response;
}

bool RemoteFiles::GetQuota(Quota& quota) {
    const Message response(Call("Cloud.ClientGetAppQuotaUsage#1", AppRequest().Encode()));
    if (!response.Has(4)) throw std::runtime_error("invalid_cloud_quota");
    quota.total = response.Number(4);
    const auto used = response.Number(2);
    quota.available = used >= quota.total ? 0 : quota.total - used;
    return true;
}

bool RemoteFiles::List(std::vector<File>& files) {
    auto request = AppRequest();
    request.Number(2, 0); // Full server inventory, including on a fresh computer.
    const Message response(Call("Cloud.GetAppFileChangelist#1", request.Encode()));
    if (response.Number(3)) throw std::runtime_error("incomplete_cloud_inventory");
    std::vector<std::string> prefixes;
    for (const auto& field : response.fields) {
        if (field.number == 4 && field.wire == 2)
            prefixes.emplace_back(field.bytes.begin(), field.bytes.end());
    }
    std::vector<File> inventory;
    for (const auto& field : response.fields) {
        if (field.number != 2) continue;
        if (field.wire != 2) throw std::runtime_error("invalid_cloud_inventory");
        const Message entry(field.bytes);
        if (entry.Number(5) != 0) continue; // Forgotten and explicitly deleted files.
        auto name = entry.Text(1);
        const auto index = entry.Number(7);
        if (!prefixes.empty()) {
            if (index >= prefixes.size()) throw std::runtime_error("invalid_cloud_path_prefix");
            name = prefixes[static_cast<size_t>(index)] + name;
        } else if (index) throw std::runtime_error("invalid_cloud_path_prefix");
        if (name.empty() || name.find('\0') != name.npos ||
            entry.Number(3) > uint64_t(std::numeric_limits<int64_t>::max()))
            throw std::runtime_error("invalid_cloud_inventory");
        inventory.push_back({std::move(name), entry.Number(4), static_cast<int64_t>(entry.Number(3)), true});
    }
    files = std::move(inventory);
    return true;
}

bool RemoteFiles::Exists(const std::string& name) {
    std::vector<File> files;
    List(files);
    return std::any_of(files.begin(), files.end(), [&](const File& file) { return file.name == name; });
}

bool RemoteFiles::Read(const std::string& name, Bytes& bytes) {
    auto request = AppRequest();
    request.Text(2, name);
    const Message response(Call("Cloud.ClientFileDownload#1", request.Encode()));
    if (response.Number(1) != AppId || response.Number(6))
        throw std::runtime_error("invalid_cloud_download");
    if (response.Number(11)) throw std::runtime_error("unsupported_cloud_encryption");
    const auto size = response.Number(3);
    if (size > MaxStorageBytes || response.Number(2) > MaxStorageBytes)
        throw std::runtime_error("cloud_file_too_large");
    auto downloaded = Transfer(L"GET", response, 7, 8, 9, 10);
    if (downloaded.size() != response.Number(2))
        throw std::runtime_error("cloud_download_verification_failed");
    if (size != response.Number(2)) {
        mz_zip_archive archive{};
        if (!mz_zip_reader_init_mem(&archive, downloaded.data(), downloaded.size(), 0))
            throw std::runtime_error("invalid_cloud_compression");
        struct CloseArchive {
            mz_zip_archive* archive;
            ~CloseArchive() { mz_zip_reader_end(archive); }
        } close{&archive};
        mz_zip_archive_file_stat entry{};
        if (mz_zip_reader_get_num_files(&archive) != 1 ||
            !mz_zip_reader_file_stat(&archive, 0, &entry) ||
            std::string_view(entry.m_filename) != "z" ||
            entry.m_uncomp_size != size || entry.m_is_directory || entry.m_is_encrypted)
            throw std::runtime_error("invalid_cloud_compression");
        // Only decode the transport wrapper. A save that is itself a ZIP has
        // equal wire/raw sizes and must retain its original bytes.
        Bytes raw(static_cast<size_t>(size));
        uint8_t empty = 0;
        if (!mz_zip_reader_extract_to_mem(&archive, 0,
                raw.empty() ? &empty : raw.data(), raw.size(), 0))
            throw std::runtime_error("invalid_cloud_compression");
        downloaded = std::move(raw);
    }
    if (downloaded.size() != size ||
        response.Data(4) != Sha1(downloaded))
        throw std::runtime_error("cloud_download_verification_failed");
    bytes = std::move(downloaded);
    return true;
}

bool RemoteFiles::Write(const std::string& name, const Bytes& bytes) {
    const auto digest = Hex(Sha1(bytes));
    auto request = AppRequest();
    request.Number(2, bytes.size());
    request.Text(3, name);
    request.Text(4, digest);
    request.Text(6, "all");
    const Message upload(Call("Cloud.BeginHTTPUpload#1", request.Encode()));
    try {
        Transfer(L"PUT", upload, 3, 4, 5, 6, bytes);
    } catch (const std::runtime_error&) {
        Message abort;
        abort.Number(1, 0);
        abort.Number(2, AppId);
        abort.Text(3, digest);
        abort.Text(4, name);
        Call("Cloud.CommitHTTPUpload#1", abort.Encode());
        throw;
    }
    Message commit;
    commit.Number(1, 1);
    commit.Number(2, AppId);
    commit.Text(3, digest);
    commit.Text(4, name);
    const Message response(Call("Cloud.CommitHTTPUpload#1", commit.Encode()));
    return response.Number(1) == 1;
}

bool RemoteFiles::Delete(const std::string& name) {
    Message request;
    request.Text(1, name);
    request.Number(2, AppId);
    Call("Cloud.Delete#1", request.Encode());
    return !Exists(name);
}

} // namespace Steam760Cleanup
