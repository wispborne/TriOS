import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trios/themes/theme.dart';
import 'package:trios/trios/activity_panel/activity_item_tile.dart';
import 'package:trios/trios/app_state.dart';
import 'package:trios/trios/download_manager/download_manager.dart';
import 'package:trios/trios/download_manager/download_request.dart';
import 'package:trios/trios/download_manager/download_status.dart';
import 'package:trios/trios/download_manager/download_task.dart';

/// A moving bar with nothing under it doesn't say what TriOS is waiting on.
/// Each waiting state of a download row puts its status under the bar.
void main() {
  Download download(
    DownloadStatus status, {
    int bytesReceived = 0,
    int totalBytes = 0,
  }) {
    final task = DownloadTask(
      DownloadRequest('https://example.com/mod.zip', '.', null),
    );
    task.status.value = status;
    task.downloaded.value = DownloadedAmount(bytesReceived, totalBytes);
    return Download('id', 'Junk Yard Dogs', task);
  }

  Future<void> showRow(WidgetTester tester, Download download) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [AppState.mods.overrideWithValue(const [])],
          child: MaterialApp(
            theme: ThemeData(extensions: const [TriOSThemeExtension()]),
            home: Scaffold(body: InProgressActivityTile(download: download)),
          ),
        ),
      );

  testWidgets('waiting for a download slot says Queued', (tester) async {
    await showRow(tester, download(DownloadStatus.queued));
    expect(find.text('Queued'), findsOneWidget);
  });

  testWidgets('working out the file behind the link says so', (tester) async {
    await showRow(tester, download(DownloadStatus.retrievingFileInfo));
    expect(find.text('Retrieving file info...'), findsOneWidget);
  });

  testWidgets('a download with no bytes yet says Downloading', (tester) async {
    await showRow(tester, download(DownloadStatus.downloading));
    expect(find.text('Downloading...'), findsOneWidget);
  });

  testWidgets('a download with bytes shows the amount instead', (
    tester,
  ) async {
    await showRow(
      tester,
      download(
        DownloadStatus.downloading,
        bytesReceived: 1048576,
        totalBytes: 2097152,
      ),
    );
    expect(find.text('1.00 MB / 2.00 MB'), findsOneWidget);
    expect(find.text('Downloading...'), findsNothing);
  });

  testWidgets('a downloaded file not yet unpacking says Installing', (
    tester,
  ) async {
    await showRow(tester, download(DownloadStatus.completed));
    expect(find.text('Installing...'), findsOneWidget);
  });
}
