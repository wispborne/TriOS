import 'package:material_ui/material_ui.dart';

import '../../widgets/context_menu_state.dart';
import '../../widgets/menu_entry_widget.dart';
import 'context_menu_entry.dart';

/// Represents a selectable item in a context menu.
///
/// The [ContextMenuItem] class is used to define individual items that can be displayed
/// within a context menu. It extends the [ContextMenuEntry] class, providing additional
/// functionality for handling item selection, submenus, and associated values.
///
/// A [ContextMenuItem] can have an associated [value] that can be returned when the item
/// is selected. It can also contain a list of [items] to represent submenus, enabling a
/// hierarchical structure within the context menu.
///
/// When a [ContextMenuItem] is selected, it triggers the [handleItemSelection] method, which
/// determines whether the item has subitems. If it does, it toggles the visibility of
/// the submenu associated with the item. If not, it pops the current context menu and
/// returns the associated [value].
///
/// #### Parameters:
/// - [value] - The value associated with the context menu item.
/// - [items] - The list of subitems associated with the context menu item.
/// - [onSelected] - The callback that is triggered when the context menu item is selected.
///
/// see:
/// - [ContextMenuEntry]
/// - [MenuItem]
/// - [MenuHeader]
/// - [MenuDivider]
///
abstract base class ContextMenuItem<T> extends ContextMenuEntry {
  final T? value;
  final List<ContextMenuEntry>? items;
  final VoidCallback? onSelected;

  /// If true, the menu stays open after this item is selected.
  final bool keepMenuOpen;

  const ContextMenuItem({this.value, this.onSelected, this.keepMenuOpen = false})
    : items = null;

  const ContextMenuItem.submenu({required this.items, this.onSelected, this.keepMenuOpen = false})
    : value = null;

  /// Indicates whether the menu item has subitems.
  ///
  /// Can be used to determine whether the item is a submenu.
  ///
  /// see:
  /// - [MenuItem]
  bool get isSubmenuItem => items != null;

  /// Indicates whether the menu item is using the focus node in a child widget.
  ///
  /// Used internally by the [MenuEntryWidget]
  ///
  /// This is helpful when user want to manually handle focus in the [builder].
  bool get autoHandleFocus => true;

  /// Handles the selection of the context menu item.
  ///
  /// If the item has subitems and no action of its own, it toggles the
  /// submenu's visibility. Otherwise, it pops the current context menu and
  /// returns the [value].
  ///
  /// An item with subitems and an [onSelected] acts like a plain item when
  /// clicked: the click does something, so the menu closes. Its submenu still
  /// opens on hover.
  void handleItemSelection(BuildContext context) {
    final menuState = ContextMenuState.of(context);

    if (isSubmenuItem && onSelected == null) {
      _toggleSubmenu(context, menuState);
    } else if (keepMenuOpen) {
      // Don't close the menu, just fire the callback.
    } else {
      menuState.setSelectedItem(this);
      if (Navigator.canPop(context)) {
        Navigator.pop(context, value);
      }
    }
    onSelected?.call();
  }

  /// Toggles the visibility of the submenu associated with this menu item.
  void _toggleSubmenu(BuildContext context, ContextMenuState menuState) {
    if (menuState.isSubmenuOpen &&
        menuState.focusedEntry == menuState.selectedItem) {
      menuState.closeSubmenu();
    } else {
      menuState.showSubmenu(context: context, parent: this);
    }
  }

  @override
  Widget builder(
    BuildContext context,
    ContextMenuState menuState, [
    FocusNode focusNode,
  ]);
}
