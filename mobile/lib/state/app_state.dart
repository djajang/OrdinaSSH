import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import '../services/backup_service.dart';
import '../services/crypto_service.dart';
import '../services/ssh_session_manager.dart';
import '../services/vault_service.dart';

class PendingHostKeyDecision {
  PendingHostKeyDecision({
    required this.prompt,
    required this.completer,
  });

  final HostKeyPrompt prompt;
  final Completer<bool> completer;
}

class AppState extends ChangeNotifier {
  AppState({VaultService? vault}) : _vault = vault ?? VaultService();

  static const _uuid = Uuid();
  final VaultService _vault;

  VaultStatus _vaultStatus = const VaultStatus(
    initialized: false,
    unlocked: false,
    usesSecureStorage: false,
    hasMasterPassword: false,
  );
  AppSettings _settings = const AppSettings();
  bool _loading = true;
  bool _biometricsAvailable = false;

  List<SshGroup> _groups = const [];
  List<SshHost> _hosts = const [];
  List<SshKeyItem> _sshKeys = const [];
  List<KnownHostEntry> _knownHosts = const [];
  List<SshSnippet> _snippets = const [];

  final List<SshTabSession> _sessions = [];
  int _activeSessionIndex = -1;
  int _selectedNavIndex = 0;

  final List<PendingHostKeyDecision> _hostKeyQueue = [];
  String? _toastMessage;

  VaultService get vault => _vault;
  VaultStatus get vaultStatus => _vaultStatus;
  AppSettings get settings => _settings;
  bool get loading => _loading;
  bool get biometricsAvailable => _biometricsAvailable;

  List<SshGroup> get groups => _groups;
  List<SshHost> get hosts => _hosts;
  List<SshKeyItem> get sshKeys => _sshKeys;
  List<KnownHostEntry> get knownHosts => _knownHosts;
  List<SshSnippet> get snippets => _snippets;

  List<SshTabSession> get sessions => List.unmodifiable(_sessions);
  int get activeSessionIndex => _activeSessionIndex;
  SshTabSession? get activeSession =>
      (_activeSessionIndex >= 0 && _activeSessionIndex < _sessions.length)
          ? _sessions[_activeSessionIndex]
          : null;
  int get selectedNavIndex => _selectedNavIndex;
  PendingHostKeyDecision? get currentHostKeyPrompt =>
      _hostKeyQueue.isNotEmpty ? _hostKeyQueue.first : null;
  String? get toastMessage => _toastMessage;

  Future<void> bootstrap() async {
    _loading = true;
    notifyListeners();
    try {
      _biometricsAvailable = await OrdinaCrypto.canUseBiometrics();
      _vaultStatus = await _vault.status();
      _settings = await _vault.loadSettings();
      if (_vaultStatus.unlocked) {
        await refreshVaultData();
      }
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  void setSelectedNavIndex(int index) {
    if (_selectedNavIndex == index) return;
    _selectedNavIndex = index;
    notifyListeners();
  }

  void showToast(String message) {
    _toastMessage = message;
    notifyListeners();
  }

  void clearToast() {
    _toastMessage = null;
  }

  // --- Vault Lifecycle ---

  Future<void> initializeVault({
    String? masterPassword,
    required bool saveToSecureStorage,
  }) async {
    _vaultStatus = await _vault.initialize(
      masterPassword: masterPassword,
      saveToSecureStorage: saveToSecureStorage,
    );
    await refreshVaultData();
    notifyListeners();
  }

  Future<void> unlockWithPassword(
    String password, {
    bool rememberInSecureStorage = false,
  }) async {
    _vaultStatus = await _vault.unlockWithPassword(
      password,
      rememberInSecureStorage: rememberInSecureStorage,
    );
    await refreshVaultData();
    notifyListeners();
  }

  Future<void> unlockWithSecureStorage({bool requireBiometric = false}) async {
    _vaultStatus = await _vault.unlockWithSecureStorage(
      requireBiometric: requireBiometric,
    );
    await refreshVaultData();
    notifyListeners();
  }

  Future<void> lockVault() async {
    // Close all active SSH sessions immediately for security
    await closeAllSessions();
    await _vault.lock();
    _vaultStatus = await _vault.status();
    _groups = const [];
    _hosts = const [];
    _sshKeys = const [];
    _knownHosts = const [];
    _snippets = const [];
    _selectedNavIndex = 0;
    notifyListeners();
  }

  Future<void> refreshVaultData() async {
    if (!_vaultStatus.unlocked) return;
    _groups = await _vault.listGroups();
    _hosts = await _vault.listHosts();
    _sshKeys = await _vault.listSshKeys();
    _knownHosts = await _vault.listKnownHosts();
    _snippets = await _vault.listSnippets();
    _settings = await _vault.loadSettings();
    notifyListeners();
  }

  // --- Settings ---

  Future<void> updateSettings(AppSettings updated) async {
    _settings = updated;
    await _vault.saveSettings(updated);
    notifyListeners();
  }

  // --- Groups ---

  Future<void> saveGroup({
    String? id,
    required String name,
    String color = '#4F46E5',
  }) async {
    await _vault.saveGroup(id: id, name: name, color: color);
    _groups = await _vault.listGroups();
    notifyListeners();
  }

  Future<void> deleteGroup(String id) async {
    await _vault.deleteGroup(id);
    _groups = await _vault.listGroups();
    _hosts = await _vault.listHosts();
    notifyListeners();
  }

  // --- Hosts ---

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
    final saved = await _vault.saveHost(
      id: id,
      groupId: groupId,
      label: label,
      hostname: hostname,
      port: port,
      username: username,
      authType: authType,
      password: password,
      keyId: keyId,
      tags: tags,
      color: color,
      keepaliveSecs: keepaliveSecs,
      startupCommand: startupCommand,
    );
    _hosts = await _vault.listHosts();
    notifyListeners();
    return saved;
  }

  Future<void> deleteHost(String id) async {
    await _vault.deleteHost(id);
    _hosts = await _vault.listHosts();
    notifyListeners();
  }

  Future<SshHost> duplicateHost(SshHost host) async {
    final baseLabel = host.label
        .replaceFirst(RegExp(r'\s+\(Copy(?:\s+\d+)?\)$', caseSensitive: false), '')
        .trim();
    final cleanBase = baseLabel.isEmpty ? host.hostname : baseLabel;
    final existingLabels = _hosts.map((h) => h.label.trim().toLowerCase()).toSet();

    var nextLabel = '$cleanBase (Copy)';
    var counter = 2;
    while (existingLabels.contains(nextLabel.toLowerCase())) {
      nextLabel = '$cleanBase (Copy $counter)';
      counter += 1;
    }

    final saved = await saveHost(
      groupId: host.groupId,
      label: nextLabel,
      hostname: host.hostname,
      port: host.port,
      username: host.username,
      authType: host.authType,
      password: null,
      keyId: host.authType == 'key' ? host.keyId : null,
      tags: List<String>.from(host.tags),
      color: host.color,
      keepaliveSecs: host.keepaliveSecs,
      startupCommand: host.startupCommand,
    );
    showToast('Host "${saved.label}" berhasil diduplikat');
    return saved;
  }

  // --- SSH Keys & Known Hosts ---

  Future<void> saveSshKey({
    String? id,
    required String name,
    required String privateKey,
    String? passphrase,
    String? sourcePath,
  }) async {
    await _vault.saveSshKey(
      id: id,
      name: name,
      privateKey: privateKey,
      passphrase: passphrase,
      sourcePath: sourcePath,
    );
    _sshKeys = await _vault.listSshKeys();
    notifyListeners();
  }

  Future<void> deleteSshKey(String id) async {
    await _vault.deleteSshKey(id);
    _sshKeys = await _vault.listSshKeys();
    _hosts = await _vault.listHosts();
    notifyListeners();
  }

  Future<void> deleteKnownHost(String hostnamePort, String keyType) async {
    await _vault.deleteKnownHost(hostnamePort, keyType);
    _knownHosts = await _vault.listKnownHosts();
    notifyListeners();
  }

  // --- Snippets ---

  Future<void> saveSnippet({
    String? id,
    required String name,
    required String command,
    String description = '',
    List<String> tags = const [],
    bool autoExecute = true,
  }) async {
    await _vault.saveSnippet(
      id: id,
      name: name,
      command: command,
      description: description,
      tags: tags,
      autoExecute: autoExecute,
    );
    _snippets = await _vault.listSnippets();
    notifyListeners();
  }

  Future<void> deleteSnippet(String id) async {
    await _vault.deleteSnippet(id);
    _snippets = await _vault.listSnippets();
    notifyListeners();
  }

  // --- Backup Export / Import ---

  Future<void> exportEncryptedBackup({
    required String passphrase,
    required bool includeCredentials,
    required bool includeSnippets,
    required bool includeSettings,
  }) async {
    final content = await BackupService.buildEncryptedBackup(
      vault: _vault,
      passphrase: passphrase,
      includeCredentials: includeCredentials,
      includeSnippets: includeSnippets,
      includeSettings: includeSettings,
    );
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    await BackupService.shareExportFile(
      filename: 'ordina-ssh-backup-$stamp.ordina',
      content: content,
    );
  }

  Future<void> exportOpensshConfig() async {
    final content = await BackupService.generateOpensshConfig(_vault);
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    await BackupService.shareExportFile(
      filename: 'ordina-ssh-$stamp.sshconfig',
      content: content,
    );
  }

  Future<ImportSummary> importBackupContent({
    required String content,
    required String format,
    String? passphrase,
  }) async {
    final ImportSummary summary;
    if (format == 'ordina') {
      if (passphrase == null || passphrase.isEmpty) {
        throw ArgumentError('Passphrase backup wajib diisi');
      }
      summary = await BackupService.importEncryptedBackup(
        vault: _vault,
        content: content,
        passphrase: passphrase,
      );
    } else {
      summary = await BackupService.importOpensshConfig(
        vault: _vault,
        content: content,
      );
    }
    await refreshVaultData();
    return summary;
  }

  // --- SSH Sessions ---

  Future<void> connectHost(SshHost host) async {
    final session = SshTabSession(
      id: _uuid.v4(),
      host: host,
      vault: _vault,
      onVerifyHostKey: _requestHostKeyVerification,
      onHostUpdated: () => unawaited(refreshVaultData()),
      onOsc52Copied: () => showToast('Teks disalin ke clipboard (OSC 52)'),
    );
    _sessions.add(session);
    _activeSessionIndex = _sessions.length - 1;
    _selectedNavIndex = 1; // Switch directly to Terminal tab
    notifyListeners();
    unawaited(session.connect());
  }

  void selectSession(int index) {
    if (index < 0 || index >= _sessions.length) return;
    _activeSessionIndex = index;
    notifyListeners();
  }

  void reorderSessions(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _sessions.length) return;
    final targetIndex = newIndex.clamp(0, _sessions.length - 1);
    if (oldIndex == targetIndex) return;

    final currentActive = activeSession;
    final moved = _sessions.removeAt(oldIndex);
    _sessions.insert(targetIndex, moved);
    if (currentActive != null) {
      _activeSessionIndex = _sessions.indexOf(currentActive);
    }
    notifyListeners();
  }

  Future<void> closeSession(int index) async {
    if (index < 0 || index >= _sessions.length) return;
    final removed = _sessions.removeAt(index);
    await removed.closeSession();
    removed.dispose();
    if (_sessions.isEmpty) {
      _activeSessionIndex = -1;
    } else if (_activeSessionIndex >= _sessions.length) {
      _activeSessionIndex = _sessions.length - 1;
    }
    notifyListeners();
  }

  Future<void> closeAllSessions() async {
    for (final s in _sessions) {
      await s.closeSession();
      s.dispose();
    }
    _sessions.clear();
    _activeSessionIndex = -1;
    for (final pending in _hostKeyQueue) {
      if (!pending.completer.isCompleted) {
        pending.completer.complete(false);
      }
    }
    _hostKeyQueue.clear();
    notifyListeners();
  }

  Future<bool> _requestHostKeyVerification(HostKeyPrompt prompt) {
    final completer = Completer<bool>();
    _hostKeyQueue.add(PendingHostKeyDecision(prompt: prompt, completer: completer));
    notifyListeners();
    return completer.future;
  }

  void resolveHostKeyPrompt(bool approved) {
    if (_hostKeyQueue.isEmpty) return;
    final current = _hostKeyQueue.removeAt(0);
    if (!current.completer.isCompleted) {
      current.completer.complete(approved);
    }
    if (approved) {
      unawaited(refreshVaultData());
    }
    notifyListeners();
  }

  void runSnippetInActiveTerminal(SshSnippet snippet) {
    final session = activeSession;
    if (session == null || !session.isConnected) {
      showToast('Buka sesi SSH aktif dulu untuk menjalankan snippet');
      return;
    }
    session.runSnippet(snippet);
    _selectedNavIndex = 1;
    notifyListeners();
  }

  @override
  void dispose() {
    for (final s in _sessions) {
      s.dispose();
    }
    _sessions.clear();
    super.dispose();
  }
}
