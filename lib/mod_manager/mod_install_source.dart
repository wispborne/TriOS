import 'dart:async';
import 'dart:io';

import 'package:trios/compression/archive.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/logging.dart';

/// Archive or folder that user installs mods from.
abstract class ModInstallSource {
  FileSystemEntity get entity;

  /// Lists all the file paths, which may or may not exist on disk.
  /// Return absolute paths.
  Future<List<String>> listFilePaths(ArchiveInterface archive);

  /// Give paths, gets real files. For archives, extracts the files to a temp folder to read them first.
  Future<List<SourcedFile>> getActualFiles(
    List<String> filePaths,
    ArchiveInterface archive,
  );

  /// Deletes the temporary copies [getActualFiles] made. Call it once they
  /// have been read. Does nothing for a source whose files are the real
  /// files on disk.
  Future<void> deleteTemporaryFiles() async {}

  /// Extracts or copies the files to the destination.
  /// [fileFilter] should be given absolute paths.
  /// [onError] is called to determine whether to continue on error or throw.
  Future<List<SourcedFile>> createFilesAtDestination(
    String destinationPath,
    ArchiveInterface archive, {
    bool Function(String path)? fileFilter,
    String Function(String path)? pathTransform,
    bool Function(Object ex, StackTrace? st)? onError,
    void Function(int completed, int total)? onProgress,
    void Function(String phase)? onPhaseChanged,
  });
}

/// Archive that user installs mods from.
class ArchiveModInstallSource extends ModInstallSource {
  final File _archive;

  /// The folders [getActualFiles] extracted into.
  final _tempFolders = <Directory>[];

  ArchiveModInstallSource(this._archive);

  @override
  FileSystemEntity get entity => _archive;

  @override
  Future<List<String>> listFilePaths(ArchiveInterface archive) async {
    return (await archive.listFiles(
      _archive,
    )).map((entry) => entry.path).toList();
  }

  @override
  Future<List<SourcedFile>> getActualFiles(
    List<String> filePaths,
    ArchiveInterface archive,
  ) async {
    // Extract specified files to a temporary folder.
    final tempFolder = await Directory.systemTemp.createTemp();
    _tempFolders.add(tempFolder);

    final extractedFiles = await archive.extractEntriesInArchive(
      _archive,
      tempFolder.path,
      fileFilter: (entry) => filePaths.contains(entry.path),
    );

    return extractedFiles.nonNulls.map((extracted) {
      return SourcedFile(
        extracted.archiveFile.path.toFile(),
        extracted.extractedFile,
        extracted.archiveFile.path,
      );
    }).toList();
  }

  @override
  Future<void> deleteTemporaryFiles() async {
    for (final folder in _tempFolders) {
      try {
        if (await folder.exists()) {
          await folder.delete(recursive: true);
        }
      } on FileSystemException catch (e) {
        Fimber.w("Unable to delete temporary folder ${folder.path}", ex: e);
      }
    }
    _tempFolders.clear();
  }

  @override
  Future<List<SourcedFile>> createFilesAtDestination(
    String destinationPath,
    archive, {
    bool Function(String path)? fileFilter,
    String Function(String path)? pathTransform,
    bool Function(Object ex, StackTrace? st)? onError,
    void Function(int completed, int total)? onProgress,
    void Function(String phase)? onPhaseChanged,
  }) async {
    final fileList = (await archive.listFiles(
      _archive,
    )).where((e) => fileFilter == null || fileFilter(e.path)).toList();

    final extractResult =
        (await archive.extractEntriesInArchive(
              _archive,
              destinationPath,
              fileFilter: fileFilter != null
                  ? (entry) => fileFilter(entry.path)
                  : null,
              pathTransform: pathTransform != null
                  ? (entry) => pathTransform(entry.path)
                  : null,
              onError: onError,
              onProgress: onProgress,
              onPhaseChanged: onPhaseChanged,
            )).nonNulls
            .map(
              (it) => SourcedFile(
                it.archiveFile.path.toFile(),
                it.extractedFile,
                it.archiveFile.path,
              ),
            )
            .toList();

    final extractedPaths = extractResult.map((e) => e.relativePath).toList();
    final missingFiles = fileList
        .map((e) => e.path)
        .where((expected) => !extractedPaths.contains(expected))
        .toList();

    if (missingFiles.isNotEmpty) {
      final errMessage =
          "${missingFiles.length} files where not installed as expected. Please install this mod manually.";
      if (onError != null) {
        onError(
          ModInstallValidationException(
            missingFiles.map((f) => File(f)).toList(),
          ),
          null,
        );
      }
    }

    return extractResult;
  }
}

class ModInstallValidationException implements Exception {
  final List<File> missingFiles;

  ModInstallValidationException(this.missingFiles);

  @override
  String toString() {
    return "Missing files:\n${missingFiles.map((f) => f.path).join("\n")}";
  }
}

/// Directory that user installs mods from.
class DirectoryModInstallSource extends ModInstallSource {
  final Directory _directory;

  DirectoryModInstallSource(this._directory);

  @override
  FileSystemEntity get entity => _directory;

  @override
  Future<List<String>> listFilePaths(ArchiveInterface archive) async {
    return _directory
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path)
        // .map((file) => _relativePath(file.path))
        .toList();
  }

  @override
  Future<List<SourcedFile>> getActualFiles(
    List<String> filePaths,
    ArchiveInterface archive,
  ) async {
    List<SourcedFile> sourcedFiles = [];
    for (String path in filePaths) {
      File file = path.toFile();
      if (await file.exists()) {
        sourcedFiles.add(SourcedFile(file, file, path));
      }
    }
    return sourcedFiles;
  }

  @override
  Future<List<SourcedFile>> createFilesAtDestination(
    String destinationPath,
    ArchiveInterface archive, {
    bool Function(String path)? fileFilter,
    String Function(String path)? pathTransform,
    bool Function(Object ex, StackTrace st)? onError,
    void Function(int completed, int total)? onProgress,
    void Function(String phase)? onPhaseChanged,
  }) async {
    List<SourcedFile> sourcedFiles = [];
    try {
      final allFiles = await _directory
          .list(recursive: true)
          .where((e) => e is File)
          .where((e) => fileFilter == null || fileFilter(e.path))
          .toList();
      final total = allFiles.length;
      var completed = 0;

      for (final entity in allFiles) {
        if (entity is File) {
          String relativePath = _relativePath(entity.path);

          String destRelativePath = pathTransform != null
              ? pathTransform(entity.path)
              : relativePath;

          File destFile = File(
            '$destinationPath${Platform.pathSeparator}$destRelativePath',
          );
          await destFile.parent.create(recursive: true);
          await entity.copy(destFile.path);

          sourcedFiles.add(SourcedFile(entity, destFile, relativePath));
          completed++;
          onProgress?.call(completed, total);
        }
      }
    } catch (e, st) {
      if (onError == null || !onError(e, st)) {
        rethrow;
      }
    }
    return sourcedFiles;
  }

  String _relativePath(String fullPath) {
    return fullPath.replaceFirst(
      '${_directory.path}${Platform.pathSeparator}',
      '',
    );
  }
}

class SourcedFile {
  final File originalFile;
  final File extractedFile;
  final String relativePath;

  SourcedFile(this.originalFile, this.extractedFile, this.relativePath);
}
