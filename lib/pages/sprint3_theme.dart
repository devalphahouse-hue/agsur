import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// The legacy app has a light Material theme inside a dark shell. Keep the new
/// modules readable without changing the appearance of existing screens.
class Sprint3Theme extends StatelessWidget {
  const Sprint3Theme({super.key, required this.builder});
  final WidgetBuilder builder;
  @override
  Widget build(BuildContext context) {
    final base = ThemeData.dark(useMaterial3: true);
    final theme = base.copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFFC2D51C),
        brightness: Brightness.dark,
        primary: const Color(0xFFC2D51C),
        onPrimary: const Color(0xFF1B1B1B),
        surface: const Color(0xFF242424),
      ),
      textTheme: GoogleFonts.robotoTextTheme(base.textTheme),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Color(0xFF393939),
        border: OutlineInputBorder(),
      ),
    );
    return Theme(
        data: theme,
        child: DefaultTextStyle(
            style: theme.textTheme.bodyMedium!,
            child: Builder(builder: builder)));
  }
}
