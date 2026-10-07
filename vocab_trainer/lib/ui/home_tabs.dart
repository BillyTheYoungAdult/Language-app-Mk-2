// The navigation bar at the bottom of the app: Home, then any tabs add-ons
// bring (the AI app's "Course planner"; later, Grammar). With only Home there
// is no bar: Flutter's bar needs at least two tabs, so the plain app gets one
// as soon as it has a second (see app.dart).

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';

class HomeTabs extends StatefulWidget {
  const HomeTabs({
    super.key,
    required this.home,
    required this.tabs,
    required this.controller,
  });

  /// The home screen (the decks).
  final Widget home;

  /// The add-ons' tabs.
  final List<AppTab> tabs;

  /// Lets other screens switch tab (by label).
  final HomeTabsController controller;

  @override
  State<HomeTabs> createState() => _HomeTabsState();
}

class _HomeTabsState extends State<HomeTabs> {
  int _current = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_switch);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_switch);
    super.dispose();
  }

  void _switch() {
    final label = widget.controller.wanted;
    final tab = widget.tabs.indexWhere((t) => t.label == label);
    final index = label == 'Home' ? 0 : tab + 1;
    if ((label == 'Home' || tab >= 0) && mounted) {
      setState(() => _current = index);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // IndexedStack keeps every tab alive while it's hidden, so switching
      // back finds it as you left it (a half-typed message, say).
      body: IndexedStack(
        index: _current,
        children: [
          widget.home,
          for (final tab in widget.tabs) Builder(builder: tab.build),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _current,
        onDestinationSelected: (index) => setState(() => _current = index),
        destinations: [
          const NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
          for (final tab in widget.tabs)
            NavigationDestination(icon: Icon(tab.icon), label: tab.label),
        ],
      ),
    );
  }
}
