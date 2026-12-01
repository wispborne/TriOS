import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:trios/mod_manager/mod_manager_logic.dart';
import 'package:trios/trios/constants.dart';
import 'package:trios/trios/constants_theme.dart';
import 'package:trios/utils/dialogs.dart';

/// Dialog for displaying mod installation errors.
///
/// Shows a list of failed mod installations with:
/// - Error message for each failed mod
/// - Buttons to open the mod file location
/// - Button to open the Starsector mods folder
/// - Instructions to check logs for more details
class ModInstallationErrorDialog extends StatelessWidget {
  final List<InstallModResult> errors;

  const ModInstallationErrorDialog({
    super.key,
    required this.errors,
  });

  /// Shows the error dialog with a list of failed installations.
  static Future<void> show(
    BuildContext context,
    List<InstallModResult> errors,
  ) {
    return showAlertDialog(
      context,
      title: "Error",
      widget: ModInstallationErrorDialog(errors: errors),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    const boldStyle = TextStyle(fontWeight: FontWeight.bold, fontSize: 16);

    // A set width, so the dialog is the same size whether the error is one
    // short line or a long list of file paths.
    return SizedBox(
      width: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                errors.length == 1
                    ? "There was an error while installing.\nPlease install the mod manually."
                    : "There were errors while installing.\nPlease install the mods manually.",
                style: boldStyle,
              ),
              Text("Check the ${Constants.appName} logs for more information."),
            ],
          ),
          for (final failedMod in errors)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Icon(Icons.error_outline, color: theme.colorScheme.error),
                    Expanded(
                      child: Text(
                        "${failedMod.modInfo.name} ${failedMod.modInfo.version}",
                        style: boldStyle,
                      ),
                    ),
                  ],
                ),
                Row(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () {
                        OpenFilex.open(failedMod.sourceFileEntity.parent.path);
                      },
                      child: const Text("Show mod file"),
                    ),
                    OutlinedButton(
                      onPressed: () {
                        OpenFilex.open(failedMod.destinationFolder.path);
                      },
                      child: const Text("Open Starsector mods folder"),
                    ),
                  ],
                ),
                _ErrorText("${failedMod.err}"),
              ],
            ),
        ],
      ),
    );
  }
}

/// The error text of one failed mod.
///
/// An error can be very long, such as one line for every file 7-Zip could not
/// extract. It scrolls inside this box, so the rest of the dialog stays in
/// view.
class _ErrorText extends StatefulWidget {
  final String text;

  const _ErrorText(this.text);

  @override
  State<_ErrorText> createState() => _ErrorTextState();
}

class _ErrorTextState extends State<_ErrorText> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 240),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: .circular(TriOSThemeConstants.cornerRadius),
      ),
      child: Scrollbar(
        controller: _scrollController,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scrollController,
          padding: const .all(8),
          child: Text(widget.text.trim(), style: theme.textTheme.bodySmall),
        ),
      ),
    );
  }
}
