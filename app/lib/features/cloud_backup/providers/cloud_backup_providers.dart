import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/app_database.dart';
import '../../../domain/services/avatar_file_service.dart';
import '../../../domain/services/cloud_backup_service.dart';
import '../../../domain/services/cloud_manifest.dart';
import '../../../shared/providers/database_provider.dart';
import '../../attachments/providers/attachment_providers.dart';
import '../../backup/providers/backup_providers.dart';
import 'webdav_config_providers.dart';

final cloudBackupServiceProvider = Provider<CloudBackupService>((ref) {
  return CloudBackupService(
    database: ref.watch(databaseProvider),
    fileStore: ref.watch(backupFileStoreProvider),
    attachmentFileService: ref.watch(attachmentFileServiceProvider),
    avatarFileService: AvatarFileService.instance,
  );
});

enum CloudBackupStatus {
  idle,
  checkingRemote,
  uploading,
  downloading,
  restoring,
  completed,
  error,
  deviceLocked,
  schemaMismatch,
}

class CloudBackupState {
  final CloudBackupStatus status;
  final CloudBackupProgress? progress;
  final String? errorMessage;
  final CloudManifest? remoteManifest;
  final DeviceLock? deviceLock;
  final DateTime? lastSyncTime;
  final int filesToDownload;
  final int filesToUpload;
  final bool dbRemoteNewer;
  final bool dbLocalNewer;

  const CloudBackupState({
    this.status = CloudBackupStatus.idle,
    this.progress,
    this.errorMessage,
    this.remoteManifest,
    this.deviceLock,
    this.lastSyncTime,
    this.filesToDownload = 0,
    this.filesToUpload = 0,
    this.dbRemoteNewer = false,
    this.dbLocalNewer = false,
  });

  bool get isBusy =>
      status == CloudBackupStatus.checkingRemote ||
      status == CloudBackupStatus.uploading ||
      status == CloudBackupStatus.downloading ||
      status == CloudBackupStatus.restoring;

  CloudBackupState copyWith({
    CloudBackupStatus? status,
    CloudBackupProgress? progress,
    bool clearProgress = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    CloudManifest? remoteManifest,
    DeviceLock? deviceLock,
    DateTime? lastSyncTime,
    int? filesToDownload,
    int? filesToUpload,
    bool? dbRemoteNewer,
    bool? dbLocalNewer,
  }) => CloudBackupState(
    status: status ?? this.status,
    progress: clearProgress ? null : (progress ?? this.progress),
    errorMessage: clearErrorMessage
        ? null
        : (errorMessage ?? this.errorMessage),
    remoteManifest: remoteManifest ?? this.remoteManifest,
    deviceLock: deviceLock ?? this.deviceLock,
    lastSyncTime: lastSyncTime ?? this.lastSyncTime,
    filesToDownload: filesToDownload ?? this.filesToDownload,
    filesToUpload: filesToUpload ?? this.filesToUpload,
    dbRemoteNewer: dbRemoteNewer ?? this.dbRemoteNewer,
    dbLocalNewer: dbLocalNewer ?? this.dbLocalNewer,
  );
}

class CloudBackupNotifier extends StateNotifier<CloudBackupState> {
  final CloudBackupService _service;
  final Ref _ref;

  CloudBackupNotifier(this._service, this._ref)
    : super(const CloudBackupState());

  /// 检查远端状态。
  Future<void> checkRemote() async {
    state = const CloudBackupState(status: CloudBackupStatus.checkingRemote);
    try {
      final client = _ref.read(webDavClientProvider);
      if (client == null) {
        state = const CloudBackupState(
          status: CloudBackupStatus.error,
          errorMessage: 'WebDAV 未配置',
        );
        return;
      }

      final manifest = await _service.checkRemote(client);
      final lock = await _service.getDeviceLock(client);

      // 远端无数据时，清掉本地残留的同步时间和指纹
      if (manifest == null) {
        await _ref.read(webDavConfigProvider.notifier).clearLastSyncTime();
        await _ref
            .read(webDavConfigProvider.notifier)
            .clearLastSyncedFingerprint();
      }

      // 计算本地与云端的文件差异
      int filesToDownload = 0;
      int filesToUpload = 0;
      bool dbRemoteNewer = false;
      bool dbLocalNewer = false;
      if (manifest != null) {
        final config = _ref.read(webDavConfigProvider);
        final diff = await _service.computeSyncDiff(
          manifest,
          localLastSyncTime: config.lastSyncTime,
        );
        filesToDownload = diff.toDownload;
        filesToUpload = diff.toUpload;
        dbRemoteNewer = diff.dbRemoteNewer;
        dbLocalNewer = diff.dbLocalNewer;

        // 本地与云端完全一致时，顺手补齐同步基准指纹
        if (filesToDownload == 0 &&
            filesToUpload == 0 &&
            !dbRemoteNewer &&
            !dbLocalNewer &&
            config.lastSyncedFingerprint != diff.localFingerprint) {
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncedFingerprint(diff.localFingerprint);
        }
      }

      state = CloudBackupState(
        status: CloudBackupStatus.idle,
        remoteManifest: manifest,
        deviceLock: lock,
        lastSyncTime: manifest != null
            ? _ref.read(webDavConfigProvider).lastSyncTime
            : null,
        filesToDownload: filesToDownload,
        filesToUpload: filesToUpload,
        dbRemoteNewer: dbRemoteNewer,
        dbLocalNewer: dbLocalNewer,
      );
    } catch (e) {
      state = CloudBackupState(
        status: CloudBackupStatus.error,
        errorMessage: '检查远端失败: $e',
      );
    }
  }

  /// 备份到云端。
  Future<void> backupToCloud() async {
    final config = _ref.read(webDavConfigProvider);
    final client = _ref.read(webDavClientProvider);
    if (client == null || config.deviceId == null) {
      state = const CloudBackupState(
        status: CloudBackupStatus.error,
        errorMessage: 'WebDAV 未配置',
      );
      return;
    }

    state = const CloudBackupState(status: CloudBackupStatus.uploading);
    try {
      final result = await _service.backupToCloud(
        client,
        config.deviceId!,
        config.deviceName ?? '未知设备',
        onProgress: (p) => state = state.copyWith(progress: p),
      );

      switch (result) {
        case CloudBackupSuccess(:final manifest, :final localFingerprint):
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncTime(DateTime.now());
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSeenVersion(manifest.version);
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncedFingerprint(localFingerprint);
          state = CloudBackupState(
            status: CloudBackupStatus.completed,
            remoteManifest: manifest,
            deviceLock: DeviceLock(
              deviceId: manifest.deviceId,
              deviceName: manifest.deviceName,
              lockedAt: manifest.lastModifiedTime,
            ),
          );
        case CloudBackupDeviceLocked(:final existingLock):
          state = CloudBackupState(
            status: CloudBackupStatus.deviceLocked,
            deviceLock: existingLock,
          );
        case CloudBackupSchemaMismatch(:final requiredVersion):
          state = CloudBackupState(
            status: CloudBackupStatus.schemaMismatch,
            errorMessage: '需要数据库版本 $requiredVersion，请更新 App',
          );
        case CloudBackupError(:final message):
          state = CloudBackupState(
            status: CloudBackupStatus.error,
            errorMessage: message,
          );
        case CloudBackupChecksumError(:final message):
          state = CloudBackupState(
            status: CloudBackupStatus.error,
            errorMessage: message,
          );
      }
    } catch (e) {
      state = CloudBackupState(
        status: CloudBackupStatus.error,
        errorMessage: '备份失败: $e',
      );
    }
  }

  /// 转移设备绑定。
  Future<void> transferDeviceLock() async {
    final config = _ref.read(webDavConfigProvider);
    final client = _ref.read(webDavClientProvider);
    if (client == null || config.deviceId == null) return;

    try {
      await _service.transferDeviceLock(
        client,
        config.deviceId!,
        config.deviceName ?? '未知设备',
      );
      // 转移后重新检查远端状态
      await checkRemote();
    } catch (e) {
      state = CloudBackupState(
        status: CloudBackupStatus.error,
        errorMessage: '转移绑定失败: $e',
      );
    }
  }

  /// 从云端恢复。
  Future<void> restoreFromCloud() async {
    final client = _ref.read(webDavClientProvider);
    if (client == null) {
      state = const CloudBackupState(
        status: CloudBackupStatus.error,
        errorMessage: 'WebDAV 未配置',
      );
      return;
    }

    state = state.copyWith(status: CloudBackupStatus.downloading);
    try {
      final result = await _service.restoreFromCloud(
        client,
        onProgress: (p) => state = state.copyWith(progress: p),
        beforeReplace: () async {
          // 自动创建本地备份
          await _ref.read(backupNotifierProvider.notifier).createBackup();
        },
      );

      switch (result) {
        case CloudBackupSuccess(:final manifest, :final localFingerprint):
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSeenVersion(manifest.version);
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncTime(DateTime.now());
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncedFingerprint(localFingerprint);
          state = CloudBackupState(
            status: CloudBackupStatus.completed,
            remoteManifest: manifest,
            deviceLock: DeviceLock(
              deviceId: manifest.deviceId,
              deviceName: manifest.deviceName,
              lockedAt: manifest.lastModifiedTime,
            ),
          );
        case CloudBackupSchemaMismatch(:final requiredVersion):
          state = state.copyWith(
            status: CloudBackupStatus.schemaMismatch,
            errorMessage: '需要数据库版本 $requiredVersion，请更新 App',
          );
        case CloudBackupChecksumError(:final message):
          state = state.copyWith(
            status: CloudBackupStatus.error,
            errorMessage: message,
          );
        case CloudBackupError(:final message):
          state = state.copyWith(
            status: CloudBackupStatus.error,
            errorMessage: message,
          );
        case CloudBackupDeviceLocked():
          // 恢复不需要设备绑定
          break;
      }
    } catch (e) {
      state = state.copyWith(
        status: CloudBackupStatus.error,
        errorMessage: '恢复失败: $e',
      );
    }
  }

  /// 首页一键同步到云盘。
  ///
  /// 仅在远端无冲突（非其他设备锁定、云端无更新内容）时直接上传，
  /// 遇到冲突则安全返回冲突类型供界面引导处理。
  Future<QuickCloudSyncOutcome> quickSyncToCloud() async {
    if (state.isBusy) {
      return const QuickCloudSyncInProgress();
    }

    await _ref.read(webDavConfigProvider.notifier).loaded;
    final config = _ref.read(webDavConfigProvider);
    final client = _ref.read(webDavClientProvider);
    if (client == null || config.deviceId == null) {
      return const QuickCloudSyncNotConfigured();
    }

    state = const CloudBackupState(status: CloudBackupStatus.checkingRemote);
    try {
      final manifest = await _service.checkRemote(client);
      final lock = await _service.getDeviceLock(client);

      if (lock != null && lock.deviceId != config.deviceId) {
        state = CloudBackupState(
          status: CloudBackupStatus.deviceLocked,
          remoteManifest: manifest,
          deviceLock: lock,
        );
        return QuickCloudSyncDeviceLocked(lock);
      }

      if (manifest != null) {
        final diff = await _service.computeSyncDiff(
          manifest,
          localLastSyncTime: config.lastSyncTime,
        );

        final remoteUpdatedSinceLastSync =
            config.lastSyncTime == null ||
            manifest.lastModifiedTime.isAfter(config.lastSyncTime!) ||
            manifest.deviceId != config.deviceId;

        if (diff.dbRemoteNewer ||
            (remoteUpdatedSinceLastSync && diff.toDownload > 0)) {
          state = CloudBackupState(
            status: CloudBackupStatus.idle,
            remoteManifest: manifest,
            deviceLock: lock,
            lastSyncTime: config.lastSyncTime,
            filesToDownload: diff.toDownload,
            filesToUpload: diff.toUpload,
            dbRemoteNewer: diff.dbRemoteNewer,
            dbLocalNewer: diff.dbLocalNewer,
          );
          return QuickCloudSyncRemoteNewer(
            filesToDownload: diff.toDownload,
            dbRemoteNewer: diff.dbRemoteNewer,
          );
        }

        if (!diff.dbLocalNewer && diff.toUpload == 0 && diff.toDownload == 0) {
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncedFingerprint(diff.localFingerprint);
          if (config.lastSyncTime == null) {
            await _ref
                .read(webDavConfigProvider.notifier)
                .saveLastSyncTime(DateTime.now());
          }
          state = CloudBackupState(
            status: CloudBackupStatus.completed,
            remoteManifest: manifest,
            deviceLock: lock,
            lastSyncTime: _ref.read(webDavConfigProvider).lastSyncTime,
          );
          return const QuickCloudSyncUpToDate();
        }
      }

      state = const CloudBackupState(status: CloudBackupStatus.uploading);
      final result = await _service.backupToCloud(
        client,
        config.deviceId!,
        config.deviceName ?? '未知设备',
        onProgress: (p) => state = state.copyWith(progress: p),
      );

      switch (result) {
        case CloudBackupSuccess(:final manifest, :final localFingerprint):
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncTime(DateTime.now());
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSeenVersion(manifest.version);
          await _ref
              .read(webDavConfigProvider.notifier)
              .saveLastSyncedFingerprint(localFingerprint);
          state = CloudBackupState(
            status: CloudBackupStatus.completed,
            remoteManifest: manifest,
            deviceLock: DeviceLock(
              deviceId: manifest.deviceId,
              deviceName: manifest.deviceName,
              lockedAt: manifest.lastModifiedTime,
            ),
            lastSyncTime: _ref.read(webDavConfigProvider).lastSyncTime,
          );
          return const QuickCloudSyncSynced();
        case CloudBackupDeviceLocked(:final existingLock):
          state = CloudBackupState(
            status: CloudBackupStatus.deviceLocked,
            deviceLock: existingLock,
          );
          return QuickCloudSyncDeviceLocked(existingLock);
        case CloudBackupSchemaMismatch(:final requiredVersion):
          final message = '需要数据库版本 $requiredVersion，请更新 App';
          state = CloudBackupState(
            status: CloudBackupStatus.schemaMismatch,
            errorMessage: message,
          );
          return QuickCloudSyncError(message);
        case CloudBackupError(:final message):
          state = CloudBackupState(
            status: CloudBackupStatus.error,
            errorMessage: message,
          );
          return QuickCloudSyncError(message);
        case CloudBackupChecksumError(:final message):
          state = CloudBackupState(
            status: CloudBackupStatus.error,
            errorMessage: message,
          );
          return QuickCloudSyncError(message);
      }
    } catch (e) {
      final message = '同步失败: $e';
      state = CloudBackupState(
        status: CloudBackupStatus.error,
        errorMessage: message,
      );
      return QuickCloudSyncError(message);
    }
  }

  /// 重置状态。
  void reset() {
    state = const CloudBackupState();
  }
}

/// 首页一键云同步结果。
sealed class QuickCloudSyncOutcome {
  const QuickCloudSyncOutcome();
}

class QuickCloudSyncSynced extends QuickCloudSyncOutcome {
  const QuickCloudSyncSynced();
}

class QuickCloudSyncUpToDate extends QuickCloudSyncOutcome {
  const QuickCloudSyncUpToDate();
}

class QuickCloudSyncInProgress extends QuickCloudSyncOutcome {
  const QuickCloudSyncInProgress();
}

class QuickCloudSyncNotConfigured extends QuickCloudSyncOutcome {
  const QuickCloudSyncNotConfigured();
}

class QuickCloudSyncDeviceLocked extends QuickCloudSyncOutcome {
  final DeviceLock existingLock;
  const QuickCloudSyncDeviceLocked(this.existingLock);
}

class QuickCloudSyncRemoteNewer extends QuickCloudSyncOutcome {
  final int filesToDownload;
  final bool dbRemoteNewer;
  const QuickCloudSyncRemoteNewer({
    required this.filesToDownload,
    required this.dbRemoteNewer,
  });
}

class QuickCloudSyncError extends QuickCloudSyncOutcome {
  final String message;
  const QuickCloudSyncError(this.message);
}

final cloudBackupNotifierProvider =
    StateNotifierProvider<CloudBackupNotifier, CloudBackupState>((ref) {
      return CloudBackupNotifier(ref.watch(cloudBackupServiceProvider), ref);
    });

/// 本地待同步变更追踪器：监听数据库写入与 WebDAV 配置，实时判断本地数据相对上次同步是否有变化。
class CloudSyncPendingNotifier extends StateNotifier<bool> {
  final AppDatabase _db;
  final CloudBackupService _service;
  final Ref _ref;

  StreamSubscription<Set<TableUpdate>>? _dbSub;
  Timer? _debounceTimer;
  int _checkSeq = 0;
  bool _disposed = false;

  CloudSyncPendingNotifier(this._db, this._service, this._ref) : super(false) {
    _dbSub = _db.tableUpdates().listen((_) {
      scheduleCheck();
    });
    _init();
  }

  Future<void> _init() async {
    await _ref.read(webDavConfigProvider.notifier).loaded;
    if (_disposed) return;
    await checkNow();
  }

  void scheduleCheck({bool immediate = false}) {
    if (_disposed) return;
    _debounceTimer?.cancel();
    if (immediate) {
      checkNow();
      return;
    }
    _debounceTimer = Timer(const Duration(milliseconds: 400), () {
      if (!_disposed) {
        checkNow();
      }
    });
  }

  Future<void> checkNow() async {
    if (_disposed) return;

    final config = _ref.read(webDavConfigProvider);
    if (!config.isConfigured) {
      state = false;
      return;
    }

    // 同步/恢复执行期间跳过检测，避免数据库切换期读取文件冲突
    final backupState = _ref.read(cloudBackupNotifierProvider);
    if (backupState.isBusy) return;

    final lastFingerprint = config.lastSyncedFingerprint;
    if (lastFingerprint == null) {
      state = true;
      return;
    }

    final seq = ++_checkSeq;
    try {
      final currentFingerprint = await _service.computeLocalFingerprint();
      if (_disposed || seq != _checkSeq) return;
      state = currentFingerprint != lastFingerprint;
    } catch (_) {
      // 文件读写瞬时异常时保持现有状态，不打断界面
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _dbSub?.cancel();
    super.dispose();
  }
}

/// 本地是否有尚未同步到云盘的数据变更。
final cloudSyncPendingChangesProvider =
    StateNotifierProvider<CloudSyncPendingNotifier, bool>((ref) {
      final db = ref.watch(databaseProvider);
      final service = ref.watch(cloudBackupServiceProvider);
      final notifier = CloudSyncPendingNotifier(db, service, ref);

      ref.listen<WebDavConfig>(webDavConfigProvider, (_, _) {
        notifier.scheduleCheck(immediate: true);
      });
      ref.listen<CloudBackupState>(cloudBackupNotifierProvider, (prev, next) {
        if (prev?.isBusy == true && !next.isBusy) {
          notifier.scheduleCheck(immediate: true);
        }
      });

      return notifier;
    });
