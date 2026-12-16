use aes_gcm::{
    aead::{Aead, KeyInit, Payload},
    Aes256Gcm, Nonce,
};
use argon2::{Algorithm, Argon2, Params, Version};
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use rand::RngCore;
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::error::{AppError, AppResult};

const KEYRING_SERVICE: &str = "ordina-ssh";
const KEYRING_USER: &str = "vault-key-v1";
const VERIFY_TOKEN: &str = "ordina-ssh-vault-ok-v1";
pub const VERIFIER_AAD: &[u8] = b"vault_meta:verifier";
const V2_PREFIX: &str = "v2:";

pub const MIN_MASTER_PASSWORD_LEN: usize = 10;

/// Explicit Argon2id parameters stored in `vault_meta` so future crate upgrades
/// never silently break existing vaults, and new vaults use hardened KDF cost.
#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct Argon2Config {
    pub m_cost: u32,
    pub t_cost: u32,
    pub p_cost: u32,
}

impl Default for Argon2Config {
    fn default() -> Self {
        Self {
            m_cost: 65_536, // 64 MiB
            t_cost: 3,
            p_cost: 1,
        }
    }
}

pub fn generate_random_bytes<const N: usize>() -> [u8; N] {
    let mut buf = [0u8; N];
    rand::rng().fill_bytes(&mut buf);
    buf
}

pub fn generate_random_key() -> Zeroizing<[u8; 32]> {
    Zeroizing::new(generate_random_bytes::<32>())
}

pub fn validate_master_password(password: &str) -> AppResult<()> {
    if password.chars().count() < MIN_MASTER_PASSWORD_LEN {
        return Err(AppError::Message(format!(
            "Master password must be at least {MIN_MASTER_PASSWORD_LEN} characters long"
        )));
    }
    Ok(())
}

pub fn derive_key_from_password(
    password: &str,
    salt: &[u8],
    cfg: Option<Argon2Config>,
) -> AppResult<Zeroizing<[u8; 32]>> {
    let mut key = Zeroizing::new([0u8; 32]);
    let argon2 = match cfg {
        Some(c) => {
            let params = Params::new(c.m_cost, c.t_cost, c.p_cost, Some(32))
                .map_err(|e| AppError::Message(format!("Invalid Argon2 parameters: {e}")))?;
            Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        }
        None => Argon2::default(),
    };
    argon2
        .hash_password_into(password.as_bytes(), salt, &mut *key)
        .map_err(|e| AppError::Message(format!("Key derivation failed: {e}")))?;
    Ok(key)
}

pub fn encrypt_string_with_aad(
    key: &[u8; 32],
    plaintext: &str,
    aad: &[u8],
) -> AppResult<String> {
    let cipher = Aes256Gcm::new_from_slice(key)
        .map_err(|e| AppError::Message(format!("Cipher init error: {e}")))?;
    let nonce_bytes = generate_random_bytes::<12>();
    let nonce = Nonce::from_slice(&nonce_bytes);

    let ciphertext = cipher
        .encrypt(
            nonce,
            Payload {
                msg: plaintext.as_bytes(),
                aad,
            },
        )
        .map_err(|e| AppError::Message(format!("Encryption failed: {e}")))?;

    let mut combined = Vec::with_capacity(12 + ciphertext.len());
    combined.extend_from_slice(&nonce_bytes);
    combined.extend_from_slice(&ciphertext);
    Ok(format!("{V2_PREFIX}{}", B64.encode(combined)))
}

pub fn decrypt_string_with_aad(
    key: &[u8; 32],
    encoded: &str,
    aad: &[u8],
    allow_legacy_no_aad: bool,
) -> AppResult<Zeroizing<String>> {
    let (b64_part, effective_aad): (&str, &[u8]) = if let Some(rest) = encoded.strip_prefix(V2_PREFIX) {
        (rest, aad)
    } else if allow_legacy_no_aad {
        (encoded, b"")
    } else {
        return Err(AppError::Message(
            "Rejected unauthenticated legacy ciphertext in v2 vault".into(),
        ));
    };

    let combined = B64
        .decode(b64_part)
        .map_err(|e| AppError::Message(format!("Invalid encrypted blob: {e}")))?;
    if combined.len() < 28 {
        // 12-byte nonce + 16-byte GCM tag minimum
        return Err(AppError::Message("Corrupted encrypted data".into()));
    }
    let (nonce_bytes, ciphertext) = combined.split_at(12);
    let cipher = Aes256Gcm::new_from_slice(key)
        .map_err(|e| AppError::Message(format!("Cipher init error: {e}")))?;
    let nonce = Nonce::from_slice(nonce_bytes);

    let plaintext = Zeroizing::new(
        cipher
            .decrypt(
                nonce,
                Payload {
                    msg: ciphertext,
                    aad: effective_aad,
                },
            )
            .map_err(|_| AppError::InvalidPassword)?,
    );
    let s = String::from_utf8(plaintext.to_vec())
        .map_err(|e| AppError::Message(format!("UTF-8 error: {e}")))?;
    Ok(Zeroizing::new(s))
}

pub fn create_verifier(key: &[u8; 32]) -> AppResult<String> {
    encrypt_string_with_aad(key, VERIFY_TOKEN, VERIFIER_AAD)
}

pub fn check_verifier(key: &[u8; 32], verifier: &str) -> bool {
    // Support both v2 (AAD-bound) and legacy v1 verifiers
    let allow_legacy = !verifier.starts_with(V2_PREFIX);
    match decrypt_string_with_aad(key, verifier, VERIFIER_AAD, allow_legacy) {
        Ok(val) => val.as_str() == VERIFY_TOKEN,
        Err(_) => false,
    }
}

pub fn store_key_in_keyring(key: &[u8; 32]) -> AppResult<()> {
    let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_USER)
        .map_err(|e| AppError::Message(format!("Keyring init failed: {e}")))?;
    let encoded = Zeroizing::new(B64.encode(key));
    entry
        .set_password(&encoded)
        .map_err(|e| AppError::Message(format!("Failed to save key in system keyring: {e}")))?;
    Ok(())
}

pub fn load_key_from_keyring() -> Option<Zeroizing<[u8; 32]>> {
    let entry = keyring::Entry::new(KEYRING_SERVICE, KEYRING_USER).ok()?;
    let encoded = Zeroizing::new(entry.get_password().ok()?);
    let bytes = Zeroizing::new(B64.decode(encoded.as_str()).ok()?);
    if bytes.len() != 32 {
        return None;
    }
    let mut key = Zeroizing::new([0u8; 32]);
    key.copy_from_slice(&bytes);
    Some(key)
}

pub fn clear_key_from_keyring() {
    if let Ok(entry) = keyring::Entry::new(KEYRING_SERVICE, KEYRING_USER) {
        let _ = entry.delete_credential();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_encrypt_decrypt_aad_and_verifier() {
        let salt = generate_random_bytes::<16>();
        let cfg = Some(Argon2Config::default());
        let key = derive_key_from_password("super-secret-master-pass", &salt, cfg).unwrap();
        let verifier = create_verifier(&key).unwrap();
        assert!(check_verifier(&key, &verifier));

        let wrong_key = derive_key_from_password("wrong-password-1234", &salt, cfg).unwrap();
        assert!(!check_verifier(&wrong_key, &verifier));

        let aad = b"host:id1:example.com:root:password";
        let cipher = encrypt_string_with_aad(&key, "my-ssh-password-123!", aad).unwrap();
        let plain = decrypt_string_with_aad(&key, &cipher, aad, false).unwrap();
        assert_eq!(plain.as_str(), "my-ssh-password-123!");

        // Tampering with AAD (e.g., swapping hostname or record ID) must fail
        let wrong_aad = b"host:id1:attacker.com:root:password";
        assert!(decrypt_string_with_aad(&key, &cipher, wrong_aad, false).is_err());

        // Stripping v2 prefix on strict v2 vault must fail
        let stripped = cipher.strip_prefix(V2_PREFIX).unwrap();
        assert!(decrypt_string_with_aad(&key, stripped, aad, false).is_err());
    }

    #[test]
    fn rejects_short_master_password() {
        assert!(validate_master_password("short").is_err());
        assert!(validate_master_password("123456789").is_err());
        assert!(validate_master_password("1234567890").is_ok());
    }
}
