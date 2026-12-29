from pathlib import Path
import unittest


class TransportTrust(unittest.TestCase):
    def test_fallback_checks_server_before_transmitting(self):
        source = Path("src/IGTLSClient.m").read_text(encoding="utf8")
        self.assertFalse("MBEDTLS_SSL_VERIFY_NONE" in source)
        self.assertTrue("SecPolicyCreateSSL(true" in source)
        self.assertTrue("SecTrustEvaluate(" in source)
        handshake = source.index("mbedtls_ssl_handshake(")
        write = source.index("insta9_write_all(", handshake)
        self.assertIn("!IGServerTrusted(&ssl, host)", source[handshake:write])
        self.assertIn("MBEDTLS_ERR_X509_CERT_VERIFY_FAILED", source[handshake:write])
