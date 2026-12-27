import 'package:material_ui/material_ui.dart';

/// Same look as the Mac app: always dark, colour for state only.
abstract final class Tone {
  static const neutral = Color(0xFF9A9A9E);
  static const info = Color(0xFF5AA2F7);
  static const positive = Color(0xFF70C787);
  static const warning = Color(0xFFF2B361);
  static const critical = Color(0xFFF58078);
}

const canvasColor = Color(0xFF161616);
const cardColor = Color(0xFF232323);

ThemeData appTheme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: Tone.info, brightness: Brightness.dark, surface: canvasColor),
  scaffoldBackgroundColor: canvasColor,
  appBarTheme: const AppBarTheme(backgroundColor: canvasColor, centerTitle: false),
);

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.outline});

  final Widget child;
  final Color? outline;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: cardColor,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: outline ?? const Color(0x14FFFFFF)),
    ),
    child: child,
  );
}
