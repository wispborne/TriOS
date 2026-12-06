import 'package:material_ui/material_ui.dart';

class SettingsGroup extends StatelessWidget {
  final String? name;
  final List<Widget> children;
  final double padding;

  /// How far the contents sit in from the heading.
  final double contentIndent;

  const SettingsGroup({
    super.key,
    this.name,
    required this.children,
    this.padding = 16,
    this.contentIndent = 24,
  });

  static SettingsGroup subsection({
    required String name,
    required List<Widget> children,
  }) => SettingsGroup(name: name, padding: 4, children: children);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(left: 8, top: 16, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (name != null)
            Row(
              children: [
                Text(
                  name!,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(),
                ),
              Expanded(
                child: Divider(
                  indent: 8,
                  color: theme.colorScheme.onSurface.withOpacity(0.15),
                ),
              ),
            ],
          ),
          if (name != null)
          SizedBox(height: padding),
          Padding(
            padding: EdgeInsets.only(left: contentIndent),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}
