import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/models.dart';
import 'crypto_service.dart';
import 'vault_service.dart';

class PickedMobileBackupFile {
  const PickedMobileBackupFile({
    required this.filename,
    required this.content,
    required this.format, // 'ordina' | 'openssh'
  });

  final String filename;
  final String content;
  final String format;
}

class _DiscoveredSshHost {
  _DiscoveredSshHost({
    required this.alias,
    required this.hostname,
    required this.port,
    required this.username,
    this.keepaliveSecs = 30,
  });

  final String alias;
  final String hostname;
  final int port;
  final String username;
  final int keepaliveSecs;
}

/// Cross-platform backup & export/import service 100% compatible with
/// Ordina SSH Desktop (`src-tauri/src/export_import.rs`).
class BackupService {
  BackupService._();

  static const String backupFormat = 'ordina-ssh-backup';
  static const int backupVersion = 1;
  static final List<int> backupAad = utf8.encode('ordina-ssh-backup:v1');
  static const int maxBackupBytes = 20 * 1024 * 1024;

  static String detectBackupFormat(String content) {
    try {
      final decoded = jsonDecode(content);
      if (decoded is Map<String, dynamic> && decoded['format'] == backupFormat) {
        return 'ordina';
      }
    } catch (_) {
      // Fall through to openssh
    }
    return 'openssh';
  }

  static Future<String> buildEncryptedBackup({
    required VaultService vault,
    required String passphrase,
    required bool includeCredentials,
    required bool includeSnippets,
    required bool includeSettings,
    Argon2Params kdfParams = const Argon2Params(),
  }) async {
    OrdinaCrypto.validatePassword(passphrase);

    final groups = await vault.listGroups();
    final hostsRaw = await vault.listHosts();

    final sshKeys = <Map<String, dynamic>>[];
    if (includeCredentials) {
      final keysWithSecrets = await vault.listSshKeysWithSecrets();
      for (final item in keysWithSecrets) {
        final k = item.$1;
        sshKeys.add({
          'id': k.id,
          'name': k.name,
          'source_path': k.sourcePath,
          'private_key': item.$2,
          'passphrase': item.$3,
        });
      }
    }

    final hosts = <Map<String, dynamic>>[];
    for (final h in hostsRaw) {
      String? password;
      String? keyId;
      String authType;

      if (includeCredentials) {
        final secrets = await vault.getHostSecrets(h.id);
        password = secrets.password;
        keyId = h.keyId;
        authType = h.authType;
      } else {
        password = null;
        keyId = null;
        authType = h.authType == 'key' ? 'agent' : h.authType;
      }

      hosts.add({
        'group_id': h.groupId,
        'label': h.label,
        'hostname': h.hostname,
        'port': h.port,
        'username': h.username,
        'auth_type': authType,
        'password': password,
        'key_id': keyId,
        'tags': h.tags,
        'color': h.color,
        'keepalive_secs': h.keepaliveSecs,
        'startup_command': h.startupCommand,
      });
    }

    final snippets = includeSnippets
        ? (await vault.listSnippets()).map((s) => s.toBackupJson()).toList()
        : <Map<String, dynamic>>[];

    final settings = includeSettings ? await vault.listAllSettings() : <List<String>>[];

    final payload = {
      'groups': groups.map((g) => g.toBackupJson()).toList(),
      'ssh_keys': sshKeys,
      'hosts': hosts,
      'snippets': snippets,
      'settings': settings,
    };

    final payloadJson = jsonEncode(payload);
    final salt = OrdinaCrypto.generateRandomBytes(16);
    final derivedKey = await OrdinaCrypto.deriveKey(
      password: passphrase,
      salt: salt,
      params: kdfParams,
    );

    try {
      final ciphertext = await OrdinaCrypto.encryptString(
        key: derivedKey,
        plaintext: payloadJson,
        aad: backupAad,
      );

      final envelope = {
        'format': backupFormat,
        'version': backupVersion,
        'exported_at': DateTime.now().toUtc().toIso8601String(),
        'kdf': {
          'algorithm': 'argon2id',
          'm_cost': kdfParams.mCost,
          't_cost': kdfParams.tCost,
          'p_cost': kdfParams.pCost,
          'salt_b64': base64Encode(salt),
        },
        'ciphertext': ciphertext,
      };

      return const JsonEncoder.withIndent('  ').convert(envelope);
    } finally {
      OrdinaCrypto.wipeBytes(derivedKey);
    }
  }

  static Future<ImportSummary> importEncryptedBackup({
    required VaultService vault,
    required String content,
    required String passphrase,
  }) async {
    if (utf8.encode(content).length > maxBackupBytes) {
      throw const FormatException('Ukuran file backup melebihi batas 20 MiB');
    }

    final dynamic rawEnvelope;
    try {
      rawEnvelope = jsonDecode(content);
    } catch (_) {
      throw const FormatException('Format file backup Ordina SSH tidak valid');
    }
    if (rawEnvelope is! Map<String, dynamic>) {
      throw const FormatException('Format file backup Ordina SSH tidak valid');
    }

    final format = rawEnvelope['format'] as String?;
    final version = (rawEnvelope['version'] as num?)?.toInt();
    if (format != backupFormat || version != backupVersion) {
      throw FormatException('Format atau versi backup tidak didukung ($format v$version)');
    }

    final kdf = rawEnvelope['kdf'];
    if (kdf is! Map<String, dynamic> || kdf['algorithm'] != 'argon2id') {
      throw const FormatException('Algoritma KDF backup tidak didukung');
    }

    final saltB64 = kdf['salt_b64'] as String?;
    final ciphertext = rawEnvelope['ciphertext'] as String?;
    if (saltB64 == null || ciphertext == null) {
      throw const FormatException('Data enkripsi backup tidak lengkap');
    }

    final salt = base64Decode(saltB64);
    final params = Argon2Params(
      mCost: ((kdf['m_cost'] as num?)?.toInt() ?? 65536).clamp(8192, 524288),
      tCost: ((kdf['t_cost'] as num?)?.toInt() ?? 3).clamp(1, 20),
      pCost: ((kdf['p_cost'] as num?)?.toInt() ?? 1).clamp(1, 16),
    );

    final derivedKey = await OrdinaCrypto.deriveKey(
      password: passphrase,
      salt: salt,
      params: params,
    );

    final String decryptedJson;
    try {
      decryptedJson = await OrdinaCrypto.decryptString(
        key: derivedKey,
        encoded: ciphertext,
        aad: backupAad,
      );
    } catch (_) {
      throw StateError('Passphrase backup salah atau file backup rusak');
    } finally {
      OrdinaCrypto.wipeBytes(derivedKey);
    }

    final payload = jsonDecode(decryptedJson);
    if (payload is! Map<String, dynamic>) {
      throw const FormatException('Payload JSON backup rusak');
    }

    var groupsAdded = 0;
    var keysAdded = 0;
    var hostsAdded = 0;
    var hostsSkipped = 0;
    var snippetsAdded = 0;
    var settingsRestored = false;

    // 1. Merge groups by case-insensitive name
    final existingGroups = await vault.listGroups();
    final groupNameToId = <String, String>{
      for (final g in existingGroups) g.name.trim().toLowerCase(): g.id,
    };
    final groupIdMap = <String, String>{};

    final rawGroups = (payload['groups'] as List?) ?? const [];
    for (final item in rawGroups) {
      if (item is! Map<String, dynamic>) continue;
      final g = SshGroup.fromBackupJson(item);
      final nameKey = g.name.trim().toLowerCase();
      if (nameKey.isEmpty) continue;
      final existingId = groupNameToId[nameKey];
      if (existingId != null) {
        groupIdMap[g.id] = existingId;
      } else {
        final saved = await vault.saveGroup(
          name: g.name,
          color: g.color,
          sortOrder: g.sortOrder,
        );
        groupNameToId[nameKey] = saved.id;
        groupIdMap[g.id] = saved.id;
        groupsAdded++;
      }
    }

    // 2. Merge SSH keys by case-insensitive name
    final existingKeys = await vault.listSshKeys();
    final keyNameToId = <String, String>{
      for (final k in existingKeys) k.name.trim().toLowerCase(): k.id,
    };
    final keyIdMap = <String, String>{};

    final rawKeys = (payload['ssh_keys'] as List?) ?? const [];
    for (final item in rawKeys) {
      if (item is! Map<String, dynamic>) continue;
      final oldId = (item['id'] as String?) ?? '';
      final name = ((item['name'] as String?) ?? '').trim();
      final privateKey = (item['private_key'] as String?)?.trim();
      final passphraseVal = item['passphrase'] as String?;
      final sourcePath = item['source_path'] as String?;
      if (name.isEmpty) continue;

      final nameKey = name.toLowerCase();
      final existingId = keyNameToId[nameKey];
      if (existingId != null) {
        keyIdMap[oldId] = existingId;
      } else if (privateKey != null && privateKey.isNotEmpty) {
        final saved = await vault.saveSshKey(
          name: name,
          privateKey: privateKey,
          passphrase: passphraseVal,
          sourcePath: sourcePath,
        );
        keyNameToId[nameKey] = saved.id;
        keyIdMap[oldId] = saved.id;
        keysAdded++;
      }
    }

    // 3. Merge hosts (deduplicate by label + hostname + port + username)
    final existingHosts = await vault.listHosts();
    final existingSigs = existingHosts
        .map((h) => _hostSig(h.label, h.hostname, h.port, h.username))
        .toSet();

    final rawHosts = (payload['hosts'] as List?) ?? const [];
    for (final item in rawHosts) {
      if (item is! Map<String, dynamic>) continue;
      final label = ((item['label'] as String?) ?? '').trim();
      final hostname = ((item['hostname'] as String?) ?? '').trim();
      final port = ((item['port'] as num?)?.toInt() ?? 22).clamp(1, 65535);
      final username = ((item['username'] as String?) ?? 'root').trim();
      if (hostname.isEmpty) continue;

      final sig = _hostSig(label.isEmpty ? hostname : label, hostname, port, username);
      if (existingSigs.contains(sig)) {
        hostsSkipped++;
        continue;
      }

      final oldGroupId = item['group_id'] as String?;
      final oldKeyId = item['key_id'] as String?;
      final mappedGroup = oldGroupId != null ? groupIdMap[oldGroupId] : null;
      final mappedKey = oldKeyId != null ? keyIdMap[oldKeyId] : null;
      final rawAuth = (item['auth_type'] as String?) ?? 'password';
      final finalAuth = (rawAuth == 'key' && mappedKey == null) ? 'password' : rawAuth;

      await vault.saveHost(
        groupId: mappedGroup,
        label: label.isEmpty ? hostname : label,
        hostname: hostname,
        port: port,
        username: username,
        authType: finalAuth,
        password: item['password'] as String?,
        keyId: mappedKey,
        tags: ((item['tags'] as List?) ?? const []).map((e) => '$e').toList(),
        color: (item['color'] as String?) ?? '#4F46E5',
        keepaliveSecs: ((item['keepalive_secs'] as num?)?.toInt() ?? 30).clamp(0, 600),
        startupCommand: (item['startup_command'] as String?) ?? '',
      );
      existingSigs.add(sig);
      hostsAdded++;
    }

    // 4. Merge snippets (deduplicate by name + command)
    final existingSnippets = await vault.listSnippets();
    final existingSnipSigs = existingSnippets
        .map((s) => '${s.name.trim().toLowerCase()}\u0000${s.command}')
        .toSet();

    final rawSnippets = (payload['snippets'] as List?) ?? const [];
    for (final item in rawSnippets) {
      if (item is! Map<String, dynamic>) continue;
      final s = SshSnippet.fromBackupJson(item);
      if (s.name.trim().isEmpty || s.command.trim().isEmpty) continue;
      final sig = '${s.name.trim().toLowerCase()}\u0000${s.command}';
      if (existingSnipSigs.contains(sig)) continue;
      await vault.saveSnippet(
        name: s.name,
        command: s.command,
        description: s.description,
        tags: s.tags,
        autoExecute: s.autoExecute,
      );
      existingSnipSigs.add(sig);
      snippetsAdded++;
    }

    // 5. Restore settings
    final rawSettings = (payload['settings'] as List?) ?? const [];
    for (final entry in rawSettings) {
      if (entry is List && entry.length >= 2) {
        final k = '${entry[0]}';
        final v = '${entry[1]}';
        if (k.isNotEmpty) {
          await vault.setRawSetting(k, v);
          settingsRestored = true;
        }
      }
    }

    return ImportSummary(
      groupsAdded: groupsAdded,
      keysAdded: keysAdded,
      hostsAdded: hostsAdded,
      hostsSkipped: hostsSkipped,
      snippetsAdded: snippetsAdded,
      settingsRestored: settingsRestored,
    );
  }

  static String _hostSig(String label, String hostname, int port, String username) =>
      '${label.trim().toLowerCase()}\u0000${hostname.trim().toLowerCase()}\u0000$port\u0000${username.trim().toLowerCase()}';

  static String sanitizeSshToken(String s) =>
      s.replaceAll(RegExp(r'[\r\n\x00]'), ' ').trim();

  static String formatSshAlias(String label, String fallbackHost) {
    final cleaned = sanitizeSshToken(label).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
    final trimmed = cleaned.replaceAll(RegExp(r'^-+|-+$'), '');
    return trimmed.isEmpty ? sanitizeSshToken(fallbackHost) : trimmed;
  }

  static Future<String> generateOpensshConfig(VaultService vault) async {
    final hosts = await vault.listHosts();
    final keys = await vault.listSshKeys();
    final keyPaths = <String, String>{
      for (final k in keys)
        if (k.sourcePath != null && k.sourcePath!.isNotEmpty) k.id: k.sourcePath!,
    };

    final buf = StringBuffer()
      ..writeln('# Exported from Ordina SSH Mobile (passwords and private keys are never included)')
      ..writeln('# Generated: ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln();

    for (final h in hosts) {
      final alias = formatSshAlias(h.label, h.hostname);
      final hostname = sanitizeSshToken(h.hostname);
      final username = sanitizeSshToken(h.username);

      buf.writeln('Host $alias');
      buf.writeln('    HostName $hostname');
      buf.writeln('    User $username');
      if (h.port != 22) {
        buf.writeln('    Port ${h.port}');
      }
      if (h.keepaliveSecs > 0) {
        buf.writeln('    ServerAliveInterval ${h.keepaliveSecs}');
      }
      if (h.authType == 'key' && h.keyId != null && keyPaths.containsKey(h.keyId)) {
        final cleanPath = sanitizeSshToken(keyPaths[h.keyId]!);
        if (cleanPath.contains(' ')) {
          buf.writeln('    IdentityFile "$cleanPath"');
        } else {
          buf.writeln('    IdentityFile $cleanPath');
        }
      }
      buf.writeln();
    }

    return buf.toString();
  }

  static List<_DiscoveredSshHost> _parseOpensshConfig(String content) {
    final out = <_DiscoveredSshHost>[];
    var currentAliases = <String>[];
    String? hostname;
    int port = 22;
    String? username;
    int keepaliveSecs = 30;

    void flush() {
      for (final alias in currentAliases) {
        if (alias.contains('*') || alias.contains('?') || alias.startsWith('!')) {
          continue;
        }
        final host = (hostname != null && hostname.isNotEmpty) ? hostname : alias;
        if (host.isEmpty) continue;
        out.add(
          _DiscoveredSshHost(
            alias: alias,
            hostname: host,
            port: port,
            username: (username != null && username.isNotEmpty) ? username : 'root',
            keepaliveSecs: keepaliveSecs,
          ),
        );
      }
    }

    for (final rawLine in const LineSplitter().convert(content)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final commentIdx = line.indexOf(' #');
      final clean = (commentIdx >= 0 ? line.substring(0, commentIdx) : line).trim();
      if (clean.isEmpty) continue;

      final match = RegExp(r'^([^\s=]+)[\s=]+(.+)$').firstMatch(clean);
      if (match == null) continue;
      final key = match.group(1)!.toLowerCase();
      var value = match.group(2)!.trim();
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        if (value.length >= 2) value = value.substring(1, value.length - 1);
      }

      switch (key) {
        case 'host':
          flush();
          currentAliases = value.split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
          hostname = null;
          port = 22;
          username = null;
          keepaliveSecs = 30;
        case 'hostname':
          hostname = value;
        case 'user':
          username = value;
        case 'port':
          port = (int.tryParse(value) ?? 22).clamp(1, 65535);
        case 'serveraliveinterval':
          keepaliveSecs = (int.tryParse(value) ?? 30).clamp(0, 600);
      }
    }
    flush();
    return out;
  }

  static Future<ImportSummary> importOpensshConfig({
    required VaultService vault,
    required String content,
  }) async {
    if (utf8.encode(content).length > maxBackupBytes) {
      throw const FormatException('Ukuran file config melebihi batas 20 MiB');
    }

    final discovered = _parseOpensshConfig(content);
    final existingHosts = await vault.listHosts();
    final existingSigs = existingHosts
        .map((h) => _hostSig(h.label, h.hostname, h.port, h.username))
        .toSet();

    var hostsAdded = 0;
    var hostsSkipped = 0;

    for (final h in discovered) {
      final sig = _hostSig(h.alias, h.hostname, h.port, h.username);
      if (existingSigs.contains(sig)) {
        hostsSkipped++;
        continue;
      }
      await vault.saveHost(
        label: h.alias,
        hostname: h.hostname,
        port: h.port,
        username: h.username,
        authType: 'password',
        tags: const ['ssh-config'],
        color: '#4F46E5',
        keepaliveSecs: h.keepaliveSecs,
      );
      existingSigs.add(sig);
      hostsAdded++;
    }

    return ImportSummary(
      groupsAdded: 0,
      keysAdded: 0,
      hostsAdded: hostsAdded,
      hostsSkipped: hostsSkipped,
      snippetsAdded: 0,
      settingsRestored: false,
    );
  }

  // --- Mobile File Picker & Share Sheet helpers ---

  static Future<void> shareExportFile({
    required String filename,
    required String content,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final file = File(p.join(tmpDir.path, filename));
    await file.writeAsString(content, flush: true);
    await Share.shareXFiles(
      [XFile(file.path)],
      subject: 'Ordina SSH Backup ($filename)',
    );
  }

  static Future<PickedMobileBackupFile?> pickBackupFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final f = result.files.first;
    final bytes = f.bytes;
    final path = f.path;
    final String content;
    if (bytes != null) {
      if (bytes.length > maxBackupBytes) {
        throw const FormatException('Ukuran file melebihi batas 20 MiB');
      }
      content = utf8.decode(bytes);
    } else if (path != null) {
      final file = File(path);
      if (await file.length() > maxBackupBytes) {
        throw const FormatException('Ukuran file melebihi batas 20 MiB');
      }
      content = await file.readAsString();
    } else {
      return null;
    }

    return PickedMobileBackupFile(
      filename: f.name,
      content: content,
      format: detectBackupFormat(content),
    );
  }
}
