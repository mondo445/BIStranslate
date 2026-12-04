#pragma once

// volc_mt.h - Volcengine Machine Translation provider
//
// Endpoint:  https://translate.volcengineapi.com
// Action:    TranslateText
// Version:   2020-06-01
// Region:    cn-north-1
// Service:   translate
// Auth:      Volcengine V4 signature (HMAC-SHA256)
//
// Request body:
//   { "TargetLanguage": "zh", "SourceLanguage": "ru", "TextList": ["..."] }
// Response body:
//   { "TranslationList": [ { "Translation": "...", "DetectedSourceLanguage": "ru" } ],
//     "ResponseMetadata": { ..., "Error": null } }
//
// Limits: TextList length <= 16, total text <= 5000 chars. Errors are reported
// as ResponseMetadata.Error.Code / .Message with HTTP 200, so the error object
// must be checked separately from the status code.

#include <string>
#include <vector>

namespace wtvolc {

// Normalizes a language code for the MT API. Accepts the addon's existing codes
// ("zh", "en", "ru", ...), common regional spellings ("zh-CN", "en_US"), and
// returns "auto" unchanged so the caller can omit SourceLanguage.
std::string MapLanguageCode(const std::string& lang);

// True when the code means "detect the language automatically".
bool IsAutoLanguage(const std::string& lang);

// Splits text into chunks that each fit the API's total-length limit.
// Splits on a UTF-8 character boundary and prefers whitespace/punctuation
// boundaries so a chunk never ends mid-character. A single character longer
// than the limit is still emitted (the API will reject it, which is honest)
// rather than silently dropped.
std::vector<std::string> SplitForApi(const std::string& text, size_t maxTotalChars);

// Volcengine V4 signature. Returns the full Authorization header value, or an
// empty string when required inputs are missing.
std::string BuildAuthorization(const std::string& ak,
                               const std::string& sk,
                               const std::string& region,
                               const std::string& service,
                               const std::string& host,
                               const std::string& canonicalQuery,
                               const std::string& xDate,
                               const std::string& bodySha256Hex);

// ISO8601 basic timestamp in UTC, e.g. 20260101T101010Z.
std::string UtcTimestampNow();

// Converts text from a Windows code page to UTF-8. An empty or "utf-8" /
// "utf8" / "65001" setting is a no-op. Used because a Russian 1.12 client can
// hand chat text over as CP1251 rather than UTF-8.
std::string FromCodePageToUtf8(const std::string& text, const std::string& codePage);

// Converts UTF-8 text to a Windows code page. Returns the input unchanged when
// the code page is a UTF-8 setting or the conversion fails.
std::string FromUtf8ToCodePage(const std::string& text, const std::string& codePage);

} // namespace wtvolc
