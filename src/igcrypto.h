/* igcrypto.h - portable crypto core for Instagram password encryption.
 *
 * Implements exactly what instagrapi's PasswordMixin.password_encrypt does:
 *   session key (32B, random by caller) RSA-PKCS1v15 encrypted;
 *   password AES-256-GCM encrypted with AAD = timestamp string;
 *   payload = 0x01 || key_id || iv || rsa_len(u16le) || rsa_ct || tag || aes_ct
 *   "#PWD_INSTAGRAM:4:{timestamp}:{base64(payload)}"
 * Randomness stays with the caller so this core is deterministic and host-testable.
 */
#ifndef IGCRYPTO_H
#define IGCRYPTO_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* AES-256-GCM encryption. iv must be 12 bytes, tag_out 16 bytes.
 * ct_out may alias pt when encrypting forward in place. Returns 0 on success. */
int ig_aes256_gcm_encrypt(const unsigned char *key32, const unsigned char *iv12,
                          const unsigned char *aad, size_t aad_len,
                          const unsigned char *pt, size_t pt_len,
                          unsigned char *ct_out, unsigned char *tag_out);

/* Byte length of the RSA modulus in a SubjectPublicKeyInfo DER public key. */
int ig_rsa_modulus_len(const unsigned char *spki, size_t spki_len, size_t *k_out);

/* RSA PKCS#1 v1.5 encrypt. ps_len must equal k - msg_len - 3 and contain no
 * zero bytes. out must hold at least k bytes. Returns 0 on success. */
int ig_rsa_pkcs1_encrypt(const unsigned char *spki, size_t spki_len,
                         const unsigned char *msg, size_t msg_len,
                         const unsigned char *ps, size_t ps_len,
                         unsigned char *out, size_t out_cap, size_t *out_len);

/* Full "#PWD_INSTAGRAM:4:..." string. timestamp is ASCII digits.
 * Returns the string length, or -1 on any error (bad key, short buffer...). */
int ig_password_encrypt(const unsigned char *spki, size_t spki_len, unsigned int key_id,
                        const char *timestamp,
                        const unsigned char *session_key32, const unsigned char *iv12,
                        const unsigned char *ps, size_t ps_len,
                        const unsigned char *password, size_t password_len,
                        char *out, size_t out_cap);

/* Derive the P-256 public key (x||y, 64 bytes) for a 32-byte private scalar. */
int ig_ec_derive_public(const unsigned char *d32, unsigned char *pub_out64);

/* Encode a 32-byte private scalar as SEC1 ECPrivateKey DER (121 bytes for P-256
 * with public key included). pub_out64 is x||y from ig_ec_derive_public. */
int ig_ec_encode_sec1(const unsigned char *d32, const unsigned char *pub_out64,
                      unsigned char *der_out, size_t der_cap, size_t *der_len);

int ig_ecdsa_p256_sign_der(const unsigned char *hash32, const unsigned char *ec_priv_der, size_t der_len,
                           const unsigned char *k32, unsigned char *sig_out, size_t sig_cap, size_t *sig_len);

#ifdef __cplusplus
}
#endif

#endif /* IGCRYPTO_H */
