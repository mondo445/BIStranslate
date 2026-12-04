#pragma once

// sha256.h - self-contained SHA-256 and HMAC-SHA256
//
// Needed by the Volcengine V4 request signature. Deliberately dependency-free:
// the DLL builds 32-bit with a static runtime for WoW 1.12, and pulling in
// OpenSSL for one hash would mean shipping extra DLLs or fighting a static
// 32-bit build. These primitives are small and fully covered by the
// self-test below (RunSha256SelfTest).

#include <cstdint>
#include <cstring>
#include <string>

namespace wtcrypto {

class Sha256 {
public:
    Sha256() { Reset(); }

    void Reset() {
        state_[0] = 0x6a09e667u;
        state_[1] = 0xbb67ae85u;
        state_[2] = 0x3c6ef372u;
        state_[3] = 0xa54ff53au;
        state_[4] = 0x510e527fu;
        state_[5] = 0x9b05688cu;
        state_[6] = 0x1f83d9abu;
        state_[7] = 0x5be0cd19u;
        totalBytes_ = 0;
        bufferLen_ = 0;
    }

    void Update(const void* data, size_t len) {
        const uint8_t* p = static_cast<const uint8_t*>(data);
        totalBytes_ += len;

        if (bufferLen_ > 0) {
            size_t need = 64 - bufferLen_;
            size_t take = len < need ? len : need;
            memcpy(buffer_ + bufferLen_, p, take);
            bufferLen_ += take;
            p += take;
            len -= take;
            if (bufferLen_ == 64) {
                Transform(buffer_);
                bufferLen_ = 0;
            }
        }

        while (len >= 64) {
            Transform(p);
            p += 64;
            len -= 64;
        }

        if (len > 0) {
            memcpy(buffer_, p, len);
            bufferLen_ = len;
        }
    }

    void Update(const std::string& data) { Update(data.data(), data.size()); }

    // Writes the 32-byte digest. Finalizes, so the object must be Reset()
    // before reuse.
    void Final(uint8_t out[32]) {
        uint64_t bitLen = totalBytes_ * 8;

        uint8_t pad[72];
        size_t padLen = 0;
        pad[padLen++] = 0x80;
        size_t rem = (bufferLen_ + 1) % 64;
        size_t zeros = (rem <= 56) ? (56 - rem) : (120 - rem);
        memset(pad + padLen, 0, zeros);
        padLen += zeros;

        for (int i = 7; i >= 0; --i) {
            pad[padLen++] = static_cast<uint8_t>((bitLen >> (i * 8)) & 0xff);
        }

        Update(pad, padLen);

        for (int i = 0; i < 8; ++i) {
            out[i * 4 + 0] = static_cast<uint8_t>((state_[i] >> 24) & 0xff);
            out[i * 4 + 1] = static_cast<uint8_t>((state_[i] >> 16) & 0xff);
            out[i * 4 + 2] = static_cast<uint8_t>((state_[i] >> 8) & 0xff);
            out[i * 4 + 3] = static_cast<uint8_t>(state_[i] & 0xff);
        }
    }

    std::string Digest() {
        uint8_t out[32];
        Final(out);
        return std::string(reinterpret_cast<const char*>(out), 32);
    }

    std::string HexDigest() {
        static const char* kHex = "0123456789abcdef";
        std::string bin = Digest();
        std::string hex;
        hex.reserve(64);
        for (size_t i = 0; i < bin.size(); ++i) {
            unsigned char c = static_cast<unsigned char>(bin[i]);
            hex.push_back(kHex[c >> 4]);
            hex.push_back(kHex[c & 0x0f]);
        }
        return hex;
    }

private:
    static uint32_t Rotr(uint32_t x, int n) {
        return (x >> n) | (x << (32 - n));
    }

    void Transform(const uint8_t* chunk) {
        static const uint32_t K[64] = {
            0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
            0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
            0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
            0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
            0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
            0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
            0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
            0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
            0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
            0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
            0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
            0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
            0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
            0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
            0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
            0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
        };

        uint32_t w[64];
        for (int i = 0; i < 16; ++i) {
            w[i] = (static_cast<uint32_t>(chunk[i * 4 + 0]) << 24) |
                   (static_cast<uint32_t>(chunk[i * 4 + 1]) << 16) |
                   (static_cast<uint32_t>(chunk[i * 4 + 2]) << 8) |
                   static_cast<uint32_t>(chunk[i * 4 + 3]);
        }
        for (int i = 16; i < 64; ++i) {
            uint32_t s0 = Rotr(w[i - 15], 7) ^ Rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
            uint32_t s1 = Rotr(w[i - 2], 17) ^ Rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }

        uint32_t a = state_[0], b = state_[1], c = state_[2], d = state_[3];
        uint32_t e = state_[4], f = state_[5], g = state_[6], h = state_[7];

        for (int i = 0; i < 64; ++i) {
            uint32_t S1 = Rotr(e, 6) ^ Rotr(e, 11) ^ Rotr(e, 25);
            uint32_t ch = (e & f) ^ ((~e) & g);
            uint32_t t1 = h + S1 + ch + K[i] + w[i];
            uint32_t S0 = Rotr(a, 2) ^ Rotr(a, 13) ^ Rotr(a, 22);
            uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
            uint32_t t2 = S0 + maj;

            h = g; g = f; f = e; e = d + t1;
            d = c; c = b; b = a; a = t1 + t2;
        }

        state_[0] += a; state_[1] += b; state_[2] += c; state_[3] += d;
        state_[4] += e; state_[5] += f; state_[6] += g; state_[7] += h;
    }

    uint32_t state_[8];
    uint8_t buffer_[64];
    uint64_t totalBytes_;
    size_t bufferLen_;
};

inline std::string ToHex(const std::string& raw) {
    static const char* kHex = "0123456789abcdef";
    std::string hex;
    hex.reserve(raw.size() * 2);
    for (size_t i = 0; i < raw.size(); ++i) {
        unsigned char c = static_cast<unsigned char>(raw[i]);
        hex.push_back(kHex[c >> 4]);
        hex.push_back(kHex[c & 0x0f]);
    }
    return hex;
}

inline std::string Sha256Hex(const std::string& data) {
    Sha256 ctx;
    ctx.Update(data);
    return ctx.HexDigest();
}

inline std::string Sha256Raw(const std::string& data) {
    Sha256 ctx;
    ctx.Update(data);
    return ctx.Digest();
}

// Returns the raw 32-byte HMAC. Chained derivations (Volcengine's key ladder)
// pass a raw digest as the next key, so raw output must stay available.
inline std::string HmacSha256Raw(const std::string& key, const std::string& data) {
    uint8_t k[64];
    memset(k, 0, sizeof(k));

    if (key.size() > 64) {
        std::string hashed = Sha256Raw(key);
        memcpy(k, hashed.data(), hashed.size());
    } else if (!key.empty()) {
        memcpy(k, key.data(), key.size());
    }

    std::string ipad(64, '\0');
    std::string opad(64, '\0');
    for (size_t i = 0; i < 64; ++i) {
        ipad[i] = static_cast<char>(k[i] ^ 0x36);
        opad[i] = static_cast<char>(k[i] ^ 0x5c);
    }

    Sha256 inner;
    inner.Update(ipad);
    inner.Update(data);
    std::string innerDigest = inner.Digest();

    Sha256 outer;
    outer.Update(opad);
    outer.Update(innerDigest);
    return outer.Digest();
}

inline std::string HmacSha256Hex(const std::string& key, const std::string& data) {
    return ToHex(HmacSha256Raw(key, data));
}

// Self-test against the FIPS-180 / RFC 4231 vectors. Cheap, and it runs on the
// translation worker thread path only once at provider configure time.
inline bool RunSha256SelfTest() {
    if (Sha256Hex("abc") != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") {
        return false;
    }
    if (Sha256Hex("") != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855") {
        return false;
    }
    if (Sha256Hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") !=
        "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1") {
        return false;
    }
    // RFC 4231 test case 1
    if (HmacSha256Hex(std::string(20, '\x0b'), "Hi There") !=
        "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7") {
        return false;
    }
    // RFC 4231 test case 2: short key padding path
    if (HmacSha256Hex("Jefe", "what do ya want for nothing?") !=
        "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843") {
        return false;
    }
    return true;
}

} // namespace wtcrypto
