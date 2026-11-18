import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:trios/mod_manager/mod_install_source.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/models/download_progress.dart';
import 'package:trios/models/mod_info.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/trios/download_manager/download_manager.dart';

typedef FailedModInstall = ({ModInfo modInfo, Object err, StackTrace? st});

/// Status of the overall batch operation.
enum BatchStatus { pending, scanning, confirming, installing, complete }

/// Status of a single entry within the batch.
enum BatchEntryStatus {
  queued,
  scanning,
  scanned,
  extracting,
  done,
  failed,
  skipped;

  bool get isTerminal => this == done || this == failed || this == skipped;
}

/// Result of pre-scanning a single archive.
class ScannedArchive {
  /// First mod found in the archive — used for display.
  final ModInfo modInfo;
  final int fileCount;
  final int? estimatedSizeBytes;

  /// Already-installed version of this mod, if any.
  final ModVariant? existingVariant;
  final bool hasMultipleMods;

  /// All parsed mods found in the archive (always populated; length 1 for a
  /// single-mod archive).
  final List<ExtractedModInfo> allModInfos;

  /// The file listing from the archive (needed later for extraction).
  final List<String>? archiveFileList;

  const ScannedArchive({
    required this.modInfo,
    required this.fileCount,
    this.estimatedSizeBytes,
    this.existingVariant,
    this.hasMultipleMods = false,
    this.allModInfos = const [],
    this.archiveFileList,
  });
}

/// A single entry in a batch installation (one archive or folder).
class BatchEntry {
  final String id;
  final FileSystemEntity source;
  BatchEntryStatus status;
  ScannedArchive? scanResult;
  (int, int)? extractionProgress;
  String? extractionPhase;
  Object? error;
  String? errorDetail;

  /// Tool output behind [errorDetail], such as what 7-Zip printed. Shown
  /// apart from it, for bug reports.
  String? errorOutput;

  /// The install source (archive or directory). Created during scan.
  ModInstallSource? installSource;

  /// Mods within this archive the user chose to install. Set after the
  /// confirmation dialog, or defaulted to all scanned mods when no dialog
  /// is shown (single clean archive).
  List<ExtractedModInfo>? selectedMods;

  /// The mod currently being extracted (for multi-mod archives).
  ModInfo? currentMod;

  /// Mods successfully installed from this archive.
  final List<ModInfo> installedMods = [];

  /// Folders that mods from this entry were installed into.
  final List<Directory> installedFolders = [];

  /// Per-mod installation failures (for the error dialog).
  final List<FailedModInstall> failedMods = [];

  /// Completes when this entry reaches a terminal status (done, failed, or
  /// skipped) and its [download] (if any) has been settled.
  final Completer<void> settledCompleter = Completer();

  Future<void> get settled => settledCompleter.future;

  /// Whether activity history has already been recorded for this entry.
  bool historyRecorded = false;

  /// Whether this entry has been checked for an update that installed a mod
  /// with a different ID. Kept apart from [historyRecorded] because two
  /// finalize calls can both see the entry before either records history.
  bool idChangeChecked = false;

  /// Optional download associated with this entry (for notification driving).
  Download? download;

  BatchEntry({
    required this.id,
    required this.source,
    this.status = BatchEntryStatus.queued,
    this.scanResult,
    this.extractionProgress,
    this.error,
    this.errorDetail,
    this.installSource,
    this.selectedMods,
    this.download,
  });

  /// Whether this source is a directory (not an archive).
  bool get isDirectory => source is Directory;

  /// Display name: current mod being extracted, mod name from scan result, or
  /// source filename as fallback.
  String get displayName =>
      displayModInfo?.nameOrId ?? source.uri.pathSegments.last;

  /// The mod being extracted, or the first mod in the archive once it has
  /// been scanned.
  ModInfo? get displayModInfo => currentMod ?? scanResult?.modInfo;

  /// Whether this mod is already installed.
  bool get hasConflict => scanResult?.existingVariant != null;

  /// What this entry's progress bar should say right now, or null when there's
  /// nothing to show yet.
  ///
  /// Only the extracting step has files to count. The steps after it (moving
  /// the finished folder into place) have nothing to count, so they say what
  /// they're doing instead of sitting on a full-looking file count.
  ///
  /// Both the Activity Panel's own tile and the download tile behind a
  /// downloaded mod read this, so the two always say the same thing.
  static final _count = NumberFormat.decimalPattern();

  TriOSDownloadProgress? get progressDisplay {
    final phase = extractionPhase;
    final counted = extractionProgress;
    // "Extracting" is the phase name 7-Zip reports while unpacking files.
    final isCountingFiles = phase == null || phase == 'Extracting';

    if (counted == null) {
      return phase == null
          ? null
          : TriOSDownloadProgress(
              0,
              0,
              isIndeterminate: true,
              customStatus: '$phase...',
            );
    }

    return TriOSDownloadProgress(
      counted.$1,
      counted.$2,
      isIndeterminate: !isCountingFiles,
      customStatus: isCountingFiles
          ? 'Extracting ${_count.format(counted.$1)} of ${_count.format(counted.$2)} files'
          : '$phase...',
    );
  }
}

/// A batch of mod archives being installed together.
class BatchInstallation {
  final String id;
  final List<BatchEntry> entries;
  BatchStatus status;

  BatchInstallation({
    required this.id,
    required this.entries,
    this.status = BatchStatus.pending,
  });

  /// Number of entries that have finished (done, failed, or skipped).
  int get completedCount => entries.where((e) => e.status.isTerminal).length;

  /// Number of entries that can be installed (not broken from scan).
  int get installableCount => entries
      .where((e) => e.status != BatchEntryStatus.failed && e.scanResult != null)
      .length;

  /// Total entries.
  int get totalCount => entries.length;

  /// Whether every entry is done (installed, failed, or skipped).
  bool get isFinished => entries.every((e) => e.status.isTerminal);

  /// Entries that are ready to install (scanned, no problems or user chose to install).
  List<BatchEntry> get entriesToInstall =>
      entries.where((e) => e.status == BatchEntryStatus.scanned).toList();

  /// Entries that failed to scan (corrupt archive, no mod_info.json, etc.).
  List<BatchEntry> get invalidEntries => entries
      .where((e) => e.status == BatchEntryStatus.failed && e.scanResult == null)
      .toList();

  /// Entries where the mod is already installed.
  List<BatchEntry> get conflictEntries =>
      entries.where((e) => e.hasConflict).toList();
}
