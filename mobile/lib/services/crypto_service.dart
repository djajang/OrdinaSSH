import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

class Argon2Params {
  const Argon2Params({
    this.mCost = 65536, // 64 MiB — matches desktop ordina-ssh
    this.tCost = 3,
    this.pCost = 1,
  });

  final int mCost;
  final int tCost;
  final int pCost;
}

/// Cryptographic primitives 100% byte-compatible with desktop Rust `ordina-ssh`:
/// - KDF: Argon2id (64 MiB, 3 iterations, 1 lane, 32-byte key)
/// - AEAD: AES-256-GCM with AAD and `v2:` base64(nonce[12] || ciphertext || tag[16])
class OrdinaCrypto {
  OrdinaCrypto._();

  static const int minMasterPasswordLen = 10;
  static const String v2Prefix = 'v2:';
  static const String verifyToken = 'ordina-ssh-vault-ok-v1';
  static final List<int> verifierAad = utf8.encode('vault_meta:verifier');
  static const String _storageKeyName = 'ordina_ssh_vault_key_v1';

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Random _secureRandom = Random.secure();
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static final LocalAuthentication _localAuth = LocalAuthentication();

  static Uint8List generateRandomBytes(int length) {
    final bytes = Uint8List(length);
    for (var i = 0; i < length; i++) {
      bytes[i] = _secureRandom.nextInt(256);
    }
    return bytes;
  }

  static void validatePassword(String password) {
    if (password.runes.length < minMasterPasswordLen) {
      throw ArgumentError(
        'Password minimal $minMasterPasswordLen karakter.',
      );
    }
  }

  static Future<Uint8List> deriveKey({
    required String password,
    required List<int> salt,
    Argon2Params params = const Argon2Params(),
  }) async {
    final kdf = Argon2id(
      parallelism: params.pCost.clamp(1, 16),
      memory: params.mCost.clamp(8192, 524288),
      iterations: params.tCost.clamp(1, 20),
      hashLength: 32,
    );
    final secretKey = await kdf.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    return Uint8List.fromList(await secretKey.extractBytes());
  }

  static Future<String> encryptString({
    required Uint8List key,
    required String plaintext,
    required List<int> aad,
  }) async {
    final nonce = generateRandomBytes(12);
    final secretBox = await _aesGcm.encrypt(
      utf8.encode(plaintext),
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: aad,
    );
    final combined = Uint8List(12 + secretBox.cipherText.length + 16);
    combined.setRange(0, 12, nonce);
    combined.setRange(12, 12 + secretBox.cipherText.length, secretBox.cipherText);
    combined.setRange(
      12 + secretBox.cipherText.length,
      combined.length,
      secretBox.mac.bytes,
    );
    return '$v2Prefix${base64Encode(combined)}';
  }

  static Future<String> decryptString({
    required Uint8List key,
    required String encoded,
    required List<int> aad,
  }) async {
    if (!encoded.startsWith(v2Prefix)) {
      throw const FormatException('Unsupported ciphertext format');
    }
    final combined = base64Decode(encoded.substring(v2Prefix.length));
    if (combined.length < 28) {
      throw const FormatException('Corrupted encrypted payload');
    }
    final nonce = combined.sublist(0, 12);
    final cipherText = combined.sublist(12, combined.length - 16);
    final macBytes = combined.sublist(combined.length - 16);

    final clear = await _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
      secretKey: SecretKey(key),
      aad: aad,
    );
    return utf8.decode(clear);
  }

  static Future<String> createVerifier(Uint8List key) {
    return encryptString(key: key, plaintext: verifyToken, aad: verifierAad);
  }

  static Future<bool> checkVerifier(Uint8List key, String verifier) async {
    try {
      final res = await decryptString(
        key: key,
        encoded: verifier,
        aad: verifierAad,
      );
      return res == verifyToken;
    } catch (_) {
      return false;
    }
  }

  static void wipeBytes(Uint8List? bytes) {
    if (bytes == null) return;
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = 0;
    }
  }

  // --- Platform Secure Storage (Android Keystore / iOS Keychain) ---

  static Future<bool> storeKeyInSecureStorage(Uint8List key) async {
    try {
      await _secureStorage.write(key: _storageKeyName, value: base64Encode(key));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<Uint8List?> loadKeyFromSecureStorage() async {
    try {
      final raw = await _secureStorage.read(key: _storageKeyName);
      if (raw == null || raw.isEmpty) return null;
      final bytes = base64Decode(raw);
      return bytes.length == 32 ? Uint8List.fromList(bytes) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearSecureStorageKey() async {
    try {
      await _secureStorage.delete(key: _storageKeyName);
    } catch (_) {
      // Ignore
    }
  }

  // --- Biometric Unlock (Fingerprint / Face ID) ---

  static Future<bool> canUseBiometrics() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      return supported && canCheck;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> authenticateBiometric() async {
    try {
      return await _localAuth.authenticate(
        localizedReason: 'Verifikasi identitas untuk membuka vault Ordina SSH',
        options: const AuthenticationOptions(
          stickyAuth: true,
          biometricOnly: false,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}
