"""FinTrust cryptographic helpers — bundled as a Lambda layer."""

import hashlib
import hmac
import os


def sign_payload(payload: str, secret: str) -> str:
    return hmac.new(
        secret.encode(), payload.encode(), hashlib.sha256
    ).hexdigest()


def verify_signature(payload: str, signature: str, secret: str) -> bool:
    expected = sign_payload(payload, secret)
    return hmac.compare_digest(expected, signature)


def derive_key(master_key: str, context: str) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256",
        master_key.encode(),
        context.encode(),
        iterations=100_000,
    ).hex()
