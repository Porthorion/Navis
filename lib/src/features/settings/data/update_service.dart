import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:navis/src/features/integrations/domain/update_source.dart';
import 'package:navis/src/features/settings/data/update_transport.dart';
import 'package:navis/src/features/integrations/data/integration_guard_interceptor.dart';
import 'package:navis/src/features/settings/data/archive_utils.dart';
import 'package:navis/src/features/settings/data/macos_update.dart';
import 'package:navis/src/features/settings/data/update_install_mode.dart';
import 'package:navis/src/features/settings/data/update_scripts.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/utils/external_url.dart';
import 'package:navis/src/utils/network_usage_meter.dart';

/// A downloaded artifact differs from the signed manifest's size or digest.
class UpdateIntegrityException implements Exception {
  const new();

  @override
  String toString() => 'Update download failed integrity verification';
}

/// The user dismissed the system authorization prompt.
class UpdateCancelledException implements Exception {
  const new();
}

/// System elevation is missing or has no authorization agent.
class UpdateElevationUnavailableException implements Exception {
  const new();
}

typedef ProcessRunner = Future<ProcessResult> Function(
  String exe,
  List<String> args,
);

const _updateElevator = String.fromEnvironment(
  'NAVIS_TEST_UPDATE_ELEVATOR',
  defaultValue: 'pkexec',
);

/// Whether the updater script can replace Navis's own `navis`, `lib` and `data`
/// beside [exePath]. It renames files into the folders, so they must be writable.
bool canReplaceLinuxBundle(String exePath) {
  final dir = p.dirname(exePath);
  return p.basename(exePath) == 'navis' &&
      ArchiveUtils.isDirectoryWritable(dir) &&
      [p.join(dir, 'lib'), p.join(dir, 'data')].every(
        (path) =>
            FileSystemEntity.isDirectorySync(path) &&
            !FileSystemEntity.isLinkSync(path) &&
            ArchiveUtils.isDirectoryWritable(path),
      );
}

/// Handles downloading a verified release artifact and applying it.
class UpdateService {
  new({
    Dio? dio,
    this._networkUsageReporter,
    this.source = UpdateSource.porthorion,
    ProcessRunner? processRunner,
    this._relaunchAndExit,
    this._executableSearchPath,
    this._beforeExit,
  }) : _dio = dio ?? Dio(),
       _processRunner = processRunner ?? Process.run;

  final ProcessRunner _processRunner;
  final void Function()? _relaunchAndExit;
  final String? _executableSearchPath;

  /// The app's exit step (`beforeExitProvider`); bounded and never throws.
  final Future<void> Function()? _beforeExit;

  final Dio _dio;
  final UpdateSource source;
  final NetworkUsageReporter? _networkUsageReporter;
  ({String sha256, String path})? _verifiedDownload;

  static const _channel = MethodChannel('com.navis.app/updater');

  // ---------------------------------------------------------------------------
  // Download
  // ---------------------------------------------------------------------------

  /// Downloads the artifact from [UpdateInfo.downloadUrl] to a private work
  /// directory and reports progress via [onProgress] (0.0 – 1.0).
  ///
  /// Returns the absolute path to the downloaded file.
  Future<String> downloadArtifact(
    UpdateInfo info, {
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final url = info.downloadUrl;
    if (url == null || url.isEmpty) {
      throw StateError('No download URL available for ${info.tagName}');
    }

    if (!isUpdateAssetUrl(
      url,
      source.effectiveFor(AppConstants.updateChannel),
    )) {
      throw StateError('Update download URL is outside the update host');
    }
    if (info.sha256 == null || info.size == null) {
      throw StateError('Update download has no manifest integrity metadata');
    }

    final sha256 = info.sha256!.toLowerCase();
    final previous = _verifiedDownload;
    if (previous != null) {
      final file = File(previous.path);
      if (previous.sha256 == sha256) {
        if (file.existsSync()) {
          try {
            await verifyArtifact(previous.path, info);
            onProgress?.call(1);
            return previous.path;
          } on UpdateIntegrityException catch (_) {
            // Verification deletes damaged files; retry with a fresh download.
          } on FileSystemException catch (_) {
            // The file may disappear or become unreadable during verification.
          }
        }
      } else {
        try {
          if (Platform.isAndroid) {
            await file.delete();
          } else {
            await file.parent.delete(recursive: true);
          }
        } on FileSystemException catch (_) {
          // Superseded artifacts must not prevent downloading a newer update.
        }
      }
      _verifiedDownload = null;
    }

    final cacheDir = await getTemporaryDirectory();
    // Android's FileProvider exposes this app-private cache subdirectory.
    // Desktop temp bases can be shared, so create a fresh private directory.
    final updatesDir = Platform.isAndroid
        ? await Directory(p.join(cacheDir.path, 'navis_updates'))
              .create(recursive: true)
        : await Directory(p.join(cacheDir.path)).createTemp('navis_update_');
    if (!Platform.isAndroid && !Platform.isWindows) {
      // createTemp's POSIX mode depends on the SDK/umask. Make the directory
      // private before writing any artifact or script, and fail closed.
      final result = await Process.run('chmod', ['700', updatesDir.path]);
      if (result.exitCode != 0) {
        throw ProcessException(
          'chmod',
          ['700', updatesDir.path],
          'Could not secure update work directory',
          result.exitCode,
        );
      }
      // Reject anything inserted before the directory became private when
      // the process umask allowed other users to write to the empty directory.
      if (updatesDir.listSync(followLinks: false).isNotEmpty) {
        throw StateError('Update work directory was not empty');
      }
    }

    final fileName = p.basename(info.assetFileName ?? 'navis-${info.tagName}');
    if (fileName.isEmpty || fileName == '.' || fileName == '..') {
      throw StateError('Invalid update artifact filename');
    }
    final filePath = p.join(updatesDir.path, fileName);

    AppLogger.info('Downloading update artifact from $url → $filePath');

    var downloadedBytes = 0;
    await followUpdateRedirects<dynamic>(
      url,
      source: source.effectiveFor(AppConstants.updateChannel),
      request: (url) => _dio.download(
        url,
        filePath,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          downloadedBytes = received;
          if (total > 0) onProgress?.call(received / total);
        },
        // The user chose to install this update.
        options: userInitiatedOptions(
          Options(
            followRedirects: false,
            validateStatus: updateResponseStatus,
            receiveTimeout: const Duration(minutes: 10),
            sendTimeout: const Duration(seconds: 15),
          ),
        ),
      ),
    );

    _networkUsageReporter?.call(
      category: NetworkUsageCategory.updates,
      bytes: downloadedBytes,
    );

    await verifyArtifact(filePath, info);
    _verifiedDownload = (sha256: sha256, path: filePath);
    AppLogger.info('Verified artifact downloaded to $filePath');
    return filePath;
  }

  /// Verifies the file against the signed manifest before any install or apply.
  ///
  /// Deletes mismatched downloads so retries cannot reuse a damaged artifact.
  Future<void> verifyArtifact(String filePath, UpdateInfo info) async {
    final file = File(filePath);
    final sizeMatches = info.size != null && await file.length() == info.size;
    final hashMatches =
        sizeMatches &&
        info.sha256 != null &&
        (await crypto.sha256.bind(file.openRead()).first)
                .toString()
                .toLowerCase() ==
            info.sha256!.toLowerCase();
    if (!hashMatches) {
      await file.delete();
      throw const UpdateIntegrityException();
    }
  }

  // ---------------------------------------------------------------------------
  // Android install
  // ---------------------------------------------------------------------------

  /// Requests the Android system to install the APK at [filePath] via the
  /// platform MethodChannel.
  Future<void> installApk(String filePath) async {
    if (!AppConstants.selfUpdateEnabled) {
      throw StateError('APK self-update is disabled in this build');
    }
    AppLogger.info('Requesting APK install for $filePath');
    await _channel.invokeMethod<bool>('installApk', {'filePath': filePath});
  }

  /// Opens the Google Play listing for Navis, falling back to [fallbackUrl]
  /// when the Play app cannot handle the market URI.
  Future<bool> openPlayStoreListing({String? fallbackUrl}) async {
    final marketUri = Uri.parse(
      'market://details?id=${AppConstants.playStorePackageName}',
    );
    if (await canLaunchUrl(marketUri)) {
      final launched = await launchUrl(
        marketUri,
        mode: LaunchMode.externalApplication,
      );
      if (launched) {
        return true;
      }
    }

    final webUri = Uri.parse(AppConstants.playStoreListingUrl);
    if (await canLaunchUrl(webUri)) {
      return await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }

    final fallback = fallbackUrl?.trim();
    if (fallback == null || fallback.isEmpty) return false;
    return await launchExternalHttpUrl(fallback);
  }

  // ---------------------------------------------------------------------------
  // Desktop apply
  // ---------------------------------------------------------------------------

  /// Returns whether this install can apply an update locally or via elevation.
  ///
  /// Should be called before initiating a download so we can fail fast and
  /// direct the user to download manually instead.
  bool canApplyUpdate(UpdateInstallMode mode) {
    // The Inno Setup installer runs with its own UAC elevation and replaces
    // itself in the install directory — we don't need write access to
    // C:\Program Files\... beforehand.
    if (mode == UpdateInstallMode.windowsInstaller) return true;
    if (mode == UpdateInstallMode.linuxPackageManaged) return false;
    if (isLinuxSystemPackageMode(mode)) {
      try {
        return Process.runSync(
              '/bin/sh',
              [
                '-c',
                r'command -v "$1" >/dev/null 2>&1',
                'navis-update',
                _updateElevator,
              ],
              environment: {
                'PATH':
                    _executableSearchPath ?? Platform.environment['PATH'] ?? '',
              },
            ).exitCode ==
            0;
      } on ProcessException catch (_) {
        return false;
      }
    }

    if (mode == UpdateInstallMode.linuxPortable) {
      return canReplaceLinuxBundle(Platform.resolvedExecutable);
    }

    try {
      final targetDir = _resolveTargetDir(mode);
      return ArchiveUtils.isDirectoryWritable(targetDir);
    } on Object catch (_) {
      return false;
    }
  }

  /// Extracts [downloadedPath] to a staging directory, writes the appropriate
  /// updater script, launches it detached, then exits the app.
  ///
  /// For [UpdateInstallMode.windowsInstaller] and
  /// Linux packages, no extraction is needed — the artifact is
  /// launched/applied directly.
  ///
  /// [downloadedPath] must come from [downloadArtifact], which verifies the
  /// artifact against the manifest before returning it.
  Future<void> applyDesktopUpdate(
    String downloadedPath,
    UpdateInstallMode mode, {
    String? expectedSha256,
  }) async {
    AppLogger.info('Applying desktop update: mode=$mode path=$downloadedPath');
    if (isLinuxSystemPackageMode(mode) &&
        (expectedSha256 == null || expectedSha256.isEmpty)) {
      throw const UpdateIntegrityException();
    }

    switch (mode) {
      case UpdateInstallMode.windowsInstaller:
        await _applyWindowsInstaller(downloadedPath);

      case UpdateInstallMode.windowsPortable:
        await _applyWindowsPortable(downloadedPath);

      case UpdateInstallMode.macosBundle:
        await _applyMacosBundle(downloadedPath);

      case UpdateInstallMode.linuxDeb:
      case UpdateInstallMode.linuxRpm:
        await _applyLinuxPackage(downloadedPath, expectedSha256!, mode);
      case UpdateInstallMode.linuxPackageManaged:
        throw UnsupportedError('Use the system package manager');

      case UpdateInstallMode.linuxPortable:
        await _applyLinuxPortable(downloadedPath);

      case UpdateInstallMode.androidApk:
        throw StateError('applyDesktopUpdate called in Android context');
    }
  }

  // ---- Windows installer ----------------------------------------------------

  Future<void> _applyWindowsInstaller(String exePath) async {
    await _launchAndExit(exePath, ['/SILENT', '/CLOSEAPPLICATIONS']);
  }

  // ---- Windows portable (zip) -----------------------------------------------

  Future<void> _applyWindowsPortable(String zipPath) async {
    final targetDir = _resolveTargetDir(UpdateInstallMode.windowsPortable);
    final workDir = p.dirname(zipPath);
    final stagingDir = p.join(workDir, 'staging');

    AppLogger.info('Extracting Windows zip to $stagingDir');
    await ArchiveUtils.extractZipWindows(zipPath, stagingDir);

    final script = await UpdateScripts.writeWindowsPortableScript(
      workDir: workDir,
      targetDir: targetDir,
      stagingDir: stagingDir,
      appExeName: 'navis.exe',
    );

    AppLogger.info('Launching Windows updater script: $script');
    await _launchAndExit('cmd', ['/c', script]);
  }

  // ---- macOS bundle (zip) ---------------------------------------------------

  Future<void> _applyMacosBundle(String zipPath) async {
    // Resolve the .app bundle path: walk up from the executable to the
    // first ancestor that ends with ".app".
    final exe = Platform.resolvedExecutable;
    final appBundlePath = MacosUpdate.bundlePathOf(exe);
    if (appBundlePath == null) {
      throw StateError('Could not locate .app bundle for executable: $exe');
    }

    final workDir = p.dirname(zipPath);
    final stagingDir = p.join(workDir, 'staging');
    final stagedApp = p.join(stagingDir, p.basename(appBundlePath));

    AppLogger.info('Extracting macOS zip to $stagingDir');
    await ArchiveUtils.extractZipMacos(zipPath, stagingDir);
    // Refuse before exiting: past this point the old app is gone.
    await verifyStagedMacosBundle(stagedApp);

    final support = await getApplicationSupportDirectory();
    final home = Platform.environment['HOME'] ?? '';
    final script = await UpdateScripts.writeMacosScript(
      workDir: workDir,
      targetPath: appBundlePath,
      stagingPath: stagedApp,
      pid: pid,
      handshakePath: p.join(support.path, MacosUpdate.handshakeFileName),
      logPath: home.isEmpty
          ? p.join(workDir, 'update.log')
          : p.join(home, 'Library', 'Logs', 'Navis', 'update.log'),
    );

    AppLogger.info('Launching macOS updater script: $script');
    await _launchAndExit('bash', [script]);
  }

  /// Throws [UpdateIntegrityException] unless [stagedApp] exists and passes
  /// `codesign --verify --deep --strict`.
  Future<void> verifyStagedMacosBundle(String stagedApp) async {
    if (!Directory(stagedApp).existsSync()) {
      AppLogger.error('Staged app missing: $stagedApp');
      throw const UpdateIntegrityException();
    }
    final result = await _processRunner('/usr/bin/codesign', [
      '--verify',
      '--deep',
      '--strict',
      stagedApp,
    ]);
    if (result.exitCode != 0) {
      AppLogger.error(
        'Staged app failed codesign (exit ${result.exitCode}): ${result.stderr}',
      );
      throw const UpdateIntegrityException();
    }
  }

  /// True when this macOS app runs from a translocated or disk-image copy, so
  /// the user must move it to the Applications folder before it can update.
  bool needsMoveToApplications(UpdateInstallMode mode) {
    if (mode != UpdateInstallMode.macosBundle) return false;
    final bundle = MacosUpdate.bundlePathOf(Platform.resolvedExecutable);
    return bundle != null && MacosUpdate.isTranslocatedOrOnVolume(bundle);
  }

  // ---- Linux system package ------------------------------------------------

  Future<void> _applyLinuxPackage(
    String path,
    String expectedSha256,
    UpdateInstallMode mode,
  ) async {
    final args = [
      '/bin/sh',
      '-c',
      linuxPackageInstallScript,
      'navis-update',
      path,
      expectedSha256.toLowerCase(),
      if (mode == UpdateInstallMode.linuxDeb) 'deb' else 'rpm',
    ];
    final ProcessResult result;
    try {
      result = await _processRunner(_updateElevator, args);
    } on ProcessException catch (_) {
      throw const UpdateElevationUnavailableException();
    }
    if (result.exitCode != 0) {
      AppLogger.warning(
        'Linux package installer exited with code ${result.exitCode}: '
        '${result.stderr}',
      );
    }
    switch (result.exitCode) {
      case 0:
        break;
      case 126:
        throw const UpdateCancelledException();
      // 11: the owning package manager's installer (apt-get/dnf) is missing.
      case 127 || 11:
        throw const UpdateElevationUnavailableException();
      case 10:
        throw const UpdateIntegrityException();
      default:
        throw ProcessException(
          _updateElevator,
          args,
          'Package installer exited with code ${result.exitCode}\n${result.stderr}',
          result.exitCode,
        );
    }
    await _launchAndExit(Platform.resolvedExecutable, []);
  }

  /// Hands over to [executable] and quits. The exit step runs first (playback
  /// saved, cast ended): what starts here may close this app, or read the
  /// saved queue itself.
  Future<void> _launchAndExit(String executable, List<String> arguments) async {
    await _beforeExit?.call();
    if (_relaunchAndExit != null) {
      _relaunchAndExit();
      return;
    }
    await Process.start(executable, arguments, mode: ProcessStartMode.detached);
    exit(0);
  }

  // ---- Linux portable (tar.gz) ---------------------------------------------

  Future<void> _applyLinuxPortable(String tarPath) async {
    final targetDir = _resolveTargetDir(UpdateInstallMode.linuxPortable);
    final workDir = p.dirname(tarPath);
    final stagingDir = p.join(workDir, 'staging');

    AppLogger.info('Extracting Linux tar.gz to $stagingDir');
    await ArchiveUtils.extractTarGz(tarPath, stagingDir);

    final executableName = p.basename(Platform.resolvedExecutable);

    final script = await UpdateScripts.writeUnixScript(
      workDir: workDir,
      targetPath: targetDir,
      stagingPath: stagingDir,
      isMacos: false,
      relaunchCommand: p.join(targetDir, executableName),
    );

    AppLogger.info('Launching Linux updater script: $script');
    await _launchAndExit('bash', [script]);
  }

  // ---------------------------------------------------------------------------
  // Startup cleanup
  // ---------------------------------------------------------------------------

  /// Deletes what an interrupted update left behind: the work folder in the app
  /// folder and this user's private update work directories. Safe to call on
  /// every desktop app launch.
  ///
  /// [skipBundleBackup] is set by a sync-diagnostics clone, which shares the
  /// real app's bundle and must never delete its backup.
  static Future<void> cleanupStaledUpdates({
    bool skipBundleBackup = false,
  }) async {
    if (!skipBundleBackup) await _cleanupNextToBundle();
    await _cleanupWorkDirs();
  }

  static Future<void> _cleanupNextToBundle() async {
    if (Platform.isMacOS) return _cleanupMacosBackup();
    if (!Platform.isLinux) return;
    // Only the updater's own folder, by its exact name. `<app folder>.backup`,
    // left by updaters up to 1.5.5, stays: that was the whole folder and can hold
    // the only copy of the listener's library or files.
    try {
      final work = Directory(
        p.join(File(Platform.resolvedExecutable).parent.path, '.navis-update'),
      );
      if (FileSystemEntity.isLinkSync(work.path) || !work.existsSync()) return;
      final owner = File(p.join(work.path, 'pid'));
      if (owner.existsSync() &&
          Directory('/proc/${owner.readAsStringSync().trim()}').existsSync() &&
          DateTime.now().difference(work.statSync().modified).inHours < 1) {
        return;
      }
      // The updater's marker: a swap was killed half-way. The next update undoes
      // it with the old files in there.
      final list = File(p.join(work.parent.path, 'data', '.navis-files'));
      if (list.existsSync() &&
          latin1
              .decode(list.readAsBytesSync())
              .contains('\u0000.navis-update/swap\u0000')) {
        return;
      }
      AppLogger.info('Removing leftover update folder: ${work.path}');
      await work.delete(recursive: true);
    } on Object catch (_) {}
  }

  /// Tells a waiting macOS updater script that the new app rendered a frame.
  /// Call after the first frame; a no-op elsewhere and outside an update.
  static Future<void> confirmMacosLaunch() async {
    if (!Platform.isMacOS) return;
    try {
      MacosUpdate.confirmLaunch((await getApplicationSupportDirectory()).path);
    } on Object catch (_) {}
  }

  /// macOS keeps the old app as `<App>.app.backup` next to the bundle, not in
  /// `Contents/MacOS`. A running updater script's fresh handshake keeps it.
  static Future<void> _cleanupMacosBackup() async {
    try {
      final bundle = MacosUpdate.bundlePathOf(Platform.resolvedExecutable);
      if (bundle == null) return;
      await MacosUpdate.startupHandshake(
        supportDir: (await getApplicationSupportDirectory()).path,
        bundlePath: bundle,
      );
    } on Object catch (_) {}
  }

  static Future<void> _cleanupWorkDirs() async {
    try {
      final tmpDir = await getTemporaryDirectory();
      // FileStat does not expose ownership. On POSIX, compare numeric UIDs
      // before deleting anything in a potentially shared temp base.
      String? uid;
      if (!Platform.isWindows) {
        final result = await Process.run('id', ['-u']);
        if (result.exitCode != 0) return;
        uid = (result.stdout as String).trim();
        if (int.tryParse(uid) == null) return;
      }
      await for (final entity in tmpDir.list(followLinks: false)) {
        if (entity is! Directory ||
            !p.basename(entity.path).startsWith('navis_update_')) {
          continue;
        }
        try {
          if (uid != null) {
            // BSD stat by path: a GNU coreutils stat may come first on PATH.
            final owner = await Process.run(
              Platform.isMacOS ? '/usr/bin/stat' : 'stat',
              Platform.isMacOS
                  ? ['-f', '%u', entity.path]
                  : ['-c', '%u', '--', entity.path],
            );
            if (owner.exitCode != 0 || (owner.stdout as String).trim() != uid) {
              continue;
            }
          }
          if (FileSystemEntity.isLinkSync(entity.path)) continue;
          AppLogger.info('Removing leftover update dir: ${entity.path}');
          await entity.delete(recursive: true);
        } on Object catch (_) {
          // A directory may disappear or belong to another user; continue.
        }
      }
    } on Object catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  /// Returns the directory that contains the running executable (i.e. the
  /// bundle root for portable installs) on desktop platforms.
  String _resolveTargetDir(UpdateInstallMode mode) {
    switch (mode) {
      case UpdateInstallMode.windowsPortable:
      case UpdateInstallMode.linuxPortable:
        return File(Platform.resolvedExecutable).parent.path;

      case UpdateInstallMode.macosBundle:
        // canApplyUpdate needs to confirm we can write to the *directory that
        // contains* the .app bundle (we rename it in place), e.g.
        // /Applications, not /Applications/Navis.app.
        final exe = Platform.resolvedExecutable;
        return p.dirname(MacosUpdate.bundlePathOf(exe) ?? exe);

      case UpdateInstallMode.linuxDeb:
      case UpdateInstallMode.linuxRpm:
      case UpdateInstallMode.linuxPackageManaged:
        return p.dirname(Platform.resolvedExecutable);

      case UpdateInstallMode.androidApk:
      case UpdateInstallMode.windowsInstaller:
        return p.dirname(Platform.resolvedExecutable);
    }
  }
}
