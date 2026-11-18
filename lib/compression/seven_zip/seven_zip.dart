import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:trios/compression/archive.dart'; // your interface
import 'package:trios/trios/constants.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/logging.dart';
import 'package:trios/utils/util.dart'; // your own utilities

/// A folder in the archive, and where it goes in the destination.
typedef _FolderMove = ({String from, String to});

class SevenZipEntry implements ArchiveEntry {
  @override
  final String path;

  SevenZipEntry(this.path);

  @Deprecated('Use path instead.')
  String get pathName => path;

  late FileSystemEntity file = FileSystemEntity.isDirectorySync(path)
      ? Directory(path)
      : File(path);

  @override
  String toString() => path;
}

class SevenZipExtractedFile implements ArchiveExtractedFile<SevenZipEntry> {
  @override
  final SevenZipEntry archiveFile;
  @override
  final File extractedFile;

  SevenZipExtractedFile(this.archiveFile, this.extractedFile);
}

class SevenZipReadFile implements ArchiveReadFile<SevenZipEntry> {
  @override
  final SevenZipEntry archiveFile;
  @override
  final Uint8List extractedContent;

  SevenZipReadFile(this.archiveFile, this.extractedContent);
}

/// A simple wrapper for the `7z.exe` CLI on Windows (or `7z` on other platforms),
/// using Dart's [File] and [Directory] instead of raw String paths.
class SevenZip implements ArchiveInterface {
  late final File sevenZipExecutable;

  SevenZip() {
    final assetsPath = getAssetsPath();
    sevenZipExecutable = switch (currentPlatform) {
      TargetPlatform.windows => File(
        "$assetsPath/windows/7zip/7z.exe",
      ).normalize,
      TargetPlatform.linux => () {
        final platform = Process.runSync('uname', [
          '-m',
        ]).stdout.toString().trim();
        final executable = switch (platform) {
          "x86_64" => assetsPath.toDirectory().resolve("linux/7zip/x64/7zzs"),
          "aarch64" => assetsPath.toDirectory().resolve(
            "linux/7zip/arm64/7zzs",
          ),
          _ => throw Exception("Not supported: $platform"),
        }.toFile();

        final chmodResult = Process.runSync('chmod', ['+x', executable.path]);
        final success = chmodResult.stdout.toString().trim();
        final failure = chmodResult.stderr.toString().trim();
        Fimber.i(
          "Making $executable executable result: success: $success, error: $failure",
        );
        return executable;
      }(),
      TargetPlatform.macOS => () {
        final executable = assetsPath
            .toDirectory()
            .resolve("macos/7zip/7zz")
            .toFile();
        final chmodResult = Process.runSync('chmod', ['+x', executable.path]);
        final success = chmodResult.stdout.toString().trim();
        final failure = chmodResult.stderr.toString().trim();
        Fimber.i(
          "Making $executable executable result: success: $success, error: $failure",
        );
        return executable;
      }(),
      _ => File(
        '7z',
      ), // Consider throwing an exception for unsupported platforms
    };
  }

  SevenZip.fromPath(this.sevenZipExecutable);

  /// Gives 7zip an empty password. Without it, 7zip asks for one when an
  /// archive is password-protected and waits forever for someone to type it.
  /// With it, 7zip fails with "Wrong password". Archives without a password
  /// are read as usual.
  static const _noPassword = '-p';

  static int _listFileCount = 0;

  /// A new file to write a list of names into for 7zip. The process id and
  /// the counter make sure no two calls share a file. With a shared file, one
  /// call overwrites or deletes the list the other 7zip is still reading.
  static File _newListFile() => File(
    p.join(
      Directory.systemTemp.path,
      '7z_filelist_${pid}_${_listFileCount++}.txt',
    ),
  );

  /// ---------------------------------------------------------------------------
  /// Private helper to handle potential command line length issues.
  /// If [additionalArgs] is too big, we write them to a temp file and pass
  /// `@listFile` to 7z. Otherwise, pass them inline.
  /// Returns the [ProcessResult].
  Future<ProcessResult> _run7zCommandWithPossibleFileList(
    List<String> baseArgs,
    List<String> additionalArgs, {
    int maxCmdLength = 8000,
  }) async {
    // Calculate the total length if we pass them inline
    final inlineLength =
        baseArgs.fold<int>(0, (sum, arg) => sum + arg.length + 1) +
        additionalArgs.fold<int>(0, (sum, arg) => sum + arg.length + 1);

    if (inlineLength <= maxCmdLength) {
      // Safely pass them inline
      final args = [...baseArgs, ...additionalArgs];
      return Process.run(sevenZipExecutable.path, args);
    } else {
      // Write the additional args to a temp file
      final listFile = _newListFile();
      await listFile.writeAsString(additionalArgs.join('\n'), flush: true);

      // Use the @listFile syntax
      final args = [...baseArgs, '@${listFile.path}'];
      final result = await Process.run(sevenZipExecutable.path, args);

      // Clean up
      try {
        if (listFile.existsSync()) {
          await listFile.delete();
        }
      } catch (_) {
        // ignore
      }

      return result;
    }
  }

  /// Like [_run7zCommandWithPossibleFileList] but uses [Process.start] to
  /// stream stdout, parsing per-file extraction lines (`- path`) produced
  /// by the `-bb1` flag.
  Future<ProcessResult> _run7zStreamingWithProgress(
    List<String> baseArgs,
    List<String> additionalArgs, {
    void Function(int filesExtracted)? onProgress,
    int maxCmdLength = 8000,
  }) async {
    final inlineLength =
        baseArgs.fold<int>(0, (sum, arg) => sum + arg.length + 1) +
        additionalArgs.fold<int>(0, (sum, arg) => sum + arg.length + 1);

    List<String> finalArgs;
    File? listFile;

    if (inlineLength <= maxCmdLength) {
      // "--" stops 7zip reading a name that starts with "-" as a switch, or
      // one that starts with "@" as a list file. Names in a list file are
      // never read that way.
      finalArgs = [...baseArgs, '--', ...additionalArgs];
    } else {
      listFile = _newListFile();
      await listFile.writeAsString(additionalArgs.join('\n'), flush: true);
      finalArgs = [...baseArgs, '@${listFile.path}'];
    }

    final process = await Process.start(sevenZipExecutable.path, finalArgs);

    int filesExtracted = 0;
    String partialLine = '';
    final stdoutBuffer = StringBuffer();
    final stderrBuffer = StringBuffer();

    // Read the error output while reading the normal output. 7zip stops and
    // waits when nobody reads its errors, which happens after about ten
    // files it cannot extract. The install then never finishes.
    final stderrDone = process.stderr
        .transform(systemEncoding.decoder)
        .forEach(stderrBuffer.write);

    await for (final chunk in process.stdout.transform(utf8.decoder)) {
      stdoutBuffer.write(chunk);
      final combined = partialLine + chunk;
      final lines = combined.split('\n');
      partialLine = lines.removeLast();
      for (final line in lines) {
        if (line.trimLeft().startsWith('- ')) {
          filesExtracted++;
          onProgress?.call(filesExtracted);
        }
      }
    }

    await stderrDone;

    final exitCode = await process.exitCode;

    try {
      if (listFile != null && listFile.existsSync()) {
        await listFile.delete();
      }
    } catch (_) {}

    return ProcessResult(
      process.pid,
      exitCode,
      stdoutBuffer.toString(),
      stderrBuffer.toString(),
    );
  }

  /// Lists all in-archive file paths in [archiveFile].
  /// Returns a list of (String) paths found inside the archive.
  /// Throws an [Exception] on error (non-zero exit code, etc.).
  @override
  Future<List<SevenZipEntry>> listFiles(File archiveFile) async {
    final result = await Process.run(sevenZipExecutable.path, [
      'l',
      _noPassword,
      '-slt',
      '-sccUTF-8', // Tells 7zip to use UTF-8 for the output instead of DOS
      archiveFile.path,
    ], stdoutEncoding: utf8);

    if (result.exitCode != 0) {
      throw _describeArchiveError(
        archiveFile,
        '7z list failed (exit code: ${result.exitCode}).',
        result.stdout?.toString(),
        result.stderr?.toString(),
        fallbackMessage: 'Unable to read this archive.',
      );
    }

    final lines = (result.stdout as String).split('\n');
    final files = <SevenZipEntry>[];
    for (final line in lines) {
      final trimmed = line.trimRight();
      if (trimmed.startsWith('Path = ')) {
        final filePath = trimmed.substring('Path = '.length);
        if (filePath.isNotEmpty && filePath != archiveFile.path) {
          files.add(SevenZipEntry(filePath));
        }
      }
    }
    return files;
  }

  /// Extracts **all** items from [archiveFile] into [destination].
  /// Uses the `x` command to preserve directory structure.
  /// Overwrites existing files (`-y`).
  /// Throws [Exception] on failure.
  @override
  Future<void> extractAll(File archiveFile, Directory destination) async {
    final result = await Process.run(sevenZipExecutable.path, [
      'x',
      _noPassword,
      archiveFile.path,
      '-o${destination.path}',
      '-y',
      '-sccUTF-8', // Tells 7zip to use UTF-8 for the output instead of DOS
    ], stdoutEncoding: utf8);

    if (result.exitCode != 0) {
      throw _describeArchiveError(
        archiveFile,
        '7z extraction failed (exit code: ${result.exitCode}).',
        result.stdout?.toString(),
        result.stderr?.toString(),
        fallbackMessage: 'Unable to extract this archive.',
      );
    }
  }

  /// Extracts only the given [inArchivePaths] (files inside the archive)
  /// from [archiveFile] into [destination].
  /// Overwrites existing files (`-y`).
  /// Throws an [Exception] on failure.
  @override
  Future<void> extractSome(
    File archiveFile,
    Directory destination,
    List<String> inArchivePaths,
  ) async {
    if (inArchivePaths.isEmpty) {
      return;
    }

    final baseArgs = [
      'x',
      _noPassword,
      archiveFile.path,
      '-o${destination.path}',
      '-y',
    ];

    final result = await _run7zCommandWithPossibleFileList(
      baseArgs,
      inArchivePaths,
    );
    if (result.exitCode != 0) {
      throw Exception(
        '7z partial extraction failed (exit code: ${result.exitCode}).\n'
        'stdout: ${result.stdout}\n'
        'stderr: ${result.stderr}',
      );
    }
  }

  /// Extracts entries from [archivePath] to [destinationPath] in a single call.
  /// If the number of in-archive paths is huge, we fallback to a file-based approach.
  /// Creates a new temp folder each time it's called, so avoid spamming this call.
  /// The temp folder is needed because 7zip cannot transform a file's path during extraction,
  /// and we don't want to extract to a folder (the folder name inside the archive, not the transformed path) that already exists.
  @override
  Future<List<SevenZipExtractedFile?>> extractEntriesInArchive(
    File archivePath,
    String destinationPath, {
    bool Function(SevenZipEntry entry)? fileFilter,
    String Function(SevenZipEntry entry)? pathTransform,
    bool Function(Object ex, StackTrace st)? onError,
    void Function(int completed, int total)? onProgress,
    void Function(String phase)? onPhaseChanged,
  }) async {
    final maxRenameRetries = 10;
    final renameRetryDelay = Duration(milliseconds: 200);

    final allEntries = await listFiles(archivePath);
    final toExtract = allEntries
        .where((e) => fileFilter == null || fileFilter(e))
        .toList();
    if (toExtract.isEmpty) return [];

    // Unlike libarchive, 7zip cannot transform a file's path during extraction.
    // Create a temporary folder to extract to, preventing any folder name collisions
    // e.g. if "LazyLib" already exists in the mod folder, we don't want to extract to it.
    //
    // The temporary folder is inside the destination so both are on the same
    // drive. Files can then be moved by renaming. Between drives every file
    // would have to be copied.
    //
    // One case needs no temporary folder: everything goes into a folder that
    // keeps its name and is already there. 7zip then extracts over it, the
    // same as unzipping by hand, and nothing has to be moved.
    final folderMove = _findFolderMove(toExtract, pathTransform);
    final extractInPlace =
        folderMove != null &&
        folderMove.from == folderMove.to &&
        await Directory(
          p.join(destinationPath, _pathOnDisk(folderMove.to)),
        ).exists();

    // Without one folder to rename, the files are moved one by one as
    // before, and the temporary folder stays in the system's temp folder.
    // The caller may count what is in the destination, as the self-updater
    // does, and must not find a leftover temporary folder there.
    final tempParent = folderMove == null
        ? Directory.systemTemp
        : await Directory(destinationPath).create(recursive: true);
    final tempRoot = extractInPlace
        ? null
        : (await tempParent.createTemp("${Constants.appName}-temp-")).normalize;
    // Extract two folders down. When the destination is the mods folder, the
    // mod scan looks for mod_info.json in a changed folder and one level
    // below it. This keeps a half-extracted mod out of its sight.
    final tempFolder = tempRoot == null
        ? destinationPath
        : p.join(tempRoot.path, "x", "x");

    final results = <SevenZipExtractedFile?>[];

    // Each entry is checked by its own path because Dart cannot list a folder
    // whose path is longer than 260 characters on Windows, and some mods have
    // paths that long.
    Future<void> addEntriesThatArrived() async {
      final newPaths = [
        for (final entry in toExtract)
          '$destinationPath/${_pathOnDisk(pathTransform!(entry))}',
      ];
      final found = await Future.wait(newPaths.map(FileSystemEntity.type));
      for (var i = 0; i < toExtract.length; i++) {
        if (found[i] != FileSystemEntityType.notFound) {
          results.add(SevenZipExtractedFile(toExtract[i], File(newPaths[i])));
        }
      }
    }

    onPhaseChanged?.call("Extracting");
    final baseArgs = [
      'x',
      _noPassword,
      archivePath.path,
      '-y',
      '-bb1',
      '-sccUTF-8',
      '-o$tempFolder',
    ];
    final inArchivePaths = toExtract.map((e) => e.path).toList();

    // Extracting in place writes over the mod that is already there. With a
    // damaged or password-protected archive, that mod would be left with
    // broken files. Reading the archive through first finds both problems
    // before anything is written.
    if (extractInPlace) {
      final testResult = await _run7zStreamingWithProgress([
        't',
        _noPassword,
        archivePath.path,
        '-sccUTF-8',
      ], inArchivePaths);
      if (testResult.exitCode != 0) {
        throw _describeArchiveError(
          archivePath,
          '7z test failed (exit code: ${testResult.exitCode}).',
          testResult.stdout?.toString(),
          testResult.stderr?.toString(),
          fallbackMessage: 'Unable to read this archive.',
        );
      }
    }

    // Everything from here on is inside the `try`, so the temporary folder
    // is deleted even when 7zip cannot be started.
    try {
      final extractionResult = await _run7zStreamingWithProgress(
        baseArgs,
        inArchivePaths,
        onProgress: onProgress != null
            ? (filesExtracted) => onProgress(filesExtracted, toExtract.length)
            : null,
      );

      if (extractionResult.exitCode != 0) {
        throw _describeArchiveError(
          archivePath,
          '7z extraction failed (exit code: ${extractionResult.exitCode}).',
          extractionResult.stdout?.toString(),
          extractionResult.stderr?.toString(),
          fallbackMessage: 'Unable to extract this archive.',
        );
      }
      if (extractInPlace) {
        await addEntriesThatArrived();
        return results;
      }
      onPhaseChanged?.call("Moving into place");

      // Renaming whole folders is far quicker than moving each file.
      try {
        if (folderMove != null &&
            await _moveFolderIntoPlace(
              toExtract,
              folderMove,
              tempFolder,
              destinationPath,
            )) {
          await addEntriesThatArrived();
          return results;
        }
      } catch (ex, st) {
        if (onError != null && onError(ex, st) == true) {
          return results;
        }
        rethrow;
      }

      final oldFiles = toExtract
          .map((entry) => File('$tempFolder/${_pathOnDisk(entry.path)}'))
          .toList();
      await oldFiles.waitToBeAccessible();

      for (final entry in toExtract) {
        try {
          final oldFile = File('$tempFolder/${_pathOnDisk(entry.path)}');
          final transformed = pathTransform?.call(entry) ?? entry.path;
          final newFile = File('$destinationPath/${_pathOnDisk(transformed)}');

          if (oldFile.path != newFile.path && oldFile.existsSync()) {
            await newFile.parent.create(recursive: true);

            bool renamed = false;
            for (var i = 0; i < maxRenameRetries && !renamed; i++) {
              try {
                await oldFile.renameSafely(newFile.path);
                renamed = true;
              } on FileSystemException catch (e) {
                // Possibly locked by AV, or 7z hasn't released it yet, etc.
                if (i < maxRenameRetries - 1) {
                  // Log a warning, then wait briefly before trying again
                  Fimber.w(
                    'Rename attempt ${i + 1} failed. Retrying...',
                    ex: e,
                  );
                  await Future.delayed(renameRetryDelay);
                } else {
                  // After the last attempt, rethrow
                  rethrow;
                }
              }
            }
          } else if (oldFile.isDirectory()) {
            // Moving files only makes the folders that hold a file. This
            // makes the empty ones.
            await Directory(newFile.path).create(recursive: true);
          } else {
            Fimber.i(
              "${oldFile.path} did not exist or was already in place (same as transformed path). Skipped.",
            );
          }

          // Check that the file was extracted correctly. Directories are created automatically and don't show up here.
          if (oldFile.isDirectory() || await newFile.exists()) {
            results.add(SevenZipExtractedFile(entry, newFile));
          }
        } catch (ex, st) {
          if (onError != null && onError(ex, st) == true) {
            continue;
          }
          rethrow;
        }
      }
    } finally {
      try {
        if (tempRoot != null && tempRoot.existsSync()) {
          await retryWhileFileBusy(
            () => tempRoot.delete(recursive: true),
            description: "Deleting temporary folder ${tempRoot.path}",
          );
        }
      } catch (ex, st) {
        Fimber.e(
          "Error deleting temporary folder: ${tempRoot?.path}",
          ex: ex,
          stacktrace: st,
        );
      }
    }

    try {
      // Wait for all files to be accessible before returning.
      await results
          .map((it) => it?.extractedFile)
          .whereType<File>()
          .toList()
          .waitToBeAccessible();
    } catch (e, st) {
      Fimber.w(
        "Error waiting for files to be accessible after extraction.",
        ex: e,
        stacktrace: st,
      );
    }

    return results;
  }

  /// Works out whether every entry stays at the same path below one folder,
  /// with only that folder changing name or place.
  ///
  /// Returns that folder's path in the archive and its new path in the
  /// destination. An empty archive path means the archive root. Returns null
  /// when the entries go to unrelated places, or keep their paths.
  _FolderMove? _findFolderMove(
    List<SevenZipEntry> entries,
    String Function(SevenZipEntry entry)? pathTransform,
  ) {
    if (pathTransform == null) return null;

    // Strip the folders and file name that the first entry's old and new
    // paths end with alike. What is left is the folder that changes. The
    // new path keeps at least its first folder, so there is always one
    // folder to rename to.
    final fromParts = p.split(entries.first.path);
    final toParts = p.split(pathTransform(entries.first));
    while (fromParts.isNotEmpty &&
        toParts.length > 1 &&
        fromParts.last == toParts.last) {
      fromParts.removeLast();
      toParts.removeLast();
    }
    final from = p.joinAll(fromParts);
    final to = p.joinAll(toParts);

    for (final entry in entries) {
      if (from.isNotEmpty && !p.isWithin(from, entry.path)) return null;
      final pathBelowFolder = from.isEmpty
          ? entry.path
          : p.relative(entry.path, from: from);
      if (!p.equals(pathTransform(entry), p.join(to, pathBelowFolder))) {
        return null;
      }
    }
    return (from: from, to: to);
  }

  /// Moves the folder [folderMove] names from [tempFolder] into place, with
  /// everything in it.
  ///
  /// Returns false when the folder is not in [tempFolder], and nothing was
  /// moved. The entries then have to be moved one by one.
  Future<bool> _moveFolderIntoPlace(
    List<SevenZipEntry> entries,
    _FolderMove folderMove,
    String tempFolder,
    String destinationPath,
  ) async {
    final source = Directory(p.join(tempFolder, _pathOnDisk(folderMove.from)));
    final target = Directory(
      p.join(destinationPath, _pathOnDisk(folderMove.to)),
    );
    if (!await source.exists()) return false;

    if (!await target.exists()) {
      try {
        await target.parent.create(recursive: true);
        // One rename, however many files the folder holds.
        await retryWhileFileBusy(
          () => source.rename(target.path),
          description: "Moving ${source.path} to ${target.path}",
        );
        return true;
      } on FileSystemException catch (e) {
        // Windows won't rename a folder while another program has a file in
        // it open. Moving its contents in smaller pieces can still work.
        Fimber.w(
          "Unable to rename ${source.path} to ${target.path}. Moving its contents instead.",
          ex: e,
        );
      }
    }

    await target.create(recursive: true);
    await _mergeFolder(source, target, [
      for (final entry in entries)
        _pathOnDisk(
          folderMove.from.isEmpty
              ? entry.path
              : p.relative(entry.path, from: folderMove.from),
        ),
    ]);
    return true;
  }

  /// Moves the contents of [source] into [target], which already exists.
  /// [paths] are the files and folders in [source], relative to it.
  ///
  /// A folder that [target] lacks is renamed across whole. A file that goes
  /// into a folder [target] already has is renamed on its own, and replaces
  /// a file of the same name.
  ///
  /// Nothing here lists a folder, because Dart cannot list one whose path is
  /// longer than 260 characters on Windows.
  Future<void> _mergeFolder(
    Directory source,
    Directory target,
    List<String> paths,
  ) async {
    // Every folder that holds an entry.
    final folders = <String>{};
    for (final path in paths) {
      var folder = p.dirname(path);
      while (folder != '.' && folders.add(folder)) {
        folder = p.dirname(folder);
      }
    }

    final movedWhole = <String>{};
    bool isInsideMovedFolder(String path) {
      for (
        var folder = p.dirname(path);
        folder != '.';
        folder = p.dirname(folder)
      ) {
        if (movedWhole.contains(folder)) return true;
      }
      return false;
    }

    // Outermost folders first. A parent's path is shorter than its child's.
    final outermostFirst = folders.toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    for (final folder in outermostFirst) {
      if (isInsideMovedFolder(folder)) continue;
      final targetFolder = Directory(p.join(target.path, folder));
      if (await targetFolder.exists()) continue;
      try {
        await Directory(p.join(source.path, folder)).rename(targetFolder.path);
        movedWhole.add(folder);
      } on FileSystemException {
        // Another program has a file in it open. Its contents are moved in
        // smaller pieces below.
        await targetFolder.create(recursive: true);
      }
    }

    Future<void> moveOne(String path) async {
      final from = p.join(source.path, path);
      final to = p.join(target.path, path);
      try {
        await File(from).rename(to);
        return;
      } on FileSystemException {
        // Look at why below.
      }
      switch (await FileSystemEntity.type(from)) {
        // A folder with nothing in it.
        case FileSystemEntityType.directory:
          await Directory(to).create(recursive: true);
        // 7zip did not write it out. The check after the move reports it.
        case FileSystemEntityType.notFound:
          break;
        default:
          await retryWhileFileBusy(
            () => File(from).rename(to),
            description: "Moving $from to $to",
          );
      }
    }

    // What is left are files, and folders with nothing in them. One after
    // another: several at once was measured to be four times slower when the
    // files replace existing ones.
    for (final path in paths) {
      if (!folders.contains(path) && !isInsideMovedFolder(path)) {
        await moveOne(path);
      }
    }
  }

  static final _trailingDotsAndSpaces = RegExp(r'(?<=[^\\/. ])[. ]+(?=[\\/]|$)');

  /// Returns the path 7zip writes [pathInArchive] to.
  ///
  /// Windows cannot use a file or folder name that ends in a dot or a space,
  /// so 7zip writes an underscore in place of each: "Mod." becomes "Mod_".
  static String _pathOnDisk(String pathInArchive) => Platform.isWindows
      ? pathInArchive.replaceAllMapped(
          _trailingDotsAndSpaces,
          (match) => '_' * match[0]!.length,
        )
      : pathInArchive;

  /// Lists entries with sizes, checksums, and directory flags for verification.
  Future<List<SevenZipListedEntry>> listEntriesWithDetails(
    File archiveFile,
  ) async {
    final result = await Process.run(sevenZipExecutable.path, [
      'l',
      _noPassword,
      '-slt',
      '-sccUTF-8',
      archiveFile.path,
    ], stdoutEncoding: utf8);

    if (result.exitCode != 0) {
      throw _describeArchiveError(
        archiveFile,
        '7z list failed (exit code: ${result.exitCode}).',
        result.stdout?.toString(),
        result.stderr?.toString(),
        fallbackMessage: 'Unable to read this archive.',
      );
    }

    return parseSevenZipDetailedListing(result.stdout as String);
  }

  /// Creates an archive containing [sourceFolder] under its own name.
  ///
  /// [archiveFile] must not exist: 7-Zip otherwise updates its contents.
  Future<void> createArchiveFromFolder(
    File archiveFile,
    Directory sourceFolder, {
    List<String> extraArgs = const [],
  }) async {
    if (await archiveFile.exists()) {
      throw Exception(
        '7z would add to the existing archive at ${archiveFile.path} instead '
        'of replacing it. Delete it first.',
      );
    }

    final result = await Process.run(sevenZipExecutable.path, [
      'a',
      '-t7z',
      '-y',
      '-sccUTF-8',
      ...extraArgs,
      archiveFile.path,
      // No trailing separator: with one, 7z stores the folder's contents at the
      // archive root instead of inside a folder.
      sourceFolder.normalize.path,
    ], stdoutEncoding: utf8);

    if (result.exitCode != 0) {
      throw Exception(
        '7z createArchiveFromFolder failed (exit code: ${result.exitCode}).\n'
        'stdout: ${result.stdout}\n'
        'stderr: ${result.stderr}',
      );
    }
  }

  Future<bool> testArchive(File archiveFile) async {
    final result = await Process.run(sevenZipExecutable.path, [
      't',
      _noPassword,
      archiveFile.path,
    ]);

    final exit = result.exitCode;
    if (exit == 0) {
      return true;
    } else if (exit == 1 || exit == 2) {
      return false;
    } else {
      throw Exception(
        '7z test failed (exit code: $exit).\n'
        'stdout: ${result.stdout}\n'
        'stderr: ${result.stderr}',
      );
    }
  }

  /// Creates a new archive at [archiveFile] containing [filesToAdd].
  /// If [archiveFile] already exists, 7-Zip will add or overwrite items.
  /// Throws [Exception] on failure.
  Future<void> createArchive(
    File archiveFile,
    List<File> filesToAdd, {
    List<String> extraArgs = const [],
  }) async {
    if (filesToAdd.isEmpty) {
      return;
    }

    final baseArgs = ['a', archiveFile.path, ...extraArgs];
    final filePaths = filesToAdd.map((f) => f.path).toList();

    final result = await _run7zCommandWithPossibleFileList(baseArgs, filePaths);
    if (result.exitCode != 0) {
      throw Exception(
        '7z createArchive failed (exit code: ${result.exitCode}).\n'
        'stdout: ${result.stdout}\n'
        'stderr: ${result.stderr}',
      );
    }
  }

  Future<void> addFiles(
    File archiveFile,
    List<File> filesToAdd, {
    List<String> extraArgs = const [],
  }) => createArchive(archiveFile, filesToAdd, extraArgs: extraArgs);

  Future<void> deleteFromArchive(
    File archiveFile,
    List<String> inArchivePaths,
  ) async {
    if (inArchivePaths.isEmpty) {
      return;
    }

    final baseArgs = ['d', archiveFile.path];
    final result = await _run7zCommandWithPossibleFileList(
      baseArgs,
      inArchivePaths,
    );
    if (result.exitCode != 0) {
      throw Exception(
        '7z deleteFromArchive failed (exit code: ${result.exitCode}).\n'
        'stdout: ${result.stdout}\n'
        'stderr: ${result.stderr}',
      );
    }
  }

  /// Updates [archiveFile] by adding/changing [filesToUpdate].
  /// If a file is already up-to-date, it won’t be replaced.
  /// Throws [Exception] on failure.
  Future<void> updateArchive(
    File archiveFile,
    List<File> filesToUpdate, {
    List<String> extraArgs = const [],
  }) async {
    if (filesToUpdate.isEmpty) {
      return;
    }

    final baseArgs = ['u', archiveFile.path, ...extraArgs];
    final filePaths = filesToUpdate.map((f) => f.path).toList();

    final result = await _run7zCommandWithPossibleFileList(baseArgs, filePaths);
    if (result.exitCode != 0) {
      throw Exception(
        '7z updateArchive failed (exit code: ${result.exitCode}).\n'
        'stdout: ${result.stdout}\n'
        'stderr: ${result.stderr}',
      );
    }
  }

  /// Streams the contents of a single file within an archive as bytes.
  /// @param archiveFile The archive file
  /// @param inArchivePath The path within the archive
  Future<Uint8List> _readSingleFileAsBytes(
    File archiveFile,
    String inArchivePath,
  ) async {
    final process = await Process.start(sevenZipExecutable.path, [
      'x',
      _noPassword,
      archiveFile.path,
      '-y',
      '-so',
      inArchivePath,
    ]);

    final collectedBytes = <int>[];
    await for (final chunk in process.stdout) {
      collectedBytes.addAll(chunk);
    }

    final exitCode = await process.exitCode;
    if (exitCode != 0) {
      final stderrData = await process.stderr
          .transform(systemEncoding.decoder)
          .join();
      throw Exception(
        '7z extraction of $inArchivePath failed (exit code: $exitCode).\n'
        'stderr: $stderrData',
      );
    }

    return Uint8List.fromList(collectedBytes);
  }

  /// Reads entries into memory from [archivePath].
  /// @param archivePath The archive file
  /// @param fileFilter Optional filter function to decide which entries to read
  /// @param pathTransform Optional transform function for the entry path
  /// @param onError Optional error callback; return true to skip, otherwise rethrow
  @override
  Future<List<SevenZipReadFile?>> readEntriesInArchive(
    File archivePath, {
    bool Function(SevenZipEntry entry)? fileFilter,
    String Function(SevenZipEntry entry)? pathTransform,
    bool Function(Object ex, StackTrace st)? onError,
  }) async {
    final allEntries = await listFiles(archivePath);
    final results = <SevenZipReadFile?>[];
    for (final entry in allEntries) {
      if (fileFilter != null && !fileFilter(entry)) {
        continue;
      }
      try {
        final content = await _readSingleFileAsBytes(archivePath, entry.path);
        results.add(SevenZipReadFile(entry, content));
      } catch (ex, st) {
        if (onError != null && onError(ex, st) == true) {
          continue;
        }
        rethrow;
      }
    }
    return results;
  }

  /// Builds the error for a 7z command that failed on [archiveFile].
  ///
  /// [fallbackMessage] is the short message used when the output doesn't say
  /// what went wrong. Reads the file's first bytes to tell if it's text or
  /// HTML instead of an archive.
  static SevenZipArchiveException _describeArchiveError(
    File archiveFile,
    String baseMessage,
    String? stdout,
    String? stderr, {
    required String fallbackMessage,
  }) {
    final details = StringBuffer(baseMessage);

    if (stderr != null && stderr.trim().isNotEmpty) {
      details.writeln('\n7z stderr: ${stderr.trim()}');
    }

    SevenZipArchiveException build(
      String message, {
      bool isFileProblem = true,
    }) => SevenZipArchiveException(
      message,
      details: details.toString().trim(),
      isProblemWithFile: isFileProblem,
    );

    final output = '$stdout\n$stderr';

    // What 7zip says when the empty password from [_noPassword] is refused.
    if (output.contains('Wrong password')) {
      return build('The archive is password-protected.');
    }

    // The rest looks at what the file holds, to say what it is if not an
    // archive. That only applies when 7zip can't open the file. When it
    // opened the archive and failed at something else, such as a damaged file
    // inside it or a folder it can't write to, its own error says what.
    if (!output.contains('Cannot open the file as')) {
      return build(fallbackMessage, isFileProblem: false);
    }

    var message = 'The file does not appear to be a valid archive.';
    try {
      final fileSize = archiveFile.lengthSync();
      details.writeln(
        '\nFile size: ${(fileSize / 1024).toStringAsFixed(1)} KB',
      );

      // Read the first 512 bytes to detect content type.
      final raf = archiveFile.openSync();
      try {
        final bytesToRead = fileSize < 512 ? fileSize : 512;
        final bytes = raf.readSync(bytesToRead);

        // Try to decode as UTF-8 text. Binary that isn't a recognized archive
        // throws here and keeps the message above.
        try {
          final text = utf8.decode(bytes, allowMalformed: false);
          final trimmedText = text.trim().toLowerCase();
          if (trimmedText.startsWith('<!doctype') ||
              trimmedText.startsWith('<html') ||
              trimmedText.contains('<head') ||
              trimmedText.contains('<body')) {
            message =
                'The file appears to be a web page (HTML), not an archive.';
          } else {
            message = 'The file appears to be a text file, not an archive.';
          }
          // Show a preview of the content.
          final preview =
              text.length > 200 ? '${text.substring(0, 200)}...' : text;
          details.writeln('\nDownloaded file:\n--------\n$preview');
        } catch (_) {}
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      // Could not read the file at all.
    }

    return build(message);
  }
}

/// 7-Zip failed to read or extract an archive.
class SevenZipArchiveException implements Exception {
  /// One line saying what went wrong, such as "The archive is
  /// password-protected."
  final String message;

  /// What 7-Zip printed, plus what TriOS found in the file. Shown apart from
  /// [message], for bug reports.
  final String details;

  /// True when the file itself is the problem (not an archive, or locked with
  /// a password), rather than TriOS or the disk. These are the user's to fix,
  /// so they are not reported as app errors.
  final bool isProblemWithFile;

  const SevenZipArchiveException(
    this.message, {
    required this.details,
    required this.isProblemWithFile,
  });

  @override
  String toString() => '$message\n\n$details';
}

/// One item from `7z l -slt`.
class SevenZipListedEntry {
  final String path;
  final int size;

  /// The CRC32 7-Zip recorded, or null when it recorded none. Folders and
  /// empty files have none.
  final int? crc32;

  final bool isDirectory;

  const SevenZipListedEntry({
    required this.path,
    required this.size,
    required this.crc32,
    required this.isDirectory,
  });

  @override
  String toString() =>
      'SevenZipListedEntry($path, $size, crc: $crc32, dir: $isDirectory)';
}

/// Parses the output of `7z l -slt`.
///
/// Only blocks after the header separator are entries; the header describes
/// the archive file itself.
List<SevenZipListedEntry> parseSevenZipDetailedListing(String stdout) {
  final lines = const LineSplitter().convert(stdout);
  final entries = <SevenZipListedEntry>[];

  var reachedItems = false;
  String? path;
  int? size;
  int? crc32;
  var isDirectory = false;

  void finishBlock() {
    if (path != null && path!.isNotEmpty) {
      entries.add(
        SevenZipListedEntry(
          path: path!,
          size: size ?? 0,
          crc32: crc32,
          isDirectory: isDirectory,
        ),
      );
    }
    path = null;
    size = null;
    crc32 = null;
    isDirectory = false;
  }

  for (final rawLine in lines) {
    final line = rawLine.trimRight();

    if (!reachedItems) {
      // 7z prints exactly ten dashes between the header and the items.
      if (line.trim() == '----------') reachedItems = true;
      continue;
    }

    if (line.trim().isEmpty) {
      finishBlock();
      continue;
    }

    final separator = line.indexOf(' = ');
    if (separator < 0) continue;
    final key = line.substring(0, separator).trim();
    final value = line.substring(separator + 3).trim();

    switch (key) {
      case 'Path':
        // A Path line can start a new block without a blank separator.
        if (path != null) finishBlock();
        path = value;
      case 'Size':
        size = int.tryParse(value);
      case 'CRC':
        crc32 = value.isEmpty ? null : int.tryParse(value, radix: 16);
      case 'Attributes':
        // "D drwxr-xr-x" on Linux and macOS, "D...." on Windows. The DOS
        // attribute letters come first, and D means folder.
        final dosAttributes = value.split(RegExp(r'\s+')).first;
        isDirectory = dosAttributes.contains('D');
      case 'Folder':
        // Some archive formats report this instead of an attribute letter.
        if (value == '+') isDirectory = true;
    }
  }

  finishBlock();
  return entries;
}
