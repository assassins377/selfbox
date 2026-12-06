/// App-wide Material 3 theme.
///
/// Hover/focus/pressed states use *opaque* pre-blended colours rather than
/// semi-transparent ink overlays. On Linux (especially GNOME/Wayland with
/// Impeller or an RGBA window visual) those overlays can composite against
/// the desktop or a transparent clear colour and the control visually melts
/// into the scaffold background, taking neighbouring fields with it.
library;

import 'package:material_ui/material_ui.dart';

const kSeedColor = Color(0xFF3390EC);

Color _opaque(Color c) => c.withValues(alpha: 1);

/// [base] with an [on] tint of [amount], fully opaque.
Color tinted(Color base, Color on, double amount) =>
    _opaque(Color.alphaBlend(on.withValues(alpha: amount), _opaque(base)));

ColorScheme _opaqueScheme(ColorScheme s) => s.copyWith(
  primary: _opaque(s.primary),
  onPrimary: _opaque(s.onPrimary),
  primaryContainer: _opaque(s.primaryContainer),
  onPrimaryContainer: _opaque(s.onPrimaryContainer),
  secondary: _opaque(s.secondary),
  onSecondary: _opaque(s.onSecondary),
  secondaryContainer: _opaque(s.secondaryContainer),
  onSecondaryContainer: _opaque(s.onSecondaryContainer),
  tertiary: _opaque(s.tertiary),
  onTertiary: _opaque(s.onTertiary),
  error: _opaque(s.error),
  onError: _opaque(s.onError),
  errorContainer: _opaque(s.errorContainer),
  onErrorContainer: _opaque(s.onErrorContainer),
  surface: _opaque(s.surface),
  onSurface: _opaque(s.onSurface),
  onSurfaceVariant: _opaque(s.onSurfaceVariant),
  surfaceContainerLowest: _opaque(s.surfaceContainerLowest),
  surfaceContainerLow: _opaque(s.surfaceContainerLow),
  surfaceContainer: _opaque(s.surfaceContainer),
  surfaceContainerHigh: _opaque(s.surfaceContainerHigh),
  surfaceContainerHighest: _opaque(s.surfaceContainerHighest),
  inverseSurface: _opaque(s.inverseSurface),
  onInverseSurface: _opaque(s.onInverseSurface),
  outline: _opaque(s.outline),
  outlineVariant: _opaque(s.outlineVariant),
  scrim: _opaque(s.scrim),
  shadow: _opaque(s.shadow),
);

WidgetStateProperty<Color?> _solidOverlay(Color base, Color on) {
  return WidgetStateProperty.resolveWith((s) {
    if (s.contains(WidgetState.disabled)) return Colors.transparent;
    // Overlay is painted *on top* of [base]; we still keep it very slight
    // because the backgroundColor already shifts on hover. Zero avoids a
    // second wash if a platform renderer mishandles alpha.
    return Colors.transparent;
  });
}

WidgetStateProperty<Color?> _solidFill(Color base, Color on) {
  return WidgetStateProperty.resolveWith((s) {
    if (s.contains(WidgetState.disabled)) {
      return tinted(base, on, 0.12);
    }
    if (s.contains(WidgetState.pressed)) return tinted(base, on, 0.24);
    if (s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)) {
      return tinted(base, on, 0.16);
    }
    return _opaque(base);
  });
}

/// Telegram-like palette on top of the M3 scheme (all colours opaque).
ColorScheme _telegramScheme(Brightness b) {
  final base = ColorScheme.fromSeed(seedColor: kSeedColor, brightness: b);
  if (b == Brightness.light) {
    return base.copyWith(
      primary: const Color(0xFF2764AC),
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFD7E9FA),
      onPrimaryContainer: const Color(0xFF0B3A6B),
      secondaryContainer: const Color(0xFFE4EEF8),
      onSecondaryContainer: const Color(0xFF14375C),
      surface: Colors.white,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFF7F9FB),
      surfaceContainer: const Color(0xFFF1F4F7),
      surfaceContainerHigh: const Color(0xFFEDF1F5),
      surfaceContainerHighest: const Color(0xFFE6EBF0),
      onSurface: const Color(0xFF14191E),
      onSurfaceVariant: const Color(0xFF5D6B78),
      outline: const Color(0xFF8A97A3),
      outlineVariant: const Color(0xFFE1E6EB),
    );
  }
  return base.copyWith(
    primary: const Color(0xFF7AB8F5),
    onPrimary: const Color(0xFF0A2A4A),
    primaryContainer: const Color(0xFF2B5278),
    onPrimaryContainer: Colors.white,
    secondaryContainer: const Color(0xFF2B5278),
    onSecondaryContainer: Colors.white,
    surface: const Color(0xFF17212B),
    surfaceContainerLowest: const Color(0xFF0E1621),
    surfaceContainerLow: const Color(0xFF131C26),
    surfaceContainer: const Color(0xFF1B2733),
    surfaceContainerHigh: const Color(0xFF202E3B),
    surfaceContainerHighest: const Color(0xFF263646),
    onSurface: const Color(0xFFF5F5F5),
    onSurfaceVariant: const Color(0xFF8B9CAB),
    outline: const Color(0xFF6C7D8C),
    outlineVariant: const Color(0xFF0E1621),
  );
}

/// Chat-specific colours (bubbles, wallpaper, selection).
@immutable
class ChatColors extends ThemeExtension<ChatColors> {
  const ChatColors({
    required this.wallpaperTop,
    required this.wallpaperBottom,
    required this.bubbleIn,
    required this.bubbleOut,
    required this.onBubbleIn,
    required this.onBubbleOut,
    required this.timeIn,
    required this.timeOut,
    required this.accent,
    required this.sidebar,
    required this.selected,
    required this.onSelected,
  });

  final Color wallpaperTop;
  final Color wallpaperBottom;
  final Color bubbleIn;
  final Color bubbleOut;
  final Color onBubbleIn;
  final Color onBubbleOut;
  final Color timeIn;
  final Color timeOut;
  final Color accent;
  final Color sidebar;
  final Color selected;
  final Color onSelected;

  static const light = ChatColors(
    wallpaperTop: Color(0xFFCFE0EC),
    wallpaperBottom: Color(0xFFE3ECD9),
    bubbleIn: Colors.white,
    bubbleOut: Color(0xFF3390EC),
    onBubbleIn: Color(0xFF14191E),
    onBubbleOut: Colors.white,
    timeIn: Color(0xFF8A97A3),
    timeOut: Color(0xFFDCEBFB),
    accent: Color(0xFF3390EC),
    sidebar: Colors.white,
    selected: Color(0xFF3390EC),
    onSelected: Colors.white,
  );

  static const dark = ChatColors(
    wallpaperTop: Color(0xFF0E1621),
    wallpaperBottom: Color(0xFF101B27),
    bubbleIn: Color(0xFF182533),
    bubbleOut: Color(0xFF2B5278),
    onBubbleIn: Color(0xFFF5F5F5),
    onBubbleOut: Colors.white,
    timeIn: Color(0xFF6D7F8F),
    timeOut: Color(0xFF7DA8D3),
    accent: Color(0xFF6AB3F3),
    sidebar: Color(0xFF17212B),
    selected: Color(0xFF2B5278),
    onSelected: Colors.white,
  );

  static ChatColors of(BuildContext context) =>
      Theme.of(context).extension<ChatColors>() ?? light;

  @override
  ChatColors copyWith() => this;

  @override
  ChatColors lerp(ChatColors? other, double t) =>
      t < 0.5 ? this : (other ?? this);
}

ThemeData buildTheme(Brightness brightness) {
  final scheme = _opaqueScheme(_telegramScheme(brightness));
  final surface = scheme.surface;
  final onSurface = scheme.onSurface;

  final hover = tinted(surface, onSurface, 0.08);
  final focus = tinted(surface, onSurface, 0.12);
  final pressed = tinted(surface, onSurface, 0.16);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: [
      brightness == Brightness.light ? ChatColors.light : ChatColors.dark,
    ],
    colorScheme: scheme,
    applyElevationOverlayColor: false,
    scaffoldBackgroundColor: surface,
    canvasColor: surface,
    cardColor: scheme.surfaceContainer,
    hoverColor: hover,
    focusColor: focus,
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    dividerColor: scheme.outlineVariant,
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        backgroundColor: _solidFill(scheme.primary, scheme.onPrimary),
        foregroundColor: WidgetStatePropertyAll(scheme.onPrimary),
        overlayColor: _solidOverlay(scheme.primary, scheme.onPrimary),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: _solidFill(
          scheme.surfaceContainerHigh,
          scheme.primary,
        ),
        foregroundColor: WidgetStatePropertyAll(scheme.primary),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.pressed)) return pressed;
          if (s.contains(WidgetState.hovered) ||
              s.contains(WidgetState.focused)) {
            return hover;
          }
          return surface;
        }),
        foregroundColor: WidgetStatePropertyAll(scheme.primary),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.pressed)) return pressed;
          if (s.contains(WidgetState.hovered) ||
              s.contains(WidgetState.focused)) {
            return hover;
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStatePropertyAll(scheme.primary),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.disabled)) return Colors.transparent;
          if (s.contains(WidgetState.pressed)) return pressed;
          if (s.contains(WidgetState.hovered) ||
              s.contains(WidgetState.focused) ||
              s.contains(WidgetState.selected)) {
            return hover;
          }
          return Colors.transparent;
        }),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) {
          if (s.contains(WidgetState.selected)) {
            final base = scheme.secondaryContainer;
            if (s.contains(WidgetState.hovered) ||
                s.contains(WidgetState.focused)) {
              return tinted(base, scheme.onSecondaryContainer, 0.12);
            }
            return _opaque(base);
          }
          if (s.contains(WidgetState.hovered) ||
              s.contains(WidgetState.focused)) {
            return hover;
          }
          return surface;
        }),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: WidgetStateColor.resolveWith((s) {
        if (s.contains(WidgetState.disabled)) {
          return scheme.surfaceContainerLow;
        }
        if (s.contains(WidgetState.focused) ||
            s.contains(WidgetState.hovered)) {
          return scheme.surfaceContainerHighest;
        }
        return scheme.surfaceContainerHigh;
      }),
      hoverColor: Colors.transparent,
      prefixIconColor: scheme.onSurfaceVariant,
      suffixIconColor: scheme.onSurfaceVariant,
    ),
    listTileTheme: ListTileThemeData(
      selectedTileColor: scheme.secondaryContainer,
      selectedColor: scheme.onSecondaryContainer,
      iconColor: scheme.onSurfaceVariant,
      textColor: onSurface,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(color: scheme.onSurface, fontSize: 12),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: scheme.secondaryContainer,
      selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      selectedLabelTextStyle: TextStyle(color: scheme.onSurface),
      unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
      foregroundColor: onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(color: scheme.onInverseSurface),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface),
    ),
  );
}
