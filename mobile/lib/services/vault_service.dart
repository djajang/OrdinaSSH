import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'crypto_service.dart';

class VaultLockedException implements Exception {
  @override
  String toString() => 'Vault sedang terkunci';
}

class VaultService {
  VaultService({this.customDbPath, this.usePlatformStorage = true});

  final String? customDbPath;
  final bool usePlatformStorage;

  static const _uuid = Uuid();
  static const String settingsKey = 'terminal_settings_v1';

  Database? _db;
  Uint8List? _key;

  List<int> _hostPasswordAad(String id, String hostname, String username) =>
      utf8.encode('host:$id:$hostname:$username:password');

  List<int> _hostStartupAad(String id, String hostname, String username) =>
      utf8.encode('host:$id:$hostname:$username:startup_command');

  List<int> _keyPrivateAad(String id) => utf8.encode('ssh_key:$id:private_key');

  List<int> _keyPassphraseAad(String id) => utf8.encode('ssh_key:$id:passphrase');

  Future<Database> _requireDb() async {
    if (_db != null) return _db!;
    final dbPath = customDbPath ??
        p.join((await getApplicationDocumentsDirectory()).path, 'ordina_ssh_vault.db');
    _db = await openDatabase(
      dbPath,
      version: 1,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS vault_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS groups (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            parent_id TEXT REFERENCES groups(id) ON DELETE SET NULL,
            color TEXT NOT NULL DEFAULT '#4F46E5',
            sort_order INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS ssh_keys (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            key_type TEXT NOT NULL DEFAULT 'openssh',
            private_key_enc TEXT,
            passphrase_enc TEXT,
            public_key TEXT NOT NULL DEFAULT '',
            source_path TEXT,
            created_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS hosts (
            id TEXT PRIMARY KEY,
            group_id TEXT REFERENCES groups(id) ON DELETE SET NULL,
            label TEXT NOT NULL,
            hostname TEXT NOT NULL,
            port INTEGER NOT NULL DEFAULT 22,
            username TEXT NOT NULL DEFAULT 'root',
            auth_type TEXT NOT NULL DEFAULT 'password',
            password_enc TEXT,
            key_id TEXT REFERENCES ssh_keys(id) ON DELETE SET NULL,
            tags_json TEXT NOT NULL DEFAULT '[]',
            color TEXT NOT NULL DEFAULT '#4F46E5',
            keepalive_secs INTEGER NOT NULL DEFAULT 30,
            startup_command_enc TEXT,
            last_connected_at TEXT,
            created_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS known_hosts (
            hostname_port TEXT NOT NULL,
            key_type TEXT NOT NULL,
            fingerprint TEXT NOT NULL,
            public_key_b64 TEXT NOT NULL DEFAULT '',
            trusted_at TEXT NOT NULL,
            PRIMARY KEY (hostname_port, key_type)
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS snippets (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            command TEXT NOT NULL,
            description TEXT NOT NULL DEFAULT '',
            tags_json TEXT NOT NULL DEFAULT '[]',
            auto_execute INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value_json TEXT NOT NULL
          )
        ''');
      },
    );

    await _seedDefaultSnippetsIfEmpty(_db!);

    // Attempt automatic unlock from Keystore/Keychain if biometric lock isn't required
    if (usePlatformStorage && _key == null) {
      final verifier = await _getMeta('verifier');
      final usesStorage = await _getMeta('uses_keyring');
      final settings = await loadSettings();
      if (verifier != null && usesStorage == '1' && !settings.biometricUnlock) {
        final stored = await OrdinaCrypto.loadKeyFromSecureStorage();
        if (stored != null && await OrdinaCrypto.checkVerifier(stored, verifier)) {
          _key = stored;
        }
      }
    }

    return _db!;
  }

  Future<void> close() async {
    OrdinaCrypto.wipeBytes(_key);
    _key = null;
    await _db?.close();
    _db = null;
  }

  Uint8List _requireKey() {
    final k = _key;
    if (k == null) throw VaultLockedException();
    return k;
  }

  Future<String?> _getMeta(String key) async {
    final db = await _requireDb();
    final rows = await db.query('vault_meta', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> _setMeta(String key, String value) async {
    final db = await _requireDb();
    await db.insert(
      'vault_meta',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _seedDefaultSnippetsIfEmpty(Database db) async {
    final seeded = await db.query('vault_meta', where: 'key = ?', whereArgs: ['seeded_snippets']);
    if (seeded.isNotEmpty) return;
    final count = Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM snippets'),
        ) ??
        0;
    if (count == 0) {
      final now = DateTime.now().toUtc().toIso8601String();
      final defaults = [
        ('System Overview', 'uptime && df -h / && free -h', 'Cek load, disk, dan RAM server', '["system","monitoring"]', 1),
        ('Docker Containers', "docker ps --format 'table {{.Names}}\\t{{.Status}}\\t{{.Ports}}'", 'Daftar container Docker aktif', '["docker"]', 1),
        ('Listening Ports', 'ss -tulpn', 'Tampilkan port TCP/UDP yang terbuka', '["network"]', 1),
        ('Tail Journal Logs', 'sudo journalctl -n 100 -f -u ', 'Tempel perintah cek log systemd', '["logs"]', 0),
      ];
      for (final d in defaults) {
        await db.insert('snippets', {
          'id': _uuid.v4(),
          'name': d.$1,
          'command': d.$2,
          'description': d.$3,
          'tags_json': d.$4,
          'auto_execute': d.$5,
          'created_at': now,
        });
      }
      await db.insert(
        'vault_meta',
        {'key': 'seeded_snippets', 'value': '1'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  // --- Vault Lifecycle ---

  Future<VaultStatus> status() async {
    await _requireDb();
    final verifier = await _getMeta('verifier');
    final usesStorage = (await _getMeta('uses_keyring')) == '1';
    final mode = (await _getMeta('vault_mode')) ?? 'password';
    return VaultStatus(
      initialized: verifier != null,
      unlocked: _key != null,
      usesSecureStorage: usesStorage,
      hasMasterPassword: mode != 'keyring_only',
    );
  }

  Future<VaultStatus> initialize({
    String? masterPassword,
    required bool saveToSecureStorage,
  }) async {
    await _requireDb();
    final salt = OrdinaCrypto.generateRandomBytes(16);
    const params = Argon2Params();

    late final Uint8List key;
    late final String mode;
    var saved = false;

    if (masterPassword != null && masterPassword.isNotEmpty) {
      OrdinaCrypto.validatePassword(masterPassword);
      key = await OrdinaCrypto.deriveKey(
        password: masterPassword,
        salt: salt,
        params: params,
      );
      mode = 'password';
      if (saveToSecureStorage && usePlatformStorage) {
        saved = await OrdinaCrypto.storeKeyInSecureStorage(key);
      }
    } else {
      key = OrdinaCrypto.generateRandomBytes(32);
      mode = 'keyring_only';
      if (usePlatformStorage) {
        saved = await OrdinaCrypto.storeKeyInSecureStorage(key);
        if (!saved) {
          throw StateError('Secure Storage perangkat tidak tersedia; silakan gunakan Master Password.');
        }
      }
    }

    final verifier = await OrdinaCrypto.createVerifier(key);
    await _setMeta('salt', base64Encode(salt));
    await _setMeta('verifier', verifier);
    await _setMeta('kdf_params', jsonEncode({'m_cost': params.mCost, 't_cost': params.tCost, 'p_cost': params.pCost}));
    await _setMeta('vault_mode', mode);
    await _setMeta('uses_keyring', saved ? '1' : '0');

    OrdinaCrypto.wipeBytes(_key);
    _key = key;
    return status();
  }

  Future<VaultStatus> unlockWithPassword(
    String masterPassword, {
    bool rememberInSecureStorage = false,
  }) async {
    await _requireDb();
    final saltB64 = await _getMeta('salt');
    final verifier = await _getMeta('verifier');
    if (saltB64 == null || verifier == null) {
      throw StateError('Vault belum diinisialisasi');
    }
    final kdfRaw = await _getMeta('kdf_params');
    var params = const Argon2Params();
    if (kdfRaw != null) {
      final parsed = jsonDecode(kdfRaw) as Map<String, dynamic>;
      params = Argon2Params(
        mCost: (parsed['m_cost'] as num?)?.toInt() ?? 65536,
        tCost: (parsed['t_cost'] as num?)?.toInt() ?? 3,
        pCost: (parsed['p_cost'] as num?)?.toInt() ?? 1,
      );
    }

    final derived = await OrdinaCrypto.deriveKey(
      password: masterPassword,
      salt: base64Decode(saltB64),
      params: params,
    );
    if (!await OrdinaCrypto.checkVerifier(derived, verifier)) {
      OrdinaCrypto.wipeBytes(derived);
      throw StateError('Master password salah');
    }

    if (rememberInSecureStorage && usePlatformStorage) {
      if (await OrdinaCrypto.storeKeyInSecureStorage(derived)) {
        await _setMeta('uses_keyring', '1');
      }
    }

    OrdinaCrypto.wipeBytes(_key);
    _key = derived;
    return status();
  }

  Future<VaultStatus> unlockWithSecureStorage({bool requireBiometric = false}) async {
    await _requireDb();
    if (requireBiometric) {
      final ok = await OrdinaCrypto.authenticateBiometric();
      if (!ok) {
        throw StateError('Autentikasi biometrik dibatalkan atau gagal');
      }
    }
    final verifier = await _getMeta('verifier');
    if (verifier == null) throw StateError('Vault belum diinisialisasi');
    final stored = await OrdinaCrypto.loadKeyFromSecureStorage();
    if (stored == null || !await OrdinaCrypto.checkVerifier(stored, verifier)) {
      throw StateError('Kunci tidak ditemukan di Secure Storage perangkat');
    }
    OrdinaCrypto.wipeBytes(_key);
    _key = stored;
    return status();
  }

  Future<void> lock() async {
    OrdinaCrypto.wipeBytes(_key);
    _key = null;
  }

  // --- Groups ---

  Future<List<SshGroup>> listGroups() async {
    _requireKey();
    final db = await _requireDb();
    final rows = await db.query('groups', orderBy: 'sort_order ASC, name COLLATE NOCASE ASC');
    return rows
        .map(
          (r) => SshGroup(
            id: r['id'] as String,
            name: r['name'] as String,
            parentId: r['parent_id'] as String?,
            color: r['color'] as String,
            sortOrder: (r['sort_order'] as num).toInt(),
          ),
        )
        .toList();
  }

  Future<SshGroup> saveGroup({
    String? id,
    required String name,
    String? parentId,
    String color = '#4F46E5',
    int sortOrder = 0,
  }) async {
    _requireKey();
    final db = await _requireDb();
    final gid = (id != null && id.isNotEmpty) ? id : _uuid.v4();
    await db.insert(
      'groups',
      {
        'id': gid,
        'name': name.trim(),
        'parent_id': parentId,
        'color': color,
        'sort_order': sortOrder,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return SshGroup(
      id: gid,
      name: name.trim(),
      parentId: parentId,
      color: color,
      sortOrder: sortOrder,
    );
  }

  Future<void> deleteGroup(String id) async {
    _requireKey();
    final db = await _requireDb();
    await db.delete('groups', where: 'id = ?', whereArgs: [id]);
  }

  // --- Hosts ---

  Future<List<SshHost>> listHosts() async {
    final key = _requireKey();
    final db = await _requireDb();
    final rows = await db.query('hosts', orderBy: 'label COLLATE NOCASE ASC');
    final out = <SshHost>[];
    for (final r in rows) {
      final id = r['id'] as String;
      final hostname = r['hostname'] as String;
      final username = r['username'] as String;
      final startupEnc = r['startup_command_enc'] as String?;
      var startup = '';
      if (startupEnc != null && startupEnc.isNotEmpty) {
        try {
          startup = await OrdinaCrypto.decryptString(
            key: key,
            encoded: startupEnc,
            aad: _hostStartupAad(id, hostname, username),
          );
        } catch (_) {}
      }
      final tagsList = ((jsonDecode((r['tags_json'] as String?) ?? '[]') as List))
          .map((e) => '$e')
          .toList();
      final pwEnc = r['password_enc'] as String?;
      out.add(
        SshHost(
          id: id,
          groupId: r['group_id'] as String?,
          label: r['label'] as String,
          hostname: hostname,
          port: (r['port'] as num).toInt(),
          username: username,
          authType: r['auth_type'] as String,
          hasPassword: pwEnc != null && pwEnc.isNotEmpty,
          keyId: r['key_id'] as String?,
          tags: tagsList,
          color: (r['color'] as String?) ?? '#4F46E5',
          keepaliveSecs: (r['keepalive_secs'] as num).toInt(),
          startupCommand: startup,
          lastConnectedAt: r['last_connected_at'] as String?,
          createdAt: r['created_at'] as String,
        ),
      );
    }
    return out;
  }

  Future<SshHost> saveHost({
    String? id,
    String? groupId,
    required String label,
    required String hostname,
    int port = 22,
    required String username,
    required String authType,
    String? password,
    String? keyId,
    List<String> tags = const [],
    String color = '#4F46E5',
    int keepaliveSecs = 30,
    String startupCommand = '',
  }) async {
    final key = _requireKey();
    final db = await _requireDb();
    final hid = (id != null && id.isNotEmpty) ? id : _uuid.v4();
    final cleanHost = hostname.trim();
    final cleanUser = username.trim();
    final cleanLabel = label.trim().isEmpty ? cleanHost : label.trim();
    final now = DateTime.now().toUtc().toIso8601String();

    final prevRows = await db.query('hosts', where: 'id = ?', whereArgs: [hid]);
    final prev = prevRows.isNotEmpty ? prevRows.first : null;

    String? passwordEnc;
    if (password != null && password.isNotEmpty) {
      passwordEnc = await OrdinaCrypto.encryptString(
        key: key,
        plaintext: password,
        aad: _hostPasswordAad(hid, cleanHost, cleanUser),
      );
    } else if (password == '') {
      passwordEnc = null;
    } else if (prev != null && prev['password_enc'] != null) {
      // Re-encrypt if hostname or username changed (since AAD binds them)
      final prevEnc = prev['password_enc'] as String;
      final prevHost = prev['hostname'] as String;
      final prevUser = prev['username'] as String;
      if (prevHost != cleanHost || prevUser != cleanUser) {
        final dec = await OrdinaCrypto.decryptString(
          key: key,
          encoded: prevEnc,
          aad: _hostPasswordAad(hid, prevHost, prevUser),
        );
        passwordEnc = await OrdinaCrypto.encryptString(
          key: key,
          plaintext: dec,
          aad: _hostPasswordAad(hid, cleanHost, cleanUser),
        );
      } else {
        passwordEnc = prevEnc;
      }
    }

    String? startupEnc;
    if (startupCommand.isNotEmpty) {
      startupEnc = await OrdinaCrypto.encryptString(
        key: key,
        plaintext: startupCommand,
        aad: _hostStartupAad(hid, cleanHost, cleanUser),
      );
    }

    final createdAt = (prev?['created_at'] as String?) ?? now;
    final lastConn = prev?['last_connected_at'] as String?;

    await db.insert(
      'hosts',
      {
        'id': hid,
        'group_id': groupId,
        'label': cleanLabel,
        'hostname': cleanHost,
        'port': port.clamp(1, 65535),
        'username': cleanUser,
        'auth_type': authType,
        'password_enc': passwordEnc,
        'key_id': keyId,
        'tags_json': jsonEncode(tags),
        'color': color,
        'keepalive_secs': keepaliveSecs.clamp(0, 600),
        'startup_command_enc': startupEnc,
        'last_connected_at': lastConn,
        'created_at': createdAt,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    return SshHost(
      id: hid,
      groupId: groupId,
      label: cleanLabel,
      hostname: cleanHost,
      port: port.clamp(1, 65535),
      username: cleanUser,
      authType: authType,
      hasPassword: passwordEnc != null && passwordEnc.isNotEmpty,
      keyId: keyId,
      tags: tags,
      color: color,
      keepaliveSecs: keepaliveSecs.clamp(0, 600),
      startupCommand: startupCommand,
      lastConnectedAt: lastConn,
      createdAt: createdAt,
    );
  }

  Future<void> updateHostPassword(String hostId, String password) async {
    final key = _requireKey();
    final db = await _requireDb();
    final rows = await db.query('hosts', where: 'id = ?', whereArgs: [hostId]);
    if (rows.isEmpty) return;
    final r = rows.first;
    final enc = await OrdinaCrypto.encryptString(
      key: key,
      plaintext: password,
      aad: _hostPasswordAad(hostId, r['hostname'] as String, r['username'] as String),
    );
    await db.update(
      'hosts',
      {'password_enc': enc, 'auth_type': 'password'},
      where: 'id = ?',
      whereArgs: [hostId],
    );
  }

  Future<void> markHostConnected(String hostId) async {
    _requireKey();
    final db = await _requireDb();
    await db.update(
      'hosts',
      {'last_connected_at': DateTime.now().toUtc().toIso8601String()},
      where: 'id = ?',
      whereArgs: [hostId],
    );
  }

  Future<void> deleteHost(String id) async {
    _requireKey();
    final db = await _requireDb();
    await db.delete('hosts', where: 'id = ?', whereArgs: [id]);
  }

  Future<HostSecrets> getHostSecrets(String hostId) async {
    final key = _requireKey();
    final db = await _requireDb();
    final rows = await db.query('hosts', where: 'id = ?', whereArgs: [hostId]);
    if (rows.isEmpty) throw StateError('Host tidak ditemukan');
    final r = rows.first;
    final hostname = r['hostname'] as String;
    final username = r['username'] as String;

    String? password;
    final pwEnc = r['password_enc'] as String?;
    if (pwEnc != null && pwEnc.isNotEmpty) {
      password = await OrdinaCrypto.decryptString(
        key: key,
        encoded: pwEnc,
        aad: _hostPasswordAad(hostId, hostname, username),
      );
    }

    var startup = '';
    final startupEnc = r['startup_command_enc'] as String?;
    if (startupEnc != null && startupEnc.isNotEmpty) {
      startup = await OrdinaCrypto.decryptString(
        key: key,
        encoded: startupEnc,
        aad: _hostStartupAad(hostId, hostname, username),
      );
    }

    String? privateKey;
    String? passphrase;
    final keyId = r['key_id'] as String?;
    if (keyId != null && keyId.isNotEmpty) {
      final kRows = await db.query('ssh_keys', where: 'id = ?', whereArgs: [keyId]);
      if (kRows.isNotEmpty) {
        final kr = kRows.first;
        final pkEnc = kr['private_key_enc'] as String?;
        final ppEnc = kr['passphrase_enc'] as String?;
        if (pkEnc != null && pkEnc.isNotEmpty) {
          privateKey = await OrdinaCrypto.decryptString(
            key: key,
            encoded: pkEnc,
            aad: _keyPrivateAad(keyId),
          );
        }
        if (ppEnc != null && ppEnc.isNotEmpty) {
          passphrase = await OrdinaCrypto.decryptString(
            key: key,
            encoded: ppEnc,
            aad: _keyPassphraseAad(keyId),
          );
        }
      }
    }

    final host = SshHost(
      id: hostId,
      groupId: r['group_id'] as String?,
      label: r['label'] as String,
      hostname: hostname,
      port: (r['port'] as num).toInt(),
      username: username,
      authType: r['auth_type'] as String,
      hasPassword: password != null && password.isNotEmpty,
      keyId: keyId,
      tags: ((jsonDecode((r['tags_json'] as String?) ?? '[]') as List))
          .map((e) => '$e')
          .toList(),
      color: (r['color'] as String?) ?? '#4F46E5',
      keepaliveSecs: (r['keepalive_secs'] as num).toInt(),
      startupCommand: startup,
      lastConnectedAt: r['last_connected_at'] as String?,
      createdAt: r['created_at'] as String,
    );

    return HostSecrets(
      host: host,
      password: password,
      privateKey: privateKey,
      passphrase: passphrase,
    );
  }

  // --- SSH Keys ---

  Future<List<SshKeyItem>> listSshKeys() async {
    _requireKey();
    final db = await _requireDb();
    final rows = await db.query('ssh_keys', orderBy: 'name COLLATE NOCASE ASC');
    return rows
        .map(
          (r) => SshKeyItem(
            id: r['id'] as String,
            name: r['name'] as String,
            keyType: (r['key_type'] as String?) ?? 'openssh',
            publicKey: (r['public_key'] as String?) ?? '',
            sourcePath: r['source_path'] as String?,
            hasPassphrase:
                r['passphrase_enc'] != null && (r['passphrase_enc'] as String).isNotEmpty,
            createdAt: r['created_at'] as String,
          ),
        )
        .toList();
  }

  Future<List<(SshKeyItem, String?, String?)>> listSshKeysWithSecrets() async {
    final key = _requireKey();
    final db = await _requireDb();
    final rows = await db.query('ssh_keys', orderBy: 'name COLLATE NOCASE ASC');
    final out = <(SshKeyItem, String?, String?)>[];
    for (final r in rows) {
      final id = r['id'] as String;
      final pkEnc = r['private_key_enc'] as String?;
      final ppEnc = r['passphrase_enc'] as String?;
      String? pk;
      String? pp;
      if (pkEnc != null && pkEnc.isNotEmpty) {
        pk = await OrdinaCrypto.decryptString(
          key: key,
          encoded: pkEnc,
          aad: _keyPrivateAad(id),
        );
      }
      if (ppEnc != null && ppEnc.isNotEmpty) {
        pp = await OrdinaCrypto.decryptString(
          key: key,
          encoded: ppEnc,
          aad: _keyPassphraseAad(id),
        );
      }
      out.add((
        SshKeyItem(
          id: id,
          name: r['name'] as String,
          keyType: (r['key_type'] as String?) ?? 'openssh',
          publicKey: (r['public_key'] as String?) ?? '',
          sourcePath: r['source_path'] as String?,
          hasPassphrase: pp != null && pp.isNotEmpty,
          createdAt: r['created_at'] as String,
        ),
        pk,
        pp,
      ));
    }
    return out;
  }

  Future<SshKeyItem> saveSshKey({
    String? id,
    required String name,
    required String privateKey,
    String? passphrase,
    String? sourcePath,
  }) async {
    final key = _requireKey();
    final db = await _requireDb();
    final kid = (id != null && id.isNotEmpty) ? id : _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    var keyType = 'openssh-key';
    if (privateKey.contains('ED25519')) {
      keyType = 'ssh-ed25519';
    } else if (privateKey.contains('RSA')) {
      keyType = 'ssh-rsa';
    } else if (privateKey.contains('EC ')) {
      keyType = 'ecdsa';
    }

    final pkEnc = await OrdinaCrypto.encryptString(
      key: key,
      plaintext: privateKey.trim(),
      aad: _keyPrivateAad(kid),
    );
    String? ppEnc;
    if (passphrase != null && passphrase.isNotEmpty) {
      ppEnc = await OrdinaCrypto.encryptString(
        key: key,
        plaintext: passphrase,
        aad: _keyPassphraseAad(kid),
      );
    }

    await db.insert(
      'ssh_keys',
      {
        'id': kid,
        'name': name.trim(),
        'key_type': keyType,
        'private_key_enc': pkEnc,
        'passphrase_enc': ppEnc,
        'public_key': '',
        'source_path': sourcePath,
        'created_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    return SshKeyItem(
      id: kid,
      name: name.trim(),
      keyType: keyType,
      publicKey: '',
      sourcePath: sourcePath,
      hasPassphrase: ppEnc != null,
      createdAt: now,
    );
  }

  Future<void> deleteSshKey(String id) async {
    _requireKey();
    final db = await _requireDb();
    await db.delete('ssh_keys', where: 'id = ?', whereArgs: [id]);
  }

  // --- Known Hosts ---

  Future<KnownHostEntry?> getKnownHost(String hostnamePort, String keyType) async {
    _requireKey();
    final db = await _requireDb();
    final rows = await db.query(
      'known_hosts',
      where: 'hostname_port = ? AND key_type = ?',
      whereArgs: [hostnamePort, keyType],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return KnownHostEntry(
      hostnamePort: r['hostname_port'] as String,
      keyType: r['key_type'] as String,
      fingerprint: r['fingerprint'] as String,
      trustedAt: r['trusted_at'] as String,
    );
  }

  Future<void> upsertKnownHost({
    required String hostnamePort,
    required String keyType,
    required String fingerprint,
  }) async {
    _requireKey();
    final db = await _requireDb();
    await db.insert(
      'known_hosts',
      {
        'hostname_port': hostnamePort,
        'key_type': keyType,
        'fingerprint': fingerprint,
        'public_key_b64': '',
        'trusted_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<KnownHostEntry>> listKnownHosts() async {
    _requireKey();
    final db = await _requireDb();
    final rows = await db.query('known_hosts', orderBy: 'hostname_port ASC');
    return rows
        .map(
          (r) => KnownHostEntry(
            hostnamePort: r['hostname_port'] as String,
            keyType: r['key_type'] as String,
            fingerprint: r['fingerprint'] as String,
            trustedAt: r['trusted_at'] as String,
          ),
        )
        .toList();
  }

  Future<void> deleteKnownHost(String hostnamePort, String keyType) async {
    _requireKey();
    final db = await _requireDb();
    await db.delete(
      'known_hosts',
      where: 'hostname_port = ? AND key_type = ?',
      whereArgs: [hostnamePort, keyType],
    );
  }

  // --- Snippets ---

  Future<List<SshSnippet>> listSnippets() async {
    _requireKey();
    final db = await _requireDb();
    final rows = await db.query('snippets', orderBy: 'name COLLATE NOCASE ASC');
    return rows
        .map(
          (r) => SshSnippet(
            id: r['id'] as String,
            name: r['name'] as String,
            command: r['command'] as String,
            description: (r['description'] as String?) ?? '',
            tags: ((jsonDecode((r['tags_json'] as String?) ?? '[]') as List))
                .map((e) => '$e')
                .toList(),
            autoExecute: (r['auto_execute'] as num).toInt() != 0,
            createdAt: r['created_at'] as String,
          ),
        )
        .toList();
  }

  Future<SshSnippet> saveSnippet({
    String? id,
    required String name,
    required String command,
    String description = '',
    List<String> tags = const [],
    bool autoExecute = true,
  }) async {
    _requireKey();
    final db = await _requireDb();
    final sid = (id != null && id.isNotEmpty) ? id : _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'snippets',
      {
        'id': sid,
        'name': name.trim(),
        'command': command,
        'description': description.trim(),
        'tags_json': jsonEncode(tags),
        'auto_execute': autoExecute ? 1 : 0,
        'created_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return SshSnippet(
      id: sid,
      name: name.trim(),
      command: command,
      description: description.trim(),
      tags: tags,
      autoExecute: autoExecute,
      createdAt: now,
    );
  }

  Future<void> deleteSnippet(String id) async {
    _requireKey();
    final db = await _requireDb();
    await db.delete('snippets', where: 'id = ?', whereArgs: [id]);
  }

  // --- Settings ---

  Future<AppSettings> loadSettings() async {
    final db = await _requireDb();
    final rows = await db.query('settings', where: 'key = ?', whereArgs: [settingsKey]);
    if (rows.isEmpty) return const AppSettings();
    try {
      final map = jsonDecode(rows.first['value_json'] as String) as Map<String, dynamic>;
      return AppSettings.fromJson(map);
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    final db = await _requireDb();
    await db.insert(
      'settings',
      {'key': settingsKey, 'value_json': jsonEncode(settings.toJson())},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<List<String>>> listAllSettings() async {
    _requireKey();
    final db = await _requireDb();
    final rows = await db.query('settings', orderBy: 'key ASC');
    return rows.map((r) => [r['key'] as String, r['value_json'] as String]).toList();
  }

  Future<void> setRawSetting(String key, String valueJson) async {
    _requireKey();
    final db = await _requireDb();
    await db.insert(
      'settings',
      {'key': key, 'value_json': valueJson},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
