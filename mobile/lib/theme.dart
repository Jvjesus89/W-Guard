import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Cores do site (src/index.css): fundo navy, marca teal → azul.
class WG {
  static const surface = Color(0xFF040A14);
  static const panel = Color(0xFF0B1424);
  static const panel2 = Color(0xFF101C30);
  static const line = Color(0xFF1D2B44);
  static const ink = Color(0xFFDBE4F0);
  static const inkStrong = Color(0xFFF8FAFC);
  static const muted = Color(0xFF93A3BA);
  static const brand = Color(0xFF2DD4BF);
  static const brand600 = Color(0xFF0D9488);
  static const blue = Color(0xFF3B82F6);
  static const blue400 = Color(0xFF60A5FA);
  static const amber = Color(0xFFFBBF24);
  static const red = Color(0xFFF87171);

  static const gradient = LinearGradient(
    colors: [brand600, blue],
    begin: Alignment.bottomLeft,
    end: Alignment.topRight,
  );
}

TextStyle display(double size, {Color color = WG.inkStrong}) =>
    GoogleFonts.outfit(fontSize: size, fontWeight: FontWeight.w800, color: color, letterSpacing: 0.5);

String brl(num v) => 'R\$ ${v.toStringAsFixed(2).replaceAll('.', ',')}';

ThemeData wgTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: WG.line),
  );
  return base.copyWith(
    scaffoldBackgroundColor: WG.surface,
    colorScheme: const ColorScheme.dark(
      primary: WG.brand,
      onPrimary: WG.surface,
      secondary: WG.blue400,
      surface: WG.panel,
      onSurface: WG.ink,
      error: WG.red,
    ),
    textTheme: GoogleFonts.interTextTheme(base.textTheme).apply(bodyColor: WG.ink, displayColor: WG.inkStrong),
    appBarTheme: const AppBarTheme(backgroundColor: WG.surface, foregroundColor: WG.inkStrong, elevation: 0),
    cardTheme: CardThemeData(
      color: WG.panel,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: WG.line)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: WG.panel2,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(borderSide: const BorderSide(color: WG.brand)),
    ),
    navigationBarTheme: const NavigationBarThemeData(backgroundColor: WG.panel, indicatorColor: Color(0x332DD4BF)),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}

/// Logo do site: escudo em gradiente com selo de gota + "W-GUARD".
class Logo extends StatelessWidget {
  const Logo({super.key, this.size = 36, this.showName = true});
  final double size;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final mark = Stack(clipBehavior: Clip.none, children: [
      Container(
        width: size,
        height: size,
        decoration: BoxDecoration(gradient: WG.gradient, borderRadius: BorderRadius.circular(size * 0.28)),
        child: Icon(Icons.shield_outlined, color: Colors.white, size: size * 0.55),
      ),
      Positioned(
        right: -size * 0.08,
        bottom: -size * 0.08,
        child: Container(
          padding: EdgeInsets.all(size * 0.05),
          decoration: BoxDecoration(
            color: WG.panel,
            shape: BoxShape.circle,
            border: Border.all(color: WG.surface),
          ),
          child: Icon(Icons.water_drop, color: WG.brand, size: size * 0.3),
        ),
      ),
    ]);
    if (!showName) return Semantics(label: 'W-Guard', child: mark);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      mark,
      SizedBox(width: size * 0.35),
      Text('W-GUARD', style: display(size * 0.5)),
    ]);
  }
}

class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.icon, required this.label, required this.value, this.color = WG.brand});
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 160,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(height: 8),
              Text(label.toUpperCase(),
                  style: GoogleFonts.jetBrainsMono(fontSize: 10, color: WG.muted, letterSpacing: 1.2)),
              Text(value, style: display(20)),
            ]),
          ),
        ),
      );
}
