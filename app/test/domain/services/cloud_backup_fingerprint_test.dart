import 'package:class2data/domain/services/cloud_backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CloudBackupService.buildLocalFingerprint', () {
    test('returns identical fingerprint regardless of file map key order', () {
      final fp1 = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'abc123',
        fileSizes: {
          'avatars/child_1.jpg': 1024,
          'attachments/2026/a.jpg': 2048,
        },
      );
      final fp2 = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'abc123',
        fileSizes: {
          'attachments/2026/a.jpg': 2048,
          'avatars/child_1.jpg': 1024,
        },
      );

      expect(fp1, fp2);
    });

    test('changes when database hash changes', () {
      final fp1 = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'hash_v1',
        fileSizes: {'attachments/a.jpg': 512},
      );
      final fp2 = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'hash_v2',
        fileSizes: {'attachments/a.jpg': 512},
      );

      expect(fp1, isNot(fp2));
    });

    test('changes when attachment is added, removed, or resized', () {
      final base = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'same_db',
        fileSizes: {'attachments/a.jpg': 512},
      );
      final added = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'same_db',
        fileSizes: {'attachments/a.jpg': 512, 'attachments/b.jpg': 128},
      );
      final resized = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'same_db',
        fileSizes: {'attachments/a.jpg': 1024},
      );
      final removed = CloudBackupService.buildLocalFingerprint(
        databaseSha256: 'same_db',
        fileSizes: const {},
      );

      expect(added, isNot(base));
      expect(resized, isNot(base));
      expect(removed, isNot(base));
    });
  });
}
