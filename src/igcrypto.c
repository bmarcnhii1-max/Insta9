/* igcrypto.c - see igcrypto.h. AES-256-GCM (encrypt only) and RSA PKCS#1 v1.5
 * public-key encryption in portable C99, no platform crypto dependency, so the
 * same code runs on the iOS 9 target and in the host test (gcc). */
#include "igcrypto.h"
#include "igp256.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/* ---------------- AES-256 (encrypt block only, enough for GCM) ---------------- */

static unsigned char ig_sbox[256];
static int ig_sbox_ready = 0;

static unsigned char ig_gf_mul(unsigned char a, unsigned char b) {
    unsigned char p = 0;
    while (b) {
        if (b & 1) p ^= a;
        unsigned char hi = a & 0x80;
        a <<= 1;
        if (hi) a ^= 0x1b;
        b >>= 1;
    }
    return p;
}

static void ig_sbox_init(void) {
    if (ig_sbox_ready) return;
    for (int i = 0; i < 256; i++) {
        unsigned char inv = 0;
        if (i != 0) {
            /* a^254 in GF(2^8) */
            unsigned char result = 1, base = (unsigned char)i;
            int e = 254;
            while (e) {
                if (e & 1) result = ig_gf_mul(result, base);
                base = ig_gf_mul(base, base);
                e >>= 1;
            }
            inv = result;
        }
        unsigned char s = inv;
        s ^= (unsigned char)((inv << 1) | (inv >> 7));
        s ^= (unsigned char)((inv << 2) | (inv >> 6));
        s ^= (unsigned char)((inv << 3) | (inv >> 5));
        s ^= (unsigned char)((inv << 4) | (inv >> 4));
        ig_sbox[i] = (unsigned char)(s ^ 0x63);
    }
    ig_sbox_ready = 1;
}

static void ig_aes256_expand(const unsigned char *key, unsigned char *rk) {
    static const unsigned char rcon[7] = {0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40};
    ig_sbox_init();
    memcpy(rk, key, 32);
    int bytes = 32;
    int r = 0;
    unsigned char tmp[4];
    while (bytes < 240) {
        memcpy(tmp, rk + bytes - 4, 4);
        if (bytes % 32 == 0) {
            unsigned char t = tmp[0];
            tmp[0] = ig_sbox[tmp[1]] ^ rcon[r++];
            tmp[1] = ig_sbox[tmp[2]];
            tmp[2] = ig_sbox[tmp[3]];
            tmp[3] = ig_sbox[t];
        } else if (bytes % 32 == 16) {
            tmp[0] = ig_sbox[tmp[0]];
            tmp[1] = ig_sbox[tmp[1]];
            tmp[2] = ig_sbox[tmp[2]];
            tmp[3] = ig_sbox[tmp[3]];
        }
        for (int i = 0; i < 4; i++) {
            rk[bytes] = (unsigned char)(rk[bytes - 32] ^ tmp[i]);
            bytes++;
        }
    }
}

static void ig_add_round_key(unsigned char *s, const unsigned char *rk) {
    for (int i = 0; i < 16; i++) s[i] ^= rk[i];
}

static void ig_sub_bytes(unsigned char *s) {
    for (int i = 0; i < 16; i++) s[i] = ig_sbox[s[i]];
}

static void ig_shift_rows(unsigned char *s) {
    unsigned char t;
    /* row 1: left rotate by 1 (indices 1,5,9,13) */
    t = s[1]; s[1] = s[5]; s[5] = s[9]; s[9] = s[13]; s[13] = t;
    /* row 2: left rotate by 2 (indices 2,6,10,14) */
    t = s[2]; s[2] = s[10]; s[10] = t; t = s[6]; s[6] = s[14]; s[14] = t;
    /* row 3: left rotate by 3 (indices 3,7,11,15) */
    t = s[15]; s[15] = s[11]; s[11] = s[7]; s[7] = s[3]; s[3] = t;
}

static void ig_mix_columns(unsigned char *s) {
    for (int c = 0; c < 4; c++) {
        unsigned char *a = s + c * 4;
        unsigned char a0 = a[0], a1 = a[1], a2 = a[2], a3 = a[3];
        a[0] = (unsigned char)(ig_gf_mul(a0, 2) ^ ig_gf_mul(a1, 3) ^ a2 ^ a3);
        a[1] = (unsigned char)(a0 ^ ig_gf_mul(a1, 2) ^ ig_gf_mul(a2, 3) ^ a3);
        a[2] = (unsigned char)(a0 ^ a1 ^ ig_gf_mul(a2, 2) ^ ig_gf_mul(a3, 3));
        a[3] = (unsigned char)(ig_gf_mul(a0, 3) ^ a1 ^ a2 ^ ig_gf_mul(a3, 2));
    }
}

static void ig_aes256_encrypt_block(const unsigned char *rk, const unsigned char *in, unsigned char *out) {
    unsigned char s[16];
    memcpy(s, in, 16);
    ig_add_round_key(s, rk);
    for (int round = 1; round < 14; round++) {
        ig_sub_bytes(s);
        ig_shift_rows(s);
        ig_mix_columns(s);
        ig_add_round_key(s, rk + round * 16);
    }
    ig_sub_bytes(s);
    ig_shift_rows(s);
    ig_add_round_key(s, rk + 14 * 16);
    memcpy(out, s, 16);
}

/* ---------------- GCM ---------------- */

static void ig_ghash_mul(const unsigned char *x, const unsigned char *h, unsigned char *out) {
    unsigned char z[16];
    unsigned char v[16];
    memset(z, 0, sizeof(z));
    memcpy(v, h, 16);
    for (int i = 0; i < 128; i++) {
        int bit = (x[i >> 3] >> (7 - (i & 7))) & 1;
        if (bit) {
            for (int j = 0; j < 16; j++) z[j] ^= v[j];
        }
        int lsb = v[15] & 1;
        unsigned char carry = 0;
        for (int j = 0; j < 16; j++) {
            unsigned char nc = (unsigned char)(v[j] & 1);
            v[j] = (unsigned char)((v[j] >> 1) | (carry << 7));
            carry = nc;
        }
        if (lsb) v[0] ^= 0xe1;
    }
    memcpy(out, z, 16);
}

static void ig_ghash_update(const unsigned char *h, unsigned char *y, const unsigned char *data, size_t len) {
    for (size_t off = 0; off < len; off += 16) {
        unsigned char blk[16];
        size_t n = len - off < 16 ? len - off : 16;
        memset(blk, 0, sizeof(blk));
        memcpy(blk, data + off, n);
        unsigned char tmp[16];
        for (int j = 0; j < 16; j++) tmp[j] = (unsigned char)(y[j] ^ blk[j]);
        ig_ghash_mul(tmp, h, y);
    }
}

static void ig_inc32(unsigned char *blk) {
    for (int i = 15; i >= 12; i--) {
        blk[i] = (unsigned char)(blk[i] + 1);
        if (blk[i] != 0) break;
    }
}

int ig_aes256_gcm_encrypt(const unsigned char *key32, const unsigned char *iv12,
                          const unsigned char *aad, size_t aad_len,
                          const unsigned char *pt, size_t pt_len,
                          unsigned char *ct_out, unsigned char *tag_out) {
    if (!key32 || !iv12 || !aad || !pt || !ct_out || !tag_out) return -1;
    if (aad_len && !aad) return -1;

    unsigned char rk[240];
    unsigned char h[16];
    unsigned char j0[16];
    ig_aes256_expand(key32, rk);
    memset(h, 0, sizeof(h));
    ig_aes256_encrypt_block(rk, h, h); /* H = AES_K(0) */

    memcpy(j0, iv12, 12);
    j0[12] = 0; j0[13] = 0; j0[14] = 0; j0[15] = 1;

    /* CTR encryption starting from inc32(J0). */
    unsigned char ctr[16];
    memcpy(ctr, j0, 16);
    for (size_t off = 0; off < pt_len; off += 16) {
        unsigned char ks[16];
        ig_inc32(ctr);
        ig_aes256_encrypt_block(rk, ctr, ks);
        size_t n = pt_len - off < 16 ? pt_len - off : 16;
        for (size_t j = 0; j < n; j++) ct_out[off + j] = (unsigned char)(pt[off + j] ^ ks[j]);
    }

    unsigned char y[16];
    memset(y, 0, sizeof(y));
    if (aad_len) ig_ghash_update(h, y, aad, aad_len);
    if (pt_len) ig_ghash_update(h, y, ct_out, pt_len);
    unsigned char lenblk[16];
    memset(lenblk, 0, sizeof(lenblk));
    unsigned long long abit = (unsigned long long)aad_len * 8ull;
    unsigned long long cbit = (unsigned long long)pt_len * 8ull;
    for (int i = 0; i < 8; i++) {
        lenblk[i] = (unsigned char)(abit >> (56 - 8 * i));
        lenblk[8 + i] = (unsigned char)(cbit >> (56 - 8 * i));
    }
    {
        unsigned char tmp[16];
        for (int j = 0; j < 16; j++) tmp[j] = (unsigned char)(y[j] ^ lenblk[j]);
        ig_ghash_mul(tmp, h, y);
    }
    unsigned char ej0[16];
    ig_aes256_encrypt_block(rk, j0, ej0);
    for (int j = 0; j < 16; j++) tag_out[j] = (unsigned char)(ej0[j] ^ y[j]);
    return 0;
}

/* ---------------- RSA public key (SPKI DER) ---------------- */

#define IG_RSA_MAX_K 512
#define IG_RSA_MAX_LIMBS (IG_RSA_MAX_K / 4)

static int ig_der_read(const unsigned char *buf, size_t len, unsigned char *tag,
                       const unsigned char **content, size_t *clen, size_t *consumed) {
    if (!buf || len < 2) return -1;
    *tag = buf[0];
    size_t pos = 1;
    unsigned char lb = buf[pos++];
    size_t n;
    if (lb & 0x80) {
        size_t nb = lb & 0x7f;
        if (nb == 0 || nb > 4 || len < pos + nb) return -1;
        n = 0;
        for (size_t i = 0; i < nb; i++) n = (n << 8) | buf[pos++];
    } else {
        n = lb;
    }
    if (len < pos + n) return -1;
    *content = buf + pos;
    *clen = n;
    *consumed = pos + n;
    return 0;
}

static int ig_parse_spki(const unsigned char *spki, size_t spki_len,
                         const unsigned char **mod, size_t *mod_len,
                         unsigned long long *exp_out) {
    unsigned char tag;
    const unsigned char *content;
    size_t clen, consumed, used = 0;
    if (ig_der_read(spki, spki_len, &tag, &content, &clen, &consumed) != 0 || tag != 0x30) return -1;
    const unsigned char *p = content;
    size_t remain = clen;
    used = consumed;

    // Peek the first inner element: SEQUENCE = SPKI algorithm id,
    // INTEGER = bare PKCS#1 RSAPublicKey (both accepted by RSA.import_key).
    if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0) return -1;
    if (tag == 0x30) {
        p += consumed; remain -= consumed;
        (void)used;

        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x03) return -1;
        if (clen < 2 || content[0] != 0) return -1;
        p = content + 1;
        remain = clen - 1;

        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x30) return -1;
        p = content; remain = clen;
    } else if (tag != 0x02) {
        return -1;
    }

    const unsigned char *m = NULL;
    size_t mlen = 0;
    unsigned long long e = 0;
    for (int idx = 0; idx < 2; idx++) {
        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x02) return -1;
        const unsigned char *v = content;
        size_t vl = clen;
        while (vl > 1 && v[0] == 0) { v++; vl--; }
        if (idx == 0) {
            if (vl == 0 || vl > IG_RSA_MAX_K) return -1;
            m = v; mlen = vl;
        } else {
            if (vl > 8) return -1;
            e = 0;
            for (size_t i = 0; i < vl; i++) e = (e << 8) | v[i];
            if (e == 0) return -1;
        }
        p += consumed; remain -= consumed;
    }
    *mod = m;
    *mod_len = mlen;
    *exp_out = e;
    return 0;
}

int ig_rsa_modulus_len(const unsigned char *spki, size_t spki_len, size_t *k_out) {
    const unsigned char *mod;
    size_t mod_len;
    unsigned long long e;
    if (!spki || !k_out) return -1;
    if (ig_parse_spki(spki, spki_len, &mod, &mod_len, &e) != 0) return -1;
    *k_out = mod_len;
    return 0;
}

/* Little-endian 32-bit limb bignum helpers. */
static void ig_bn_bytes_to_limbs(const unsigned char *bytes, size_t blen, uint32_t *out, int nl) {
    for (int i = 0; i < nl; i++) out[i] = 0;
    for (size_t i = 0; i < blen; i++) {
        size_t from_end = blen - 1 - i;
        out[from_end / 4] |= (uint32_t)bytes[i] << ((from_end % 4) * 8);
    }
}

static void ig_bn_limbs_to_bytes(const uint32_t *limbs, int nl, unsigned char *out, size_t out_len) {
    size_t full = (size_t)nl * 4;
    for (size_t i = 0; i < out_len; i++) {
        size_t limb = (full - 1 - i) / 4;
        out[i] = (unsigned char)(limbs[limb] >> (((full - 1 - i) % 4) * 8));
    }
}

static int ig_bn_cmp(const uint32_t *a, const uint32_t *b, int nl) {
    for (int i = nl - 1; i >= 0; i--) {
        if (a[i] != b[i]) return a[i] > b[i] ? 1 : -1;
    }
    return 0;
}

static void ig_bn_sub(const uint32_t *a, const uint32_t *b, int nl, uint32_t *out) {
    uint32_t borrow = 0;
    for (int i = 0; i < nl; i++) {
        uint64_t av = a[i];
        uint64_t bv = (uint64_t)b[i] + borrow;
        out[i] = (uint32_t)(av - bv);
        borrow = av < bv ? 1 : 0;
    }
}

/* out (nl+1 limbs) = in ((2nl+2) limbs) mod mod (nl limbs, top limb nonzero). */
static void ig_bn_reduce(const uint32_t *in, int in_limbs, const uint32_t *mod, int nl, uint32_t *out) {
    uint32_t rem[IG_RSA_MAX_LIMBS + 1];
    uint32_t modex[IG_RSA_MAX_LIMBS + 1];
    for (int i = 0; i <= nl; i++) rem[i] = 0;
    for (int i = 0; i < nl; i++) modex[i] = mod[i];
    modex[nl] = 0;

    int hi = in_limbs * 32 - 1;
    while (hi > 0) {
        int limb = hi / 32;
        if (limb < in_limbs && in[limb] != 0) break;
        hi--;
    }
    for (int bit = hi; bit >= 0; bit--) {
        uint32_t carry = 0;
        for (int i = 0; i <= nl; i++) {
            uint32_t nc = rem[i] >> 31;
            rem[i] = (rem[i] << 1) | carry;
            carry = nc;
        }
        if ((in[bit / 32] >> (bit % 32)) & 1u) rem[0] |= 1u;
        if (ig_bn_cmp(rem, modex, nl + 1) >= 0) {
            uint32_t sub[IG_RSA_MAX_LIMBS + 1];
            ig_bn_sub(rem, modex, nl + 1, sub);
            memcpy(rem, sub, sizeof(uint32_t) * (nl + 1));
        }
    }
    for (int i = 0; i < nl; i++) out[i] = rem[i];
}

static void ig_bn_mulmod(const uint32_t *a, const uint32_t *b, const uint32_t *mod, int nl, uint32_t *out) {
    uint32_t prod[2 * IG_RSA_MAX_LIMBS + 2];
    for (int i = 0; i < 2 * nl + 2; i++) prod[i] = 0;
    for (int i = 0; i < nl; i++) {
        uint64_t carry = 0;
        for (int j = 0; j < nl; j++) {
            uint64_t t = (uint64_t)a[i] * b[j] + prod[i + j] + carry;
            prod[i + j] = (uint32_t)t;
            carry = t >> 32;
        }
        int idx = i + nl;
        while (carry && idx < 2 * nl + 2) {
            uint64_t t = (uint64_t)prod[idx] + carry;
            prod[idx] = (uint32_t)t;
            carry = t >> 32;
            idx++;
        }
    }
    ig_bn_reduce(prod, 2 * nl + 2, mod, nl, out);
}

int ig_rsa_pkcs1_encrypt(const unsigned char *spki, size_t spki_len,
                         const unsigned char *msg, size_t msg_len,
                         const unsigned char *ps, size_t ps_len,
                         unsigned char *out, size_t out_cap, size_t *out_len) {
    const unsigned char *mod;
    size_t k;
    unsigned long long e;
    if (!spki || !msg || !ps || !out || !out_len || msg_len == 0) return -1;
    if (ig_parse_spki(spki, spki_len, &mod, &k, &e) != 0) return -1;
    if (k > IG_RSA_MAX_K || msg_len > k - 11) return -1;
    if (ps_len != k - msg_len - 3) return -1;
    for (size_t i = 0; i < ps_len; i++) if (ps[i] == 0) return -1;
    if (out_cap < k) return -1;

    int nl = (int)((k + 3) / 4);
    unsigned char em[IG_RSA_MAX_K];
    memset(em, 0, sizeof(em));
    em[1] = 0x02;
    memcpy(em + 2, ps, ps_len);
    em[2 + ps_len] = 0x00;
    memcpy(em + 3 + ps_len, msg, msg_len);

    uint32_t nlimbs[IG_RSA_MAX_LIMBS];
    uint32_t base[IG_RSA_MAX_LIMBS];
    uint32_t result[IG_RSA_MAX_LIMBS];
    uint32_t tmp[IG_RSA_MAX_LIMBS];
    ig_bn_bytes_to_limbs(mod, k, nlimbs, nl);
    ig_bn_bytes_to_limbs(em, k, base, nl);
    for (int i = 0; i < nl; i++) result[i] = 0;
    result[0] = 1;
    /* result = em^e mod n, most-significant exponent bit first. */
    int hi = 63;
    while (hi > 0 && ((e >> hi) & 1ull) == 0) hi--;
    for (int bit = hi; bit >= 0; bit--) {
        ig_bn_mulmod(result, result, nlimbs, nl, tmp);
        memcpy(result, tmp, sizeof(uint32_t) * nl);
        if ((e >> bit) & 1ull) {
            ig_bn_mulmod(result, base, nlimbs, nl, tmp);
            memcpy(result, tmp, sizeof(uint32_t) * nl);
        }
    }
    ig_bn_limbs_to_bytes(result, nl, out, k);
    *out_len = k;
    return 0;
}

/* ---------------- password payload assembly ---------------- */

static const char ig_b64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static void ig_b64_encode(const unsigned char *in, size_t len, char *out) {
    size_t o = 0;
    for (size_t i = 0; i < len; i += 3) {
        size_t remain = len - i;
        unsigned int v = in[i] << 16;
        if (remain > 1) v |= in[i + 1] << 8;
        if (remain > 2) v |= in[i + 2];
        out[o++] = ig_b64[(v >> 18) & 63];
        out[o++] = ig_b64[(v >> 12) & 63];
        out[o++] = remain > 1 ? ig_b64[(v >> 6) & 63] : '=';
        out[o++] = remain > 2 ? ig_b64[v & 63] : '=';
    }
    out[o] = 0;
}

int ig_password_encrypt(const unsigned char *spki, size_t spki_len, unsigned int key_id,
                        const char *timestamp,
                        const unsigned char *session_key32, const unsigned char *iv12,
                        const unsigned char *ps, size_t ps_len,
                        const unsigned char *password, size_t password_len,
                        char *out, size_t out_cap) {
    if (!spki || !timestamp || !session_key32 || !iv12 || !ps || !password || !out) return -1;
    size_t ts_len = strlen(timestamp);
    if (ts_len == 0 || key_id > 255) return -1;

    unsigned char rsa_ct[IG_RSA_MAX_K];
    size_t rsa_len = 0;
    if (ig_rsa_pkcs1_encrypt(spki, spki_len, session_key32, 32, ps, ps_len,
                             rsa_ct, sizeof(rsa_ct), &rsa_len) != 0) return -1;

    unsigned char *aes_ct = (unsigned char *)malloc(password_len ? password_len : 1);
    if (!aes_ct) return -1;
    unsigned char tag[16];
    int rc = ig_aes256_gcm_encrypt(session_key32, iv12,
                                   (const unsigned char *)timestamp, ts_len,
                                   password, password_len, aes_ct, tag);
    if (rc != 0) { free(aes_ct); return -1; }

    size_t payload_len = 1 + 1 + 12 + 2 + rsa_len + 16 + password_len;
    size_t b64_len = ((payload_len + 2) / 3) * 4;
    const char *prefix = "#PWD_INSTAGRAM:4:";
    size_t need = strlen(prefix) + ts_len + 1 + b64_len + 1;
    if (out_cap < need) { free(aes_ct); return -1; }

    unsigned char *payload = (unsigned char *)malloc(payload_len);
    if (!payload) { free(aes_ct); return -1; }
    unsigned char *w = payload;
    *w++ = 0x01;
    *w++ = (unsigned char)key_id;
    memcpy(w, iv12, 12); w += 12;
    *w++ = (unsigned char)(rsa_len & 0xff);
    *w++ = (unsigned char)((rsa_len >> 8) & 0xff);
    memcpy(w, rsa_ct, rsa_len); w += rsa_len;
    memcpy(w, tag, 16); w += 16;
    if (password_len) memcpy(w, aes_ct, password_len);

    char *dst = out;
    size_t plen = strlen(prefix);
    memcpy(dst, prefix, plen); dst += plen;
    memcpy(dst, timestamp, ts_len); dst += ts_len;
    *dst++ = ':';
    ig_b64_encode(payload, payload_len, dst);

    size_t total = (size_t)(dst - out) + b64_len;
    free(payload);
    free(aes_ct);
    return (int)total;
}


/* ---------------- ECDSA P-256 signing (for X-Meta-Usdid) ---------------- */

typedef struct {
    uint32_t x[8];
    uint32_t y[8];
    uint32_t z[8];
} ig_ec_point;

static void ig_bn_from32(const unsigned char *b32, uint32_t out[8]) {
    ig_bn_bytes_to_limbs(b32, 32, out, 8);
}

static void ig_bn_to32(const uint32_t *in, unsigned char *b32) {
    ig_bn_limbs_to_bytes(in, 8, b32, 32);
}

static void ig_mod_add(const uint32_t *a, const uint32_t *b, const uint32_t *mod, int nl, uint32_t *out) {
    uint32_t sum[IG_RSA_MAX_LIMBS + 1];
    uint32_t modex[IG_RSA_MAX_LIMBS + 1];
    uint64_t carry = 0;
    for (int i = 0; i < nl; i++) {
        uint64_t t = (uint64_t)a[i] + b[i] + carry;
        sum[i] = (uint32_t)t;
        carry = t >> 32;
    }
    sum[nl] = (uint32_t)carry;
    for (int i = 0; i < nl; i++) modex[i] = mod[i];
    modex[nl] = 0;
    if (ig_bn_cmp(sum, modex, nl + 1) >= 0) {
        uint32_t diff[IG_RSA_MAX_LIMBS + 1];
        ig_bn_sub(sum, modex, nl + 1, diff);
        memcpy(out, diff, sizeof(uint32_t) * nl);
    } else {
        memcpy(out, sum, sizeof(uint32_t) * nl);
    }
}

static void ig_mod_sub(const uint32_t *a, const uint32_t *b, const uint32_t *mod, int nl, uint32_t *out) {
    if (ig_bn_cmp(a, b, nl) >= 0) {
        ig_bn_sub(a, b, nl, out);
        return;
    }
    uint32_t extended[IG_RSA_MAX_LIMBS + 1];
    uint32_t bex[IG_RSA_MAX_LIMBS + 1];
    uint64_t carry = 0;
    for (int i = 0; i < nl; i++) {
        uint64_t t = (uint64_t)a[i] + mod[i] + carry;
        extended[i] = (uint32_t)t;
        carry = t >> 32;
    }
    extended[nl] = (uint32_t)carry;
    for (int i = 0; i < nl; i++) bex[i] = b[i];
    bex[nl] = 0;
    uint32_t diff[IG_RSA_MAX_LIMBS + 1];
    ig_bn_sub(extended, bex, nl + 1, diff);
    memcpy(out, diff, sizeof(uint32_t) * nl);
}

static void ig_mod_mul(const uint32_t *a, const uint32_t *b, const uint32_t *mod, int nl, uint32_t *out) {
    ig_bn_mulmod(a, b, mod, nl, out);
}

static void ig_bn_modpow(const uint32_t *base, const uint32_t *exp_limbs, const uint32_t *mod, int nl, uint32_t *out) {
    uint32_t result[IG_RSA_MAX_LIMBS];
    uint32_t tmp[IG_RSA_MAX_LIMBS];
    for (int i = 0; i < nl; i++) result[i] = 0;
    result[0] = 1;
    int hi = nl * 32 - 1;
    while (hi > 0) {
        int limb = hi / 32;
        if (limb < nl && exp_limbs[limb] != 0) break;
        hi--;
    }
    for (int bit = hi; bit >= 0; bit--) {
        ig_mod_mul(result, result, mod, nl, tmp);
        memcpy(result, tmp, sizeof(uint32_t) * nl);
        if ((exp_limbs[bit / 32] >> (bit % 32)) & 1u) {
            ig_mod_mul(result, base, mod, nl, tmp);
            memcpy(result, tmp, sizeof(uint32_t) * nl);
        }
    }
    memcpy(out, result, sizeof(uint32_t) * nl);
}

static void ig_mod_inv_prime(const uint32_t *a, const uint32_t *prime, int nl, uint32_t *out) {
    uint32_t exp_limbs[IG_RSA_MAX_LIMBS];
    uint32_t two[IG_RSA_MAX_LIMBS];
    for (int i = 0; i < nl; i++) { exp_limbs[i] = prime[i]; two[i] = 0; }
    two[0] = 2;
    ig_bn_sub(exp_limbs, two, nl, exp_limbs);
    ig_bn_modpow(a, exp_limbs, prime, nl, out);
}

static int ig_ec_is_infinity(const ig_ec_point *P) {
    for (int i = 0; i < 8; i++) if (P->z[i] != 0) return 0;
    return 1;
}

static void ig_ec_double(const ig_ec_point *P, const uint32_t *prime, ig_ec_point *R) {
    if (ig_ec_is_infinity(P)) {
        memset(R, 0, sizeof(*R));
        return;
    }
    uint32_t delta[8], gamma[8], beta[8], alpha[8], tmp[8], tmp2[8];
    ig_mod_mul(P->z, P->z, prime, 8, delta);
    ig_mod_mul(P->y, P->y, prime, 8, gamma);
    ig_mod_mul(P->x, gamma, prime, 8, beta);
    ig_mod_sub(P->x, delta, prime, 8, tmp);
    ig_mod_add(P->x, delta, prime, 8, tmp2);
    ig_mod_mul(tmp, tmp2, prime, 8, alpha);
    ig_mod_add(alpha, alpha, prime, 8, tmp);
    ig_mod_add(tmp, alpha, prime, 8, alpha);
    ig_mod_mul(alpha, alpha, prime, 8, R->x);
    ig_mod_add(beta, beta, prime, 8, tmp);
    ig_mod_add(tmp, tmp, prime, 8, tmp);
    ig_mod_add(tmp, tmp, prime, 8, tmp);
    ig_mod_sub(R->x, tmp, prime, 8, R->x);
    ig_mod_add(P->y, P->z, prime, 8, tmp2);
    ig_mod_mul(tmp2, tmp2, prime, 8, R->z);
    ig_mod_sub(R->z, gamma, prime, 8, tmp);
    ig_mod_sub(tmp, delta, prime, 8, R->z);
    ig_mod_add(beta, beta, prime, 8, tmp);
    ig_mod_add(tmp, tmp, prime, 8, tmp);
    ig_mod_sub(tmp, R->x, prime, 8, tmp);
    ig_mod_mul(alpha, tmp, prime, 8, R->y);
    ig_mod_mul(gamma, gamma, prime, 8, tmp);
    ig_mod_add(tmp, tmp, prime, 8, tmp2);
    ig_mod_add(tmp2, tmp2, prime, 8, tmp2);
    ig_mod_add(tmp2, tmp2, prime, 8, tmp2);
    ig_mod_sub(R->y, tmp2, prime, 8, R->y);
}

static void ig_ec_add_mixed(const ig_ec_point *P, const uint32_t *qx, const uint32_t *qy,
                            const uint32_t *prime, ig_ec_point *R) {
    if (ig_ec_is_infinity(P)) {
        memcpy(R->x, qx, sizeof(R->x));
        memcpy(R->y, qy, sizeof(R->y));
        memset(R->z, 0, sizeof(R->z));
        R->z[0] = 1;
        return;
    }
    uint32_t z1z1[8], u2[8], s2[8], h[8], hh[8], i4[8], j[8], r[8], v[8], tmp[8], tmp2[8];
    ig_mod_mul(P->z, P->z, prime, 8, z1z1);
    ig_mod_mul(qx, z1z1, prime, 8, u2);
    ig_mod_mul(z1z1, P->z, prime, 8, tmp);
    ig_mod_mul(qy, tmp, prime, 8, s2);
    ig_mod_sub(u2, P->x, prime, 8, h);
    int h_zero = 1;
    for (int i2 = 0; i2 < 8; i2++) if (h[i2] != 0) h_zero = 0;
    if (h_zero) {
        if (ig_bn_cmp(s2, P->y, 8) == 0) {
            ig_ec_double(P, prime, R);
        } else {
            memset(R, 0, sizeof(*R));
        }
        return;
    }
    ig_mod_mul(h, h, prime, 8, hh);
    ig_mod_add(hh, hh, prime, 8, i4);
    ig_mod_add(i4, i4, prime, 8, i4);
    ig_mod_mul(h, i4, prime, 8, j);
    ig_mod_sub(s2, P->y, prime, 8, r);
    ig_mod_add(r, r, prime, 8, r);
    ig_mod_mul(P->x, i4, prime, 8, v);
    ig_mod_mul(r, r, prime, 8, R->x);
    ig_mod_sub(R->x, j, prime, 8, tmp);
    ig_mod_add(v, v, prime, 8, tmp2);
    ig_mod_sub(tmp, tmp2, prime, 8, R->x);
    ig_mod_sub(v, R->x, prime, 8, tmp);
    ig_mod_mul(r, tmp, prime, 8, R->y);
    ig_mod_mul(P->y, j, prime, 8, tmp);
    ig_mod_add(tmp, tmp, prime, 8, tmp);
    ig_mod_sub(R->y, tmp, prime, 8, R->y);
    ig_mod_add(P->z, h, prime, 8, tmp);
    ig_mod_mul(tmp, tmp, prime, 8, R->z);
    ig_mod_sub(R->z, z1z1, prime, 8, tmp);
    ig_mod_sub(tmp, hh, prime, 8, tmp);
    memcpy(R->z, tmp, sizeof(R->z));
}

static int ig_ec_scalar_mul_g(const unsigned char *k32, const uint32_t *prime,
                              uint32_t out_x[8], uint32_t out_y[8]) {
    uint32_t gx[8], gy[8];
    ig_bn_from32(IG_P256_GX, gx);
    ig_bn_from32(IG_P256_GY, gy);
    ig_ec_point result;
    memset(&result, 0, sizeof(result));
    ig_ec_point tmp;
    for (int bit = 255; bit >= 0; bit--) {
        ig_ec_double(&result, prime, &tmp);
        result = tmp;
        int from_left = 255 - bit;
        int byte = (k32[from_left / 8] >> (7 - (from_left % 8))) & 1;
        if (byte) {
            ig_ec_add_mixed(&result, gx, gy, prime, &tmp);
            result = tmp;
        }
    }
    if (ig_ec_is_infinity(&result)) return -1;
    uint32_t invz[8], invz2[8], tmp2[8];
    ig_mod_inv_prime(result.z, prime, 8, invz);
    ig_mod_mul(invz, invz, prime, 8, invz2);
    ig_mod_mul(result.x, invz2, prime, 8, out_x);
    ig_mod_mul(invz2, invz, prime, 8, tmp2);
    ig_mod_mul(result.y, tmp2, prime, 8, out_y);
    return 0;
}

static int ig_ec_parse_priv(const unsigned char *der, size_t len, unsigned char d_out[32]) {
    unsigned char tag;
    const unsigned char *content;
    size_t clen, consumed;
    if (ig_der_read(der, len, &tag, &content, &clen, &consumed) != 0 || tag != 0x30) return -1;
    const unsigned char *p = content;
    size_t remain = clen;
    /* First element: INTEGER version in both PKCS#8 (0) and SEC1 (1). */
    if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x02) return -1;
    p += consumed; remain -= consumed;
    if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0) return -1;
    if (tag == 0x30) {
        /* PKCS#8: skip algorithm sequence, octet string wraps the SEC1 key. */
        p += consumed; remain -= consumed;
        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x04) return -1;
        p = content; remain = clen;
        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x30) return -1;
        p = content; remain = clen;
        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x02) return -1;
        p += consumed; remain -= consumed;
        if (ig_der_read(p, remain, &tag, &content, &clen, &consumed) != 0 || tag != 0x04) return -1;
    } else if (tag != 0x04) {
        return -1;
    }
    if (clen == 32) {
        memcpy(d_out, content, 32);
        return 0;
    }
    if (clen == 33 && content[0] == 0) {
        memcpy(d_out, content + 1, 32);
        return 0;
    }
    return -1;
}

static int ig_bn_limbs_is_zero(const uint32_t *a, int nl) {
    for (int i = 0; i < nl; i++) if (a[i] != 0) return 0;
    return 1;
}

static size_t ig_der_encode_int(const uint32_t *limbs, unsigned char *out) {
    unsigned char bytes[32];
    ig_bn_to32(limbs, bytes);
    size_t start = 0;
    while (start < 31 && bytes[start] == 0) start++;
    size_t vlen = 32 - start;
    int prefix = (bytes[start] & 0x80) != 0;
    out[0] = 0x02;
    out[1] = (unsigned char)(vlen + (prefix ? 1 : 0));
    size_t o = 2;
    if (prefix) out[o++] = 0x00;
    memcpy(out + o, bytes + start, vlen);
    return o + vlen;
}

int ig_ecdsa_p256_sign_der(const unsigned char *hash32, const unsigned char *ec_priv_der, size_t der_len,
                           const unsigned char *k32, unsigned char *sig_out, size_t sig_cap, size_t *sig_len) {
    if (!hash32 || !ec_priv_der || !k32 || !sig_out || !sig_len) return -1;
    unsigned char dbytes[32];
    if (ig_ec_parse_priv(ec_priv_der, der_len, dbytes) != 0) return -1;

    uint32_t prime[8], order[8], d_limbs[8], k_limbs[8];
    ig_bn_from32(IG_P256_P, prime);
    ig_bn_from32(IG_P256_N, order);
    ig_bn_from32(dbytes, d_limbs);
    ig_bn_from32(k32, k_limbs);
    if (ig_bn_limbs_is_zero(d_limbs, 8) || ig_bn_cmp(d_limbs, order, 8) >= 0) return -1;
    if (ig_bn_limbs_is_zero(k_limbs, 8) || ig_bn_cmp(k_limbs, order, 8) >= 0) return -2;

    uint32_t rx[8], ry[8];
    if (ig_ec_scalar_mul_g(k32, prime, rx, ry) != 0) return -2;
    uint32_t r[8], z[8], kinv[8], rd[8], sum[8], s[8], zraw[8];
    ig_bn_reduce(rx, 8, order, 8, r);
    if (ig_bn_limbs_is_zero(r, 8)) return -2;
    ig_bn_from32(hash32, zraw);
    ig_bn_reduce(zraw, 8, order, 8, z);
    ig_mod_inv_prime(k_limbs, order, 8, kinv);
    ig_mod_mul(r, d_limbs, order, 8, rd);
    ig_mod_add(z, rd, order, 8, sum);
    ig_mod_mul(kinv, sum, order, 8, s);
    if (ig_bn_limbs_is_zero(s, 8)) return -2;

    unsigned char body[80];
    size_t blen = 0;
    blen += ig_der_encode_int(r, body + blen);
    blen += ig_der_encode_int(s, body + blen);
    if (sig_cap < blen + 2) return -1;
    sig_out[0] = 0x30;
    sig_out[1] = (unsigned char)blen;
    memcpy(sig_out + 2, body, blen);
    *sig_len = blen + 2;
    return 0;
}

int ig_ec_derive_public(const unsigned char *d32, unsigned char *pub_out64) {
    if (!d32 || !pub_out64) return -1;
    uint32_t prime[8], order[8], d_limbs[8];
    ig_bn_from32(IG_P256_P, prime);
    ig_bn_from32(IG_P256_N, order);
    ig_bn_from32(d32, d_limbs);
    if (ig_bn_limbs_is_zero(d_limbs, 8) || ig_bn_cmp(d_limbs, order, 8) >= 0) return -1;
    uint32_t x[8], y[8];
    if (ig_ec_scalar_mul_g(d32, prime, x, y) != 0) return -1;
    ig_bn_to32(x, pub_out64);
    ig_bn_to32(y, pub_out64 + 32);
    return 0;
}

int ig_ec_encode_sec1(const unsigned char *d32, const unsigned char *pub_out64,
                      unsigned char *der_out, size_t der_cap, size_t *der_len) {
    static const unsigned char prefix[] = {
        0x30, 0x77, 0x02, 0x01, 0x01, 0x04, 0x20,
    };
    static const unsigned char mid[] = {
        0xa0, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07,
        0xa1, 0x44, 0x03, 0x42, 0x00, 0x04,
    };
    if (!d32 || !pub_out64 || !der_out || !der_len) return -1;
    size_t total = sizeof(prefix) + 32 + sizeof(mid) + 64;
    if (der_cap < total) return -1;
    unsigned char *w = der_out;
    memcpy(w, prefix, sizeof(prefix)); w += sizeof(prefix);
    memcpy(w, d32, 32); w += 32;
    memcpy(w, mid, sizeof(mid)); w += sizeof(mid);
    memcpy(w, pub_out64, 64); w += 64;
    *der_len = total;
    return 0;
}
