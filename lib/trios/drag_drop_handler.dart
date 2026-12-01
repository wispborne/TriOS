import 'dart:async';
import 'dart:io';

import 'package:dart_extensions_methods/dart_extension_methods.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:super_clipboard/src/reader.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';
import 'package:trios/chipper/chipper_state.dart';
import 'package:trios/mod_manager/batch_installation/batch_installation_notifier.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/download_manager/download_manager.dart';
import 'package:trios/utils/dialogs.dart';
import 'package:trios/utils/extensions.dart';
import 'package:trios/utils/logging.dart';
import 'package:trios/widgets/file_card.dart';
import 'package:trios/widgets/rainbow/themed_progress_indicator.dart';

import '../chipper/views/chipper_home.dart';
import 'constants.dart';
import 'constants_theme.dart';

class DragDropHandler extends ConsumerStatefulWidget {
  final Widget child;
  final void Function(String)? onDroppedLog;

  const DragDropHandler({super.key, required this.child, this.onDroppedLog});

  @override
  ConsumerState createState() => DragDropHandlerState();
}

class DragDropHandlerState extends ConsumerState<DragDropHandler> {
  bool _dragging = false;
  bool _inProgress = false;
  List<DropItem>? hoveredEvents;

  /// Whether what is being dragged over TriOS would install mods.
  bool _hoverInstallsMods = false;

  // Offset? _offset;
  static int _lastDropTimestamp = 0;
  static const _minDropInterval = 400;

  @override
  Widget build(BuildContext context) {
    final isGameRunning = ref.watch(AppState.isGameRunning).value == true;

    return DropRegion(
      formats: Formats.standardFormats,
      onPerformDrop: (detail) async {
        final ignoringDrop = ref.read(AppState.ignoringDrop) == true;
        if (ignoringDrop) {
          return;
        }

        // The onDragDone callback is called twice for the same drop event, add a timer to avoid it.
        if (DateTime.now().millisecondsSinceEpoch - _lastDropTimestamp <
            _minDropInterval) {
          return;
        } else {
          _lastDropTimestamp = DateTime.now().millisecondsSinceEpoch;
        }

        final droppedItems = detail.session.items;

        Fimber.i("Dropped ${droppedItems.length} files.");
        // Fimber.i("Dropped ${detail.files.length} files at $_offset");

        if (droppedItems.isEmpty) {
          return;
        }

        if (ref.read(AppState.canWriteToModsFolder).value == false) {
          showDialog(
            context: context,
            builder: (context) {
              return AlertDialog(
                title: const Text("Cannot modify mods folder"),
                content: const Text("Try running TriOS as administrator."),
                actions: [
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                    },
                    child: const Text("OK"),
                  ),
                ],
              );
            },
          );
          return;
        }

        final dropped = (await Future.wait(
          droppedItems.map((e) async {
            final reader = e.dataReader;
            if (reader == null) return null;

            // File
            if (reader.canProvide(Formats.fileUri)) {
              Fimber.i("Dropped file: ${await reader.getSuggestedName()}");
              return await getFileFromReader(reader);
            } else if (reader.canProvide(Formats.uri)) {
              Fimber.i("Dropped uri: ${await reader.getSuggestedName()}");
              return (await getUriFromReader(reader))?.uri;
            }

            return null;
          }),
        )).nonNulls.toList();
        final files = dropped.whereType<FileSystemEntity>().toList();
        final urls = dropped.whereType<Uri>().toList();

        handleDroppedFilesAndLinks(files, urls);
      },
      onDropOver: (detail) async {
        final ignoringDrop = ref.read(AppState.ignoringDrop) == true;
        if (detail.session.items.isEmpty || ignoringDrop) {
          return DropOperation.none;
        } else if (detail.session.items.hashCode == hoveredEvents.hashCode) {
          return DropOperation.copy;
        }

        // final files = (await Future.wait(detail.session.items.map((e) async {
        //   final reader = e.dataReader;
        //   if (reader == null) return null;
        //
        //   // File
        //   var name = await reader.getSuggestedName();
        //   if (reader.canProvide(Formats.fileUri)) {
        //     Fimber.i("Dropped file: $name");
        //     return name;
        //   } else if (reader.canProvide(Formats.uri)) {
        //     Fimber.i("Dropped uri: $name");
        //     return name;
        //   }
        //
        //   return null;
        // })))
        //     .nonNulls
        //     .toList()

        final files = (await filterToSupportedTypes(
          detail.session.items,
        )).orEmpty().toList();
        if (files.isEmpty) {
          return DropOperation.none;
        }

        // Read what is being dragged once per drag, not on every move.
        final installsMods = hoveredEvents == null
            ? await _wouldInstallMods(files)
            : _hoverInstallsMods;

        setState(() {
          _dragging = true;
          hoveredEvents = files;
          _hoverInstallsMods = installsMods;
          // _offset = detail.localPosition;
        });
        return DropOperation.copy;
      },
      onDropEnter: (detail) {
        final ignoringDrop = ref.read(AppState.ignoringDrop) == true;
        if (detail.session.items.isEmpty || ignoringDrop) {
          return;
        }
        setState(() {
          _dragging = true;
          // _offset = detail.session.localPosition;
        });
      },
      onDropLeave: (detail) {
        final ignoringDrop = ref.read(AppState.ignoringDrop) == true;
        if (detail.session.items.isEmpty || ignoringDrop) {
          return;
        }
        setState(() {
          _dragging = false;
          // _offset = null;
          hoveredEvents = null;
          _hoverInstallsMods = false;
        });
      },
      child: Builder(
        builder: (context) {
          final ignoringDrop = ref.watch(AppState.ignoringDrop) == true;
          // Mods can't be installed while the game runs. Log files can
          // still be opened, so they get the normal overlay.
          final installBlocked = isGameRunning && _hoverInstallsMods;

          return Stack(
            children: [
              widget.child,
              if (!ignoringDrop)
                IgnorePointer(
                  child: Container(
                    color: _dragging
                        ? (installBlocked
                                  ? TriOSThemeConstants.vanillaErrorColor
                                  : Colors.blue)
                              .withOpacity(0.4)
                        : Colors.transparent,
                    child: _inProgress
                        ? Center(child: ThemedCircularProgressIndicator())
                        : hoveredEvents != null
                        ? SizedBox(
                            width: double.infinity,
                            height: double.infinity,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: installBlocked
                                    ? IntrinsicHeight(
                                        child: IntrinsicWidth(
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              minWidth: 400,
                                            ),
                                            child:
                                                const DragDropGameRunningOverlay(),
                                          ),
                                        ),
                                      )
                                    : FutureBuilder(
                                        future: Future.wait(
                                          hoveredEvents!.map((event) async {
                                            if (event.dataReader == null) {
                                              return null;
                                            } else if (event.dataReader!
                                                .canProvide(Formats.fileUri)) {
                                              return await getFileFromReader(
                                                event.dataReader!,
                                              );
                                            } else if (event.dataReader!
                                                .canProvide(Formats.uri)) {
                                              return (await getUriFromReader(
                                                event.dataReader!,
                                              ))?.uri;
                                            }
                                          }),
                                        ),
                                        builder: (context, future) {
                                          return IntrinsicHeight(
                                            child: IntrinsicWidth(
                                              child: ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                      minWidth: 400,
                                                    ),
                                                child:
                                                    DragDropInstallModOverlay(
                                                      entities: future.data
                                                          .orEmpty()
                                                          .nonNulls
                                                          .whereType<File>()
                                                          .toList(),
                                                      urls: future.data
                                                          .orEmpty()
                                                          .nonNulls
                                                          .whereType<Uri>()
                                                          .toList(),
                                                    ),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// Installs, downloads or opens what was dropped. Called once the dropped
  /// items have been read. Public so the sandbox tests can drop files.
  void handleDroppedFilesAndLinks(
    List<FileSystemEntity> files,
    List<Uri> urls,
  ) {
    // Installing is blocked while the game runs. Say so, instead of
    // ignoring the drop. Log files can still be opened.
    if (ref.read(AppState.isGameRunning).value == true &&
        isModInstallDrop(files, urls)) {
      Fimber.w("Drag and drop install blocked: game is running.");
      if (context.mounted) {
        showAlertDialog(
          context,
          title: "Cannot Install Mod",
          content: "Cannot install mods while Starsector is running.",
        );
      }
      return;
    }

    for (final url in urls) {
      ref
          .read(downloadManager.notifier)
          .downloadAndInstallMod(
            "Web link download",
            url.toString(),
            activateVariantOnComplete: false,
            sourceHint: null,
          );
    }

    if (files.isEmpty) {
      Fimber.i("No files dropped.");
      return;
    }

    if (files.any(_isModArchiveOrFolder)) {
      {
        setState(() {
          _inProgress = true;
        });
        try {
          _handleDroppedModFilesAndFolders(files);
        } finally {
          setState(() {
            _inProgress = false;
          });
        }
      }
    } else {
      final firstFile = files.first;
      handleDroppedLogFile(firstFile.path).then((logFile) {
        if (logFile == null) {
          return; // TODO ref.read(ChipperState.logRawContents).value;
        }
        return ref
            .read(ChipperState.logRawContents.notifier)
            .parseLogAndSetState(logFile);
      });
      widget.onDroppedLog?.call(firstFile.path);
    }
  }

  /// Handles dropped files and folders.
  void _handleDroppedModFilesAndFolders(List<FileSystemEntity> files) {
    // Separate archives from directory drops.
    final archiveFiles = <File>[];
    final directoryDrops = <FileSystemEntity>[];

    for (final file in files) {
      if (file.isFile()) {
        archiveFiles.add(file.toFile());
      } else {
        directoryDrops.add(file);
      }
    }

    // Archives go through the batch system.
    if (archiveFiles.isNotEmpty) {
      ref.read(batchInstallationProvider.notifier).create(archiveFiles);
    }

    // Directories also go through the batch system.
    for (final dir in directoryDrops) {
      try {
        final download = ref
            .read(downloadManager.notifier)
            .addInstallation(dir.toFile().nameWithExtension, dir.path);
        ref.read(batchInstallationProvider.notifier).create(
          [Directory(dir.path)],
          download: download,
        );
      } catch (e, st) {
        Fimber.e("Failed to install mod from directory", ex: e, stacktrace: st);
      }
    }
  }

  Future<FileSystemEntity?> getFileFromReader(DataReader reader) async {
    final completer = Completer<String?>();
    reader.getValue(Formats.fileUri, (fileUri) {
      final filePath = fileUri?.toFilePath(windows: Platform.isWindows);
      Fimber.v(() => "Got dropped file uri: $filePath");
      completer.complete(filePath);
    });
    return (await completer.future)?.let((path) => File(path));
  }

  Future<NamedUri?> getUriFromReader(DataReader reader) async {
    final completer = Completer<NamedUri?>();
    reader.getValue(Formats.uri, (uri) {
      Fimber.v(() => "Got dropped uri: ${uri?.uri}");
      completer.complete(uri);
    });
    return await completer.future;
  }

  Future<bool> _wouldInstallMods(List<DropItem> items) async {
    final files = <FileSystemEntity>[];
    final urls = <Uri>[];
    for (final item in items) {
      final reader = item.dataReader;
      if (reader == null) continue;
      if (reader.canProvide(Formats.fileUri)) {
        final file = await getFileFromReader(reader);
        if (file != null) files.add(file);
      } else if (reader.canProvide(Formats.uri)) {
        final uri = await getUriFromReader(reader);
        if (uri != null) urls.add(uri.uri);
      }
    }
    return isModInstallDrop(files, urls);
  }

  Future<List<DropItem>?> filterToSupportedTypes(List<DropItem> items) async {
    List<DropItem> supportedItems = [];

    for (var item in items) {
      final reader = item.dataReader;
      if (reader == null) continue;

      if (reader.canProvide(Formats.fileUri)) {
        // if ((await getFileFromReader(reader))?.isFile() == true) {
        supportedItems.add(item);
        // }
      } else if (reader.canProvide(Formats.uri)) {
        supportedItems.add(item);
      }
    }

    return supportedItems;
  }
}

/// True when dropping [files] and [urls] would install mods: a web link, a
/// mod archive, or a folder. False when it would only open a log file.
bool isModInstallDrop(List<FileSystemEntity> files, List<Uri> urls) =>
    urls.isNotEmpty || files.any(_isModArchiveOrFolder);

bool _isModArchiveOrFolder(FileSystemEntity file) =>
    (file is File &&
        file.extension.equalsAnyIgnoreCase(
          Constants.supportedArchiveExtensions,
        )) ||
    file.isDirectory();

class IgnoreDropMouseRegion extends ConsumerStatefulWidget {
  final Widget child;

  const IgnoreDropMouseRegion({super.key, required this.child});

  @override
  ConsumerState<IgnoreDropMouseRegion> createState() =>
      _IgnoreDropMouseRegionState();
}

class _IgnoreDropMouseRegionState extends ConsumerState<IgnoreDropMouseRegion> {
  bool _isDragging = false;

  void _updateIgnoringDrop(bool state) {
    ref.read(AppState.ignoringDrop.notifier).state = state;
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => _updateIgnoringDrop(true),
      onExit: (PointerEvent event) async {
        if (_isDragging) return; // Prevent resetting during drag
        await Future.delayed(const Duration(milliseconds: 500));
        if (!mounted) return; // Widget may have been disposed during the delay
        _updateIgnoringDrop(false);
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          _isDragging = true;
          _updateIgnoringDrop(true);
        },
        onPointerMove: (_) {
          if (_isDragging) _updateIgnoringDrop(true);
        },
        onPointerUp: (_) {
          _isDragging = false;
          _updateIgnoringDrop(true);
        },
        child: widget.child,
      ),
    );
  }
}
