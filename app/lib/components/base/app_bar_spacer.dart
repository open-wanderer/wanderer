import 'package:flutter/material.dart';

/// Keeps the first content of a body that extends behind the app bar clear of
/// it.
///
/// Inside such a body the top padding covers the status bar and the app bar.
class AppBarSpacer extends StatelessWidget {
  const AppBarSpacer({super.key});

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: MediaQuery.paddingOf(context).top + 16);
}
