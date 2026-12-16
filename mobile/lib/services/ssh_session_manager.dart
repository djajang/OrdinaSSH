import 'dart:async';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import '../models/models.dart';
import 'vault_service.dart';

enum SshSessionStatus {
  connecting,
  connected,
  reconnecting,
  needsPassword,
  disconnected,
  error,
}

typedef HostKeyVerificationCallback = Future<bool> Function(HostKeyPrompt prompt);

class SshTabSession extends ChangeNotifier {
  SshTabSession({
    required this.id,
    required this.host,
    required this.vault,
    required this.onVerifyHostKey,
    this.onHostUpdated,
    this.onOsc52Copied,
  }) {
    terminal = Terminal(
      maxLines: 5000,
      onOutput: _handleTerminalOutput,
      onResize: _handleTerminalResize,
      onPrivateOSC: _handlePrivateOsc,
    );
    controller = TerminalController();
  }

  final String id;
  SshHost host;
  final VaultService vault;
  final HostKeyVerificationCallback onVerifyHostKey;
  final VoidCallback? onHostUpdated;
  final VoidCallback? onOsc52Copied;

  late final Terminal terminal;
  late final TerminalController controller;

  SSHClient? _client;
  SSHSession? _shell;
  StreamSubscription<List<int>>? _stdoutSub;
  StreamSubscription<List<int>>? _stderrSub;
  Timer? _reconnectTimer;

  SshSessionStatus _status = SshSessionStatus.disconnected;
  String _statusMessage = '';
  String? _lastError;
  int _reconnectAttempt = 0;
  int _reconnectCountdown = 0;
  bool _manualClose = false;
  bool _disposed = false;
  bool _hostKeyRejected = false;
  bool _ctrlActive = false;
  bool _altActive = false;
  String? _sessionPasswordCache;

  static const List<int> _backoffSeconds = [2, 4, 8, 15, 30];
  static const int _maxOsc52Bytes = 2 * 1024 * 1024;

  SshSessionStatus get status => _status;
  String get statusMessage => _statusMessage;
  String? get lastError => _lastError;
  int get reconnectAttempt => _reconnectAttempt;
  int get reconnectCountdown => _reconnectCountdown;
  bool get ctrlActive => _ctrlActive;
  bool get altActive => _altActive;
  bool get isConnected => _status == SshSessionStatus.connected;

  void toggleCtrl() {
    _ctrlActive = !_ctrlActive;
    _safeNotify();
  }

  void toggleAlt() {
    _altActive = !_altActive;
    _safeNotify();
  }

  void clearModifiers() {
    if (_ctrlActive || _altActive) {
      _ctrlActive = false;
      _altActive = false;
      _safeNotify();
    }
  }

  Future<void> connect({
    String? overridePassword,
    bool savePasswordOnSuccess = false,
    bool isAutoReconnect = false,
  }) async {
    if (_disposed) return;
    _cancelReconnectTimer();
    _manualClose = false;
    _hostKeyRejected = false;
    await _teardownConnection();

    if (overridePassword != null) {
      _sessionPasswordCache = overridePassword;
    }

    _status = isAutoReconnect ? SshSessionStatus.reconnecting : SshSessionStatus.connecting;
    _statusMessage = 'Menghubungkan ke ${host.addressLabel}...';
    _lastError = null;
    _safeNotify();

    terminal.write(
      '\r\n\x1b[38;2;142;135;255m[Ordina SSH]\x1b[0m Menghubungkan ke '
      '${host.username}@${host.hostname}:${host.port}...\r\n',
    );

    try {
      final secrets = await vault.getHostSecrets(host.id);
      host = secrets.host;

      final effectivePassword = overridePassword ?? _sessionPasswordCache ?? secrets.password;

      List<SSHKeyPair>? identities;
      if (host.authType == 'key' && secrets.privateKey != null && secrets.privateKey!.isNotEmpty) {
        try {
          identities = SSHKeyPair.fromPem(
            secrets.privateKey!,
            (secrets.passphrase != null && secrets.passphrase!.isNotEmpty)
                ? secrets.passphrase
                : null,
          );
        } catch (e) {
          throw StateError('Gagal membaca SSH private key (cek passphrase): $e');
        }
      }

      if (host.authType == 'password' &&
          (effectivePassword == null || effectivePassword.isEmpty)) {
        _status = SshSessionStatus.needsPassword;
        _statusMessage = 'Masukkan password untuk ${host.username}@${host.hostname}';
        terminal.write(
          '\x1b[33m[Ordina SSH]\x1b[0m Password belum tersimpan. Masukkan password di kolom bawah.\r\n',
        );
        _safeNotify();
        return;
      }

      final socket = await SSHSocket.connect(
        host.hostname,
        host.port,
        timeout: const Duration(seconds: 15),
      );

      if (_disposed || _manualClose) {
        socket.destroy();
        return;
      }

      var passwordAttempted = false;
      var kbdIntAttempted = false;

      final client = SSHClient(
        socket,
        username: host.username,
        identities: identities,
        keepAliveInterval:
            host.keepaliveSecs > 0 ? Duration(seconds: host.keepaliveSecs) : null,
        onVerifyHostKey: (String type, Uint8List fingerprintBytes) async {
          final fp = _formatFingerprint(fingerprintBytes);
          final hostPort = '${host.hostname}:${host.port}';
          final known = await vault.getKnownHost(hostPort, type);
          if (known != null && known.fingerprint == fp) {
            return true;
          }
          final approved = await onVerifyHostKey(
            HostKeyPrompt(
              hostnamePort: hostPort,
              keyType: type,
              fingerprint: fp,
              mismatch: known != null,
              previousFingerprint: known?.fingerprint,
            ),
          );
          if (approved) {
            await vault.upsertKnownHost(
              hostnamePort: hostPort,
              keyType: type,
              fingerprint: fp,
            );
            return true;
          }
          _hostKeyRejected = true;
          return false;
        },
        onPasswordRequest: () {
          if (passwordAttempted || effectivePassword == null || effectivePassword.isEmpty) {
            return null;
          }
          passwordAttempted = true;
          return effectivePassword;
        },
        onUserInfoRequest: (SSHUserInfoRequest request) {
          if (request.prompts.isEmpty) return const [];
          if (kbdIntAttempted || effectivePassword == null || effectivePassword.isEmpty) {
            return null;
          }
          kbdIntAttempted = true;
          return List<String>.filled(request.prompts.length, effectivePassword);
        },
      );

      _client = client;
      await client.authenticated;

      if (_disposed || _manualClose) {
        client.close();
        return;
      }

      final cols = terminal.viewWidth > 0 ? terminal.viewWidth : 80;
      final rows = terminal.viewHeight > 0 ? terminal.viewHeight : 24;
      final shell = await client.shell(
        pty: SSHPtyConfig(
          type: 'xterm-256color',
          width: cols,
          height: rows,
        ),
      );
      _shell = shell;

      // Mark connected & optionally auto-save password
      await vault.markHostConnected(host.id);
      if (savePasswordOnSuccess && overridePassword != null && overridePassword.isNotEmpty) {
        await vault.updateHostPassword(host.id, overridePassword);
        host = (await vault.getHostSecrets(host.id)).host;
        onHostUpdated?.call();
      }

      _reconnectAttempt = 0;
      _reconnectCountdown = 0;
      _status = SshSessionStatus.connected;
      _statusMessage = 'Terhubung ke ${host.addressLabel}';
      _lastError = null;
      _safeNotify();

      const decoder = Utf8Decoder(allowMalformed: true);
      _stdoutSub = shell.stdout.listen(
        (Uint8List data) {
          terminal.write(decoder.convert(data));
        },
        onError: (_) {},
      );
      _stderrSub = shell.stderr.listen(
        (Uint8List data) {
          terminal.write(decoder.convert(data));
        },
        onError: (_) {},
      );

      if (host.startupCommand.trim().isNotEmpty) {
        Future<void>.delayed(const Duration(milliseconds: 350), () {
          if (_status == SshSessionStatus.connected && _shell != null) {
            sendRaw('${host.startupCommand.trim()}\n');
          }
        });
      }

      unawaited(
        Future.any([shell.done, client.done]).then((_) {
          if (_disposed || _manualClose) return;
          if (_client != client) return;
          _handleUnexpectedDisconnect('Koneksi terputus oleh server atau jaringan.');
        }),
      );
    } on SSHAuthFailError {
      _sessionPasswordCache = null;
      _status = SshSessionStatus.needsPassword;
      _lastError = 'Autentikasi ditolak oleh server. Cek password atau SSH key.';
      _statusMessage = _lastError!;
      terminal.write('\r\n\x1b[31m[Ordina SSH]\x1b[0m $_lastError\r\n');
      _safeNotify();
    } on SSHAuthAbortError {
      _sessionPasswordCache = null;
      _status = SshSessionStatus.needsPassword;
      _lastError = 'Autentikasi dibatalkan. Masukkan password yang benar.';
      _statusMessage = _lastError!;
      terminal.write('\r\n\x1b[31m[Ordina SSH]\x1b[0m $_lastError\r\n');
      _safeNotify();
    } catch (e) {
      final msg = e.toString();
      if (_hostKeyRejected || msg.contains('Hostkey')) {
        _status = SshSessionStatus.error;
        _lastError = 'Verifikasi host key ditolak.';
        _statusMessage = _lastError!;
        terminal.write('\r\n\x1b[31m[Ordina SSH]\x1b[0m $_lastError\r\n');
        _safeNotify();
      } else {
        _handleUnexpectedDisconnect(msg);
      }
    }
  }

  void _handleUnexpectedDisconnect(String reason) {
    if (_disposed || _manualClose) return;
    _lastError = reason;
    if (_reconnectAttempt >= _backoffSeconds.length) {
      _status = SshSessionStatus.disconnected;
      _statusMessage = 'Terputus. Tap Reconnect untuk menyambung lagi.';
      terminal.write('\r\n\x1b[31m[Ordina SSH]\x1b[0m Koneksi terputus: $reason\r\n');
      _safeNotify();
      return;
    }

    final delaySecs = _backoffSeconds[_reconnectAttempt];
    _reconnectAttempt++;
    _reconnectCountdown = delaySecs;
    _status = SshSessionStatus.reconnecting;
    _statusMessage = 'Menyambung ulang dalam ${delaySecs}d (percobaan $_reconnectAttempt)...';
    terminal.write(
      '\r\n\x1b[33m[Ordina SSH]\x1b[0m Terputus ($reason). Reconnect otomatis dalam ${delaySecs}s...\r\n',
    );
    _safeNotify();

    _cancelReconnectTimer();
    _reconnectTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed || _manualClose) {
        timer.cancel();
        return;
      }
      _reconnectCountdown--;
      if (_reconnectCountdown <= 0) {
        timer.cancel();
        _reconnectTimer = null;
        unawaited(connect(isAutoReconnect: true));
      } else {
        _statusMessage =
            'Menyambung ulang dalam ${_reconnectCountdown}d (percobaan $_reconnectAttempt)...';
        _safeNotify();
      }
    });
  }

  void cancelAutoReconnect() {
    _cancelReconnectTimer();
    _status = SshSessionStatus.disconnected;
    _statusMessage = 'Reconnect otomatis dibatalkan.';
    _safeNotify();
  }

  Future<void> reconnectNow() async {
    _reconnectAttempt = 0;
    await connect();
  }

  void sendRaw(String data) {
    final sh = _shell;
    if (sh == null || _status != SshSessionStatus.connected) return;
    try {
      sh.write(Uint8List.fromList(utf8.encode(data)));
    } catch (_) {}
  }

  void sendTerminalKey(TerminalKey key) {
    terminal.keyInput(
      key,
      ctrl: _ctrlActive,
      alt: _altActive,
    );
    clearModifiers();
  }

  void runSnippet(SshSnippet snippet) {
    final text = snippet.autoExecute ? '${snippet.command}\n' : snippet.command;
    sendRaw(text);
  }

  Future<void> pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text != null && text.isNotEmpty) {
      terminal.paste(text);
    }
  }

  void _handleTerminalOutput(String data) {
    if (_shell == null || _status != SshSessionStatus.connected) return;

    var out = data;
    if (_ctrlActive && out.length == 1) {
      final code = out.toUpperCase().codeUnitAt(0);
      if (code >= 64 && code <= 95) {
        out = String.fromCharCode(code - 64);
      }
      _ctrlActive = false;
      _safeNotify();
    } else if (_altActive && out.isNotEmpty) {
      out = '\x1b$out';
      _altActive = false;
      _safeNotify();
    }

    sendRaw(out);
  }

  void _handleTerminalResize(int width, int height, int pixelWidth, int pixelHeight) {
    try {
      _shell?.resizeTerminal(width, height, pixelWidth, pixelHeight);
    } catch (_) {}
  }

  /// Handles OSC 52 clipboard writes from remote apps (tmux, vim, opencode, etc.).
  /// Security: strictly write-only; read requests (`?`) are ignored.
  void _handlePrivateOsc(String code, List<String> args) {
    if (code != '52' || args.isEmpty) return;

    final String b64;
    if (args.length >= 2) {
      b64 = args.sublist(1).join(';').trim();
    } else {
      final raw = args.first;
      final sep = raw.indexOf(';');
      if (sep < 0) return;
      b64 = raw.substring(sep + 1).trim();
    }

    if (b64.isEmpty || b64 == '?' || b64.length > _maxOsc52Bytes) return;
    try {
      final cleanB64 = b64.replaceAll(RegExp(r'\s+'), '');
      final decoded = utf8.decode(base64Decode(cleanB64), allowMalformed: true);
      if (decoded.isEmpty) return;
      unawaited(Clipboard.setData(ClipboardData(text: decoded)));
      onOsc52Copied?.call();
    } catch (_) {
      // Ignore malformed OSC 52 payloads
    }
  }

  static String _formatFingerprint(Uint8List bytes) {
    try {
      final asText = utf8.decode(bytes);
      if (asText.startsWith('SHA256:') || asText.startsWith('MD5:')) {
        return asText;
      }
    } catch (_) {}
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(':');
  }

  void _cancelReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectCountdown = 0;
  }

  Future<void> _teardownConnection() async {
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    try {
      _shell?.close();
    } catch (_) {}
    _shell = null;
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
  }

  Future<void> closeSession() async {
    _manualClose = true;
    _cancelReconnectTimer();
    await _teardownConnection();
    _status = SshSessionStatus.disconnected;
    _statusMessage = 'Sesi ditutup';
    _safeNotify();
  }

  @override
  void dispose() {
    _disposed = true;
    _manualClose = true;
    _cancelReconnectTimer();
    unawaited(_teardownConnection());
    controller.dispose();
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}
