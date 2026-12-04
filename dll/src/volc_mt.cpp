// volc_mt.cpp - Volcengine Machine Translation provider helpers
//
// Signature algorithm reference (official Volcengine "signature method" doc):
//   CanonicalRequest =
//     POST\n
//     /\n
//     CanonicalQueryString\n
//     content-type:<ct>\n
//     host:<host>\n
//     x-content-sha256:<bodyHash>\n
//     x-date:<xDate>\n
//     \n
//     content-type;host;x-content-sha256;x-date\n
//     <bodyHash>
//   StringToSign = HMAC-SHA256\n<xDate>\n<CredentialScope>\nHex(SHA256(CanonicalRequest))
//   CredentialScope = YYYYMMDD/region/service/request
//   kDate    = HMAC(sk, YYYYMMDD)
//   kRegion  = HMAC(kDate, region)
//   kService = HMAC(kRegion, service)
//   kSigning = HMAC(kService, "request")
//   Signature = Hex(HMAC(kSigning, StringToSign))

#include "volc_mt.h"

#include <windows.h>

#include <cctype>
#include <string>
#include <vector>

#include "sha256.h"

namespace wtvolc {

namespace {

const char* kContentType = "application/json";
const char* kSignedHeaders = "content-type;host;x-content-sha256;x-date";

std::string ToLowerAscii(const std::string& value) {
    std::string out = value;
    for (size_t i = 0; i < out.size(); ++i) {
        out[i] = static_cast<char>(::tolower(static_cast<unsigned char>(out[i])));
    }
    return out;
}

std::string TrimAscii(const std::string& value) {
    size_t begin = 0;
    size_t end = value.size();
    while (begin < end && (value[begin] == ' ' || value[begin] == '\t' ||
                           value[begin] == '\r' || value[begin] == '\n')) {
        ++begin;
    }
    while (end > begin && (value[end - 1] == ' ' || value[end - 1] == '\t' ||
                           value[end - 1] == '\r' || value[end - 1] == '\n')) {
        --end;
    }
    return value.substr(begin, end - begin);
}

bool IsUtf8CodePage(const std::string& codePage) {
    std::string normalized = ToLowerAscii(TrimAscii(codePage));
    return normalized.empty() || normalized == "utf-8" || normalized == "utf8" ||
           normalized == "65001" || normalized == "cp65001";
}

int ResolveCodePage(const std::string& codePage) {
    std::string normalized = ToLowerAscii(TrimAscii(codePage));
    if (normalized.empty() || IsUtf8CodePage(normalized)) {
        return CP_UTF8;
    }

    // Accept "1251", "cp1251", "windows-1251" and "win-1251".
    std::string digits;
    for (size_t i = 0; i < normalized.size(); ++i) {
        char c = normalized[i];
        if (c >= '0' && c <= '9') {
            digits.push_back(c);
        } else if (!digits.empty()) {
            // Digits must be a trailing run for the accepted spellings.
            if (c != ' ') {
                digits.clear();
            }
        }
    }

    if (digits.empty()) {
        return 0;
    }
    return atoi(digits.c_str());
}

} // namespace

bool IsAutoLanguage(const std::string& lang) {
    std::string normalized = ToLowerAscii(TrimAscii(lang));
    return normalized.empty() || normalized == "auto" || normalized == "detect" ||
           normalized == "unknown";
}

std::string MapLanguageCode(const std::string& lang) {
    std::string normalized = ToLowerAscii(TrimAscii(lang));
    if (normalized.empty()) {
        return "auto";
    }

    // Regional / underscored spellings -> the bare code the MT API expects.
    size_t cut = normalized.find_first_of("-_");
    std::string base = cut == std::string::npos ? normalized : normalized.substr(0, cut);

    if (base == "auto" || base == "detect" || base == "unknown") {
        return "auto";
    }

    // Volcengine spells Chinese as "zh" (simplified) and "zh-Hant" (traditional).
    if (base == "zh") {
        bool traditional = normalized.find("tw") != std::string::npos ||
                           normalized.find("hk") != std::string::npos ||
                           normalized.find("hant") != std::string::npos;
        return traditional ? "zh-Hant" : "zh";
    }

    // Portuguese (Brazil) is a separate code in the MT language list.
    if (base == "pt" && normalized.find("br") != std::string::npos) {
        return "pt-BR";
    }

    // Everything else is already ISO-639-1, which the MT API accepts.
    return base;
}

std::vector<std::string> SplitForApi(const std::string& text, size_t maxTotalChars) {
    std::vector<std::string> chunks;
    if (text.empty()) {
        return chunks;
    }
    if (maxTotalChars == 0 || text.size() <= maxTotalChars) {
        chunks.push_back(text);
        return chunks;
    }

    size_t pos = 0;
    while (pos < text.size()) {
        size_t capacity = maxTotalChars;
        size_t end = pos + capacity;
        if (end >= text.size()) {
            end = text.size();
        } else {
            // Back off to a UTF-8 character boundary: continuation bytes are
            // 10xxxxxx, so walk back while the byte at the cut is one.
            while (end > pos && (static_cast<unsigned char>(text[end]) & 0xC0) == 0x80) {
                --end;
            }
            if (end == pos) {
                // A single multi-byte character exceeds the limit; emit it whole.
                end = pos + capacity;
                while (end < text.size() && (static_cast<unsigned char>(text[end]) & 0xC0) == 0x80) {
                    ++end;
                }
            }

            // Prefer to cut after whitespace or punctuation so words stay intact.
            size_t soft = end;
            size_t floor = pos + (capacity / 2);
            while (soft > floor && soft > pos) {
                unsigned char c = static_cast<unsigned char>(text[soft - 1]);
                if (c == ' ' || c == '\n' || c == '\t' || c == ',' || c == '.' ||
                    c == '!' || c == '?' || c == ';' || c == ':' ||
                    static_cast<unsigned char>(text[soft]) == ' ') {
                    break;
                }
                --soft;
            }
            if (soft > floor && soft > pos) {
                end = soft;
            }
        }

        chunks.push_back(text.substr(pos, end - pos));
        pos = end;
    }

    return chunks;
}

std::string UtcTimestampNow() {
    SYSTEMTIME utc;
    GetSystemTime(&utc);

    char buffer[32];
    // YYYYMMDDTHHMMSSZ
#if defined(_MSC_VER)
    sprintf_s(buffer, sizeof(buffer), "%04u%02u%02uT%02u%02u%02uZ",
              utc.wYear, utc.wMonth, utc.wDay, utc.wHour, utc.wMinute, utc.wSecond);
#else
    snprintf(buffer, sizeof(buffer), "%04u%02u%02uT%02u%02u%02uZ",
             utc.wYear, utc.wMonth, utc.wDay, utc.wHour, utc.wMinute, utc.wSecond);
#endif
    return std::string(buffer);
}

std::string BuildAuthorization(const std::string& ak,
                               const std::string& sk,
                               const std::string& region,
                               const std::string& service,
                               const std::string& host,
                               const std::string& canonicalQuery,
                               const std::string& xDate,
                               const std::string& bodySha256Hex) {
    if (ak.empty() || sk.empty() || region.empty() || service.empty() ||
        host.empty() || xDate.size() < 8 || bodySha256Hex.empty()) {
        return "";
    }

    // "content-type:<value>" must match the header actually sent, so the value
    // is fixed here rather than taken from a caller.
    std::string canonicalHeaders =
        std::string("content-type:") + kContentType + "\n" +
        "host:" + host + "\n" +
        "x-content-sha256:" + bodySha256Hex + "\n" +
        "x-date:" + xDate + "\n";

    // Note the blank line between canonical headers and SignedHeaders: the
    // canonical headers block already ends in \n, then join adds another.
    std::string canonicalRequest =
        "POST\n" +
        std::string("/") + "\n" +
        canonicalQuery + "\n" +
        canonicalHeaders + "\n" +
        kSignedHeaders + "\n" +
        bodySha256Hex;

    std::string credentialScope = xDate.substr(0, 8) + "/" + region + "/" + service + "/request";
    std::string stringToSign =
        "HMAC-SHA256\n" + xDate + "\n" + credentialScope + "\n" +
        wtcrypto::Sha256Hex(canonicalRequest);

    std::string kDate = wtcrypto::HmacSha256Raw(sk, credentialScope.substr(0, 8));
    std::string kRegion = wtcrypto::HmacSha256Raw(kDate, region);
    std::string kService = wtcrypto::HmacSha256Raw(kRegion, service);
    std::string kSigning = wtcrypto::HmacSha256Raw(kService, "request");
    std::string signature = wtcrypto::ToHex(wtcrypto::HmacSha256Raw(kSigning, stringToSign));

    return "HMAC-SHA256 Credential=" + ak + "/" + credentialScope +
           ", SignedHeaders=" + kSignedHeaders +
           ", Signature=" + signature;
}

std::string FromCodePageToUtf8(const std::string& text, const std::string& codePage) {
    if (text.empty() || IsUtf8CodePage(codePage)) {
        return text;
    }

    int cp = ResolveCodePage(codePage);
    if (cp == 0 || cp == CP_UTF8) {
        return text;
    }

    // Two passes: size the wide buffer, then write it. MB_ERR_INVALID_CHARS
    // keeps genuinely broken bytes from being silently guessed.
    int wideLen = MultiByteToWideChar(static_cast<UINT>(cp), MB_ERR_INVALID_CHARS,
                                      text.c_str(), static_cast<int>(text.size()),
                                      nullptr, 0);
    if (wideLen <= 0) {
        // Retry without the strict flag: chat text often carries stray control
        // bytes, and dropping them is better than failing the whole line.
        wideLen = MultiByteToWideChar(static_cast<UINT>(cp), 0,
                                      text.c_str(), static_cast<int>(text.size()),
                                      nullptr, 0);
        if (wideLen <= 0) {
            return text;
        }
    }

    std::wstring wide(static_cast<size_t>(wideLen), L'\0');
    UINT flags = MB_ERR_INVALID_CHARS;
    if (MultiByteToWideChar(static_cast<UINT>(cp), flags, text.c_str(),
                            static_cast<int>(text.size()), &wide[0], wideLen) <= 0) {
        if (MultiByteToWideChar(static_cast<UINT>(cp), 0, text.c_str(),
                                static_cast<int>(text.size()), &wide[0], wideLen) <= 0) {
            return text;
        }
    }

    int utf8Len = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), wideLen,
                                      nullptr, 0, nullptr, nullptr);
    if (utf8Len <= 0) {
        return text;
    }

    std::string utf8(static_cast<size_t>(utf8Len), '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), wideLen, &utf8[0], utf8Len, nullptr, nullptr);
    return utf8;
}

std::string FromUtf8ToCodePage(const std::string& text, const std::string& codePage) {
    if (text.empty() || IsUtf8CodePage(codePage)) {
        return text;
    }

    int cp = ResolveCodePage(codePage);
    if (cp == 0 || cp == CP_UTF8) {
        return text;
    }

    int wideLen = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                      text.c_str(), static_cast<int>(text.size()),
                                      nullptr, 0);
    if (wideLen <= 0) {
        return text;
    }

    std::wstring wide(static_cast<size_t>(wideLen), L'\0');
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.c_str(),
                            static_cast<int>(text.size()), &wide[0], wideLen) <= 0) {
        return text;
    }

    // Some translations cannot be represented in the client code page at all:
    // a CP1251 Russian client receiving a Chinese translation has no glyphs for
    // it. Converting anyway would turn the whole line into "?". Detect the
    // substitution and keep UTF-8 when it happens, so a client that can render
    // CJK still shows the text.
    BOOL usedDefaultChar = FALSE;
    char defaultChar = '?';
    int outLen = WideCharToMultiByte(static_cast<UINT>(cp), WC_NO_BEST_FIT_CHARS,
                                     wide.c_str(), wideLen,
                                     nullptr, 0, &defaultChar, &usedDefaultChar);
    if (outLen <= 0 || usedDefaultChar) {
        return text;
    }

    std::string out(static_cast<size_t>(outLen), '\0');
    BOOL usedDefaultChar2 = FALSE;
    if (WideCharToMultiByte(static_cast<UINT>(cp), WC_NO_BEST_FIT_CHARS, wide.c_str(), wideLen,
                            &out[0], outLen, &defaultChar, &usedDefaultChar2) <= 0 ||
        usedDefaultChar2) {
        return text;
    }
    return out;
}

} // namespace wtvolc
