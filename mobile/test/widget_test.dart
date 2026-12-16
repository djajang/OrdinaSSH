import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ordina_ssh_mobile/main.dart';
import 'package:ordina_ssh_mobile/services/backup_service.dart';
import 'package:ordina_ssh_mobile/services/crypto_service.dart';
import 'package:ordina_ssh_mobile/services/vault_service.dart';
import 'package:ordina_ssh_mobile/state/app_state.dart';
import 'package:ordina_ssh_mobile/theme/ordina_theme.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    OrdinaTheme.useGoogleFonts = false;
  });

  group('OrdinaCrypto', () {
    test('Argon2id + AES-256-GCM with AAD roundtrip and tamper rejection', () async {
      final salt = OrdinaCrypto.generateRandomBytes(16);
      const fastParams = Argon2Params(mCost: 8192, tCost: 1, pCost: 1);
      final key = await OrdinaCrypto.deriveKey(
        password: 'super-secret-pass-123',
        salt: salt,
        params: fastParams,
      );
      final aad = utf8.encode('ordina-ssh-backup:v1');

      final cipher = await OrdinaCrypto.encryptString(
        key: key,
        plaintext: 'hello-ordina-mobile',
        aad: aad,
      );
      expect(cipher.startsWith('v2:'), isTrue);

      final plain = await OrdinaCrypto.decryptString(
        key: key,
        encoded: cipher,
        aad: aad,
      );
      expect(plain, 'hello-ordina-mobile');

      // Wrong AAD must fail
      expect(
        () => OrdinaCrypto.decryptString(
          key: key,
          encoded: cipher,
          aad: utf8.encode('wrong-aad'),
        ),
        throwsA(anything),
      );

      // Wrong password must fail
      final wrongKey = await OrdinaCrypto.deriveKey(
        password: 'wrong-secret-pass-123',
        salt: salt,
        params: fastParams,
      );
      expect(
        () => OrdinaCrypto.decryptString(
          key: wrongKey,
          encoded: cipher,
          aad: aad,
        ),
        throwsA(anything),
      );
    });
  });

  group('VaultService & BackupService cross-platform roundtrip', () {
    late Directory tmpDir;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('ordina_mobile_test_');
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('Exports and imports .ordina encrypted backup & .sshconfig cleanly', () async {
      final vaultA = VaultService(
        customDbPath: p.join(tmpDir.path, 'vault_a.db'),
        usePlatformStorage: false,
      );
      final vaultB = VaultService(
        customDbPath: p.join(tmpDir.path, 'vault_b.db'),
        usePlatformStorage: false,
      );
      final vaultC = VaultService(
        customDbPath: p.join(tmpDir.path, 'vault_c.db'),
        usePlatformStorage: false,
      );

      try {
        await vaultA.initialize(
          masterPassword: 'vault-a-master-pass',
          saveToSecureStorage: false,
        );
        final prodGroup = await vaultA.saveGroup(name: 'Production', color: '#4F46E5');
        final sshKey = await vaultA.saveSshKey(
          name: 'Prod ED25519',
          privateKey: '-----BEGIN OPENSSH PRIVATE KEY-----\nFAKEKEYDATA\n-----END OPENSSH PRIVATE KEY-----',
          passphrase: 'key-passphrase-123',
        );
        await vaultA.saveHost(
          groupId: prodGroup.id,
          label: 'api-prod',
          hostname: '10.10.0.5',
          port: 2222,
          username: 'deploy',
          authType: 'password',
          password: 'prod-secret-999!',
          tags: const ['prod', 'api'],
          keepaliveSecs: 45,
          startupCommand: 'cd /srv/api',
        );
        await vaultA.saveHost(
          groupId: prodGroup.id,
          label: 'db-prod',
          hostname: '10.10.0.9',
          port: 22,
          username: 'postgres',
          authType: 'key',
          keyId: sshKey.id,
        );
        await vaultA.saveSnippet(
          name: 'Check Nginx',
          command: 'sudo nginx -t',
          description: 'Validasi config nginx',
        );

        // 1. Export .ordina encrypted backup (fast Argon2 params for unit test speed)
        const testKdf = Argon2Params(mCost: 8192, tCost: 1, pCost: 1);
        final backupContent = await BackupService.buildEncryptedBackup(
          vault: vaultA,
          passphrase: 'backup-passphrase-2026',
          includeCredentials: true,
          includeSnippets: true,
          includeSettings: true,
          kdfParams: testKdf,
        );
        expect(BackupService.detectBackupFormat(backupContent), 'ordina');

        // 2. Import into fresh Vault B
        await vaultB.initialize(
          masterPassword: 'vault-b-master-pass',
          saveToSecureStorage: false,
        );

        // Wrong passphrase must fail
        await expectLater(
          BackupService.importEncryptedBackup(
            vault: vaultB,
            content: backupContent,
            passphrase: 'wrong-passphrase-999',
          ),
          throwsStateError,
        );

        // Correct passphrase succeeds
        final summary = await BackupService.importEncryptedBackup(
          vault: vaultB,
          content: backupContent,
          passphrase: 'backup-passphrase-2026',
        );
        expect(summary.groupsAdded, 1);
        expect(summary.keysAdded, 1);
        expect(summary.hostsAdded, 2);
        expect(summary.hostsSkipped, 0);
        expect(summary.snippetsAdded, 1);

        final hostsB = await vaultB.listHosts();
        final apiHost = hostsB.firstWhere((h) => h.label == 'api-prod');
        final secretsB = await vaultB.getHostSecrets(apiHost.id);
        expect(secretsB.password, 'prod-secret-999!');
        expect(secretsB.host.startupCommand, 'cd /srv/api');
        expect(secretsB.host.groupId, isNotNull);

        final dbHost = hostsB.firstWhere((h) => h.label == 'db-prod');
        final dbSecrets = await vaultB.getHostSecrets(dbHost.id);
        expect(dbSecrets.privateKey, contains('BEGIN OPENSSH PRIVATE KEY'));
        expect(dbSecrets.passphrase, 'key-passphrase-123');

        // Re-importing same backup deduplicates cleanly
        final secondSummary = await BackupService.importEncryptedBackup(
          vault: vaultB,
          content: backupContent,
          passphrase: 'backup-passphrase-2026',
        );
        expect(secondSummary.hostsAdded, 0);
        expect(secondSummary.hostsSkipped, 2);

        // 3. Export OpenSSH .sshconfig & import into Vault C
        final sshConfig = await BackupService.generateOpensshConfig(vaultA);
        expect(BackupService.detectBackupFormat(sshConfig), 'openssh');
        expect(sshConfig.contains('prod-secret-999!'), isFalse);
        expect(sshConfig.contains('Host api-prod'), isTrue);
        expect(sshConfig.contains('Port 2222'), isTrue);

        await vaultC.initialize(
          masterPassword: 'vault-c-master-pass',
          saveToSecureStorage: false,
        );
        final cfgSummary = await BackupService.importOpensshConfig(
          vault: vaultC,
          content: sshConfig,
        );
        expect(cfgSummary.hostsAdded, 2);
        expect(cfgSummary.hostsSkipped, 0);
      } finally {
        await vaultA.close();
        await vaultB.close();
        await vaultC.close();
      }
    });
  });

  testWidgets('OrdinaSshMobileApp renders VaultLockScreen on first launch', (tester) async {
    late Directory tmpDir;
    late VaultService vault;
    late AppState state;

    await tester.runAsync(() async {
      tmpDir = await Directory.systemTemp.createTemp('ordina_widget_test_');
      vault = VaultService(
        customDbPath: p.join(tmpDir.path, 'widget_vault.db'),
        usePlatformStorage: false,
      );
      state = AppState(vault: vault);
      await state.bootstrap();
    });

    await tester.pumpWidget(OrdinaSshMobileApp(stateOverride: state));
    await tester.pump();

    expect(find.text('Ordina SSH'), findsOneWidget);
    expect(find.text('Buat Vault Terenkripsi'), findsOneWidget);

    await tester.runAsync(() async {
      await vault.close();
      state.dispose();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });
  });
}
