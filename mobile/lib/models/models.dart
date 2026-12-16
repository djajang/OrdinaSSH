class SshGroup {
  const SshGroup({
    required this.id,
    required this.name,
    this.parentId,
    required this.color,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final String? parentId;
  final String color;
  final int sortOrder;

  Map<String, dynamic> toBackupJson() => {
        'id': id,
        'name': name,
        'parent_id': parentId,
        'color': color,
        'sort_order': sortOrder,
      };

  factory SshGroup.fromBackupJson(Map<String, dynamic> json) => SshGroup(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'Group',
        parentId: json['parent_id'] as String?,
        color: (json['color'] as String?) ?? '#4F46E5',
        sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
      );
}

class SshHost {
  const SshHost({
    required this.id,
    this.groupId,
    required this.label,
    required this.hostname,
    required this.port,
    required this.username,
    required this.authType,
    required this.hasPassword,
    this.keyId,
    required this.tags,
    required this.color,
    required this.keepaliveSecs,
    required this.startupCommand,
    this.lastConnectedAt,
    required this.createdAt,
  });

  final String id;
  final String? groupId;
  final String label;
  final String hostname;
  final int port;
  final String username;
  final String authType; // 'password' | 'key' | 'agent'
  final bool hasPassword;
  final String? keyId;
  final List<String> tags;
  final String color;
  final int keepaliveSecs;
  final String startupCommand;
  final String? lastConnectedAt;
  final String createdAt;

  String get addressLabel => '$username@$hostname:$port';
}

class HostSecrets {
  const HostSecrets({
    required this.host,
    this.password,
    this.privateKey,
    this.passphrase,
  });

  final SshHost host;
  final String? password;
  final String? privateKey;
  final String? passphrase;
}

class SshKeyItem {
  const SshKeyItem({
    required this.id,
    required this.name,
    required this.keyType,
    required this.publicKey,
    this.sourcePath,
    required this.hasPassphrase,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String keyType;
  final String publicKey;
  final String? sourcePath;
  final bool hasPassphrase;
  final String createdAt;
}

class SshSnippet {
  const SshSnippet({
    required this.id,
    required this.name,
    required this.command,
    required this.description,
    required this.tags,
    required this.autoExecute,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String command;
  final String description;
  final List<String> tags;
  final bool autoExecute;
  final String createdAt;

  Map<String, dynamic> toBackupJson() => {
        'id': id,
        'name': name,
        'command': command,
        'description': description,
        'tags': tags,
        'auto_execute': autoExecute,
        'created_at': createdAt,
      };

  factory SshSnippet.fromBackupJson(Map<String, dynamic> json) => SshSnippet(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        command: (json['command'] as String?) ?? '',
        description: (json['description'] as String?) ?? '',
        tags: ((json['tags'] as List?) ?? const []).map((e) => '$e').toList(),
        autoExecute: (json['auto_execute'] as bool?) ?? true,
        createdAt:
            (json['created_at'] as String?) ?? DateTime.now().toUtc().toIso8601String(),
      );
}

class KnownHostEntry {
  const KnownHostEntry({
    required this.hostnamePort,
    required this.keyType,
    required this.fingerprint,
    required this.trustedAt,
  });

  final String hostnamePort;
  final String keyType;
  final String fingerprint;
  final String trustedAt;
}

class AppSettings {
  const AppSettings({
    this.uiTheme = 'dark',
    this.fontSize = 13.5,
    this.themeId = 'ordina-dark',
    this.biometricUnlock = false,
    this.keepScreenOn = true,
  });

  final String uiTheme; // 'dark' | 'light'
  final double fontSize;
  final String themeId;
  final bool biometricUnlock;
  final bool keepScreenOn;

  AppSettings copyWith({
    String? uiTheme,
    double? fontSize,
    String? themeId,
    bool? biometricUnlock,
    bool? keepScreenOn,
  }) {
    return AppSettings(
      uiTheme: uiTheme ?? this.uiTheme,
      fontSize: fontSize ?? this.fontSize,
      themeId: themeId ?? this.themeId,
      biometricUnlock: biometricUnlock ?? this.biometricUnlock,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    );
  }

  Map<String, dynamic> toJson() => {
        'uiTheme': uiTheme,
        'fontSize': fontSize,
        'themeId': themeId,
        'biometricUnlock': biometricUnlock,
        'keepScreenOn': keepScreenOn,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawSize = (json['fontSize'] as num?)?.toDouble() ?? 13.5;
    return AppSettings(
      uiTheme: (json['uiTheme'] as String?) == 'light' ? 'light' : 'dark',
      fontSize: rawSize.clamp(9.0, 24.0),
      themeId: (json['themeId'] as String?) ?? 'ordina-dark',
      biometricUnlock: (json['biometricUnlock'] as bool?) ?? false,
      keepScreenOn: (json['keepScreenOn'] as bool?) ?? true,
    );
  }
}

class VaultStatus {
  const VaultStatus({
    required this.initialized,
    required this.unlocked,
    required this.usesSecureStorage,
    required this.hasMasterPassword,
  });

  final bool initialized;
  final bool unlocked;
  final bool usesSecureStorage;
  final bool hasMasterPassword;
}

class ImportSummary {
  const ImportSummary({
    required this.groupsAdded,
    required this.keysAdded,
    required this.hostsAdded,
    required this.hostsSkipped,
    required this.snippetsAdded,
    required this.settingsRestored,
  });

  final int groupsAdded;
  final int keysAdded;
  final int hostsAdded;
  final int hostsSkipped;
  final int snippetsAdded;
  final bool settingsRestored;
}

class HostKeyPrompt {
  const HostKeyPrompt({
    required this.hostnamePort,
    required this.keyType,
    required this.fingerprint,
    required this.mismatch,
    this.previousFingerprint,
  });

  final String hostnamePort;
  final String keyType;
  final String fingerprint;
  final bool mismatch;
  final String? previousFingerprint;
}
