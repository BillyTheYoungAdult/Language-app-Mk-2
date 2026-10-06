// The navigation bar at the bottom of the app: Home, then any tabs add-ons
// bring (the AI app's "Course planner"). The plain app has no add-on tabs,
// so it never shows this bar (see app.dart).

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';

class HomeTabs extends StatefulWidget {
  const HomeTabs({super.key, required this.home, required this.tabs});

  /// The home screen (the decks).
  final Widget home;

  /// The add-ons' tabs.
  final List<AppTab> tabs;

  @override
  State<HomeTabs> createState() => _HomeTabsState();
}

class _HomeTabsState extends State<HomeTabs> {
  int _current = 0;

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
